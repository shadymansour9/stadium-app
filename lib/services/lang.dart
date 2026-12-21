import 'package:flutter/material.dart';
import '../main.dart';

// ==================== LANGUAGE ====================
bool isHebrew = true;
String tr(String he, String en) => isHebrew ? he : en;

// ====================================================
// HELPER WIDGETS - DESIGN SYSTEM
// ====================================================

String hebrewWeekday(int weekday, bool isHebrew) {
  if (isHebrew) {
    const days = ['ב\'', 'ג\'', 'ד\'', 'ה\'', 'ו\'', 'ש\'', 'א\''];
    return days[weekday - 1];
  } else {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return days[weekday - 1];
  }
}

/// "Dec" / "דצמ׳", under a day number.
String shortMonth(int month) => (isHebrew
    ? const ['ינו׳', 'פבר׳', 'מרץ', 'אפר׳', 'מאי', 'יוני', 'יולי', 'אוג׳', 'ספט׳', 'אוק׳', 'נוב׳', 'דצמ׳']
    : const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'])[month - 1];

/// Tidies a person's name: single spaces, and a name entered twice in a row
/// ("Dana Levi Dana Levi", e.g. typed after the name Google filled in) is
/// kept once.
String cleanPersonName(String raw) {
  final words = raw.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.length >= 2 && words.length.isEven) {
    final half = words.length ~/ 2;
    if (words.sublist(0, half).join(' ') == words.sublist(half).join(' ')) {
      return words.sublist(0, half).join(' ');
    }
  }
  return words.join(' ');
}

/// Toggles the global `isHebrew` flag and forces the current route to
/// rebuild so all `tr()` calls re-evaluate immediately.
///
/// `setState` on `_StadiumAppState` rebuilds the MaterialApp, but the
/// Navigator's already-pushed routes (e.g. admin screens reached via
/// pushAndRemoveUntil) keep their existing State objects — their build
/// methods don't re-run unless we explicitly mark them dirty.
void toggleAppLanguage(BuildContext context) {
  // Flip the global `isHebrew` on the app state.
  StadiumApp.of(context)?.toggleLanguage();

  // markNeedsBuild on ancestors alone is not enough: any `const` child
  // (e.g. `TabBarView(children: const [SomeTab(), ...])`) is
  // identity-equal across rebuilds, so Flutter skips its build pass and
  // cached `tr()` strings stay stale until the user navigates.
  //
  // To make the toggle visible immediately, re-push the current route with
  // a fresh `MaterialPageRoute` using the same `builder`. The framework
  // tears down the old route's State + widgets and constructs new ones,
  // so every `tr()` re-evaluates with the new language.
  final navigator = Navigator.of(context);
  final route = ModalRoute.of(context);
  if (route is MaterialPageRoute) {
    navigator.pushReplacement(MaterialPageRoute(
      builder: route.builder,
      maintainState: route.maintainState,
      fullscreenDialog: route.fullscreenDialog,
    ));
    return;
  }

  // Fallback for non-MaterialPageRoute (e.g. PageRouteBuilder created via
  // `navigateTo`): still mark ancestors dirty so the AppBar at minimum
  // refreshes. The `const` body issue may remain for these screens.
  (context as Element).visitAncestorElements((el) {
    el.markNeedsBuild();
    return true;
  });
}

/// For texts that are saved ready-made, in the language they were written in: a
/// Hebrew one also reads right on an English screen, and "20:00 - 21:30" keeps
/// its order inside it (it would show as "21:30 - 20:00").
String savedText(String text) => text.isEmpty ? '' : '\u2068${keepTimeRanges(text)}\u2069';

String keepTimeRanges(String text) =>
    text.replaceAllMapped(RegExp(r'(?<![\u2066\d])\d{1,2}:\d{2} ?[-–] ?\d{1,2}:\d{2}'), (m) => '\u2066${m[0]}\u2069');
