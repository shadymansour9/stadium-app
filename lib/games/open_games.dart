import 'dart:convert';
import 'dart:math';
import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import '../excel_report.dart' show reportBookingStart;
import '../home/attendance.dart';
import '../home/match_teams.dart' show teamSizeOf;
import '../services/catalog.dart' show isRacketSport, kEveryCity, kSportFootball, kSportPadel, kSportTennis;
import '../services/lang.dart';

// ==================== OPEN GAMES ====================
// A group that booked a court and is missing players opens the game to
// others: they ask with a short message, the organizer says yes or no.
// Every way into a game goes through the server (functions/joins.js and
// functions/open_games.js): the link's secret token, the 4-digit code, or
// the organizer's yes. The decisions here are the app's side of
// functions/open_logic.js, checked against the same cases
// (test/fixtures/open_games_cases.json).

const int kOpenMissingMax = 10;
const int kOpenNoteMax = 80;
const int kRequestMessageMin = 5;
const int kRequestMessageMax = 200;
const int kOpenRequestsMax = 3;
/// An open game closes this long before it starts.
const Duration kOpenClosesBefore = Duration(hours: 2);
/// Discover looks this many days ahead.
const int kDiscoverDays = 7;

const String kReqPending = 'pending';
const String kReqApproved = 'approved';
const String kReqDeclined = 'declined';
const String kReqCancelled = 'cancelled';
const String kReqExpired = 'expired';

/// A link's secret: 16 random bytes, base64url without padding (22
/// characters). The booking keeps it; the public booking_slots never do.
String newJoinToken([Random? rng]) {
  final r = rng ?? Random.secure();
  return base64Url.encode(List<int>.generate(16, (_) => r.nextInt(256))).replaceAll('=', '');
}

/// A token from a link, as the server may know it (anything else is ignored).
bool joinTokenLooksRight(String t) => RegExp(r'^[A-Za-z0-9_-]{20,64}$').hasMatch(t);

List<String> _ids(Map<String, dynamic> b) {
  final out = <String>[];
  for (final id in (b['playerIds'] as List?) ?? const []) {
    final s = '$id';
    if (s.isNotEmpty && !out.contains(s)) out.add(s);
  }
  return out;
}

/// Players missing for two full teams of the chosen size (a racket game: its
/// own number, 2 or 4), counting everyone on the list who hasn't said no.
/// Never more than the game's limit allows. Same as missingForTwoTeams() on
/// the server, which sends the day-before nudge with it.
int missingForTwoTeams(Map<String, dynamic> b) {
  final limit = bookingMaxPlayers(b);
  final need = isRacketSport('${b['sport'] ?? ''}') ? limit : min(2 * teamSizeOf(b), limit);
  final answers = bookingAttendance(b);
  final onList = _ids(b).where((id) => answers[id] != kAttendNo).length;
  return max(0, need - onList);
}

/// Places left on the list.
int roomLeft(Map<String, dynamic> b) => max(0, bookingMaxPlayers(b) - bookingOnList(b).length);

/// What the organizer's switch starts at: the players missing for two teams,
/// at least 1, no more than 10 or the places left (0: nothing to open).
int defaultMissing(Map<String, dynamic> b) {
  final most = min(kOpenMissingMax, roomLeft(b));
  if (most <= 0) return 0;
  return missingForTwoTeams(b).clamp(1, most);
}

/// The game is open to other players right now.
bool openOn(Map<String, dynamic> b) {
  final g = b['openGame'];
  return g is Map && g['on'] == true;
}

/// The organizer's open game: how many they asked for and their note.
({int missing, String note})? openSettingsOf(Map<String, dynamic> b) {
  final g = b['openGame'];
  if (g is! Map) return null;
  return (missing: (g['missing'] as num?)?.toInt() ?? 0, note: '${g['note'] ?? ''}');
}

enum OpenBlock { notOrganizer, tooLate, full }

/// Why [uid] can't open [b] now, or null. Same as openProblem() on the server.
OpenBlock? openBlock(Map<String, dynamic> b, String uid, DateTime now) {
  if (b['userId'] != uid) return OpenBlock.notOrganizer;
  final start = reportBookingStart(b, now);
  if (start == null || start.difference(now) <= kOpenClosesBefore) return OpenBlock.tooLate;
  if (roomLeft(b) <= 0) return OpenBlock.full;
  return null;
}

