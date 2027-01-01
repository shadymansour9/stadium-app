import 'dart:async';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:google_sign_in/google_sign_in.dart';
import '../theme/colors.dart';
import 'booking_logic.dart';
import 'lang.dart';
import 'navigation.dart';
import 'push_service.dart';
import 'apple_sign_in.dart';
import 'roles.dart';
import '../screens/edit_profile_screen.dart';
import '../screens/login_screen.dart';
import '../screens/player_shell.dart';
import '../screens/register_screen.dart';
import '../school/school_parent.dart';
import '../widgets/design/design.dart';
import 'server_calls.dart' as server;

class _DeleteCancelled implements Exception {}

/// Firebase deletes an account only right after a sign-in, so the person
/// signs in once more (Apple, Google, or their password) before anything is
/// erased. For Apple this returns the token that [_revokeApple] needs: the
/// authorization code on the iPhone, Apple's access token on the web and
/// Android.
Future<String?> _reauthenticateForDelete(BuildContext context, User user) async {
  final providers = user.providerData.map((p) => p.providerId).toSet();
  if (offersAppleSignIn && providers.contains('apple.com')) {
    final UserCredential cred;
    try {
      cred = kIsWeb
          ? await user.reauthenticateWithPopup(AppleAuthProvider())
          : await user.reauthenticateWithProvider(AppleAuthProvider());
    } on FirebaseAuthException catch (e) {
      if (e.code == 'canceled') throw _DeleteCancelled();
      rethrow;
    }
    return _appleRevokesWithCode ? cred.additionalUserInfo?.authorizationCode : cred.credential?.accessToken;
  }
  if (providers.contains('google.com')) {
    if (kIsWeb) {
      await user.reauthenticateWithPopup(GoogleAuthProvider()..setCustomParameters({'prompt': 'select_account'}));
    } else {
      final gs = GoogleSignIn.instance;
      if (!_googleSignInReady) {
        await gs.initialize(serverClientId: _googleWebClientId);
        _googleSignInReady = true;
      }
      final GoogleSignInAccount account;
      try {
        account = await gs.authenticate();
      } on GoogleSignInException catch (e) {
        if (e.code == GoogleSignInExceptionCode.canceled) throw _DeleteCancelled();
        rethrow;
      }
      await user.reauthenticateWithCredential(GoogleAuthProvider.credential(idToken: account.authentication.idToken));
    }
    return null;
  }
  final email = user.email;
  if (email == null) throw _DeleteCancelled();
  final passCtrl = TextEditingController();
  final pass = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
    title: Text(tr('הכנס את הסיסמה שלך', 'Enter your password')),
    content: AppPasswordField(controller: passCtrl, label: tr('סיסמה', 'Password'), semanticsId: 'delete_password'),
    actions: [
      TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ביטול', 'Cancel'))),
      TextButton(onPressed: () => Navigator.pop(ctx, passCtrl.text),
        child: Text(tr('המשך', 'Continue'), style: TextStyle(color: colorError))),
    ],
  ));
  disposeAfterDialog(passCtrl);
  if (pass == null || pass.isEmpty) throw _DeleteCancelled();
  await user.reauthenticateWithCredential(EmailAuthProvider.credential(email: email, password: pass));
  return null;
}

/// Apple requires that deleting the account also disconnects it from the
/// person's Apple ID. If that fails the account is still deleted: they can
/// disconnect it themselves (iPhone settings, or account.apple.com).
Future<void> _revokeApple(User user, String token) async {
  try {
    if (_appleRevokesWithCode) {
      await FirebaseAuth.instance.revokeTokenWithAuthorizationCode(token);
    } else {
      final idToken = await user.getIdToken();
      if (idToken == null) throw StateError('no ID token');
      await revokeAppleAccessToken(accessToken: token, idToken: idToken, apiKey: FirebaseAuth.instance.app.options.apiKey);
    }
  } catch (e) {
    debugPrint('Apple token revoke failed: $e');
  }
}

