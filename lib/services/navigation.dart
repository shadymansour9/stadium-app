import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'catalog.dart';
import '../screens/booking_screen.dart';
import '../screens/join_invite_screen.dart';
import '../games/game_page.dart';
import '../school/school_parent.dart';

/// Shown once per device: the "how it works" card on Home.
bool seenWelcome = false;

/// Booking opened through a shared link (?join=<booking id>), waiting until
/// someone is signed in, with the link's secret (&k=, needed to join) and
/// where the match room opens (&focus=).
String? pendingJoinBookingId;
String pendingJoinToken = '';
String pendingJoinFocus = '';

/// Venue id from a parents' school link (?school=…), opened after sign-in.
String? pendingSchoolVenueId;

/// Court id from a court's booking link (?court=…), opened after sign-in.
String? pendingCourtId;

/// Game code from a player game's link (?game=…), opened after sign-in.
String? pendingGameCode;

/// A court's own booking link: opens straight on its booking page.
/// Always the website, so it works on any phone without the app.
String courtBookingLink(String courtId) {
  final origin = kIsWeb ? Uri.base.origin : 'https://stadium-d5b5f.web.app';
  return '$origin/?${Uri(queryParameters: {'court': courtId}).query}';
}

Future<void> _openCourtFromLink(NavigatorState nav, String courtId) async {
  if (stadiumById(courtId) == null) await loadCatalog();
  final court = stadiumById(courtId);
  if (court == null || !courtIsReady(court)) return;
  final ids = ((venueForStadium(courtId)?['stadiumIds'] as List?) ?? const []).cast<String>();
  final courts = [for (final id in ids) ...allStadiums.where((c) => c['id'] == id && courtIsReady(c))];
  nav.push(MaterialPageRoute(builder: (_) => BookingScreen(stadium: court, courts: courts.length > 1 ? courts : null)));
}

/// Shows the booking from a shared link on top of the user's home screen, so
/// Back returns to their normal home whatever their role.
void openPendingJoin(NavigatorState nav) {
  final id = pendingJoinBookingId;
  if (id != null && id.isNotEmpty) {
    final token = pendingJoinToken, focus = pendingJoinFocus;
    pendingJoinBookingId = null;
    pendingJoinToken = '';
    pendingJoinFocus = '';
    nav.push(MaterialPageRoute(builder: (_) => JoinInviteScreen(bookingId: id, token: token, focus: focus)));
    return;
  }
  final school = pendingSchoolVenueId;
  if (school != null && school.isNotEmpty) {
    pendingSchoolVenueId = null;
    nav.push(MaterialPageRoute(builder: (_) => SchoolVenueScreen(venueId: school)));
    return;
  }
  final court = pendingCourtId;
  if (court != null && court.isNotEmpty) {
    pendingCourtId = null;
    _openCourtFromLink(nav, court);
    return;
  }
  final game = pendingGameCode;
  if (game != null && game.isNotEmpty) {
    pendingGameCode = null;
    nav.push(MaterialPageRoute(builder: (_) => GameScreen(code: game)));
  }
}

// ==================== NAVIGATION HELPERS ====================
/// Push a screen with a fast (200ms) fade transition.
/// Drop-in replacement for `navigateTo(context, page)`.
Future<T?> navigateTo<T>(BuildContext context, Widget page) {
  return Navigator.push<T>(
    context,
    PageRouteBuilder<T>(
      pageBuilder: (_, __, ___) => page,
      transitionDuration: const Duration(milliseconds: 200),
      reverseTransitionDuration: const Duration(milliseconds: 200),
      transitionsBuilder: (_, animation, __, child) {
        return FadeTransition(opacity: animation, child: child);
      },
    ),
  );
}

/// A dialog's text field stays on screen while the dialog fades out and the
/// keyboard closes (which redraws it), so its
/// controller is disposed only after that ("_dependents.isEmpty" otherwise).
void disposeAfterDialog(TextEditingController c) =>
    Future.delayed(const Duration(seconds: 2), c.dispose);
final appMessengerKey = GlobalKey<ScaffoldMessengerState>();
