import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'lang.dart';
import '../screens/player_shell.dart';
import '../screens/court_admin_screen.dart';
import '../screens/court_admin_verify_screen.dart';
import '../screens/super_admin_screen.dart';
import '../modules/venue_modules.dart';
import '../school/school_coach.dart';

// ==================== COURT CATALOG & ROLES ====================
// Owner of the whole app. Must match isOwner() in firestore.rules.
const String kOwnerEmail = 'mansourshady69@gmail.com';
bool isOwnerEmail(String? email) => email?.trim().toLowerCase() == kOwnerEmail;

/// Where a signed-in user lands. The three original admin emails are unchanged.
/// The owner and court admins need a verified email (firestore.rules requires
/// it too); until then they get the normal player home with its verify banner.
Future<Widget> homeScreenForUser(User user) async {
  if (user.isAnonymous) return const PlayerShell();
  final email = user.email ?? '';

  final lower = email.toLowerCase();
  try {
    if (isOwnerEmail(lower)) {
      if (await refreshVerified(user)) return const SuperAdminScreen();
      return const PlayerShell();
    }
    final doc = await FirebaseFirestore.instance
        .collection('court_admins').doc(lower).get()
        .timeout(const Duration(seconds: 5));
    final ids = List<String>.from((doc.data()?['stadiumIds'] as List?) ?? const []);
    if (ids.isNotEmpty) {
      if (await refreshVerified(user)) return CourtAdminScreen(stadiumIds: ids);
      // A court admin who hasn't opened the verification email yet is told
      // so, instead of silently landing on the player screens.
      return const CourtAdminVerifyScreen();
    }
    // A kids-school coach (the email on an active coach card).
    if (lower.isNotEmpty && (await myCoachCards(lower)).isNotEmpty && await coachSchoolOpen(lower)) {
      if (await refreshVerified(user)) return const CoachHomeScreen();
      return const CourtAdminVerifyScreen(coach: true);
    }
  } catch (_) {/* fall through to the player home */}
  return const PlayerShell();
}

/// Picks up an email verified moments ago, including in the ID token the
/// security rules read.
Future<bool> refreshVerified(User user) async {
  await user.reload();
  final fresh = FirebaseAuth.instance.currentUser;
  if (fresh == null || !fresh.emailVerified) return false;
  await fresh.getIdToken(true);
  return true;
}

// ==================== OWNER: COURTS & ADMINS ====================
String? validateAdminEmail(String? v) {
  final email = (v ?? '').trim();
  if (email.isEmpty) return tr('חובה להזין מייל אדמין', 'Admin email is required');
  if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
    return tr('כתובת מייל לא תקינה', 'Invalid email address');
  }
  return null;
}
