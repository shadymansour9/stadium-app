import '../services/booking_logic.dart' show bookingStart;
import '../services/lang.dart';
import 'attendance.dart';
import 'match_pitch.dart' show teamName;
import 'match_teams.dart';
import 'next_game.dart' show gameDayLabel;

// ==================== MATCH ROOM -> WHATSAPP (plain text) ====================
// Two messages any player can send to the group: who's coming, and (once two
// full teams are drawn) the lineup exactly as the room shows it. Names only:
// never a phone number or an email. No Flutter, no Firestore: tested in
// test/match_share_test.dart.

/// Right-to-left mark: a Hebrew line stays right to left in WhatsApp, also
/// when it starts with a number or a Latin name.
const String kRlm = '\u200F';
/// Left-to-right mark: the same for English, and around times in Hebrew.
const String kLrm = '\u200E';

/// A player's name as sent. An account without a name has its email as the
/// name: that (or anything that looks like a phone number) becomes "Player".
String shareName(String name) {
  final n = name.replaceAll(RegExp('[\u200E\u200F\u202A-\u202E\u2066-\u2069]'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (n.isEmpty || n.contains('@') || RegExp(r'\d').allMatches(n).length >= 6) return tr('שחקן', 'Player');
  return n;
}

/// "⚽ יום ד' · 23.12 · 20:00 - 21:30 · מגרש מרכזי · ארנה צפון". The time
/// stays left to right inside the Hebrew line.
String gameLine(Map<String, dynamic> b, {String venue = ''}) {
  final start = bookingStart(b);
  final date = '${b['date'] ?? ''}'.trim();
  final time = '${b['time'] ?? ''}'.trim();
  final court = '${b['stadiumName'] ?? ''}'.trim();
  final place = venue.trim();
  return '⚽ ${[
    if (start != null) gameDayLabel(start) else if (date.isNotEmpty) date,
    if (time.isNotEmpty) '$kLrm$time$kLrm',
    if (court.isNotEmpty) court,
    if (place.isNotEmpty && place != court) place,
  ].join(' · ')}';
}

/// Blocks separated by an empty line; each line starts with the mark of the
/// app's language. Links are left alone so WhatsApp still finds them.
String _message(List<List<String>> blocks) {
  final mark = isHebrew ? kRlm : kLrm;
  return [
    for (final block in blocks) block.map((l) => l.startsWith('http') ? l : '$mark$l').join('\n'),
  ].join('\n\n');
}

List<String> _numbered(List<String> names) => [for (final (i, n) in names.indexed) '${i + 1}. $n'];

/// Who waits, in order: past three full teams, then the waiting list of
/// the full game (not in the game yet).
List<String> _waitingNames(Map<String, dynamic> b, Lineup l, List<String> Function(List<String>) names) {
  final wait = bookingWaitNames(b);
  return [...names(l.waiting), for (final id in bookingWaitIds(b)) shareName(wait[id] ?? '')];
}

/// Who's coming: the game, then coming (numbered, in sign-up order, out of
/// the game's limit), maybe, waiting (in order: past three teams, then the
/// waiting list), no answer yet (players in the game who haven't answered,
/// in sign-up order) and not coming. Empty sections are left out. Ends with
/// the link to join and answer.
String attendanceText(Map<String, dynamic> b, {required String link, String venue = ''}) {
  final l = lineupOf(b);
  final roster = bookingRoster(b);
  List<String> names(List<String> ids) => [for (final id in ids) shareName(roster[id] ?? '')];
  // Past three full teams the screen shows the last ones as waiting.
  final placed = [for (final id in l.coming) if (!l.waiting.contains(id)) id];
  final max = bookingMaxPlayers(b);
  final waiting = _waitingNames(b, l, names);
  return _message([
    [gameLine(b, venue: venue)],
    if (placed.isNotEmpty) [tr('מגיעים (${placed.length}/$max)', 'Coming (${placed.length}/$max)'), ..._numbered(names(placed))],
    if (l.maybe.isNotEmpty) [tr('אולי', 'Maybe'), ...names(l.maybe)],
    if (waiting.isNotEmpty) [tr('בהמתנה', 'Waiting'), ..._numbered(waiting)],
    if (l.noAnswer.isNotEmpty) [tr('עוד לא ענו', 'No answer yet'), ...names(l.noAnswer)],
    if (l.out.isNotEmpty) [tr('לא מגיעים', 'Not coming'), ...names(l.out)],
    [tr('להצטרפות ולאישור הגעה:', 'Join and answer here:'), link],
  ]);
}

/// Two full teams of the chosen size are on the pitch (10 in fives, 12 in
/// sixes, 14 in sevens).
bool lineupReady(Lineup l) => l.drawn && l.a.length >= l.size && l.b.length >= l.size;

/// The teams exactly as the room shows them: A, B, C on the bench (plays the
/// winners), then who's waiting. Null until [lineupReady]; padel and tennis
/// ([racket]) have no lineup to send.
String? lineupText(Map<String, dynamic> b, {String venue = '', bool racket = false}) {
  if (racket) return null;
  final l = lineupOf(b);
  if (!lineupReady(l)) return null;
  final roster = bookingRoster(b);
  List<String> names(List<String> ids) => [for (final id in ids) shareName(roster[id] ?? '')];
  final size = switch (l.size) { 5 => tr('חמישיות', 'fives'), 6 => tr('שישיות', 'sixes'), _ => tr('שביעיות', 'sevens') };
  final waiting = _waitingNames(b, l, names);
  return _message([
    [gameLine(b, venue: venue), tr('הרכבים · $size', 'Teams · $size')],
    [teamName(kTeamA), ...names(l.a)],
    [teamName(kTeamB), ...names(l.b)],
    if (l.bench.isNotEmpty)
      ['${teamName(kTeamC)} · ${tr('על הספסל, עולה נגד המנצחת', 'on the bench, plays the winners')}', ...names(l.bench)],
    if (waiting.isNotEmpty) [tr('בהמתנה', 'Waiting'), ..._numbered(waiting)],
  ]);
}