String openBlockText(OpenBlock b) => switch (b) {
  OpenBlock.notOrganizer => tr('רק מי שהזמין את המגרש פותח את המשחק', 'Only the organizer opens the game'),
  OpenBlock.tooLate => tr('אפשר לפתוח עד שעתיים לפני המשחק', 'You can open it until two hours before the game'),
  OpenBlock.full => tr('הרשימה מלאה', 'The list is full'),
};

/// The organizer sees the switch while they can open the game, and once it
/// was opened (to see it's on, or why it closed), until the game is over.
bool showOpenSwitch(Map<String, dynamic> b, String uid, DateTime now) {
  if (b['userId'] != uid || bookingOver(b, now)) return false;
  return b['openGame'] is Map || openBlock(b, uid, now) == null;
}

/// The line under the organizer's switch.
String openSwitchLine(Map<String, dynamic> b, String uid, DateTime now, {bool racket = false}) {
  if (openOn(b)) {
    return tr('מופיע ב"משחקים שמחפשים שחקנים". נסגר לבד כשהרשימה מלאה או שעתיים לפני המשחק.',
        'Shown in "Games looking for players". Closes by itself when the list is full or two hours before the game.');
  }
  final g = b['openGame'];
  final closedBy = g is Map ? '${g['closedBy'] ?? ''}' : '';
  final block = openBlock(b, uid, now);
  if (block != null) {
    if (closedBy == 'full' || block == OpenBlock.full) return tr('נסגר: הרשימה מלאה', 'Closed: the list is full');
    return closedBy == 'time' ? tr('נסגר שעתיים לפני המשחק', 'Closed two hours before the game') : openBlockText(block);
  }
  final missing = missingForTwoTeams(b);
  const how = ('שחקנים אחרים יבקשו להצטרף, ואתה מאשר כל אחד.', 'Other players ask to join, and you approve each one.');
  if (missing <= 0) return tr(how.$1, how.$2);
  return racket
      ? tr('חסרים $missing למשחק מלא. ${how.$1}', '$missing missing for a full game. ${how.$2}')
      : tr('חסרים $missing לשתי קבוצות מלאות. ${how.$1}', '$missing missing for two full teams. ${how.$2}');
}

/// After the game the organizer marks who didn't come, from the start until
/// a week later (markNoShow on the server).
const Duration kMarkNoShowFor = Duration(days: 7);

bool canMarkMissed(Map<String, dynamic> b, DateTime now) {
  final start = reportBookingStart(b, now);
  return start != null && !now.isBefore(start) && !now.isAfter(start.add(kMarkNoShowFor));
}

/// The players the organizer marked "didn't come".
Set<String> missedIds(Map<String, dynamic> b) =>
    {for (final e in ((b['missed'] as Map?) ?? const {}).entries) if (e.value == true) '${e.key}'};

/// Came in through the open game (the organizer's yes): their no-shows also
/// count toward the 14-day ban.
bool cameThroughOpenGame(Map<String, dynamic> b, String uid) => (b['openJoined'] as Map?)?[uid] == true;

// ---------- Discover ----------

DateTime? _time(dynamic v) => v is Timestamp ? v.toDate() : v is DateTime ? v : v is String ? DateTime.tryParse(v) : null;

/// A card's sport as the app names it: the server writes the booking's or
/// the court's ('Padel', 'Tennis', or 'football' when neither says).
String openSportKey(String s) => switch (s.toLowerCase()) {
  'padel' => kSportPadel,
  'tennis' => kSportTennis,
  _ => kSportFootball,
};

/// An open game as Discover shows it (open_games/{bookingId}): no phones,
/// the organizer's first name.
class OpenGameCard {
  final String id;
  final String stadiumName, venueName, city, sport, date, time, note, organizerId, organizerName, status;
  final DateTime? startAt;
  final int missing, players, maxPlayers;
  /// Where it is, as on the booking ([bookingNotWithCourt]).
  final String stadiumId, placeId;
  final bool ownGame;
  const OpenGameCard({required this.id, this.stadiumId = '', this.placeId = '', this.ownGame = false, this.stadiumName = '', this.venueName = '', this.city = '', this.sport = 'football',
    this.date = '', this.time = '', this.note = '', this.organizerId = '', this.organizerName = '', this.status = 'open',
    this.startAt, this.missing = 0, this.players = 0, this.maxPlayers = 0});

