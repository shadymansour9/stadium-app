import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../games/games_logic.dart';
import '../services/auth_service.dart';
import '../services/booking_logic.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/app_bars.dart';
import '../games/game_page.dart';
import '../home/match_room.dart';
import '../widgets/design/design.dart';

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
    setState(() { _success=tr('יצאת מהמשחק','You left the game'); _loading=false; _joined=false; _booking=null; });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final b = _booking;
    return Scaffold(
      appBar: PlayerAppBar(title: tr('הצטרפות למשחק', 'Join a game'), maxWidth: 480),
      body: PageList(maxWidth: 480, children: [
        Text(tr('הכנס את הקוד שקיבלת מחבר', 'Enter the code a friend sent you'),
          style: t.h1, textAlign: TextAlign.center),
        if (kPlayerGamesOn) Text(tr('קוד הזמנה (4 ספרות) או קוד משחק (6 ספרות)', 'A booking code (4 digits) or a game code (6 digits)'),
          style: t.label, textAlign: TextAlign.center),
        if (_myName.trim().isNotEmpty) ...[
          const SizedBox(height: AppSpace.s4),
          Text('${tr('מצטרף כ', 'Joining as')}: $_myName', style: t.label, textAlign: TextAlign.center),
        ],
        const SizedBox(height: AppSpace.s24),
        // 4 digits: a booking; 6 digits: a game players organized.
        TextField(controller: _ctrl, textAlign: TextAlign.center,
          style: t.display.tabular.copyWith(letterSpacing: AppSpace.s8),
          keyboardType: TextInputType.number, maxLength: kPlayerGamesOn ? 6 : 4,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          textDirection: TextDirection.ltr,
          onSubmitted: (_) { if (!_loading) _find(); },
          decoration: InputDecoration(hintText: '0000', counterText: '',
            hintStyle: t.display.tabular.copyWith(letterSpacing: AppSpace.s8, color: c.textDisabled))),
        const SizedBox(height: AppSpace.s16),
        if (_error.isNotEmpty) ...[
          AppNotice(tone: StatusTone.danger, icon: Icons.error_outline_rounded, text: _error),
          const SizedBox(height: AppSpace.s16),
        ],
        if (_success.isNotEmpty) ...[
          AppNotice(tone: StatusTone.accent, icon: Icons.check_circle_outline_rounded, text: _success),
          const SizedBox(height: AppSpace.s16),
        ],
        if (b == null && _success.isEmpty)
          PrimaryButton(label: tr('חפש הזמנה', 'Find the booking'), loading: _loading, onPressed: _find),
        if (b != null) ...[
          StadiumCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text((b['stadiumName'] as String?) ?? '', style: t.h2),
            const SizedBox(height: AppSpace.s4),
            Text('${b['day']} ${b['date']} · \u2066${b['time']}\u2069', style: t.body.tabular),
            Text('${tr('מארגן', 'Organizer')}: ${b['userName'] ?? ''}', style: t.label),
            const SizedBox(height: AppSpace.s12),
            Semantics(identifier: 'join_players_count', container: true,
              child: Text('${tr('שחקנים', 'Players')}: ${(b['players'] as List?)?.length ?? 0}/${b['maxPlayers'] ?? 15}',
                style: t.bodyStrong.tabular)),
          ])),
          const SizedBox(height: AppSpace.s16),
          if (_success.isEmpty && !_joined)
            PrimaryButton(label: tr('הצטרף למשחק', 'Join the game'), loading: _loading, onPressed: _join),
          if (_success.isEmpty && _joined) ...[
            AppNotice(tone: StatusTone.accent, icon: Icons.check_circle_outline_rounded,
              text: tr('אתה כבר במשחק הזה', "You're in this game")),
            const SizedBox(height: AppSpace.s16),
          ],
          // In the game: who's coming, teams and the MVP live in the room.
          if (_joined) PrimaryButton(
            label: tr('לחדר המשחק', 'Match room'),
            icon: Icons.groups_rounded,
            onPressed: () => navigateTo(context, MatchRoomScreen(bookingId: b['id'] as String)),
            semanticsId: 'join_open_room',
          ),
          if (_success.isEmpty && _joined) ...[
            const SizedBox(height: AppSpace.item),
            DangerButton(label: tr('עזוב משחק', 'Leave the game'), onPressed: _loading ? null : _leave),
          ],
        ],
      ]),
    );
  }
}
