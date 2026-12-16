import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../push_env.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../models/enums.dart';
import 'auth_service.dart';
import 'lang.dart';
import 'navigation.dart';

// ---- push notifications ----
/// Web push certificate: Firebase console > Project settings > Cloud
/// Messaging > Web Push certificates (the public key). Empty = no web push yet.
const String kWebPushVapidKey = 'BBvT2yzMYzfeIGZ_S8w-cHaSkLMaSmb9Z7qEcQN6kJqe50_EzVvV8ZZPy6DXfS_m6WSG0yNi7HEpZkPAvI__6pI';
const String _kPushTokenPref = 'pushToken';

Future<PushState> pushState() async {
  if (isGuestUser) return PushState.unsupported;
  if (kIsWeb) {
    if (iosNeedsHomeScreen()) return PushState.iosHomeScreen;
    if (!webPushSupported() || kWebPushVapidKey.isEmpty) return PushState.unsupported;
  }
  try {
    final s = await FirebaseMessaging.instance.getNotificationSettings();
    switch (s.authorizationStatus) {
      case AuthorizationStatus.authorized:
      case AuthorizationStatus.provisional:
        return PushState.on;
      case AuthorizationStatus.denied:
        return PushState.blocked;
      default:
        return PushState.off;
    }
  } catch (_) {
    return PushState.unsupported;
  }
}

/// Saves this device's push token on the signed-in user's profile (when
/// notifications are allowed). [ask] asks for permission first; on the web
/// that has to come right after a tap.
Future<PushState> syncPushToken({bool ask = false}) async {
  var state = await pushState();
  if (state == PushState.off && ask) {
    try {
      await FirebaseMessaging.instance.requestPermission(alert: true, badge: true, sound: true);
    } catch (_) {}
    state = await pushState();
  }
  if (state != PushState.on) return state;
  try {
    final token = await FirebaseMessaging.instance
        .getToken(vapidKey: kIsWeb ? kWebPushVapidKey : null)
        .timeout(const Duration(seconds: 20));
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (token != null && uid != null) {
      await FirebaseFirestore.instance.collection('users').doc(uid)
          .set({'fcmTokens': FieldValue.arrayUnion([token])}, SetOptions(merge: true));
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kPushTokenPref, token);
    }
  } catch (_) {/* notifications are optional */}
  return state;
}

/// On sign-out: this device stops getting the account's notifications.
Future<void> forgetPushToken() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_kPushTokenPref);
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (token != null && uid != null) {
      await FirebaseFirestore.instance.collection('users').doc(uid)
          .set({'fcmTokens': FieldValue.arrayRemove([token])}, SetOptions(merge: true))
          .timeout(const Duration(seconds: 5));
    }
    await prefs.remove(_kPushTokenPref);
  } catch (_) {}
}

bool _pushListening = false;

/// A notification that arrives while the app is open shows as a snack bar.
void listenForegroundPush() {
  if (_pushListening) return;
  _pushListening = true;
  try {
    FirebaseMessaging.onMessage.listen((m) {
      final n = m.notification;
      if (n == null) return;
      appMessengerKey.currentState?.showSnackBar(SnackBar(
        content: Text([n.title, n.body].whereType<String>().join('\n')),
        duration: const Duration(seconds: 6),
      ));
    });
  } catch (_) {}
}

/// Turns notifications on, or explains why they can't be.
Future<void> openPushSettings(BuildContext context) async {
  final state = await syncPushToken(ask: true);
  if (!context.mounted) return;
  final (String title, String body) = switch (state) {
    PushState.on => (
      tr('ההתראות פועלות', 'Notifications are on'),
      tr('תקבל התראה על תזכורות לפני משחק, מי שמצטרף אליך, ביטולים ושעות שהתפנו.',
         'You get reminders before games, who joins you, cancellations and freed times.'),
    ),
    PushState.blocked => (
      tr('ההתראות חסומות', 'Notifications are blocked'),
      kIsWeb
          ? tr('חסמת התראות מהאתר. כדי לפתוח: לוחצים על המנעול שליד הכתובת ← הרשאות ← התראות ← אפשר.',
               'You blocked notifications for this site. Tap the lock next to the address > Permissions > Notifications > Allow.')
          : tr('כדי לפתוח: הגדרות הטלפון ← אפליקציות ← Stadium IL ← התראות.',
               'Phone settings > Apps > Stadium IL > Notifications.'),
    ),
    PushState.iosHomeScreen => (
      tr('באייפון: קודם להוסיף למסך הבית', 'On iPhone: add to Home Screen first'),
      tr('אפל מאפשרת התראות רק לאתר שנוסף למסך הבית:\n1. בספארי לוחצים "שיתוף" ⬆️\n2. "הוסף למסך הבית"\n3. פותחים מהאייקון החדש ומפעילים כאן שוב.\n(צריך iOS 16.4 ומעלה)',
         'Apple allows notifications only for sites on the Home Screen:\n1. In Safari tap Share ⬆️\n2. "Add to Home Screen"\n3. Open it from the new icon and turn them on here.\n(iOS 16.4 or later)'),
    ),
    _ => (
      tr('התראות לא זמינות כאן', "Notifications aren't available here"),
      tr('הדפדפן הזה לא תומך בהתראות. נסו בכרום או באפליקציה.', "This browser doesn't support them. Try Chrome or the app."),
    ),
  };
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: cardColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusXl)),
      title: Semantics(identifier: 'push_dialog', container: true,
        child: Text(title, style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900))),
      content: Text(body, style: TextStyle(color: textSecondary, height: 1.4)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx),
          child: Text(tr('הבנתי', 'OK'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900))),
      ],
    ),
  );
}
