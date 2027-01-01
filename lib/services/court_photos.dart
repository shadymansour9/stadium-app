import 'dart:async';
import 'dart:convert' show base64Decode;
import 'dart:typed_data' show Uint8List;
import 'package:flutter/services.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image/image.dart' as img;
import 'catalog.dart';
import 'lang.dart';

// ---- photos ----
// Court photos are files in Firebase Storage (courts/{courtId}/...jpg);
// court_photos/{courtId} {urls, thumbUrls} lists them and the court keeps its
// first thumbnail as `thumbUrl` for the Home cards.
// Before Storage they were base64 JPEG in Firestore ({photos, thumbs} and
// `thumb`); the server's migrateCourtPhotos moves those over, and until then
// a "photo" here is either a URL or base64, and courtPhoto() shows both.
const int kMaxCourtPhotos = 6;
const String kPhotoBucket = 'gs://stadium-d5b5f.firebasestorage.app';

/// The court's photos from its court_photos doc (new URLs, else old base64).
(List<String>, List<String>) courtPhotoLists(Map<String, dynamic>? d) {
  List<String> list(String a, String b) =>
      ((d?[a] as List?) ?? (d?[b] as List?) ?? const []).cast<String>();
  return (list('urls', 'photos'), list('thumbUrls', 'thumbs'));
}

/// Whether players see the court's photos. At a venue that isn't connected
/// only when the app's owner marked them as their own ("התמונה שלי"); else
/// the drawn pitch.
bool courtPhotosAllowed(Map<String, dynamic> court) => courtConnected(court) || court['ownPhotos'] == true;

/// A court's Home-card thumbnail (URL, else old base64).
String? courtThumb(Map<String, dynamic> court) {
  final url = (court['thumbUrl'] as String?) ?? '';
  if (url.isNotEmpty) return url;
  final b64 = (court['thumb'] as String?) ?? '';
  return b64.isEmpty ? null : b64;
}

final Map<String, Uint8List> _b64Cache = {};

/// Bytes of a base64 image, decoded once.
Uint8List? photoBytes(String? b64) {
  if (b64 == null || b64.isEmpty) return null;
  final key = '${b64.length}:${b64.hashCode}';
  return _b64Cache[key] ??= (() {
    try { return base64Decode(b64); } catch (_) { return Uint8List(0); }
  })();
}

/// The first photo thumbnail of any court of a venue, for its Home card.
String? venueThumb(Map<String, dynamic> venue) {
  final ids = (venue['stadiumIds'] as List? ?? const []).cast<String>();
  for (final s in allStadiums) {
    if (ids.contains(s['id']) && courtPhotosAllowed(s) && courtThumb(s) != null) return courtThumb(s);
  }
  return null;
}

/// Picks a photo, shrinks it (photo + thumbnail JPEG) and uploads both to
/// Storage under courts/{courtId}/. Returns their download URLs.
Future<(String, String)?> pickCourtPhoto(String courtId) async {
  final picked = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 2560, imageQuality: 92);
  if (picked == null) return null;
  final raw = await picked.readAsBytes();
  final decoded = img.decodeImage(raw);
  if (decoded == null) throw Exception(tr('לא הצלחנו לקרוא את התמונה', "Couldn't read that image"));
  Uint8List shrink(int maxWidth, int quality) {
    final resized = decoded.width > maxWidth ? img.copyResize(decoded, width: maxWidth) : decoded;
    return Uint8List.fromList(img.encodeJpg(resized, quality: quality));
  }
  final name = DateTime.now().millisecondsSinceEpoch;
  final dir = FirebaseStorage.instanceFor(bucket: kPhotoBucket).ref('courts/$courtId');
  final meta = SettableMetadata(contentType: 'image/jpeg', cacheControl: 'public, max-age=31536000');
  Future<String> upload(String file, Uint8List bytes) async {
    final ref = dir.child(file);
    await ref.putData(bytes, meta).timeout(const Duration(seconds: 60));
    return ref.getDownloadURL();
  }
  // Sharp enough for the full-width photo on a computer screen.
  final full = await upload('$name.jpg', shrink(2048, 82));
  final thumb = await upload('${name}_t.jpg', shrink(640, 70));
  return (full, thumb);
}

/// Deletes photo files from Storage (old base64 entries have none).
Future<void> deleteCourtPhotoFiles(Iterable<String> srcs) async {
  for (final src in srcs) {
    if (!src.startsWith('http')) continue;
    try { await FirebaseStorage.instance.refFromURL(src).delete(); } catch (_) {/* already gone */}
  }
}
