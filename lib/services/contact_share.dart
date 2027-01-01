import 'dart:async';
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../theme/colors.dart';
import 'lang.dart';

// ==================== AUTH HELPERS ====================
/// Where a court's owner asks to remove, correct or connect it
/// (web/terms.html, section 7).
const String kOwnerContactEmail = 'mansourshady69@gmail.com';

/// An email to us with the court's name in the subject. Encoded by hand:
/// Uri's queryParameters would show "+" for spaces in some mail apps.
Uri courtOwnerMail(String courtName) => Uri.parse(
    'mailto:$kOwnerContactEmail?subject=${Uri.encodeComponent(tr('בעל המגרש: $courtName', 'Court owner: $courtName'))}');

/// Opens that email; with no mail app, copies the address and says so.
Future<void> mailAboutCourt(BuildContext context, String courtName) async {
  if (await launchOutside(courtOwnerMail(courtName))) return;
  await Clipboard.setData(const ClipboardData(text: kOwnerContactEmail));
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr('לא נמצאה אפליקציית מייל. הכתובת הועתקה: \u2066$kOwnerContactEmail\u2069',
          'No mail app found. The address was copied: $kOwnerContactEmail'))));
  }
}

// ==================== FETCH PHONE ====================
Future<String> fetchPhone(String? userId) async {
  if (userId == null) return '';
  try {
    final doc = await FirebaseFirestore.instance.collection('users').doc(userId).get();
    return doc.data()?['phone'] ?? '';
  } catch(_) { return ''; }
}

// ==================== CONTACT & SHARE HELPERS ====================
/// Israeli numbers (05x…) become 9725x… for WhatsApp links.
String waPhone(String phone) {
  final p = phone.replaceAll(RegExp(r'[^0-9+]'), '');
  if (p.startsWith('+')) return p.substring(1);
  if (p.startsWith('0')) return '972${p.substring(1)}';
  return p;
}

/// Opens [uri] outside the app; false when nothing could. Tests replace it.
@visibleForTesting
Future<bool> Function(Uri uri) launchOutside = (uri) async {
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
};

/// Opens a phone call, WhatsApp chat or web page outside the app.
Future<void> openExternalLink(BuildContext context, Uri uri) async {
  final ok = await launchOutside(uri);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr('לא הצלחנו לפתוח', "Couldn't open it")),
      backgroundColor: colorError,
    ));
  }
}

/// WhatsApp with [text] ready to send, to [phone] or to a chat the user
/// picks. wa.me works on iPhone, Android and the web without asking iOS for
/// anything. To a chat the user picks: if WhatsApp can't open, the system
/// share sheet gets the text instead (the website copies it). [context] is
/// the button's: an iPad opens the sheet next to it.
Future<void> sendWhatsApp(BuildContext context, String text, {String? phone}) async {
  final uri = Uri.parse('https://wa.me/${phone == null ? '' : waPhone(phone)}?text=${Uri.encodeComponent(text)}');
  if (phone != null) return openExternalLink(context, uri);
  if (await launchOutside(uri) || !context.mounted) return;
  await shareOrCopyText(context, text: text, copied: tr('ההודעה הועתקה. הדבק אותה בקבוצה.', 'Message copied. Paste it in the group.'));
}

/// [text] with the system share sheet on phones; the website, or a sheet
/// that can't open, copies it and says so ([copied]).
Future<void> shareOrCopyText(BuildContext context, {required String text, required String copied}) async {
  if (sharesLinks) {
    try {
      await SharePlus.instance.share(ShareParams(text: text, sharePositionOrigin: shareOrigin(context)));
      return;
    } catch (_) {/* copy instead */}
  }
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(copied)));
}

/// The phone apps open the system share sheet for links; the website copies them.
bool get sharesLinks => !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

/// Where an iPad attaches the share sheet: the tapped button, clipped to the
/// screen. [context] is the button's own (wrap it in a [Builder]). An iPad
/// refuses to open the sheet without this.
Rect? shareOrigin(BuildContext context) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return null;
  final rect = (box.localToGlobal(Offset.zero) & box.size).intersect(Offset.zero & MediaQuery.sizeOf(context));
  return rect.isEmpty ? null : rect;
}

/// Sends [link] with the share sheet on phones ("[title]" above it), or
/// copies it on the website and says so ([copied]). Copies too when the
/// share sheet can't open. [context] is the button's: iPads open the sheet
/// next to it.
Future<void> shareOrCopyLink(BuildContext context, {required String link, required String title, required String copied}) async {
  if (sharesLinks) {
    try {
      await SharePlus.instance.share(ShareParams(
        text: title.isEmpty ? link : '$title\n$link',
        subject: title.isEmpty ? null : title,
        sharePositionOrigin: shareOrigin(context),
      ));
      return;
    } catch (_) {/* copy instead */}
  }
  await Clipboard.setData(ClipboardData(text: link));
  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(copied)));
}

/// The parents' sign-up link for a venue's school. Always the website, so it
/// opens on any phone without the app installed.
String schoolSignupLink(String venueId) {
  final origin = kIsWeb ? Uri.base.origin : 'https://stadium-d5b5f.web.app';
  return '$origin/?${Uri(queryParameters: {'school': venueId}).query}';
}
