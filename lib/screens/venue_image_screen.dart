import 'dart:async';
import 'dart:convert' show base64Decode, base64Encode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../services/lang.dart';
import '../widgets/photo_editor.dart';
import '../widgets/design/design.dart';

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
      ));
    } on FirebaseException catch (e) {
      if (!mounted) return;
      setState(() => _uploading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr(
          'שגיאת Firebase (${e.code}): ${e.message ?? ""}',
          'Firebase error (${e.code}): ${e.message ?? ""}',
        )),
        backgroundColor: colorError,
        duration: const Duration(seconds: 8),
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('שגיאה: $e', 'Error: $e')),
        backgroundColor: colorError,
        duration: const Duration(seconds: 6),
      ));
    }
  }

  Future<void> _removeImage() async {
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      title: Text(tr('להסיר תמונה?', 'Remove image?')),
      content: Text(tr('תחזור לתמונת ברירת המחדל', 'Will restore default image')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
        TextButton(onPressed: () => Navigator.pop(context, true),  child: Text(tr('הסר',  'Remove'), style: TextStyle(color: colorError))),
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
          content: Text(tr('התמונה הוסרה', 'Image removed')),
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
            child: Icon(Icons.broken_image_outlined, color: textSecondary, size: 48),
          ),
        );
      } catch (_) {
        return Center(child: Icon(Icons.broken_image_outlined, color: textSecondary, size: 48));
      }
    }
    return Image.network(
      src,
      fit: BoxFit.cover,
      cacheHeight: 400, cacheWidth: 1200,
      loadingBuilder: (_, child, p) => p == null ? child
          : const Skeleton.card(height: 220),
      errorBuilder: (_, __, ___) => Center(
        child: Icon(Icons.broken_image_outlined, color: textSecondary, size: 48),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PhotoEditor(
    title: '${tr('תמונת מתחם', 'Venue photo')} · ${widget.venueName}',
    loading: _loading,
    uploading: _uploading,
    progress: _progress,
    onPick: _pickAndUpload,
    onRemove: _removeImage,
    note: tr('התמונה תוצג בכרטיס המתחם במסך הבית. מומלץ יחס 16:9, עד 700KB (נדחסת אוטומטית לרוחב 800).',
       'The photo appears on the venue card on Home. Best at 16:9, up to 700KB (compressed to 800 wide automatically).'),
    preview: _currentUrl == null ? null : _buildPreview(_currentUrl!),
  );
}