  factory OpenGameCard.fromMap(String id, Map<String, dynamic> d) => OpenGameCard(
    id: id,
    stadiumId: '${d['stadiumId'] ?? ''}', placeId: '${d['placeId'] ?? ''}', ownGame: d['ownGame'] == true,
    stadiumName: '${d['stadiumName'] ?? ''}', venueName: '${d['venueName'] ?? ''}', city: '${d['city'] ?? ''}',
    sport: openSportKey('${d['sport'] ?? ''}'), date: '${d['date'] ?? ''}', time: '${d['time'] ?? ''}', note: '${d['note'] ?? ''}',
    organizerId: '${d['organizerId'] ?? ''}', organizerName: '${d['organizerName'] ?? ''}', status: '${d['status'] ?? ''}',
    startAt: _time(d['startAt']),
    missing: (d['missing'] as num?)?.toInt() ?? 0, players: (d['players'] as num?)?.toInt() ?? 0,
    maxPlayers: (d['maxPlayers'] as num?)?.toInt() ?? 0,
  );

  /// Still taking requests at [now]: open, someone missing, more than two
  /// hours before it starts.
  bool takesRequests(DateTime now) =>
      status == 'open' && missing > 0 && startAt != null && startAt!.difference(now) > kOpenClosesBefore;
}

/// The games Discover lists: taking requests, within the next 7 days, in
/// [city] (null: every city), on [day] (null: any of the 7), for [sport]
/// (null: any), not your own, not organized by someone you blocked.
/// Soonest first.
List<OpenGameCard> discoverGames(Iterable<OpenGameCard> all, {required DateTime now, String? city, DateTime? day,
    String? sport, String uid = '', Set<String> blocked = const {}}) {
  final last = DateTime(now.year, now.month, now.day).add(const Duration(days: kDiscoverDays));
  bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
  final out = [
    for (final g in all)
      if (g.takesRequests(now) && g.startAt!.isBefore(last)
          && (city == null || g.city == city || g.city == kEveryCity)
          && (day == null || sameDay(g.startAt!, day))
          && (sport == null || openSportKey(g.sport) == openSportKey(sport))
          && g.organizerId != uid && !blocked.contains(g.organizerId))
        g,
  ]..sort((a, b) => a.startAt!.compareTo(b.startAt!));
  return out;
}

/// The cities that have games, the player's own first (for the filter).
List<String> discoverCities(Iterable<OpenGameCard> games, {String? mine}) {
  final cities = {for (final g in games) if (g.city.isNotEmpty && g.city != kEveryCity) g.city}.toList()..sort();
  if (mine != null && cities.remove(mine)) cities.insert(0, mine);
  return cities;
}

// ---------- asking ----------

/// The message as it's sent: spaces and new lines folded, trimmed.
String cleanRequestMessage(String m) => m.replaceAll(RegExp(r'\s+'), ' ').trim();

/// 5 to 200 characters ("אני שוער, משחק כל שבוע").
bool requestMessageOk(String m) {
  final n = cleanRequestMessage(m).length;
  return n >= kRequestMessageMin && n <= kRequestMessageMax;
}

/// The player can't ask before this time (two no-shows from open games in
/// 30 days, or the owner's suspension), or null.
DateTime? openBanUntil(Map<String, dynamic>? user, DateTime now) {
  final until = _time(user?['openBanUntil']);
  return until != null && until.isAfter(now) ? until : null;
}

