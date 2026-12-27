import 'dart:math' as math;
import 'attendance.dart';

// ==================== MATCH ROOM TEAMS (pure logic) ====================
// Three teams around one booking: A and B play, C is the bench. Lives on the
// booking doc: teamSize (5 / 6 / 7) and teams (uid -> 'A' | 'B' | 'C').
// Only players who said they're coming are drawn. No Flutter, no Firestore:
// tested in test/match_teams_test.dart.

const String kTeamA = 'A';
const String kTeamB = 'B';
/// The bench: comes on against the winners.
const String kTeamC = 'C';
const List<int> kTeamSizes = [5, 6, 7];

/// How many play in A and B and how many wait on the bench. Under two full
/// teams everyone plays, split evenly (8 in fives: 4 and 4).
({int a, int b, int bench}) teamTargets(int players, int size) => players < size * 2
    ? (a: (players + 1) ~/ 2, b: players ~/ 2, bench: 0)
    : (a: size, b: size, bench: players - size * 2);

/// The booking's team size; before anyone picks one, the size whose three
/// teams hold the game's player limit (15 -> 5, 18 -> 6, 21 -> 7).
int teamSizeOf(Map<String, dynamic> b) {
  final saved = (b['teamSize'] as num?)?.toInt();
  if (saved != null && kTeamSizes.contains(saved)) return saved;
  // Teams from before team sizes existed: as big as they were drawn.
  final counts = <String, int>{};
  for (final t in savedTeams(b).values) {
    counts[t] = (counts[t] ?? 0) + 1;
  }
  final biggest = math.max(counts[kTeamA] ?? 0, counts[kTeamB] ?? 0);
  if (biggest > 0) return biggest.clamp(kTeamSizes.first, kTeamSizes.last);
  return (bookingMaxPlayers(b) / 3).ceil().clamp(kTeamSizes.first, kTeamSizes.last);
}

/// uid -> 'A' | 'B' | 'C' as saved; anything else is ignored.
Map<String, String> savedTeams(Map<String, dynamic> b) => {
  for (final e in ((b['teams'] as Map?) ?? const {}).entries)
    if (const {kTeamA, kTeamB, kTeamC}.contains(e.value)) '${e.key}': '${e.value}',
};

/// Three full teams don't fit in this game's player limit.
bool teamsPastLimit(Map<String, dynamic> b, int size) => size * 3 > bookingMaxPlayers(b);

/// Draws the teams. [coming] is in sign-up order: past three full teams the
/// last ones to sign up go to the end of the bench, everyone before them is
/// drawn. [rng] for tests.
Map<String, String> drawTeams(List<String> coming, int size, {math.Random? rng}) {
  final drawn = coming.take(size * 3).toList()..shuffle(rng ?? math.Random());
  final t = teamTargets(drawn.length, size);
  return {
    for (var i = 0; i < drawn.length; i++) drawn[i]: i < t.a ? kTeamA : i < t.a + t.b ? kTeamB : kTeamC,
    for (final id in coming.skip(size * 3)) id: kTeamC,
  };
}

/// The same teams at another [size]: players keep their team where they can.
/// Teams that shrink send their latest sign-ups to the bench; teams that
/// grow take the earliest ones from it.
Map<String, String> resizeTeams(Lineup now, int size) {
  final placed = {...now.a, ...now.b, ...now.bench, ...now.waiting};
  final order = [for (final id in now.order) if (placed.contains(id)) id];
  final t = teamTargets(order.length, size);
  List<String> bySignUp(List<String> ids) => [for (final id in order) if (ids.contains(id)) id];
  final a = bySignUp(now.a).take(t.a).toList();
  final b = bySignUp(now.b).take(t.b).toList();
  final rest = [for (final id in order) if (!a.contains(id) && !b.contains(id)) id];
  while (rest.isNotEmpty && (a.length < t.a || b.length < t.b)) {
    (t.a - a.length >= t.b - b.length ? a : b).add(rest.removeAt(0));
  }
  return {for (final id in a) id: kTeamA, for (final id in b) id: kTeamB, for (final id in rest) id: kTeamC};
}

