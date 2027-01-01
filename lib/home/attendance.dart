import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/lang.dart';

// ==================== ATTENDANCE ====================
// Who is coming to a booking: one source for Home's next-game card and the
// match room. Lives on the booking doc: roster (uid -> name), attending
// (uid -> 'yes' | 'maybe' | 'no'). Firestore rules let a player change only
// their own entry, and only to these values. "Maybe" doesn't count as coming.

const String kAttendYes = 'yes';
const String kAttendMaybe = 'maybe';
const String kAttendNo = 'no';

/// uid -> name of a booking's players: the roster, else names by position
/// (bookings from before the roster).
Map<String, String> bookingRoster(Map<String, dynamic> b) {
  final ids = ((b['playerIds'] as List?) ?? const []).map((e) => '$e').where((s) => s.isNotEmpty).toList();
  final names = ((b['players'] as List?) ?? const []).map((e) => '$e').toList();
  final roster = ((b['roster'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', '$v'));
  return {
    for (var i = 0; i < ids.length; i++)
      ids[i]: roster[ids[i]] ?? (i < names.length ? names[i] : tr('שחקן', 'Player')),
  };
}

/// uid -> 'yes' | 'maybe' | 'no' for the players who answered.
Map<String, String> bookingAttendance(Map<String, dynamic> b) =>
    ((b['attending'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', '$v'));

/// Most players in the game: the booking's own number, else the court's.
int bookingMaxPlayers(Map<String, dynamic> b) =>
    (b['maxPlayers'] as num?)?.toInt() ?? courtMaxPlayers(bookingCourt(b));

// ---------- the waiting list ----------
// A full game takes up to [kWaitMax] more on a waiting list, in sign-up
// order (waitIds, names in waitNames). Only the server writes it
// (functions/waitlist.js): when a spot frees up the first in line moves up,
// into the game with no answer yet (movedUp). "Not coming" frees the spot.

const int kWaitMax = 5;

/// Players on the list who hold a spot (everyone but "not coming"), in sign-up order.
List<String> bookingOnList(Map<String, dynamic> b) {
  final att = bookingAttendance(b);
  return [for (final id in bookingRoster(b).keys) if (att[id] != kAttendNo) id];
}

/// Who waits for a spot, in sign-up order (not those on the list).
List<String> bookingWaitIds(Map<String, dynamic> b) {
  final list = bookingOnList(b).toSet();
  final out = <String>[];
  for (final id in (b['waitIds'] as List?) ?? const []) {
    final s = '$id';
    if (s.isNotEmpty && !out.contains(s) && !list.contains(s)) out.add(s);
  }
  return out;
}

/// uid -> name of the players waiting.
Map<String, String> bookingWaitNames(Map<String, dynamic> b) {
  final names = ((b['waitNames'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', '$v'));
  final roster = bookingRoster(b);
  return {for (final id in bookingWaitIds(b)) id: names[id] ?? roster[id] ?? tr('שחקן', 'Player')};
}

/// No spot for anyone new, nor to take back after "not coming": the waiting list comes first.
bool bookingNoRoom(Map<String, dynamic> b) =>
    bookingMaxPlayers(b) - bookingOnList(b).length - bookingWaitIds(b).length <= 0;

/// Players who moved up from the waiting list and haven't answered yet.
List<String> movedUpWaiting(Map<String, dynamic> b) {
  final moved = ((b['movedUp'] as Map?) ?? const {}).keys.map((k) => '$k').toSet();
  final att = bookingAttendance(b);
  return [for (final id in bookingRoster(b).keys) if (moved.contains(id) && !att.containsKey(id)) id];
}

/// When the game ends, or null when its time can't be read.
DateTime? bookingEnd(Map<String, dynamic> b) =>
    bookingStart(b)?.add(Duration(minutes: (b['durationMinutes'] as int?) ?? 120));

/// The game is over.
bool bookingOver(Map<String, dynamic> b, DateTime now) {
  final end = bookingEnd(b);
  return end != null && now.isAfter(end);
}

/// The MVP vote runs for three days from the game.
bool mvpOpen(Map<String, dynamic> b, DateTime now) {
  final start = bookingStart(b);
  if (start == null || !bookingOver(b, now)) return false;
  return now.isBefore(start.add(const Duration(days: 3)));
}

/// A booking's attendance as Home and the match room show it.
class GameAttendance {
  /// Names of the players who said they're coming, in roster order.
  final List<String> coming;
  final int max;
  /// This player's answer: 'yes', 'maybe', 'no' or null (not answered).
  final String? mine;
  const GameAttendance({required this.coming, required this.max, required this.mine});

  int get missing => math.max(0, max - coming.length);
}

GameAttendance attendanceOf(Map<String, dynamic> b, String uid) {
  final roster = bookingRoster(b);
  final att = bookingAttendance(b);
  final mine = att[uid];
  return GameAttendance(
    coming: [for (final e in roster.entries) if (att[e.key] == kAttendYes) e.value],
    max: bookingMaxPlayers(b),
    mine: const {kAttendYes, kAttendMaybe, kAttendNo}.contains(mine) ? mine : null,
  );
}

/// Saves this player's answer on the booking (the same field the match
/// room reads).
Future<void> setAttendance(String bookingId, String uid, String value) =>
    FirebaseFirestore.instance.collection('bookings').doc(bookingId).update({'attending.$uid': value});
