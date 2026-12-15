// Player games: rules that don't touch Firebase, so they can be unit tested.
//
// Data (see firestore.rules, PLAYER GAMES):
//   community_venues/{id}  name, city, address, lat, lng, createdBy, claimed,
//                          linkedVenueId, mergedInto, gamesCount, ...
//   games/{id}             organizerId, communityVenueId, venueName, startAt,
//                          durationMin, maxPlayers, waitMax, opensAt, price
//                          {mode, amount}, payBit, payPaybox, payCash,
//                          weekly {openWeekday, openHour, openMinute},
//                          status, confirmedCount, waitCount, lastSeat
//     /players/{uid}       name (first), status, joinedAt, guest, paid, team
//     /contacts/{uid}      fullName, phone, email, code
//     /private/meta        code
//     /votes/{voterUid}    target
//   game_codes/{code}      gameId
import 'dart:math';

/// Player-organized games are paused (the user, 2026-12-14): for now every
/// court runs like a registered venue. Data, rules and server jobs stay;
/// turn this on to bring back "organize a game" everywhere.
const bool kPlayerGamesOn = false;

const String kGameOpen = 'open';
const String kGameCancelled = 'cancelled';
const String kGameDone = 'done';

const String kGpConfirmed = 'confirmed';
const String kGpWaitlisted = 'waitlisted';
const String kGpCancelled = 'cancelled';

const String kPriceTotal = 'total';
const String kPricePerPlayer = 'perPlayer';

const String kPaidNo = 'no';
const String kPaidClaimed = 'claimed';
const String kPaidYes = 'paid';

/// Where a new player goes: a seat while there is room, else the waitlist
/// while it has room, else the game is full.
String joinDecision({required int confirmed, required int max, required int waiting, required int waitMax}) {
  if (confirmed < max) return kGpConfirmed;
  if (waiting < waitMax) return kGpWaitlisted;
  return 'full';
}

/// What each confirmed player pays, in whole shekels. A total price is split
/// evenly and rounded up (the organizer may end up a few shekels ahead).
/// One player's share of a booking ("₪400 for 14 = ₪29"), rounded up.
int splitPrice(num total, int players) => total <= 0 || players <= 0 ? 0 : (total / players).ceil();

int pricePerPlayer({required String mode, required num amount, required int players}) {
  if (amount <= 0) return 0;
  if (mode == kPricePerPlayer) return amount.ceil();
  if (players <= 0) return amount.ceil();
  return (amount / players).ceil();
}

/// Waiting players in the order they joined (first in line first).
/// [players]: id -> {status, joinedAt (DateTime or millis)}.
List<String> waitlistOrder(Map<String, Map<String, dynamic>> players) {
  int at(dynamic v) => v is DateTime ? v.millisecondsSinceEpoch : v is int ? v : (1 << 52);
  final waiting = players.entries.where((e) => e.value['status'] == kGpWaitlisted).toList()
    ..sort((a, b) {
      final c = at(a.value['joinedAt']).compareTo(at(b.value['joinedAt']));
      return c != 0 ? c : a.key.compareTo(b.key);
    });
  return [for (final e in waiting) e.key];
}

/// The same game next week, at the same wall-clock time.
DateTime nextWeekly(DateTime start) =>
    DateTime(start.year, start.month, start.day + 7, start.hour, start.minute);

/// When registration opens for a weekly game starting at [gameStart]: the
/// last [openWeekday] (DateTime weekday, 1 = Monday ... 7 = Sunday) at
/// [openHour]:[openMinute] before the game.
DateTime opensAtFor(DateTime gameStart, {required int openWeekday, required int openHour, int openMinute = 0}) {
  var d = DateTime(gameStart.year, gameStart.month, gameStart.day, openHour, openMinute);
  while (d.weekday != openWeekday) {
    d = DateTime(d.year, d.month, d.day - 1, openHour, openMinute);
  }
  if (!d.isBefore(gameStart)) d = DateTime(d.year, d.month, d.day - 7, openHour, openMinute);
  return d;
}

/// The game as a player sees it right now.
enum GameState { notOpenYet, open, full, started, cancelled }

GameState gameState({
  required DateTime now,
  required DateTime startAt,
  DateTime? opensAt,
  required String status,
  required int confirmed,
  required int max,
  required int waiting,
  required int waitMax,
}) {
  if (status == kGameCancelled) return GameState.cancelled;
  if (!now.isBefore(startAt) || status == kGameDone) return GameState.started;
  if (opensAt != null && now.isBefore(opensAt)) return GameState.notOpenYet;
  if (joinDecision(confirmed: confirmed, max: max, waiting: waiting, waitMax: waitMax) == 'full') return GameState.full;
  return GameState.open;
}

/// Random teams of (nearly) equal size. [rng] for tests.
List<List<String>> splitTeams(List<String> players, {int teams = 2, Random? rng}) {
  final list = [...players]..shuffle(rng ?? Random());
  final out = [for (var i = 0; i < teams; i++) <String>[]];
  for (var i = 0; i < list.length; i++) {
    out[i % teams].add(list[i]);
  }
  return out;
}

