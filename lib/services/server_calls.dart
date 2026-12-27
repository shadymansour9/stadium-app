import 'package:cloud_functions/cloud_functions.dart';
import '../games/open_games.dart' show openProblemText;
import 'errors.dart';

// ==================== THE SERVER'S CALLABLES ====================
// functions/index.js, in europe-west1. Joining a game (by link or code) and
// everything around an open game goes through them: the rules let no phone
// add a player. A refusal comes back as failed-precondition with
// {reason, wait | until}; [Refusal] carries it, and its text is
// openProblemText() (the same words for every screen).

/// The server said no, and why.
class Refusal implements Exception, ShownError {
  final String reason;
  /// Minutes to wait ("tries").
  final int? wait;
  /// When requests open again ("banned").
  final DateTime? until;
  const Refusal(this.reason, {this.wait, this.until});

  @override
  String get shownText => openProblemText(reason, wait: wait, until: until);

  @override
  String toString() => 'Refusal($reason)';
}

/// What a call sends and gets; tests replace it.
typedef ServerCall = Future<Map<String, dynamic>> Function(String name, Map<String, Object?> data);

Future<Map<String, dynamic>> _call(String name, Map<String, Object?> data) async {
  try {
    final fn = FirebaseFunctions.instanceFor(region: 'europe-west1')
        .httpsCallable(name, options: HttpsCallableOptions(timeout: const Duration(seconds: 20)));
    final r = await fn.call<dynamic>(data);
    final out = r.data;
    return out is Map ? out.map((k, v) => MapEntry('$k', v)) : <String, dynamic>{};
  } on FirebaseFunctionsException catch (e) {
    if (e.code == 'failed-precondition') {
      final d = e.details is Map ? e.details as Map : const {};
      final until = (d['until'] as num?)?.toInt();
      throw Refusal('${d['reason'] ?? e.message ?? ''}',
        wait: (d['wait'] as num?)?.toInt(),
        until: until == null ? null : DateTime.fromMillisecondsSinceEpoch(until));
    }
    rethrow;
  }
}

ServerCall callServer = _call;

// ---------- the organizer ----------

/// Opens the game (or changes how many are missing and the note), or closes it.
Future<void> setOpenGame(String bookingId, {required bool on, int? missing, String? note}) =>
    callServer('setOpenGame', {'bookingId': bookingId, 'on': on, if (missing != null) 'missing': missing, if (note != null) 'note': note});

/// Yes or no to a player who asked to join. A full game refuses with
/// Refusal('full'): then [approveToWaitlist].
Future<void> answerRequest(String bookingId, String uid, {required bool approve}) =>
    callServer('answerRequest', {'bookingId': bookingId, 'uid': uid, 'approve': approve});

/// Yes to a player who asked to join a full game: they go on its waiting
/// list. Returns their place in line.
Future<int> approveToWaitlist(String bookingId, String uid) async =>
    ((await callServer('answerRequest', {'bookingId': bookingId, 'uid': uid, 'approve': true, 'waitlist': true}))['place'] as num?)
        ?.toInt() ?? 0;

/// Takes a player out of the game; they can't come back in to it.
Future<void> removePlayer(String bookingId, String uid) =>
    callServer('removePlayer', {'bookingId': bookingId, 'uid': uid});

/// After the game: [uid] didn't come ([missed]), or take the mark back.
Future<void> markNoShow(String bookingId, String uid, {required bool missed}) =>
    callServer('markNoShow', {'bookingId': bookingId, 'uid': uid, 'missed': missed});

/// A new secret for the game's link: links sent before stop letting anyone in.
Future<String> newJoinLink(String bookingId) async =>
    '${(await callServer('newJoinLink', {'bookingId': bookingId}))['token'] ?? ''}';

// ---------- joining ----------

/// Puts the signed-in player in a game: by a link ([bookingId] + [token]) or
/// a 4-digit [code], with their [answer] to "coming?" when there is one. A
/// full game refuses with Refusal('full'); with [waitlist] it puts them on
/// its waiting list instead (status 'waiting', [place] in line). Returns
/// the booking's id and what happened ('joined', 'in' or 'waiting').
Future<({String bookingId, String status, int place})> joinGameCall({String? bookingId, String? token, String? code,
    String? answer, bool waitlist = false}) async {
  final r = await callServer('joinGame', {
    if (code != null && code.isNotEmpty) 'code': code else ...{'bookingId': bookingId, 'token': token ?? ''},
    if (answer != null) 'answer': answer,
    if (waitlist) 'waitlist': true,
  });
  return (bookingId: '${r['bookingId'] ?? bookingId ?? ''}', status: '${r['status'] ?? ''}', place: (r['place'] as num?)?.toInt() ?? 0);
}

// ---------- the waiting list ----------

/// A player in the game who said "not coming" waits for a spot to come
/// back: status 'waiting' (with [place]), or 'room' (a spot is free:
/// answer instead) or 'in'.
Future<({String status, int place})> joinWaitlist(String bookingId) async {
  final r = await callServer('joinWaitlist', {'bookingId': bookingId});
  return (status: '${r['status'] ?? ''}', place: (r['place'] as num?)?.toInt() ?? 0);
}

/// Stops waiting for a spot in the game.
Future<void> leaveWaitlist(String bookingId) => callServer('leaveWaitlist', {'bookingId': bookingId});

/// The game a code is for (its public copy, with 'id' and 'inGame').
Future<Map<String, dynamic>> previewByCode(String code) => callServer('previewByCode', {'code': code});

// ---------- asking to join an open game ----------

Future<void> requestToJoin(String bookingId, {required String message, required bool sharePhone}) =>
    callServer('requestToJoin', {'bookingId': bookingId, 'message': message, 'sharePhone': sharePhone});

Future<void> cancelRequest(String bookingId) => callServer('cancelRequest', {'bookingId': bookingId});

// ---------- the app's owner ----------

/// A report on a player: handled, and with [suspend] the player can't ask to
/// join open games for 30 days (their waiting requests are cancelled).
/// Returns whether they were suspended.
Future<bool> handleReport(String reportId, {required bool suspend}) async =>
    (await callServer('handleReport', {'reportId': reportId, 'suspend': suspend}))['suspended'] == true;

// ---------- deleting the account ----------

/// Before the account is deleted: the requests it sent (messages, shared
/// phones), its own list, the players it blocked and its name on reports.
/// Only the server can erase them.
Future<void> forgetOpenGames() => callServer('forgetOpenGames', const {});
