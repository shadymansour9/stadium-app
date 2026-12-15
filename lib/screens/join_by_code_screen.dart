import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../games/games_logic.dart';
import '../theme/colors.dart';
import '../services/auth_service.dart';
import '../services/booking_logic.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/app_bars.dart';
import '../games/game_page.dart';
import '../home/match_room.dart';

// ==================== JOIN BY CODE ====================
class JoinByCodeScreen extends StatefulWidget {
  /// Set when opened from a shared link; the booking loads without typing.
  final String? bookingId;
  const JoinByCodeScreen({super.key, this.bookingId});
  @override State<JoinByCodeScreen> createState() => _JoinByCodeScreenState();
}
class _JoinByCodeScreenState extends State<JoinByCodeScreen> {
  final _ctrl = TextEditingController();
  bool _loading=false; String _error='',_success='';
  Map<String,dynamic>? _booking; bool _joined=false;
  String get _myName => FirebaseAuth.instance.currentUser?.displayName ?? FirebaseAuth.instance.currentUser?.email ?? '';

  @override
  void initState() {
    super.initState();
    if (widget.bookingId != null) _loadFromLink(widget.bookingId!);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _show(String id, Map<String, dynamic> data) {
    final booking = {'id': id, ...data};
    _ctrl.text = (data['bookingCode'] ?? '').toString();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    setState(() { _booking=booking; _joined=uid != null && ((data['playerIds'] as List?)??[]).contains(uid); _loading=false; });
  }

  Future<void> _loadFromLink(String id) async {
    setState(() { _loading=true; _error=''; });
    try {
      final d = await FirebaseFirestore.instance.collection('booking_slots').doc(id).get();
      if (!mounted) return;
      if (!d.exists || !bookingDateIsUpcoming(d.data()?['date'] as String?, DateTime.now())) {
        setState(() { _error=tr('ההזמנה הזו בוטלה או שכבר הסתיימה','This booking was cancelled or has ended.'); _loading=false; });
        return;
      }
      _show(d.id, d.data()!);
    } catch (_) {
      if (mounted) setState(() { _error=tr('לא הצלחנו לפתוח את הקישור, נסה שוב','Could not open the link, please try again.'); _loading=false; });
    }
  }

  Future<void> _find() async {
    final typed = _ctrl.text.trim().toUpperCase();
    if (kPlayerGamesOn && isGameCode(typed)) {
      navigateTo(context, GameScreen(code: typed));
      return;
    }
    setState(() { _loading=true; _error=''; _booking=null; _success=''; });
    final s = await FirebaseFirestore.instance.collection('booking_slots').where('bookingCode', isEqualTo: _ctrl.text.trim()).get();
    // Four-digit codes come back around, so a code may also match old bookings.
    final now = DateTime.now();
    final upcoming = s.docs.where((d) => bookingDateIsUpcoming(d.data()['date'] as String?, now)).toList();
    if (upcoming.isEmpty) { setState(() { _error=tr('קוד לא תקין','Invalid code.'); _loading=false; }); return; }
    _show(upcoming.first.id, upcoming.first.data());
  }

  /// Padel/tennis join: read-check-write in one transaction so two players
  /// can never take the last spot at the same time.
  /// Returns null on success, or an error message.
  Future<String?> _joinCapped() async {
    final ref = FirebaseFirestore.instance.collection('bookings').doc(_booking!['id']);
    final cap = (_booking!['maxPlayers'] as num).toInt();
    if (((_booking!['playerIds'] as List?) ?? const []).length >= cap) {
      return tr('ההזמנה מלאה ($cap/$cap)', 'Booking full ($cap/$cap)');
    }
    try {
      await ref.update({
        'players': FieldValue.arrayUnion([_myName]),
        'playerIds': FieldValue.arrayUnion([FirebaseAuth.instance.currentUser?.uid ?? '']),
        'roster.${FirebaseAuth.instance.currentUser?.uid ?? ''}': _myName,
      });
      return null;
    } on FirebaseException catch (e) {
      // The rules refuse a join past the cap (someone took the last spot).
      if (e.code == 'permission-denied') return tr('ההזמנה מלאה ($cap/$cap)', 'Booking full ($cap/$cap)');
      return tr('שגיאה בהצטרפות, נסה שוב', 'Could not join, please try again');
    } catch (_) {
      return tr('שגיאה בהצטרפות, נסה שוב', 'Could not join, please try again');
    }
  }

  Future<void> _join() async {
    if (!await requireAccount(context) || !mounted) return;
    if (_booking!['maxPlayers'] != null) {
      setState(() { _loading=true; _error=''; });
      final err = await _joinCapped();
      if (err != null) { setState(() { _error=err; _loading=false; }); return; }
      final user = FirebaseAuth.instance.currentUser;
      try {
        await FirebaseFirestore.instance.collection('notifications').add({
          'userId': user?.uid,
          'title': tr('הצטרפת למשחק!','You joined a game!'),
          'body': tr('הצטרפת ל-${_booking!['stadiumName']} ב-${_booking!['day']} ${_booking!['date']} • ${_booking!['time']}', 'You joined ${_booking!['stadiumName']} on ${_booking!['day']} ${_booking!['date']} • ${_booking!['time']}'),
          'read': false, 'createdAt': DateTime.now().toIso8601String(),
        });
        await FirebaseFirestore.instance.collection('notifications').add({
          'userId': _booking!['userId'],
          'title': tr('שחקן חדש הצטרף!','New player joined!'),
          'body': tr('$_myName הצטרף למשחק שלך ב-${_booking!['stadiumName']}', '$_myName joined your game at ${_booking!['stadiumName']}'),
          'read': false, 'createdAt': DateTime.now().toIso8601String(),
        });
      } catch (_) {/* non-critical */}
      final p = List<String>.from((_booking!['players'] as List?) ?? const []);
      if (!p.contains(_myName)) p.add(_myName);
      setState(() { _booking = {..._booking!, 'players': p}; _success=tr('הצטרפת!',"You're in!"); _loading=false; _joined=true; });
      return;
    }
    // Football (unchanged).
    final p=(_booking!['players'] as List?)??[];
    if (p.length>=15) { setState(() { _error=tr('הקבוצה מלאה (15/15)','Team full (15/15)'); }); return; }
    setState(() { _loading=true; });
    await FirebaseFirestore.instance.collection('bookings').doc(_booking!['id']).update({
      'players': FieldValue.arrayUnion([_myName]),
      'playerIds': FieldValue.arrayUnion([FirebaseAuth.instance.currentUser?.uid ?? '']),
      'roster.${FirebaseAuth.instance.currentUser?.uid ?? ''}': _myName,
    });
    final user = FirebaseAuth.instance.currentUser;
    await FirebaseFirestore.instance.collection('notifications').add({
      'userId': user?.uid,
      'title': tr('הצטרפת למשחק!','You joined a game!'),
      'body': tr('הצטרפת ל-${_booking!['stadiumName']} ב-${_booking!['day']} ${_booking!['date']} • ${_booking!['time']}', 'You joined ${_booking!['stadiumName']} on ${_booking!['day']} ${_booking!['date']} • ${_booking!['time']}'),
      'read': false, 'createdAt': DateTime.now().toIso8601String(),
    });
    await FirebaseFirestore.instance.collection('notifications').add({
      'userId': _booking!['userId'],
      'title': tr('שחקן חדש הצטרף!','New player joined!'),
      'body': tr('$_myName הצטרף למשחק שלך ב-${_booking!['stadiumName']}', '$_myName joined your game at ${_booking!['stadiumName']}'),
      'read': false, 'createdAt': DateTime.now().toIso8601String(),
    });
    setState(() { _success=tr('הצטרפת!',"You're in!"); _loading=false; _joined=true; });
  }

  Future<void> _leave() async {
    setState(() { _loading=true; });
    await FirebaseFirestore.instance.collection('bookings').doc(_booking!['id']).update({
      'players': FieldValue.arrayRemove([_myName]),
      'playerIds': FieldValue.arrayRemove([FirebaseAuth.instance.currentUser?.uid ?? '']),
      'roster.${FirebaseAuth.instance.currentUser?.uid ?? ''}': FieldValue.delete(),
      'attending.${FirebaseAuth.instance.currentUser?.uid ?? ''}': FieldValue.delete(),
    });
    setState(() { _success=tr('הוסרת מההזמנה ✓','Removed ✓'); _loading=false; _joined=false; _booking=null; });
  }

  @override
  Widget build(BuildContext context) => Scaffold(backgroundColor: bgColor, appBar: PlayerAppBar(title: tr('הצטרף למשחק','JOIN GAME')),
    body: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(32), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 400), child: Column(children: [
      Icon(Icons.group_add_outlined, color: accentGreen, size: 56), const SizedBox(height: 16),
      if (_myName.trim().isNotEmpty)
      Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8), decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(8), border: Border.all(color: accentGreen.withValues(alpha: 0.3))),
        child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.person_outline, color: accentGreen, size: 16), const SizedBox(width: 6), Text('${tr('מצטרף כ','Joining as')}: $_myName', style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold, fontSize: 13))])),
      const SizedBox(height: 28),
      Text(tr('הכנס את הקוד שקיבלת מחבר','ENTER THE CODE A FRIEND SENT YOU'), style: TextStyle(color: textSecondary, fontSize: 11, letterSpacing: isHebrew ? 0 : 3)), const SizedBox(height: 4),
      if (kPlayerGamesOn) Text(tr('קוד הזמנה (4 ספרות) או קוד משחק (6 ספרות)', 'A booking code (4 digits) or a game code (6 digits)'), style: TextStyle(color: textTertiary, fontSize: 11)),
      const SizedBox(height: 12),
      // 4 digits: a booking; 6 digits: a game players organized.
      TextField(controller: _ctrl, textAlign: TextAlign.center, style: TextStyle(color: accentGreen, fontSize: 32, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 8),
        keyboardType: TextInputType.number, maxLength: kPlayerGamesOn ? 6 : 4,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(hintText: '0000', hintStyle: TextStyle(color: mutedIcon, fontSize: 32, letterSpacing: 12), filled: true, fillColor: cardColor, counterText: '',
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: borderColor)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: borderColor)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: accentGreen, width: 1.5)))),
      const SizedBox(height: 16),
      if (_error.isNotEmpty) errBox(_error),
      if (_success.isNotEmpty) Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)), child: Text(_success, style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold))),
      if (_booking==null&&_success.isEmpty) ...[
        const SizedBox(height: 16),
        SizedBox(width: double.infinity, height: 52, child: ElevatedButton(onPressed: _loading?null:_find,
          style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor, iconColor: bgColor, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
          child: _loading?SizedBox(width:20,height:20,child:CircularProgressIndicator(color:bgColor,strokeWidth:2)):Text(tr('חפש הזמנה','FIND BOOKING'), style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 2)))),
      ],
      if (_booking!=null) ...[
        const SizedBox(height: 20),
        Container(width: double.infinity, padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(14), border: Border.all(color: accentGreen.withValues(alpha: 0.3))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_booking!['stadiumName']??'', style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900, fontSize: 16)),
            const SizedBox(height: 4),
            Text('${_booking!['day']} ${_booking!['date']} • ${_booking!['time']}', style: TextStyle(color: textSecondary, fontSize: 13)),
            Text('${tr('מארגן','Organizer')}: ${_booking!['userName']??''}', style: TextStyle(color: textSecondary, fontSize: 12)),
            const SizedBox(height: 8),
            Semantics(identifier: 'join_players_count', container: true, child: Text('${tr('שחקנים','Players')}: ${(_booking!['players'] as List?)?.length??0}/${_booking!['maxPlayers'] ?? 15}', style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold))),
          ])),
        const SizedBox(height: 14),
        if (_success.isEmpty) ...[
          if (!_joined) SizedBox(width: double.infinity, height: 52, child: ElevatedButton(onPressed: _loading?null:_join,
            style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor, iconColor: bgColor, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
            child: Text(tr('הצטרף לקבוצה','JOIN TEAM'), style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 2)))),
          if (_joined) ...[
            Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(10), border: Border.all(color: accentGreen.withValues(alpha: 0.3))),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(Icons.check_circle_outline, color: accentGreen), const SizedBox(width: 8), Text(tr('אתה בתוך המשחק',"You're in this game"), style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold))])),
            const SizedBox(height: 10),
            SizedBox(width: double.infinity, height: 46, child: TextButton(onPressed: _loading?null:_leave,
              style: TextButton.styleFrom(backgroundColor: Colors.red.withValues(alpha: 0.08), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: Colors.red.withValues(alpha: 0.3)))),
              child: Text(tr('עזוב משחק','LEAVE GAME'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w900)))),
          ],
        ],
        // In the game: who's coming, teams and the MVP live in the room.
        if (_joined && _booking != null) ...[
          const SizedBox(height: 10),
          Semantics(identifier: 'join_open_room', button: true, container: true, child: SizedBox(width: double.infinity, height: 50, child: ElevatedButton.icon(
            onPressed: () => navigateTo(context, MatchRoomScreen(bookingId: _booking!['id'] as String)),
            icon: const Icon(Icons.groups_rounded),
            label: Text(tr('לחדר המשחק: מי מגיע וקבוצות', "Match room: who's coming, teams"), style: const TextStyle(fontWeight: FontWeight.w900)),
            style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: onAccent, iconColor: onAccent,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
          ))),
        ],
      ],
    ])))),
  );
}