/// MVP votes (voter -> who they voted for) counted, most votes first.
/// Ties keep every player with the top count as the winners.
({List<MapEntry<String, int>> counts, List<String> winners}) mvpTally(Map<String, String> votes) {
  final counts = <String, int>{};
  for (final target in votes.values) {
    counts[target] = (counts[target] ?? 0) + 1;
  }
  final sorted = counts.entries.toList()
    ..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key));
  final top = sorted.isEmpty ? 0 : sorted.first.value;
  return (counts: sorted, winners: [for (final e in sorted) if (e.value == top) e.key]);
}

/// Metres between two points (haversine).
double distanceMeters(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371000.0;
  double rad(double d) => d * pi / 180;
  final dLat = rad(lat2 - lat1), dLng = rad(lng2 - lng1);
  final a = sin(dLat / 2) * sin(dLat / 2) + cos(rad(lat1)) * cos(rad(lat2)) * sin(dLng / 2) * sin(dLng / 2);
  return 2 * r * asin(sqrt(a));
}

/// "Court X", "מגרש  בנדקטוס!" -> comparable text (lower case, letters and
/// digits only, without the word "court"/"מגרש").
String normalizeVenueName(String name) {
  final words = name.toLowerCase().split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
      .where((w) => w.isNotEmpty && !{'מגרש', 'מגרשי', 'court', 'courts', 'field'}.contains(w));
  return words.join(' ');
}

/// Courts the player may have meant: within [radiusM] of the point, or
/// (without a location) with the same name. [venues]: {id, name, lat, lng}.
List<Map<String, dynamic>> didYouMean(List<Map<String, dynamic>> venues, {
  required String name,
  double? lat,
  double? lng,
  double radiusM = 200,
}) {
  final n = normalizeVenueName(name);
  return venues.where((v) {
    if (v['mergedInto'] != null) return false;
    final vl = (v['lat'] as num?)?.toDouble(), vg = (v['lng'] as num?)?.toDouble();
    if (lat != null && lng != null && vl != null && vg != null && distanceMeters(lat, lng, vl, vg) <= radiusM) return true;
    final vn = normalizeVenueName((v['name'] as String?) ?? '');
    return n.isNotEmpty && vn.isNotEmpty && (vn == n || vn.contains(n) || n.contains(vn));
  }).toList();
}

/// A join code for the link: 6 digits (easy to type on a phone; a code
/// already in use is refused and another is drawn). Never starts with 0.
String newGameCode([Random? rng]) {
  final r = rng ?? Random.secure();
  return '${1 + r.nextInt(9)}${[for (var i = 0; i < 5; i++) r.nextInt(10)].join()}';
}

/// What a typed code is: a booking (4 digits) or a player game (6 digits;
/// older game codes had letters).
bool isGameCode(String code) => RegExp(r'^[0-9]{6}$').hasMatch(code) || RegExp(r'^(?=.*[A-Z])[A-Z0-9]{6}$').hasMatch(code);

/// Two games at the same court overlap in time (a warning only: player
/// games never block anything).
bool gamesOverlap(DateTime aStart, int aMinutes, DateTime bStart, int bMinutes) {
  final aEnd = aStart.add(Duration(minutes: aMinutes));
  final bEnd = bStart.add(Duration(minutes: bMinutes));
  return aStart.isBefore(bEnd) && bStart.isBefore(aEnd);
}

/// Latitude and longitude from a Google Maps link ("@32.7,35.3",
/// "q=32.7,35.3", "ll=", "query=", "destination="), or null.
({double lat, double lng})? latLngFromMapsLink(String link) {
  final m = RegExp(r'(?:@|[?&](?:q|ll|query|destination|center)=)(-?\d{1,2}\.\d+),\s*(-?\d{1,3}\.\d+)').firstMatch(link);
  if (m == null) return null;
  final lat = double.tryParse(m.group(1)!), lng = double.tryParse(m.group(2)!);
  if (lat == null || lng == null || lat.abs() > 90 || lng.abs() > 180) return null;
  return (lat: lat, lng: lng);
}

/// The organizer's money view: of the confirmed players, how many paid
/// (organizer-confirmed), how many say they paid (waiting for the
/// organizer), and the shekels in / expected at [each] per player.
({int paid, int claimed, int unpaid, int collected, int expected}) paymentSummary(
    Iterable<Map<String, dynamic>> players, int each) {
  var paid = 0, claimed = 0, unpaid = 0;
  for (final p in players) {
    if (p['status'] != kGpConfirmed) continue;
    switch (p['paid'] as String? ?? kPaidNo) {
      case kPaidYes: paid++;
      case kPaidClaimed: claimed++;
      default: unpaid++;
    }
  }
  return (paid: paid, claimed: claimed, unpaid: unpaid, collected: paid * each, expected: (paid + claimed + unpaid) * each);
}
