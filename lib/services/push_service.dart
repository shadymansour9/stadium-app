import 'dart:async';
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import '../push_env.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/enums.dart';
import 'app_links.dart';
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

bool get _isIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// Saves this device's push token on the signed-in user's profile (when
/// notifications are allowed). [ask] asks for permission first; on the web
/// that has to come right after a tap. The answer comes right away; the token
/// is saved in the background (an iPhone can take a while to get one).
Future<PushState> syncPushToken({bool ask = false}) async {
  var state = await pushState();
  if (state == PushState.off && ask) {
    try {
      await FirebaseMessaging.instance.requestPermission(alert: true, badge: true, sound: true);
    } catch (_) {}
    state = await pushState();
  }
  if (state == PushState.on) unawaited(_saveToken());
  return state;
}

Future<bool>? _saving;
RetryOnResume? _retry;

/// Saves the token once; true when it was saved. A call while one is running
/// joins it.
Future<bool> _saveToken() => _saving ??= _doSaveToken().whenComplete(() => _saving = null);

Future<bool> _doSaveToken() async {
  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid == null) return false;
  var saved = false;
  try {
    // On an iPhone there is no push token until Apple's (APNs) token arrived.
    if (!_isIos || await waitForApnsToken(FirebaseMessaging.instance.getAPNSToken)) {
      final token = await FirebaseMessaging.instance
          .getToken(vapidKey: kIsWeb ? kWebPushVapidKey : null)
          .timeout(const Duration(seconds: 20));
      if (token != null && FirebaseAuth.instance.currentUser?.uid == uid) {
        await FirebaseFirestore.instance.collection('users').doc(uid)
            .set({'fcmTokens': FieldValue.arrayUnion([token])}, SetOptions(merge: true));
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_kPushTokenPref, token);
        saved = true;
      }
    }
  } catch (_) {/* notifications are optional */}
  if (saved) {
    _retry?.stop();
    _retry = null;
  } else {
    // No network, or Apple was slow: try again when the app is opened again.
    _retry ??= RetryOnResume(() async => await pushState() == PushState.on && await _saveToken());
  }
  return saved;
}

/// Asks [read] for Apple's push (APNs) token until there is one: [tries]
/// times, [every] apart (about 30 seconds in all). False if it never came.
@visibleForTesting
Future<bool> waitForApnsToken(Future<String?> Function() read,
    {int tries = 15, Duration every = const Duration(seconds: 2)}) async {
  for (var i = 0; i < tries; i++) {
    try {
      if (await read() != null) return true;
    } catch (_) {/* not yet */}
    if (i < tries - 1) await Future<void>.delayed(every);
  }
  return false;
}

/// Runs [retry] each time the app comes back to the foreground, until it
/// returns true (or [stop]). One retry at a time.
@visibleForTesting
class RetryOnResume with WidgetsBindingObserver {
  final Future<bool> Function() retry;
  bool _running = false;
  bool _stopped = false;
  RetryOnResume(this.retry) {
    WidgetsBinding.instance.addObserver(this);
  }

  bool get stopped => _stopped;

  void stop() {
    if (_stopped) return;
    _stopped = true;
    WidgetsBinding.instance.removeObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || _running || _stopped) return;
    _running = true;
    retry().then((done) {
      if (done) stop();
    }).catchError((Object _) {}).whenComplete(() => _running = false);
  }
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
  _retry?.stop();
  _retry = null;
}

bool _pushListening = false;

/// The screen a notification opens: the link the server puts in its data
/// (functions/push.js), one of the app's own links (app_links.dart). Null:
/// it opens just the app.
@visibleForTesting
Uri? pushLink(Map<String, dynamic> data) {
  final raw = data['link'];
  if (raw is! String || raw.isEmpty) return null;
  final uri = Uri.tryParse(raw);
  return uri != null && parseAppLink(uri) != AppLink.home ? uri : null;
}

final _emoji = RegExp(r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{2300}-\u{23FF}\u{FE0F}\u{200D}]', unicode: true);

/// The snack bar's text: the notification without its emojis (DESIGN.md:
/// none in the app).
@visibleForTesting
String pushSnackText(String? title, String? body) => [title, body]
    .whereType<String>()
    .map((s) => s.replaceAll(_emoji, '').replaceAll(RegExp(r'\s{2,}'), ' ').trim())
    .where((s) => s.isNotEmpty)
    .join('\n');

/// A notification that came while the app is open; "Open" when it has a screen.
@visibleForTesting
SnackBar pushSnackBar(String? title, String? body, Map<String, dynamic> data) {
  final link = pushLink(data);
  return SnackBar(
    content: Text(pushSnackText(title, body)),
    duration: const Duration(seconds: 6),
    action: link == null ? null : SnackBarAction(label: tr('פתח', 'Open'), onPressed: () => openAppLink(link)),
  );
}

/// A tapped notification opens its screen (the game's room, a court).
void _openPush(RemoteMessage m) {
  final uri = pushLink(m.data);
  if (uri != null) openAppLink(uri);
}

/// A notification that arrives while the app is open shows as a snack bar,
/// on every platform, with "Open" when it has a screen. An iPhone would show
/// a banner as well: it only plays the sound instead, so the notification
/// isn't shown twice. A notification tapped with the app in the background,
/// or closed, opens its screen (the website: the service worker opens the
/// link, web/firebase-messaging-sw.js).
void listenForegroundPush() {
  if (_pushListening) return;
  _pushListening = true;
  try {
    if (_isIos) {
      unawaited(FirebaseMessaging.instance
          .setForegroundNotificationPresentationOptions(alert: false, badge: false, sound: true)
          .catchError((Object _) {}));
    }
    FirebaseMessaging.onMessage.listen((m) {
      final n = m.notification;
      if (n == null) return;
      appMessengerKey.currentState?.showSnackBar(pushSnackBar(n.title, n.body, m.data));
    });
    if (!kIsWeb) {
      FirebaseMessaging.onMessageOpenedApp.listen(_openPush);
      // Opened from a notification while it was closed: before the splash
      // is done the link waits for it (openAppLink).
      unawaited(FirebaseMessaging.instance.getInitialMessage().then((m) {
        if (m != null) _openPush(m);
      }).catchError((Object _) {}));
    }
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
      title: Semantics(identifier: 'push_dialog', container: true,
        child: Text(title)),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx),
          child: Text(tr('הבנתי', 'OK'))),
      ],
    ),
  );
}
