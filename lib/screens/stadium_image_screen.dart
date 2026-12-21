import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../services/lang.dart';
import '../widgets/photo_editor.dart';
import '../widgets/design/design.dart';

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
        content: Text(tr('התמונה הועלתה!', 'Image uploaded!')))); }
    } catch (e) {
      setState(() => _uploading = false);
      if (mounted) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('שגיאה: $e', 'Error: $e')), backgroundColor: colorError)); }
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
      await FirebaseFirestore.instance.collection('stadium_config').doc(widget.stadiumId).update({'backgroundImage': FieldValue.delete()});
      setState(() => _currentUrl = null);
    }
  }

  @override
  Widget build(BuildContext context) => PhotoEditor(
    title: '${tr('תמונת רקע', 'Cover photo')} · ${widget.stadiumName}',
    loading: _loading,
    uploading: _uploading,
    progress: _progress,
    onPick: _pickAndUpload,
    onRemove: _removeImage,
    note: tr('התמונה תוצג במסך הבית של האפליקציה על כרטיס המגרש', 'The photo appears on the court card on Home'),
    preview: _currentUrl == null ? null : Image.network(_currentUrl!, fit: BoxFit.cover,
      cacheHeight: 400, cacheWidth: 1200,
      loadingBuilder: (_, child, p) => p == null ? child : const Skeleton.card(height: 220),
      errorBuilder: (_, __, ___) => Center(child: Icon(Icons.broken_image_outlined, color: textSecondary, size: 48))),
  );
}
