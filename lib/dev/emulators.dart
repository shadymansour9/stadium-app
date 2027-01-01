import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kDebugMode;

// ==================== LOCAL TEST MODE (debug builds only) ====================
// `flutter run --dart-define=EMU=true` talks to the Firebase emulators on
// this computer instead of the live project, with the made-up accounts from
// scripts/seed_emulator.js. ?as=player (admin, coach, owner, new) signs in.
// Release builds never contain it: kDebugMode is false there.

const bool kUseEmulators = kDebugMode && bool.fromEnvironment('EMU');

/// A "demo-" project id can't reach a live project even by mistake.
FirebaseOptions emulatorOptions(FirebaseOptions live) => live.copyWith(projectId: 'demo-stadium');

Future<void> connectEmulators({required String ownerEmail}) async {
  await FirebaseAuth.instance.useAuthEmulator('127.0.0.1', 9199);
  FirebaseFirestore.instance.useFirestoreEmulator('127.0.0.1', 8080);
  // Answers only when the functions emulator runs too (joining, open games).
  FirebaseFunctions.instanceFor(region: 'europe-west1').useFunctionsEmulator('127.0.0.1', 5001);
  final as = Uri.base.queryParameters['as'];
  if (as == null) return;
  await FirebaseAuth.instance.signOut();
  if (as == 'nobody') return;
  if (as == 'guest') {
    await FirebaseAuth.instance.signInAnonymously();
    return;
  }
  await FirebaseAuth.instance.signInWithEmailAndPassword(
    email: as == 'owner' ? ownerEmail : '$as@demo.test', password: 'demo1234');
}
