import 'package:firebase_auth/firebase_auth.dart';
import 'errors.dart';
import 'lang.dart';
import 'server_calls.dart' as server;

// ==================== JOINING A BOOKED GAME ====================
// One place for both ways in: a code typed in the Join tab, and a link
// (join_invite_screen.dart). The server puts the player in (functions/
// joins.js): a link needs its secret, a code is counted against guessing,
// and the rules let no phone add a player itself.

/// The name the game shows for the signed-in player.
String joinerName() {
  final u = FirebaseAuth.instance.currentUser;
  return u?.displayName ?? u?.email ?? '';
}

/// Puts the signed-in player in the game: by a link ([bookingId] + its
/// [token]) or a typed [code], with their [answer] to "coming?" when there
/// is one. Null when it worked (or they were in already), else what to
/// show. [joined] gets the id of the game they're in (a code may be for
/// another game than the link's). With [waitlist], a full game puts them
/// on its waiting list: [waiting] gets their place in line.
Future<String?> joinBooking({String? bookingId, String? token, String? code, String? answer, bool waitlist = false,
    void Function(String bookingId)? joined, void Function(int place)? waiting}) async {
  try {
    final r = await server.joinGameCall(bookingId: bookingId, token: token, code: code, answer: answer, waitlist: waitlist);
    if (r.bookingId.isNotEmpty) joined?.call(r.bookingId);
    if (r.status == 'waiting') waiting?.call(r.place);
    return null;
  } catch (e) {
    // A refusal or a connection problem says what it is; anything else is ours.
    if (e is ShownError || (e is FirebaseException && e.code != 'internal' && e.code != 'unknown')) return errorMessageFor(e);
    return tr('שגיאה בהצטרפות, נסה שוב', 'Could not join, please try again');
  }
}