/// Who is where in the match room, by player id.
class Lineup {
  final int size;
  /// Everyone in the game, in sign-up order.
  final List<String> order;
  final List<String> a;
  final List<String> b;
  /// Team C, up to a full team.
  final List<String> bench;
  /// Past three full teams: on the bench too, marked "waiting".
  final List<String> waiting;
  final List<String> coming;
  final List<String> maybe;
  final List<String> out;
  final List<String> noAnswer;
  const Lineup({required this.size, required this.order, required this.a, required this.b, required this.bench,
    required this.waiting, required this.coming, required this.maybe, required this.out, required this.noAnswer});

  bool get drawn => a.isNotEmpty || b.isNotEmpty || bench.isNotEmpty;
  int get teamCount => [a, b, bench].where((t) => t.isNotEmpty).length;
  int get placedCount => a.length + b.length + bench.length + waiting.length;

  String? teamOf(String id) => a.contains(id) ? kTeamA : b.contains(id) ? kTeamB
      : bench.contains(id) || waiting.contains(id) ? kTeamC : null;

  /// What to save: every player as shown now.
  Map<String, String> toTeams() => {
    for (final id in a) id: kTeamA,
    for (final id in b) id: kTeamB,
    for (final id in [...bench, ...waiting]) id: kTeamC,
  };

  /// [id] moves to [team]; [swapWith] takes their place.
  Map<String, String> moved(String id, String team, {String? swapWith}) {
    final from = teamOf(id) ?? kTeamC;
    return {...toTeams(), id: team, if (swapWith != null) swapWith: from};
  }
}

/// The room's lineup from the booking. Players who can't come (or said
/// "maybe") drop off the saved teams; someone who says "I'm in" after the
/// draw takes a free place in A or B, else the bench. The same for everyone
/// looking, without another write.
Lineup lineupOf(Map<String, dynamic> b) {
  final order = bookingRoster(b).keys.toList();
  final att = bookingAttendance(b);
  final size = teamSizeOf(b);
  List<String> answered(String v) => [for (final id in order) if (att[id] == v) id];
  final coming = answered(kAttendYes), maybe = answered(kAttendMaybe), out = answered(kAttendNo);
  final saved = savedTeams(b);
  List<String> team(String t) =>
      [for (final id in order) if (saved[id] == t && !maybe.contains(id) && !out.contains(id)) id];
  final a = team(kTeamA), bb = team(kTeamB), c = team(kTeamC);
  if (a.isNotEmpty || bb.isNotEmpty || c.isNotEmpty) {
    for (final id in coming) {
      if (saved.containsKey(id)) continue;
      if (a.length < size && a.length <= bb.length) {
        a.add(id);
      } else if (bb.length < size) {
        bb.add(id);
      } else {
        c.add(id);
      }
    }
  }
  final bench = [for (final id in order) if (c.contains(id)) id];
  return Lineup(
    size: size, order: order, a: a, b: bb,
    bench: bench.take(size).toList(), waiting: bench.skip(size).toList(),
    coming: coming, maybe: maybe, out: out,
    noAnswer: [for (final id in order) if (!const {kAttendYes, kAttendMaybe, kAttendNo}.contains(att[id])) id],
  );
}

/// Coming, but past three full teams: they wait on the bench (before the
/// draw, the last to sign up). Racket games: nobody.
List<String> pastTeams(Map<String, dynamic> b, {bool racket = false}) {
  if (racket) return const [];
  final l = lineupOf(b);
  return l.drawn ? l.waiting : l.coming.skip(l.size * 3).toList();
}

/// Everyone waiting, as players see it ("בהמתנה, מקום X"): past three teams
/// first, then the waiting list of the full game, in sign-up order.
List<String> waitingLine(Map<String, dynamic> b, {bool racket = false}) =>
    [...pastTeams(b, racket: racket), ...bookingWaitIds(b)];

/// [uid]'s number in [waitingLine], or 0.
int waitPlace(Map<String, dynamic> b, String uid, {bool racket = false}) =>
    waitingLine(b, racket: racket).indexOf(uid) + 1;