/// Erases what belongs to the person, then the account itself:
/// what they asked to join, the players they blocked and their name on
/// reports (the server), future bookings they made, their place in games
/// they joined, fixed-time requests, school sign-ups (and the spots they
/// held), notifications and the profile. Past bookings stay for the court's
/// records, without name or phone.
Future<void> _eraseMyData(User user) async {
  final db = FirebaseFirestore.instance;
  final uid = user.uid;
  try {
    await server.forgetOpenGames();
  } catch (e) {
    // The account still goes; requests are erased with their game anyway.
    debugPrint('forgetOpenGames failed: $e');
  }
  final myName = user.displayName ?? user.email ?? '';
  final now = DateTime.now();
  final bookings = db.collection('bookings');

  for (final d in (await bookings.where('userId', isEqualTo: uid).get()).docs) {
    final start = bookingStart(d.data());
    if (start == null || start.isAfter(now)) {
      await d.reference.delete();
    } else {
      await d.reference.update({'userName': tr('משתמש שנמחק', 'Deleted user'), 'phone': ''});
    }
  }
  final joined = <String, DocumentReference<Map<String, dynamic>>>{};
  for (final d in (await bookings.where('playerIds', arrayContains: uid).get()).docs) {
    if (d.data()['userId'] != uid) joined[d.id] = d.reference;
  }
  for (final ref in joined.values) {
    await ref.update({
      'players': FieldValue.arrayRemove([myName]),
      'playerIds': FieldValue.arrayRemove([uid]),
      'roster.$uid': FieldValue.delete(),
      'attending.$uid': FieldValue.delete(),
    });
  }
  for (final d in (await db.collection('fixed_requests').where('userId', isEqualTo: uid).get()).docs) {
    await d.reference.delete();
  }
  await forgetSchoolData(uid);
  for (final d in (await db.collection('notifications').where('userId', isEqualTo: uid).get()).docs) {
    await d.reference.delete();
  }
  await db.collection('users').doc(uid).delete();
}

/// "Delete my account" (required by the App Store and Google Play).
Future<void> deleteMyAccount(BuildContext context) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null || user.isAnonymous) return;
  final confirmCtrl = TextEditingController();
  final word = tr('מחק', 'DELETE');
  final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(
    builder: (ctx, setD) => AlertDialog(
      title: Semantics(identifier: 'delete_account_dialog', container: true,
        child: Text(tr('למחוק את החשבון?', 'Delete your account?'))),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('יימחקו: הפרטים שלך, ההזמנות העתידיות שלך, ההרשמות לבית הספר וההתראות. תוסר גם מהמשחקים שהצטרפת אליהם. אי אפשר לבטל את זה.',
                'This erases your details, your upcoming bookings, school sign-ups and notifications, and removes you from games you joined. It cannot be undone.')),
        const SizedBox(height: AppSpace.s16),
        Text(tr('כדי לאשר, כתוב: $word', 'To confirm, type: $word')),
        const SizedBox(height: AppSpace.s8),
        AppTextField(controller: confirmCtrl, hint: word, onChanged: (_) => setD(() {}), semanticsId: 'delete_account_confirm_field'),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ביטול', 'Cancel'))),
        Semantics(identifier: 'delete_account_confirm', button: true, container: true, child: TextButton(
          onPressed: confirmCtrl.text.trim().toUpperCase() == word.toUpperCase() ? () => Navigator.pop(ctx, true) : null,
          child: Text(tr('מחק לצמיתות', 'Delete forever'), style: TextStyle(color: confirmCtrl.text.trim().toUpperCase() == word.toUpperCase() ? colorError : textTertiary)),
        )),
      ],
    ),
  ));
  disposeAfterDialog(confirmCtrl);
  if (ok != true || !context.mounted) return;

  final String? appleToken;
  try {
    appleToken = await _reauthenticateForDelete(context, user);
  } on _DeleteCancelled {
    return;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('הכניסה לא אושרה, החשבון לא נמחק', "Sign-in wasn't confirmed; nothing was deleted")),
        backgroundColor: colorError,
      ));
    }
    return;
  }
  if (!context.mounted) return;

  final nav = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  showDialog(context: context, barrierDismissible: false, builder: (_) => PopScope(
    canPop: false,
    child: AlertDialog(content: Row(children: [
      const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2)),
      const SizedBox(width: AppSpace.s16),
      Expanded(child: Text(tr('מוחק את החשבון...', 'Deleting your account...'), style: uiText.bodyStrong)),
    ])),
  ));
  try {
    await _eraseMyData(user);
    if (appleToken != null) await _revokeApple(user, appleToken); // needs the account, so before delete()
    await user.delete();
  } catch (e) {
    nav.pop();
    debugPrint('Account delete failed: $e');
    messenger.showSnackBar(SnackBar(
      content: Text(tr('המחיקה לא הושלמה. נסה שוב או כתוב לנו', "Couldn't finish deleting. Try again or email us")),
      backgroundColor: colorError,
    ));
    return;
  }
  nav.pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const LoginScreen()), (route) => false);
  messenger.showSnackBar(SnackBar(
    content: Text(tr('החשבון נמחק', 'Your account was deleted')),
  ));
}

