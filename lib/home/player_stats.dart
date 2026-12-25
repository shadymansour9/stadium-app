import 'package:cloud_firestore/cloud_firestore.dart';
import '../games/games_logic.dart' show mvpTally;
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import 'attendance.dart';

// ==================== PLAYER STATS ====================
// The numbers on the player card, counted from bookings the app already has.
// Nothing here is a rating, and nothing new is saved. Your own card counts
// all your games. Another player's card counts only the games you were both
// in: those are the only ones you may read.

/// A finished booking and who won its MVP vote (null: it couldn't be read).
class PlayedGame {
  final Map<String, dynamic> b;
  final List<String>? mvps;
  const PlayedGame(this.b, {this.mvps = const []});
}

class PlayerStats {
  /// Finished games they were in and didn't turn down or miss.
  final int games;
  /// Games they were voted MVP of (ties count for everyone on top), or null
  /// when the votes couldn't be read.
  final int? mvp;
  /// Games they said "coming" to, and how many of those they came to.
  final int promised, came;
  /// Most played first.
  final List<String> sports;
  final String? venue;
  /// Name and games together, most games first.
  final List<(String, int)> teammates;
  const PlayerStats({this.games = 0, this.mvp = 0, this.promised = 0, this.came = 0, this.sports = const [],
    this.venue, this.teammates = const []});

  /// Fewer games than this say nothing about how reliable someone is.
  static const int minPromised = 3;

  /// 0–100, or null while there are too few games.
  int? get attendance => promised < minPromised ? null : (came * 100 / promised).round();
}

/// A no-show: the court marked the player who booked (noShow), or the
/// organizer marked a player "didn't come" after the game (missed, written
/// by the server). Same as missedBy() in functions/open_logic.js.
bool _missed(Map<String, dynamic> b, String uid) =>
    (b['noShow'] == true && b['userId'] == uid) || (b['missed'] is Map && (b['missed'] as Map)[uid] == true);

/// In the game, and neither said no nor was marked as a no-show.
bool _wasThere(Map<String, dynamic> b, String uid) =>
    bookingRoster(b).containsKey(uid) && bookingAttendance(b)[uid] != kAttendNo && !_missed(b, uid);

/// Counts [uid]'s games. [withUid]: only the games this player was at too.
PlayerStats playerStats(String uid, Iterable<PlayedGame> games, {String? withUid}) {
  var played = 0, promised = 0, came = 0;
  int? mvp = 0;
  final sports = <String, int>{}, venues = <String, int>{}, mates = <String, int>{};
  final names = <String, String>{};
  // Oldest first, so the newest name of a player is the one that stays.
  final sorted = games.toList()..sort((x, y) => (bookingStart(x.b) ?? DateTime(0)).compareTo(bookingStart(y.b) ?? DateTime(0)));
  for (final g in sorted) {
    final b = g.b;
    final roster = bookingRoster(b);
    if (!roster.containsKey(uid) || (withUid != null && !_wasThere(b, withUid))) continue;
    final answer = bookingAttendance(b)[uid];
    final missed = _missed(b, uid);
    if (missed || answer == kAttendYes) promised++;
    if (!missed && answer == kAttendYes) came++;
    if (missed || answer == kAttendNo) continue;
    played++;
    if (g.mvps == null) {
      mvp = null;
    } else if (mvp != null && g.mvps!.contains(uid)) {
      mvp++;
    }
    final saved = (b['sport'] as String?) ?? '';
    final sport = saved.isNotEmpty ? saved : sportOf(stadiumById((b['stadiumId'] as String?) ?? ''));
    sports[sport] = (sports[sport] ?? 0) + 1;
    final venue = ((b['stadiumName'] as String?) ?? '').trim();
    if (venue.isNotEmpty) venues[venue] = (venues[venue] ?? 0) + 1;
    for (final e in roster.entries) {
      if (e.key == uid || e.key == withUid || !_wasThere(b, e.key)) continue;
      mates[e.key] = (mates[e.key] ?? 0) + 1;
      names[e.key] = e.value;
    }
  }
  List<MapEntry<String, int>> top(Map<String, int> counts) =>
      counts.entries.toList()..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key));
  return PlayerStats(
    games: played, mvp: mvp, promised: promised, came: came,
    sports: [for (final e in top(sports)) e.key],
    venue: venues.isEmpty ? null : top(venues).first.key,
    teammates: [for (final e in top(mates).take(3)) (names[e.key]!, e.value)],
  );
}

// ---------- loading ----------

/// More than anyone plays in a year; keeps the reads bounded.
const int _maxGames = 100;

/// Closed votes don't change, so each game's result is read once.
final Map<String, List<String>> _mvps = {};

({String uid, DateTime at, Future<List<PlayedGame>> games})? _last;
({String uid, List<PlayedGame> games})? _loaded;

/// What the last load found, to show at once while a fresh one runs.
List<PlayedGame>? playedGamesNow(String uid) => _loaded?.uid == uid ? _loaded!.games : null;

/// The finished games [uid] (the signed-in player) was in. Kept for two
/// minutes, so going through the players in a match room loads them once.
Future<List<PlayedGame>> loadPlayedGames(String uid, {bool refresh = false}) {
  final last = _last;
  if (!refresh && last != null && last.uid == uid && DateTime.now().difference(last.at).inMinutes < 2) return last.games;
  final games = _load(uid);
  _last = (uid: uid, at: DateTime.now(), games: games);
  games.then((g) => _loaded = (uid: uid, games: g), onError: (_) { _last = null; });
  return games;
}

Future<List<PlayedGame>> _load(String uid) async {
  final bookings = FirebaseFirestore.instance.collection('bookings');
  final found = await Future.wait([
    bookings.where('userId', isEqualTo: uid).get(),
    bookings.where('playerIds', arrayContains: uid).get(),
  ]);
  final now = DateTime.now();
  final docs = {for (final s in found) for (final d in s.docs) d.id: d};
  final over = docs.values.where((d) => bookingOver(d.data(), now)).toList()
    ..sort((x, y) => bookingStart(y.data())!.compareTo(bookingStart(x.data())!));
  return Future.wait(over.take(_maxGames).map((d) async {
    final b = d.data();
    // While the vote runs its result stays hidden, here too.
    if (bookingRoster(b).length < 2 || mvpOpen(b, now)) return PlayedGame(b);
    try {
      return PlayedGame(b, mvps: _mvps[d.id] ??= await _winners(d.reference));
    } catch (_) {
      return PlayedGame(b, mvps: null);
    }
  }));
}

Future<List<String>> _winners(DocumentReference<Map<String, dynamic>> booking) async {
  final votes = await booking.collection('votes').get();
  return mvpTally({for (final v in votes.docs) v.id: '${v.data()['for']}'}).winners;
}
