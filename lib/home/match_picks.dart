import 'dart:async';
import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import '../services/lang.dart';
import 'match_teams.dart';

// ==================== PLAY WITH A FRIEND ====================
// Each player who said "coming" may pick one friend from the coming list,
// until the draw: bookings/{id}/picks/{uid} = {with, at}, read only by that
// player. With picking on, the organizer's draw runs on the server
// (functions/teams.js), the only place that sees all the picks: pairs who
// picked each other play in the same team, a one-sided pick where its team
// has room, the rest at random. The organizer sees only pairCount. With
// picking off (bookings/{id}.pairsOff) the phone draws, as before.

/// Picking is on for this game (the default).
bool picksOn(Map<String, dynamic> b) => b['pairsOff'] != true;

/// Pairs who picked each other, as the server counted them.
int pairCountOf(Map<String, dynamic> b) => math.max(0, (b['pairCount'] as num?)?.toInt() ?? 0);

/// Your pick as it counts now: a friend who is coming, while you are. Anything
/// else is ignored here too (the server deletes it).
String? livePick(Lineup l, String uid, String? pick) =>
    pick != null && pick != uid && l.coming.contains(uid) && l.coming.contains(pick) ? pick : null;

/// [uid] can pick (or change their pick) now: picking on, coming, the teams
/// not drawn, the game not over, someone else coming to pick.
bool canPick(Map<String, dynamic> b, Lineup l, String uid, {required bool over}) =>
    picksOn(b) && !over && !l.drawn && l.coming.contains(uid) && l.coming.any((id) => id != uid);

/// Who [uid] can pick: everyone else coming, in sign-up order.
List<String> pickable(Lineup l, String uid) => [for (final id in l.coming) if (id != uid) id];

/// The organizer's line under "players can pick a friend".
String pairsLine(Map<String, dynamic> b) {
  if (!picksOn(b)) return tr('ההגרלה אקראית לגמרי', 'The draw is fully random');
  final n = pairCountOf(b);
  if (n == 0) {
    return tr('מי שמגיע יכול לבחור עם מי לשחק. רק הוא רואה את הבחירה.',
        'Players coming can pick who to play with. Only they see it.');
  }
  return n == 1
      ? tr('זוג אחד ביקש לשחק יחד · ההגרלה תשאיר אותם יחד', 'One pair asked to play together · the draw keeps them together')
      : tr('$n זוגות ביקשו לשחק יחד · ההגרלה תשאיר אותם יחד', '$n pairs asked to play together · the draw keeps them together');
}

// ---------- Firestore ----------

/// How long the room waits for the server's draw.
const kDrawWait = Duration(seconds: 20);

/// The server didn't draw: no answer in time, or nothing to draw.
class DrawFailed implements Exception {
  const DrawFailed();
  @override
  String toString() => tr('ההגרלה לא הושלמה, נסה שוב', "The draw didn't finish. Try again.");
}

String _requestId() {
  final r = math.Random.secure();
  const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
  return [for (var i = 0; i < 16; i++) chars[r.nextInt(chars.length)]].join();
}

String? _requestOf(Map<String, dynamic>? b) {
  final r = b?['drawRequest'];
  return r is Map ? r['id'] as String? : null;
}

/// The server handled request [id] in booking [b] (null: deleted) and drew:
/// teams and a drawnAt other than [drawnBefore].
bool drewFor(Map<String, dynamic>? b, String id, Object? drawnBefore) =>
    b != null && _requestOf(b) != id && savedTeams(b).isNotEmpty && b['drawnAt'] != null && b['drawnAt'] != drawnBefore;

/// The waiting part of [requestDraw], without Firestore. [ask] writes request
/// [id]; [updates] is the booking as the server has it (null: deleted), from
/// after the write; [takeBack] removes the request if it's still [id]. Done
/// when no request is left (ours, or one that replaced it): drawn, or
/// [DrawFailed]. No answer within [wait]: the request is taken back and
/// [DrawFailed].
Future<void> drawAndWait({required String id, required Future<void> Function() ask,
    required Stream<Map<String, dynamic>?> Function() updates, required Future<void> Function() takeBack,
    Object? drawnBefore, Duration wait = kDrawWait}) async {
  Future<void> run() async {
    await ask();
    final b = await updates().firstWhere((b) => _requestOf(b) == null);
    if (!drewFor(b, id, drawnBefore)) throw const DrawFailed();
  }
  try {
    await run().timeout(wait);
  } on TimeoutException {
    try {
      await takeBack();
    } catch (_) {}
    throw const DrawFailed();
  }
}

/// Asks the server to draw with the picks and waits until it did: teams and
/// a new drawnAt (the lineup push), the request taken off. [drawnBefore]: the
/// booking's drawnAt before asking. Throws [DrawFailed] when the server
/// didn't draw, or after [wait]; then the request is taken back, so it can't
/// draw later by surprise.
Future<void> requestDraw(DocumentReference<Map<String, dynamic>> ref,
    {required int teamSize, required bool racket, Object? drawnBefore, Duration wait = kDrawWait}) {
  final id = _requestId();
  return drawAndWait(
    id: id,
    drawnBefore: drawnBefore,
    wait: wait,
    ask: () => ref.update({'drawRequest': {'id': id, 'teamSize': teamSize, 'racket': racket, 'at': FieldValue.serverTimestamp()}}),
    updates: () => ref.snapshots().where((s) => !s.metadata.hasPendingWrites).map((s) => s.data()),
    takeBack: () => FirebaseFirestore.instance.runTransaction((tx) async {
      final s = await tx.get(ref);
      if (_requestOf(s.data()) == id) tx.update(ref, {'drawRequest': FieldValue.delete()});
    }),
  );
}

DocumentReference<Map<String, dynamic>> _pickRef(DocumentReference<Map<String, dynamic>> booking, String uid) =>
    booking.collection('picks').doc(uid);

/// Your pick, as saved (only you can read it). Null: none, or it can't be read.
Stream<String?> pickStream(DocumentReference<Map<String, dynamic>> booking, String uid) =>
    _pickRef(booking, uid).snapshots().map((s) {
      final w = s.data()?['with'];
      return w is String ? w : null;
    });

/// Saves your pick; null clears it.
Future<void> savePick(DocumentReference<Map<String, dynamic>> booking, String uid, String? friend) => friend == null
    ? _pickRef(booking, uid).delete()
    : _pickRef(booking, uid).set({'with': friend, 'at': FieldValue.serverTimestamp()});
