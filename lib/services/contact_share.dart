import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:url_launcher/url_launcher.dart';
import '../theme/colors.dart';
import 'lang.dart';

// ==================== AUTH HELPERS ====================
/// The privacy policy page (web/privacy.html), on whichever site is open.
String privacyUrl() => '${kIsWeb ? Uri.base.origin : 'https://stadium-d5b5f.web.app'}/privacy.html';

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

/// Opens a phone call, WhatsApp chat or web page outside the app.
Future<void> openExternalLink(BuildContext context, Uri uri) async {
  var ok = false;
  try {
    ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {}
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr('לא הצלחנו לפתוח', "Couldn't open it")),
      backgroundColor: colorError,
    ));
  }
}

/// WhatsApp with [text] ready to send, to [phone] or to a chat the user picks.
Future<void> sendWhatsApp(BuildContext context, String text, {String? phone}) => openExternalLink(
      context,
      Uri.parse('https://wa.me/${phone == null ? '' : waPhone(phone)}?text=${Uri.encodeComponent(text)}'),
    );

/// The parents' sign-up link for a venue's school. Always the website, so it
/// opens on any phone without the app installed.
String schoolSignupLink(String venueId) {
  final origin = kIsWeb ? Uri.base.origin : 'https://stadium-d5b5f.web.app';
  return '$origin/?${Uri(queryParameters: {'school': venueId}).query}';
}
