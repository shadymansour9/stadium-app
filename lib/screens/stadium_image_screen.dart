import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../services/lang.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/app_bars.dart';

// ==================== STADIUM IMAGE SCREEN ====================
class StadiumImageScreen extends StatefulWidget {
  final String stadiumId, stadiumName;
  const StadiumImageScreen({super.key, required this.stadiumId, required this.stadiumName});
  @override State<StadiumImageScreen> createState() => _StadiumImageScreenState();
}

class _StadiumImageScreenState extends State<StadiumImageScreen> {
  String? _currentUrl;
  bool _loading = true, _uploading = false;
  double _progress = 0;

  @override void initState() { super.initState(); _loadCurrent(); }

  Future<void> _loadCurrent() async {
    try {
      final doc = await FirebaseFirestore.instance.collection('stadium_config').doc(widget.stadiumId).get();
      if (doc.exists) _currentUrl = doc.data()?['backgroundImage'] as String?;
    } catch (_) {}
    setState(() => _loading = false);
  }

  Future<void> _pickAndUpload() async {
    try {
      final picker = ImagePicker();
      final XFile? picked = await picker.pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85);
      if (picked == null) return;
      setState(() { _uploading = true; _progress = 0; });

      final Uint8List bytes = await picked.readAsBytes();
      final fileName = '${widget.stadiumId}_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final ref = FirebaseStorage.instance.ref().child('stadium_images').child(fileName);

      final task = ref.putData(bytes, SettableMetadata(contentType: 'image/jpeg'));
      task.snapshotEvents.listen((s) {
        if (s.totalBytes > 0) setState(() => _progress = s.bytesTransferred / s.totalBytes);
      });
      await task;
      final url = await ref.getDownloadURL();

      await FirebaseFirestore.instance.collection('stadium_config').doc(widget.stadiumId).set(
        {'backgroundImage': url, 'updatedAt': DateTime.now().toIso8601String()},
        SetOptions(merge: true),
      );

      setState(() { _currentUrl = url; _uploading = false; });
      if (mounted) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('התמונה הועלתה!', 'Image uploaded!')), backgroundColor: accentGreen)); }
    } catch (e) {
      setState(() => _uploading = false);
      if (mounted) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('שגיאה: $e', 'Error: $e')), backgroundColor: Colors.red)); }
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
      await FirebaseFirestore.instance.collection('stadium_config').doc(widget.stadiumId).update({'backgroundImage': FieldValue.delete()});
      setState(() => _currentUrl = null);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: bgColor,
    appBar: playerAppBarFor('${tr('תמונת רקע', 'IMAGE')} — ${widget.stadiumName}', context),
    body: _loading
      ? Center(child: CircularProgressIndicator(color: accentGreen))
      : ListView(padding: const EdgeInsets.all(16), children: [
          secTitle(tr('תצוגה מקדימה', 'PREVIEW')), const SizedBox(height: 10),
          ClipRRect(borderRadius: BorderRadius.circular(16),
            child: Container(
              height: 200, width: double.infinity,
              decoration: BoxDecoration(
                gradient: _currentUrl == null
                  ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
                      colors: [accentGreen.withValues(alpha: 0.25), gradientEnd])
                  : null,
              ),
              child: _currentUrl != null
                ? Image.network(_currentUrl!, fit: BoxFit.cover,
                    cacheHeight: 400, cacheWidth: 1200,
                    loadingBuilder: (_, child, p) => p == null ? child
                      : Center(child: CircularProgressIndicator(color: accentGreen)),
                    errorBuilder: (_, __, ___) => Center(child: Icon(Icons.broken_image, color: Colors.red.withValues(alpha: 0.6), size: 48)))
                : Center(child: Icon(Icons.sports_soccer, color: accentGreen.withValues(alpha: 0.6), size: 80)),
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
            child: Row(children: [
              const Icon(Icons.info_outline, color: Colors.blue, size: 16), const SizedBox(width: 8),
              Expanded(child: Text(
                tr('התמונה תוצג במסך הבית של האפליקציה על כרטיס המגרש', 'The image will appear on the stadium card in the home screen'),
                style: const TextStyle(color: Colors.blue, fontSize: 12))),
            ])),
        ]),
  );
}
