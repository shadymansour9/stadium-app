import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'lang.dart';

// ==================== JOINING A BOOKED GAME ====================
// One place for both ways in: a code typed in the Join tab, and a link
// (join_invite_screen.dart). [b] is the booking's public copy
// (booking_slots) with its id.

/// The name the game shows for the signed-in player.
String joinerName() {
  final u = FirebaseAuth.instance.currentUser;
  return u?.displayName ?? u?.email ?? '';
}

/// Puts the signed-in player in the game, with their [answer] to "coming?"
/// (yes / maybe) when there is one, and tells them and the organizer.
/// Null when it worked, else what to show.
Future<String?> joinBooking(Map<String, dynamic> b, {String? answer}) async {
  final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
  final name = joinerName();
  final ref = FirebaseFirestore.instance.collection('bookings').doc(b['id'] as String);
  final couldNot = tr('שגיאה בהצטרפות, נסה שוב', 'Could not join, please try again');
  final update = <String, Object>{
    'players': FieldValue.arrayUnion([name]),
    'playerIds': FieldValue.arrayUnion([uid]),
    'roster.$uid': name,
    if (answer != null) 'attending.$uid': answer,
  };
  if (b['maxPlayers'] != null) {
    // A limit on the booking (padel, tennis and every newer booking): the
    // rules refuse a join past it, also when two take the last spot at once.
    final cap = (b['maxPlayers'] as num).toInt();
    final full = tr('ההזמנה מלאה ($cap/$cap)', 'Booking full ($cap/$cap)');
    if (((b['playerIds'] as List?) ?? const []).length >= cap) return full;
    try {
      await ref.update(update);
    } on FirebaseException catch (e) {
      return e.code == 'permission-denied' ? full : couldNot;
    } catch (_) {
      return couldNot;
    }
  } else {
    // Older football bookings without a limit: 15.
    if (((b['players'] as List?) ?? const []).length >= 15) return tr('הקבוצה מלאה (15/15)', 'Team full (15/15)');
    try {
      await ref.update(update);
    } catch (_) {
      return couldNot;
    }
  }
  try {
    final notes = FirebaseFirestore.instance.collection('notifications');
    await notes.add({
      'userId': uid,
      'title': tr('הצטרפת למשחק!', 'You joined a game!'),
      'body': tr('הצטרפת ל-${b['stadiumName']} ב-${b['day']} ${b['date']} • ${b['time']}', 'You joined ${b['stadiumName']} on ${b['day']} ${b['date']} • ${b['time']}'),
      'read': false, 'createdAt': DateTime.now().toIso8601String(),
    });
    await notes.add({
      'userId': b['userId'],
      'title': tr('שחקן חדש הצטרף!', 'New player joined!'),
      'body': tr('$name הצטרף למשחק שלך ב-${b['stadiumName']}', '$name joined your game at ${b['stadiumName']}'),
      'read': false, 'createdAt': DateTime.now().toIso8601String(),
    });
  } catch (_) {/* the player is in; the notes are a bonus */}
  return null;
}
