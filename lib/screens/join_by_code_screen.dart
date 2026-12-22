import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../games/games_logic.dart';
import '../services/auth_service.dart';
import '../services/booking_logic.dart';
import '../services/join_game.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/app_bars.dart';
import '../games/game_page.dart';
import '../home/match_room.dart';
import '../widgets/design/design.dart';

// ==================== JOIN BY CODE ====================
// The Join tab: type a booking's 4-digit code. A shared link opens
// JoinInviteScreen instead (no code to type).
class JoinByCodeScreen extends StatefulWidget {
  const JoinByCodeScreen({super.key});
  @override State<JoinByCodeScreen> createState() => _JoinByCodeScreenState();
}
class _JoinByCodeScreenState extends State<JoinByCodeScreen> {
  final _ctrl = TextEditingController();
  bool _loading=false; String _error='',_success='';
  Map<String,dynamic>? _booking; bool _joined=false;
  String get _myName => joinerName();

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

  Future<void> _join() async {
    if (!await requireAccount(context) || !mounted) return;
    setState(() { _loading=true; _error=''; });
    final err = await joinBooking(_booking!);
    if (!mounted) return;
    if (err != null) { setState(() { _error=err; _loading=false; }); return; }
    final p = List<String>.from((_booking!['players'] as List?) ?? const []);
    if (!p.contains(_myName)) p.add(_myName);
    setState(() { _booking = {..._booking!, 'players': p}; _success=tr('הצטרפת!',"You're in!"); _loading=false; _joined=true; });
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
