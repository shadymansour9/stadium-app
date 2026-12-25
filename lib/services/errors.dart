import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../theme/colors.dart';
import 'lang.dart';

// ==================== ERROR HANDLER ====================

/// An error that already says what to show (a refusal from the server,
/// server_calls.dart).
abstract class ShownError {
  String get shownText;
}

/// Maps any thrown error to a user-friendly Hebrew/English message and shows
/// it in a SnackBar. Use this everywhere Firestore writes / FirebaseAuth /
/// network calls might fail.
///
///   try {
///     await FirebaseFirestore.instance.collection('x').doc(id).update(...);
///   } catch (e) {
///     showAppError(context, e);
///   }
String errorMessageFor(Object error) {
  if (error is ShownError) return error.shownText;
  if (error is FirebaseException) {
    switch (error.code) {
      case 'permission-denied':
        return tr('אין הרשאה לפעולה זו', "You don't have permission for this action");
      case 'unavailable':
      case 'network-request-failed':
        return tr('בעיית חיבור, נסה שוב', 'Connection error, try again');
      case 'not-found':
        return tr('הפריט לא נמצא', 'Item not found');
      case 'cancelled':
      case 'aborted':
        return tr('הפעולה בוטלה, נסה שוב', 'Action cancelled, try again');
      case 'deadline-exceeded':
      case 'resource-exhausted':
        return tr('בעיית חיבור, נסה שוב', 'Connection error, try again');
      case 'already-exists':
        return tr('הפריט כבר קיים', 'Item already exists');
      case 'unauthenticated':
        return tr('יש להתחבר מחדש', 'Please sign in again');
    }
  }
  if (error is FirebaseAuthException) {
    switch (error.code) {
      case 'wrong-password':
      case 'invalid-credential':
        return tr('אימייל או סיסמה שגויים', 'Wrong email or password');
      case 'user-not-found':
        return tr('משתמש לא נמצא', 'User not found');
      case 'email-already-in-use':
        return tr('האימייל כבר רשום במערכת', 'Email already registered');
      case 'weak-password':
        return tr('סיסמה חלשה, צריך לפחות 6 תווים', 'Weak password, use at least 6 characters');
      case 'invalid-email':
        return tr('אימייל לא תקין', 'Invalid email');
      case 'too-many-requests':
        return tr('יותר מדי ניסיונות, נסה שוב מאוחר יותר', 'Too many attempts, try again later');
      case 'network-request-failed':
        return tr('בעיית חיבור, נסה שוב', 'Connection error, try again');
    }
  }
  if (error is TimeoutException) {
    return tr('בעיית חיבור, נסה שוב', 'Connection error, try again');
  }
  return tr('משהו השתבש, רענן את הדף', 'Something went wrong, please refresh');
}

void showAppError(BuildContext context, Object error) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(errorMessageFor(error)),
    backgroundColor: colorError,
    duration: const Duration(seconds: 3),
  ));
}
