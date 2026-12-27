import 'package:flutter/material.dart';
import '../home/attendance.dart' show kAttendMaybe;
import 'join_invite_screen.dart';
import 'match_preview_screen.dart';

// ==================== INVITE PREVIEW (debug builds only) ====================
// #/design-preview/invite: the invite a link opens, for a signed-in player
// who isn't in the game yet. Answering opens the room preview with the
// confirmation on top. #/design-preview/invite-full: a full game, the
// waiting list instead. Nothing here reads or writes Firestore.

/// The game's public copy (booking_slots: first names only), from the room
/// preview's sample ([full]: the full game of the waiting-list previews).
Map<String, dynamic> sampleInvite(DateTime now, {bool full = false}) {
  final b = full ? sampleWaitlist(now) : sampleBeforeJoin(now);
  String first(Object? n) => '$n'.trim().split(RegExp(r'\s+')).first;
  return {
    'id': 'preview', 'stadiumId': '', 'stadiumName': b['stadiumName'], 'day': '', 'date': b['date'], 'time': b['time'],
    'bookingCode': b['bookingCode'], 'userId': b['userId'],
    'userName': first((b['roster'] as Map)[b['userId']]),
    'players': [for (final n in b['players'] as List) first(n)],
    'playerIds': b['playerIds'], 'maxPlayers': b['maxPlayers'],
    if (full) ...{'listed': 18, 'waitIds': b['waitIds']},
  };
}

class PreviewInvite extends InviteBackend {
  final bool full;
  const PreviewInvite({this.full = false});
  @override String? get uid => kJoinedId;
  @override bool get member => true;
  @override Future<Map<String, dynamic>?> load(String id) async => sampleInvite(DateTime.now(), full: full);
  @override Future<String?> wait(Map<String, dynamic> b, {String token = '', String code = '',
      void Function(String bookingId)? joined, void Function(int place)? waiting}) async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    return null;
  }
  @override Future<String?> join(Map<String, dynamic> b, String answer, {String token = '', String code = '',
      void Function(String bookingId)? joined}) async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    return null;
  }
  @override Future<bool> account(BuildContext context) async => true;
  @override Widget room(String bookingId, {String? joinedAs, String focus = ''}) =>
      MatchPreviewScreen(variant: joinedAs == kWait ? 'match-waitlist-me' : joinedAs == kAttendMaybe ? 'match-joined-maybe' : 'match-joined');
  @override Widget signIn() => const SizedBox.shrink();
}