/// What a refusal from the server means to the player ([code]: the
/// server's reason; [wait]: minutes; [until]: a ban's end).
String openProblemText(String code, {int? wait, DateTime? until}) => switch (code) {
  'guest' => tr('צריך להתחבר כדי לבקש להצטרף', 'Sign in to ask to join'),
  'banned' => until == null
      ? tr('אי אפשר לשלוח בקשות כרגע', "You can't send requests right now")
      : tr('אפשר לשלוח בקשות שוב מ-${until.day}/${until.month}', 'You can send requests again from ${until.day}/${until.month}'),
  'closed' => tr('המשחק כבר לא מחפש שחקנים', 'This game is no longer looking for players'),
  'in' => tr('אתה כבר במשחק הזה', "You're already in this game"),
  'refused' || 'declined' => tr('לא ניתן לבקש להצטרף למשחק הזה', "You can't ask to join this game"),
  'pending' => tr('כבר שלחת בקשה למשחק הזה', 'You already asked to join this game'),
  'too_many' => tr('יש לך כבר $kOpenRequestsMax בקשות פתוחות. חכה לתשובה או בטל אחת', 'You already have $kOpenRequestsMax open requests. Wait for an answer or cancel one'),
  'overlap' => tr('יש לך משחק אחר באותה שעה', 'You have another game at that time'),
  'message' => tr('כתוב כמה מילים על עצמך (5 תווים לפחות)', 'Write a few words about yourself (5 characters or more)'),
  'full' => tr('המשחק מלא', 'The game is full'),
  'wait_full' => tr('המשחק מלא וגם רשימת ההמתנה מלאה', 'The game is full, and so is the waiting list'),
  'waiting' => tr('אתה כבר ברשימת ההמתנה', "You're on the waiting list already"),
  'started' => tr('המשחק כבר התחיל', 'The game has started'),
  'room' => tr('התפנה מקום, אפשר להצטרף', 'A spot is free, you can join'),
  'past' => tr('המשחק כבר נגמר', 'This game is over'),
  'gone' => tr('המשחק בוטל', 'This game was cancelled'),
  'bad_link' => tr('הקישור הזה לא תקין או ישן. בקשו מהמארגן קישור חדש', 'This link is wrong or old. Ask the organizer for a new one'),
  'bad_code' => tr('קוד לא תקין', 'Invalid code'),
  'tries' => tr('יותר מדי ניסיונות. נסה שוב בעוד ${wait ?? 15} דקות', 'Too many tries. Try again in ${wait ?? 15} minutes'),
  'ambiguous' => tr('הקוד מתאים ליותר ממשחק אחד. בקשו מהמארגן את הקישור', 'This code matches more than one game. Ask the organizer for the link'),
  'not_organizer' => tr('רק מי שהזמין את המגרש יכול לעשות את זה', 'Only the organizer can do this'),
  'too_late' || 'time' => tr('אפשר לפתוח עד שעתיים לפני המשחק', 'You can open it until two hours before the game'),
  'settings' => tr('בחר כמה שחקנים חסרים (1 עד $kOpenMissingMax) והערה קצרה', 'Pick how many players are missing (1 to $kOpenMissingMax) and a short note'),
  'answered' => tr('כבר ענו על הבקשה הזו', 'This request was already answered'),
  'not_in' => tr('השחקן כבר לא ברשימה', 'This player is no longer on the list'),
  'not_started' => tr('אפשר לסמן "לא הגיע" רק אחרי תחילת המשחק', 'You can mark "didn\'t come" only after the game starts'),
  'mark_late' => tr('עבר יותר משבוע מהמשחק, כבר אי אפשר לסמן', 'More than a week has passed since the game, it can no longer be marked'),
  'not_owner' => tr('רק מנהל האפליקציה יכול לעשות את זה', 'Only the app owner can do this'),
  _ => tr('משהו השתבש, נסה שוב', 'Something went wrong, please try again'),
};

// ---------- the request card ----------

/// The numbers the server puts on a request (functions/open_logic.js
/// requestStats): finished games, games they said "coming" to and how many
/// of those they came to, no-shows, and players on this game's list they
/// played with.
class RequestStats {
  final int games, promised, came, noShows, playedWith;
  final List<String> playedWithNames;
  const RequestStats({this.games = 0, this.promised = 0, this.came = 0, this.noShows = 0, this.playedWith = 0,
    this.playedWithNames = const []});

  factory RequestStats.fromMap(Map<String, dynamic>? m) => RequestStats(
    games: (m?['games'] as num?)?.toInt() ?? 0, promised: (m?['promised'] as num?)?.toInt() ?? 0,
    came: (m?['came'] as num?)?.toInt() ?? 0, noShows: (m?['noShows'] as num?)?.toInt() ?? 0,
    playedWith: (m?['playedWith'] as num?)?.toInt() ?? 0,
    playedWithNames: [for (final n in (m?['playedWithNames'] as List?) ?? const []) '$n'],
  );

  /// Fewer than 3 "coming" answers say nothing yet (as on the player card).
  static const int minPromised = 3;

  /// 0-100, or null while there are too few games.
  int? get attendance => promised < minPromised ? null : (came * 100 / promised).round();

  /// "שיחק עם 2 מהמגיעים: דנה, אבי", or null when none.
  String? get playedWithLine {
    if (playedWith <= 0) return null;
    final names = playedWithNames.join(', ');
    final head = playedWith == 1 ? tr('שיחק עם אחד מהמגיעים', 'Played with one of the players') : tr('שיחק עם $playedWith מהמגיעים', 'Played with $playedWith of the players');
    return names.isEmpty ? head : '$head: $names';
  }