/// What the room says to a player who just joined from a link.
enum JoinedKind {
  /// On the list: [JoinedNote.place] of [JoinedNote.of].
  listed,
  /// Coming, but past three full teams: number [JoinedNote.place] in line.
  waiting,
  /// Said "maybe": on the list, not in the teams.
  maybe,
}

class JoinedNote {
  final JoinedKind kind;
  final int place;
  final int of;
  /// The team they're in, once drawn ('A' / 'B' / 'C').
  final String? team;
  const JoinedNote(this.kind, {this.place = 0, this.of = 0, this.team});
  @override
  bool operator ==(Object other) =>
      other is JoinedNote && other.kind == kind && other.place == place && other.of == of && other.team == team;
  @override
  int get hashCode => Object.hash(kind, place, of, team);
  @override
  String toString() => 'JoinedNote(${kind.name}, $place/$of, $team)';
}

/// Where [uid] stands in the game, from the booking as it is now (so it
/// follows a change of answer). Null: not in the game, not coming or no
/// answer. [racket]: two sides and everyone plays, nobody waits.
JoinedNote? joinedNote(Map<String, dynamic> b, String uid, {bool racket = false}) {
  final l = lineupOf(b);
  final place = l.order.indexOf(uid);
  if (place < 0) return null;
  final answer = bookingAttendance(b)[uid];
  if (answer == kAttendMaybe) return const JoinedNote(JoinedKind.maybe);
  if (answer != kAttendYes) return null;
  if (!racket) {
    // Drawn: as the bench shows it. Not drawn yet: the draw takes three
    // full teams in sign-up order, the rest wait.
    final waiting = l.drawn ? l.waiting.indexOf(uid) : l.coming.indexOf(uid) - l.size * 3;
    if (waiting >= 0) return JoinedNote(JoinedKind.waiting, place: waiting + 1);
  }
  return JoinedNote(JoinedKind.listed, place: place + 1, of: bookingMaxPlayers(b), team: l.teamOf(uid));
}

/// First names for the pitch; two players with the same one get a letter of
/// their last name ("מוחמד ח").
Map<String, String> shortNames(Map<String, String> roster) {
  String first(String n) => n.trim().split(RegExp(r'\s+')).first;
  final seen = <String, int>{};
  for (final n in roster.values) {
    seen[first(n)] = (seen[first(n)] ?? 0) + 1;
  }
  return {
    for (final e in roster.entries)
      e.key: () {
        final parts = e.value.trim().split(RegExp(r'\s+'));
        return seen[parts.first]! > 1 && parts.length > 1 ? '${parts.first} ${parts.last.substring(0, 1)}' : parts.first;
      }(),
  };
}

/// Where a team of [n] stands on its own half: x from its goal line (0) to
/// the halfway line (0.5), y from top to bottom. The goalkeeper is first.
/// 5 = keeper, 2, 2 · 6 = keeper, 2, 1, 2 · 7 = keeper, 3, 2, 1.
List<({double x, double y})> formation(int n) {
  const keeper = (x: 0.075, y: 0.5);
  List<({double x, double y})> line(double x, int k) => switch (k) {
    <= 0 => const [],
    1 => [(x: x, y: 0.5)],
    2 => [(x: x, y: 0.24), (x: x, y: 0.76)],
    _ => [for (var i = 0; i < k; i++) (x: x, y: 0.16 + 0.68 * i / (k - 1))],
  };
  return switch (n) {
    <= 0 => const [],
    1 => const [keeper],
    2 => [keeper, ...line(0.36, 1)],
    3 => [keeper, ...line(0.3, 2)],
    4 => [keeper, ...line(0.21, 2), ...line(0.4, 1)],
    5 => [keeper, ...line(0.21, 2), ...line(0.4, 2)],
    6 => [keeper, ...line(0.2, 2), ...line(0.32, 1), ...line(0.43, 2)],
    7 => [keeper, ...line(0.2, 3), ...line(0.32, 2), ...line(0.435, 1)],
    // Moved around by hand past seven: more lines, still on their half.
    _ => [keeper, ...line(0.19, 3), ...line(0.31, 3), ...line(0.43, n - 7)],
  };
}