Future<void> signOutUser([BuildContext? context]) async {
  await forgetPushToken();
  await FirebaseAuth.instance.signOut();
  // After login uses pushReplacement to admin/venue screens, the auth-gate
  // StreamBuilder is no longer in the widget tree, so it can't route us back
  // to LoginScreen on signOut. Navigate explicitly when a context is provided.
  if (context != null && context.mounted) {
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }
}

/// Guests are signed in anonymously so they can look at courts, times and
/// schools; firestore.rules blocks every write from them.
bool get isGuestUser {
  final u = FirebaseAuth.instance.currentUser;
  return u == null || u.isAnonymous;
}

/// "Continue as guest" on the login screen.
Future<void> continueAsGuest(BuildContext context) async {
  try {
    if (FirebaseAuth.instance.currentUser == null) {
      await FirebaseAuth.instance.signInAnonymously();
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('אי אפשר להיכנס כאורח כרגע, נסה שוב', "Couldn't continue as guest, please try again")),
        backgroundColor: colorError,
      ));
    }
    return;
  }
  if (!context.mounted) return;
  final nav = Navigator.of(context);
  nav.pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const PlayerShell()), (route) => false);
  openPendingJoin(nav);
}

/// Runs before booking, organizing or joining a game or signing up for a school. Guests
/// are asked to sign in; accounts with no phone number (e.g. from Google)
/// are asked to add one. True when the action may go ahead.
Future<bool> requireAccount(BuildContext context) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null || user.isAnonymous) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('צריך חשבון', 'Account needed')),
        content: Text(
          tr('כדי לארגן משחק, להצטרף למשחק או להזמין צריך להתחבר עם שם ומספר טלפון.',
             'To organize a game, join one or book, please sign in with your name and phone number.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('לא עכשיו', 'Not now'), style: TextStyle(color: textSecondary)),
          ),
          TextButton(
            onPressed: () { Navigator.pop(ctx); navigateTo(context, const RegisterScreen()); },
            child: Text(tr('הרשמה', 'Register')),
          ),
          Semantics(
            identifier: 'guest_gate_sign_in',
            button: true,
            container: true,
            child: ElevatedButton(
              onPressed: () { Navigator.pop(ctx); navigateTo(context, const LoginScreen()); },
              child: Text(tr('כניסה', 'Sign in')),
            ),
          ),
        ],
      ),
    );
    return false;
  }
  Map<String, dynamic> profile;
  try {
    profile = (await FirebaseFirestore.instance.collection('users').doc(user.uid).get()).data() ?? {};
  } catch (_) {
    return true; // A failed read must not block a booking.
  }
  if (((profile['phone'] as String?) ?? '').trim().isNotEmpty) return true;
  if (!context.mounted) return false;
  final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
    builder: (_) => EditProfileScreen(initial: {'name': user.displayName ?? '', ...profile}, completing: true),
  ));
  return saved == true;
}

/// Web OAuth client ("client_type": 3 in google-services.json). Native sign-in
/// needs it to get an ID token Firebase accepts.
const _googleWebClientId = '252689987865-f34p13d4brf6luis98k92pq0bm7ha82l.apps.googleusercontent.com';
bool _googleSignInReady = false;

/// On phones, signs in with the Google account already on the device (no
/// browser, so no "confirm on your other device" prompt). On web, a popup.
Future<UserCredential?> _googleCredential() async {
  if (kIsWeb) {
    final provider = GoogleAuthProvider()..setCustomParameters({'prompt': 'select_account'});
    return FirebaseAuth.instance.signInWithPopup(provider);
  }
  final gs = GoogleSignIn.instance;
  if (!_googleSignInReady) {
    await gs.initialize(serverClientId: _googleWebClientId);
    _googleSignInReady = true;
  }
  final GoogleSignInAccount account;
  try {
    account = await gs.authenticate();
  } on GoogleSignInException catch (e) {
    if (e.code == GoogleSignInExceptionCode.canceled) return null;
    rethrow;
  }
  final idToken = account.authentication.idToken;
  return FirebaseAuth.instance.signInWithCredential(GoogleAuthProvider.credential(idToken: idToken));
}