  /// "הגיע ל-9 מתוך 10 · 1 לא הגיע", or "חדש" when there's too little.
  String get attendanceLine {
    if (attendance == null) return tr('חדש באפליקציה', 'New to the app');
    final base = tr('הגיע ל-$came מתוך $promised', 'Came to $came of $promised');
    if (noShows == 0) return base;
    return '$base · ${noShows == 1 ? tr('פעם אחת לא הגיע', 'one no-show') : tr('$noShows פעמים לא הגיע', '$noShows no-shows')}';
  }
}

/// A player's request to join, as the organizer reads it
/// (open_games/{bookingId}/requests/{uid}, written by the server). The phone
/// is there only when they chose to share it.
class JoinRequest {
  final String uid, name, photoUrl, city, message, phone, status;
  final RequestStats stats;
  final DateTime? createdAt;
  const JoinRequest({required this.uid, this.name = '', this.photoUrl = '', this.city = '', this.message = '',
    this.phone = '', this.status = kReqPending, this.stats = const RequestStats(), this.createdAt});

  factory JoinRequest.fromMap(String uid, Map<String, dynamic> d) => JoinRequest(
    uid: uid, name: '${d['name'] ?? ''}', photoUrl: '${d['photoUrl'] ?? ''}', city: '${d['city'] ?? ''}',
    message: '${d['message'] ?? ''}',
    // Only a shared phone counts, whatever else is on the doc.
    phone: d['sharePhone'] == true ? '${d['phone'] ?? ''}' : '',
    status: '${d['status'] ?? kReqPending}',
    stats: RequestStats.fromMap((d['stats'] as Map?)?.cast<String, dynamic>()),
    createdAt: _time(d['createdAt']),
  );

  bool get pending => status == kReqPending;
}

/// The requests still waiting for the organizer, oldest first.
List<JoinRequest> pendingRequests(Iterable<JoinRequest> all) {
  final far = DateTime(9999);
  return [for (final r in all) if (r.pending) r]..sort((a, b) => (a.createdAt ?? far).compareTo(b.createdAt ?? far));
}

// ---------- your own requests ----------

/// A request as the player who sent it sees it (users/{uid}/join_requests,
/// written by the server): which game, and where it stands.
class MyJoinRequest {
  final String bookingId, status, stadiumName, date, time, organizerName;
  final DateTime? startAt, createdAt;
  const MyJoinRequest({required this.bookingId, this.status = kReqPending, this.stadiumName = '', this.date = '',
    this.time = '', this.organizerName = '', this.startAt, this.createdAt});

  factory MyJoinRequest.fromMap(String bookingId, Map<String, dynamic> d) => MyJoinRequest(
    bookingId: bookingId, status: '${d['status'] ?? kReqPending}', stadiumName: '${d['stadiumName'] ?? ''}',
    date: '${d['date'] ?? ''}', time: '${d['time'] ?? ''}', organizerName: '${d['organizerName'] ?? ''}',
    startAt: _time(d['startAt']), createdAt: _time(d['createdAt']),
  );
}

/// "הבקשות שלי": requests for games that haven't started, not the ones you
/// took back. Waiting ones first, then by the game's time.
List<MyJoinRequest> myRequestsShown(Iterable<MyJoinRequest> all, DateTime now) {
  final out = [
    for (final r in all)
      if (r.status != kReqCancelled && r.startAt != null && r.startAt!.isAfter(now)) r,
  ];
  out.sort((a, b) {
    final wait = (a.status == kReqPending ? 0 : 1) - (b.status == kReqPending ? 0 : 1);
    return wait != 0 ? wait : a.startAt!.compareTo(b.startAt!);
  });
  return out;
}

/// Requests still waiting for an answer (the server allows 3).
int pendingCount(Iterable<MyJoinRequest> all, DateTime now) =>
    myRequestsShown(all, now).where((r) => r.status == kReqPending).length;

/// A request's state in a word or two.
String requestStatusLabel(String status) => switch (status) {
  kReqPending => tr('ממתין לאישור', 'Waiting for approval'),
  kReqApproved => tr('אושרת', 'Approved'),
  kReqDeclined => tr('לא אושר', 'Not approved'),
  kReqExpired => tr('המשחק נסגר', 'The game closed'),
  _ => tr('בוטל', 'Cancelled'),
};
