import 'dart:async';
import 'dart:convert' show base64Decode, base64Encode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/lang.dart';
import '../widgets/admin_widgets.dart';

// ==================== VENUE IMAGE (admin upload) ====================
class VenueImageScreen extends StatefulWidget {
  final String venueId, venueName;
  const VenueImageScreen({super.key, required this.venueId, required this.venueName});
  @override State<VenueImageScreen> createState() => _VenueImageScreenState();
}

class _VenueImageScreenState extends State<VenueImageScreen> {
  String? _currentUrl;
  bool _loading = true, _uploading = false;
  double _progress = 0;

  @override void initState() { super.initState(); _loadCurrent(); }

  Future<void> _loadCurrent() async {
    try {
      final doc = await FirebaseFirestore.instance.collection('venue_config').doc(widget.venueId).get();
      if (doc.exists) _currentUrl = doc.data()?['backgroundImage'] as String?;
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _pickAndUpload() async {
    // Save as base64 in Firestore instead of Firebase Storage (Storage
    // requires the Blaze plan since 2024). Firestore is on the free tier.
    // We compress aggressively to stay well under the 1MB document limit.
    try {
      final picker = ImagePicker();
      final XFile? picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 800,        // small enough for a 110px-tall card header
        imageQuality: 60,     // ~50–80KB JPEG → ~70–110KB base64
      );
      if (picked == null) return;
      setState(() { _uploading = true; _progress = 0.1; });

      final Uint8List bytes = await picked.readAsBytes();
      if (bytes.isEmpty) {
        throw Exception(tr('הקובץ ריק או לא ניתן לקריאה', 'File is empty or unreadable'));
      }
      // Hard cap: Firestore docs cap at 1MB. base64 inflates by ~33%, so
      // we limit the raw image to ~700KB to leave headroom for other fields.
      if (bytes.length > 700 * 1024) {
        throw Exception(tr(
          'התמונה גדולה מדי (${(bytes.length / 1024).round()} KB). מקסימום ~700 KB. בחר תמונה קטנה יותר או ירד באיכות.',
          'Image too large (${(bytes.length / 1024).round()} KB). Max ~700 KB. Pick a smaller image.',
        ));
      }

      setState(() => _progress = 0.5);
      final dataUrl = 'data:image/jpeg;base64,${base64Encode(bytes)}';

      setState(() => _progress = 0.8);
      await FirebaseFirestore.instance.collection('venue_config').doc(widget.venueId).set(
        {
          'backgroundImage': dataUrl,
          'updatedAt': DateTime.now().toIso8601String(),
        },
        SetOptions(merge: true),
      );

      if (!mounted) return;
      setState(() { _currentUrl = dataUrl; _uploading = false; _progress = 1; });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('התמונה נשמרה!', 'Image saved!')),
        backgroundColor: accentGreen,
      ));
    } on FirebaseException catch (e) {
      if (!mounted) return;
      setState(() => _uploading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr(
          'שגיאת Firebase (${e.code}): ${e.message ?? ""}',
          'Firebase error (${e.code}): ${e.message ?? ""}',
        )),
        backgroundColor: Colors.red,
        duration: const Duration(seconds: 8),
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('שגיאה: $e', 'Error: $e')),
        backgroundColor: Colors.red,
        duration: const Duration(seconds: 6),
      ));
    }
  }

  Future<void> _removeImage() async {
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      backgroundColor: cardColor,
      title: Text(tr('להסיר תמונה?', 'Remove image?'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
      content: Text(tr('תחזור לתמונת ברירת המחדל', 'Will restore default image'), style: TextStyle(color: textSecondary)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
        TextButton(onPressed: () => Navigator.pop(context, true),  child: Text(tr('הסר',  'Remove'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold))),
      ],
    ));
    if (ok == true) {
      // Storage write requires Blaze plan; we now store as base64 in
      // Firestore, so removal is a single field delete. If a legacy URL
      // (gs://… or https://…firebasestorage…) is present, try to delete
      // the underlying Storage file too — best-effort, won't block.
      final value = _currentUrl;
      try {
        if (value != null && value.isNotEmpty && !value.startsWith('data:')) {
          await FirebaseStorage.instance.refFromURL(value).delete();
        }
      } catch (_) {/* legacy file may be missing or Storage unavailable — ignore */}
      try {
        await FirebaseFirestore.instance.collection('venue_config').doc(widget.venueId).update({'backgroundImage': FieldValue.delete()});
      } catch (_) {/* doc may not exist; that's fine */}
      if (mounted) {
        setState(() => _currentUrl = null);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('התמונה הוסרה', 'Image removed')), backgroundColor: accentGreen,
        ));
      }
    }
  }

  /// Renders either an `Image.memory` (for base64 data URLs stored in
  /// Firestore — current free-tier path) or `Image.network` (for legacy
  /// Firebase Storage URLs).
  Widget _buildPreview(String src) {
    if (src.startsWith('data:image')) {
      try {
        final base64Part = src.split(',').last;
        final bytes = base64Decode(base64Part);
        return Image.memory(
          bytes,
          fit: BoxFit.cover,
          cacheHeight: 400, cacheWidth: 1200,
          errorBuilder: (_, __, ___) => Center(
            child: Icon(Icons.broken_image, color: Colors.red.withValues(alpha: 0.6), size: 48),
          ),
        );
      } catch (_) {
        return Center(child: Icon(Icons.broken_image, color: Colors.red.withValues(alpha: 0.6), size: 48));
      }
    }
    return Image.network(
      src,
      fit: BoxFit.cover,
      cacheHeight: 400, cacheWidth: 1200,
      loadingBuilder: (_, child, p) => p == null ? child
          : Center(child: CircularProgressIndicator(color: accentGreen)),
      errorBuilder: (_, __, ___) => Center(
        child: Icon(Icons.broken_image, color: Colors.red.withValues(alpha: 0.6), size: 48),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: bgColor,
    appBar: AppBar(
      backgroundColor: bgColor,
      elevation: 0,
      iconTheme: IconThemeData(color: textSecondary),
      title: Text(
        '${tr('תמונת מתחם', 'VENUE IMAGE')} — ${widget.venueName}',
        style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 2, fontSize: 16),
      ),
    ),
    body: _loading
      ? Center(child: CircularProgressIndicator(color: accentGreen))
      : ListView(padding: const EdgeInsets.all(16), children: [
          secTitle(tr('תצוגה מקדימה', 'PREVIEW')), const SizedBox(height: 10),
          ClipRRect(borderRadius: BorderRadius.circular(radiusXl),
            child: Container(
              height: 200, width: double.infinity,
              decoration: BoxDecoration(
                gradient: _currentUrl == null
                  ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
                      colors: [accentGreen.withValues(alpha: 0.25), gradientEnd])
                  : null,
              ),
              child: _currentUrl != null
                ? _buildPreview(_currentUrl!)
                : Center(child: Icon(Icons.stadium_rounded, color: accentGreen, size: 80)),
            )),
          const SizedBox(height: 6),
          if (_currentUrl == null)
            Text(tr('ברירת מחדל (אין תמונה)', 'Default (no image)'), textAlign: TextAlign.center, style: TextStyle(color: textSecondary, fontSize: 11)),
          const SizedBox(height: 24),
          if (_uploading) ...[
            Container(padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
              child: Column(children: [
                Row(children: [
                  Icon(Icons.cloud_upload_outlined, color: accentGreen, size: 18), const SizedBox(width: 8),
                  Text(tr('מעלה תמונה...', 'Uploading...'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold)),
                ]),
                const SizedBox(height: 10),
                ClipRRect(borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(value: _progress, backgroundColor: bgColor, valueColor: AlwaysStoppedAnimation<Color>(accentGreen), minHeight: 8)),
                const SizedBox(height: 6),
                Text('${(_progress * 100).toInt()}%', style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold)),
              ])),
          ] else ...[
            SizedBox(width: double.infinity, height: 54,
              child: ElevatedButton.icon(
                onPressed: _pickAndUpload,
                icon: const Icon(Icons.add_photo_alternate_outlined, size: 22),
                label: Text(tr('בחר תמונה מהגלריה', 'CHOOSE IMAGE FROM GALLERY'), style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 1)),
                style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor, iconColor: bgColor, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
              )),
            if (_currentUrl != null) ...[
              const SizedBox(height: 10),
              SizedBox(width: double.infinity, height: 48,
                child: TextButton.icon(
                  onPressed: _removeImage,
                  icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
                  label: Text(tr('הסר תמונה', 'REMOVE IMAGE'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w900)),
                  style: TextButton.styleFrom(backgroundColor: Colors.red.withValues(alpha: 0.08), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: Colors.red.withValues(alpha: 0.3)))),
                )),
            ],
          ],
          const SizedBox(height: 24),
          Container(padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.blue.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.blue.withValues(alpha: 0.2))),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.info_outline, color: Colors.blue, size: 16), const SizedBox(width: 8),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                  tr('התמונה תוצג בכרטיס המתחם במסך הבית', 'The image will appear on the venue card in the home screen'),
                  style: const TextStyle(color: Colors.blue, fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  tr('מומלץ: יחס 16:9 • מקסימום ~700KB (התמונה נדחסת אוטומטית ל-800px)',
                     'Recommended: 16:9 • max ~700KB (auto-compressed to 800px width)'),
                  style: TextStyle(color: textSecondary, fontSize: 11),
                ),
              ])),
            ])),
        ]),
  );
}
