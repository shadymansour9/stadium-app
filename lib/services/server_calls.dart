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

/// Yes or no to a player who asked to join.
Future<void> answerRequest(String bookingId, String uid, {required bool approve}) =>
    callServer('answerRequest', {'bookingId': bookingId, 'uid': uid, 'approve': approve});

/// Takes a player out of the game; they can't come back in to it.
Future<void> removePlayer(String bookingId, String uid) =>
    callServer('removePlayer', {'bookingId': bookingId, 'uid': uid});

/// After the game: [uid] didn't come ([missed]), or take the mark back.
Future<void> markNoShow(String bookingId, String uid, {required bool missed}) =>
    callServer('markNoShow', {'bookingId': bookingId, 'uid': uid, 'missed': missed});

/// A new secret for the game's link: links sent before stop letting anyone in.
Future<String> newJoinLink(String bookingId) async =>
    '${(await callServer('newJoinLink', {'bookingId': bookingId}))['token'] ?? ''}';
