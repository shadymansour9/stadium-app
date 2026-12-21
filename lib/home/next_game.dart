import '../services/booking_logic.dart';
import '../services/lang.dart';

// ==================== NEXT GAME (pure logic) ====================
// Picks the player's next game for Home from the bookings they booked or
// joined, and the words around it. No Flutter, no Firestore: tested in
// test/next_game_test.dart.

class NextGame {
  final String id;
  final Map<String, dynamic> booking;
  final DateTime start;
  const NextGame(this.id, this.booking, this.start);
}

/// What Home knows about the next game. "No game" ([none]) is said only when
/// both lists (booked and joined) really arrived; a list that didn't load is
/// [failed], never "no game".
class NextGameState {
  final NextGame? game;
  final bool loading;
  final bool failed;
  const NextGameState.loading() : game = null, loading = true, failed = false;
  const NextGameState.failed() : game = null, loading = false, failed = true;
  const NextGameState.none() : game = null, loading = false, failed = false;
  const NextGameState.found(NextGame this.game) : loading = false, failed = false;
}

/// The soonest game that hasn't started yet, within [days] calendar days
/// (today counts as day 0). [docs]: booking id -> booking.
NextGame? pickNextGame(Map<String, Map<String, dynamic>> docs, DateTime now, {int days = 7}) {
  final until = DateTime(now.year, now.month, now.day + days + 1);
  NextGame? best;
  for (final e in docs.entries) {
    final s = bookingStart(e.value);
    if (s == null || !s.isAfter(now) || !s.isBefore(until)) continue;
    if (best == null || s.isBefore(best.start)) best = NextGame(e.key, e.value, s);
  }
  return best;
}

/// Calendar days from [now] to [start]: a Thursday game seen on Monday is 3.
int daysUntil(DateTime start, DateTime now) =>
    DateTime(start.year, start.month, start.day).difference(DateTime(now.year, now.month, now.day)).inDays;

/// "היום" / "מחר" / "בעוד 3 ימים".
String whenLabel(int days) => switch (days) {
  <= 0 => tr('היום', 'today'),
  1 => tr('מחר', 'tomorrow'),
  _ => tr('בעוד $days ימים', 'in $days days'),
};

/// "יום ה׳ · 18.12".
String gameDayLabel(DateTime start) =>
    '${tr('יום ${hebrewWeekday(start.weekday, true)}', hebrewWeekday(start.weekday, false))} · ${start.day}.${start.month}';

String hhmm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// "ערב טוב, יוסי" by the hour; without a name, just the greeting.
String homeGreeting(int hour, String firstName) {
  final g = hour >= 5 && hour < 12 ? tr('בוקר טוב', 'Good morning')
      : hour >= 12 && hour < 17 ? tr('צהריים טובים', 'Good afternoon')
      : hour >= 17 && hour < 22 ? tr('ערב טוב', 'Good evening')
      : tr('לילה טוב', 'Good night');
  final name = firstName.trim();
  return name.isEmpty ? g : '$g, $name';
}

/// "חסרים עוד 2 שחקנים" / "המשחק מלא".
String missingLabel(int missing) => switch (missing) {
  <= 0 => tr('המשחק מלא', 'The game is full'),
  1 => tr('חסר עוד שחקן אחד', 'One more player needed'),
  _ => tr('חסרים עוד $missing שחקנים', '$missing more players needed'),
};
