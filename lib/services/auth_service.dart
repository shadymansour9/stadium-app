import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:google_sign_in/google_sign_in.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import 'booking_logic.dart';
import 'lang.dart';
import 'navigation.dart';
import 'push_service.dart';
import 'roles.dart';
import '../screens/edit_profile_screen.dart';
import '../screens/login_screen.dart';
import '../screens/player_shell.dart';
import '../screens/register_screen.dart';
import '../school/school_parent.dart';

class _DeleteCancelled implements Exception {}

/// Firebase deletes an account only right after a sign-in, so the person
/// signs in once more (Google, or their password) before anything is erased.
Future<void> _reauthenticateForDelete(BuildContext context, User user) async {
  final providers = user.providerData.map((p) => p.providerId).toSet();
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
    return;
  }
  final email = user.email;
  if (email == null) throw _DeleteCancelled();
  final passCtrl = TextEditingController();
  final pass = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
    backgroundColor: cardColor,
    title: Text(tr('הכנס את הסיסמה שלך', 'Enter your password'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
    content: Semantics(identifier: 'delete_password', container: true, child: TextField(
      controller: passCtrl,
      obscureText: true,
      autofocus: true,
      style: TextStyle(color: textPrimary),
      decoration: InputDecoration(hintText: tr('סיסמה', 'Password'), hintStyle: TextStyle(color: textTertiary)),
    )),
    actions: [
      TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
      TextButton(onPressed: () => Navigator.pop(ctx, passCtrl.text),
        child: Text(tr('המשך', 'Continue'), style: TextStyle(color: colorError, fontWeight: FontWeight.w900))),
    ],
  ));
  disposeAfterDialog(passCtrl);
  if (pass == null || pass.isEmpty) throw _DeleteCancelled();
  await user.reauthenticateWithCredential(EmailAuthProvider.credential(email: email, password: pass));
}

/// Erases what belongs to the person, then the account itself:
/// future bookings they made, their place in games they joined, fixed-time
/// requests, school sign-ups (and the spots they held), notifications and the
/// profile. Past bookings stay for the court's records, without name or phone.
Future<void> _eraseMyData(User user) async {
  final db = FirebaseFirestore.instance;
  final uid = user.uid;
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
      backgroundColor: cardColor,
      title: Semantics(identifier: 'delete_account_dialog', container: true,
        child: Text(tr('למחוק את החשבון?', 'Delete your account?'), style: TextStyle(color: colorError, fontWeight: FontWeight.w900))),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('יימחקו: הפרטים שלך, ההזמנות העתידיות שלך, ההרשמות לבית הספר וההתראות. תוסר גם מהמשחקים שהצטרפת אליהם. אי אפשר לבטל את זה.',
                'This erases your details, your upcoming bookings, school sign-ups and notifications, and removes you from games you joined. It cannot be undone.'),
          style: TextStyle(color: textSecondary, height: 1.4)),
        const SizedBox(height: spaceMd),
        Text(tr('כדי לאשר, כתוב: $word', 'To confirm, type: $word'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Semantics(identifier: 'delete_account_confirm_field', container: true, child: TextField(
          controller: confirmCtrl,
          onChanged: (_) => setD(() {}),
          style: TextStyle(color: textPrimary),
          decoration: InputDecoration(hintText: word, hintStyle: TextStyle(color: textTertiary)),
        )),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
        Semantics(identifier: 'delete_account_confirm', button: true, container: true, child: TextButton(
          onPressed: confirmCtrl.text.trim().toUpperCase() == word.toUpperCase() ? () => Navigator.pop(ctx, true) : null,
          child: Text(tr('מחק לצמיתות', 'Delete forever'), style: TextStyle(
            color: confirmCtrl.text.trim().toUpperCase() == word.toUpperCase() ? colorError : textTertiary, fontWeight: FontWeight.w900)),
        )),
      ],
    ),
  ));
  disposeAfterDialog(confirmCtrl);
  if (ok != true || !context.mounted) return;

  try {
    await _reauthenticateForDelete(context, user);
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
    child: Center(child: Card(color: cardColor, child: Padding(
      padding: const EdgeInsets.all(spaceLg),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        CircularProgressIndicator(color: colorError),
        const SizedBox(height: spaceMd),
        Text(tr('מוחק את החשבון...', 'Deleting your account...'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
      ]),
    ))),
  ));
  try {
    await _eraseMyData(user);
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
    backgroundColor: accentGreen,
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

/// Runs before booking, joining a game or signing up for a school. Guests
/// are asked to sign in; accounts with no phone number (e.g. from Google)
/// are asked to add one. True when the action may go ahead.
Future<bool> requireAccount(BuildContext context) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null || user.isAnonymous) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cardColor,
        title: Text(tr('צריך חשבון', 'Account needed'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
        content: Text(
          tr('כדי להזמין מגרש, להצטרף למשחק או להירשם לבית ספר צריך להתחבר עם שם ומספר טלפון.',
             'To book a court, join a game or sign up for a school, please sign in with your name and phone number.'),
          style: TextStyle(color: textSecondary, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('לא עכשיו', 'Not now'), style: TextStyle(color: textSecondary)),
          ),
          TextButton(
            onPressed: () { Navigator.pop(ctx); navigateTo(context, const RegisterScreen()); },
            child: Text(tr('הרשמה', 'Register'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
          ),
          Semantics(
            identifier: 'guest_gate_sign_in',
            button: true,
            container: true,
            child: ElevatedButton(
              onPressed: () { Navigator.pop(ctx); navigateTo(context, const LoginScreen()); },
              style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor, iconColor: bgColor, elevation: 0),
              child: Text(tr('כניסה', 'Sign in'), style: const TextStyle(fontWeight: FontWeight.w900)),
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

/// "Continue with Google". New accounts are asked for their phone number
/// straight away, since courts are only booked with contact details.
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

Future<void> signInWithGoogle(BuildContext context) async {
  try {
    final cred = await _googleCredential();
    if (cred == null) return; // the person closed the account picker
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
    debugPrint('Google sign-in failed: [$code] $msg');
    if (!context.mounted) return;
    const cancelled = {'popup-closed-by-user', 'cancelled-popup-request', 'web-context-canceled', 'canceled'};
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 8),
      content: Text(cancelled.contains(code)
          ? tr('הכניסה עם Google בוטלה או לא חזרה לאפליקציה ($code)', 'Google sign-in was cancelled ($code)')
          : tr('הכניסה עם Google נכשלה', 'Google sign-in failed') + ' [$code] $msg'),
      backgroundColor: colorError,
    ));
  }
}