/// "המשך עם Apple": see [appleSignInOffered].
bool get offersAppleSignIn => appleSignInOffered(web: kIsWeb, platform: defaultTargetPlatform);

bool get _appleRevokesWithCode => appleRevokesWithCode(web: kIsWeb, platform: defaultTargetPlatform);

/// Apple's own sheet on the iPhone; on Android Apple's page in a browser tab,
/// on the web in a popup (like Google). Apple gives the name only the first
/// time, and the email may be a private relay address.
Future<UserCredential?> _appleCredential() async {
  final provider = AppleAuthProvider()..addScope('email')..addScope('name');
  try {
    return kIsWeb
        ? await FirebaseAuth.instance.signInWithPopup(provider)
        : await FirebaseAuth.instance.signInWithProvider(provider);
  } on FirebaseAuthException catch (e) {
    if (e.code == 'canceled') return null;
    rethrow;
  }
}

Future<void> signInWithGoogle(BuildContext context) => _signInWith(context, 'Google', _googleCredential);

Future<void> signInWithApple(BuildContext context) => _signInWith(context, 'Apple', _appleCredential);

String get googleSignInFailedText => tr('ההתחברות עם Google נכשלה. נסה שוב או התחבר עם אימייל',
    'Google sign-in failed. Try again or sign in with email');

/// Google sign-in failed or was cancelled: never a silent stop.
void _googleFailed(BuildContext context) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
  duration: const Duration(seconds: 6),
  content: Semantics(identifier: 'google_failed', container: true, child: Text(googleSignInFailedText)),
  backgroundColor: colorError,
));

/// "Continue with Google / Apple". New accounts are asked for their phone
/// number straight away, since courts are only booked with contact details.
Future<void> _signInWith(BuildContext context, String brand, Future<UserCredential?> Function() signIn) async {
  try {
    final cred = await signIn();
    if (cred == null) {
      // The person closed the sign-in sheet. Android also says "canceled" when
      // Google refuses the app itself, so for Google it's always said out loud.
      if (brand == 'Google') {
        debugPrint('Google sign-in failed: [canceled]');
        if (context.mounted) _googleFailed(context);
      }
      return;
    }
    final user = cred.user!;
    final ref = FirebaseFirestore.instance.collection('users').doc(user.uid);
    final existing = (await ref.get()).data() ?? {};
    await ref.set({
      if (((existing['name'] as String?) ?? '').isEmpty) 'name': user.displayName ?? '',
      'email': user.email ?? '',
      if (existing['createdAt'] == null) 'createdAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    if (!context.mounted) return;
    final nav = Navigator.of(context);
    if (((existing['phone'] as String?) ?? '').trim().isEmpty) {
      await nav.push<bool>(MaterialPageRoute(
        builder: (_) => EditProfileScreen(initial: {'name': user.displayName ?? '', ...existing}, completing: true),
      ));
    }
    final next = await homeScreenForUser(user);
    nav.pushAndRemoveUntil(MaterialPageRoute(builder: (_) => next), (route) => false);
    openPendingJoin(nav);
  } catch (e) {
    // Every failure is shown (with its code) so a silent stop never happens.
    final code = e is FirebaseException ? e.code : e.runtimeType.toString();
    final msg = e is FirebaseException ? (e.message ?? '') : e.toString();
    debugPrint('$brand sign-in failed: [$code] $msg');
    if (!context.mounted) return;
    if (brand == 'Google') return _googleFailed(context);
    const cancelled = {'popup-closed-by-user', 'cancelled-popup-request', 'web-context-canceled', 'canceled'};
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 8),
      content: Text(cancelled.contains(code)
          ? tr('הכניסה עם $brand בוטלה או לא חזרה לאפליקציה ($code)', '$brand sign-in was cancelled ($code)')
          : tr('הכניסה עם $brand נכשלה', '$brand sign-in failed') + ' [$code] $msg'),
      backgroundColor: colorError,
    ));
  }
}
