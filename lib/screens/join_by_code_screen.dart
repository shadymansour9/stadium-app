import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../games/games_logic.dart';
import '../services/auth_service.dart';
import '../services/errors.dart';
import '../services/join_game.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../services/server_calls.dart' as server;
import '../widgets/app_bars.dart';
import '../games/game_page.dart';
import '../games/discover_screen.dart';
import '../games/open_games.dart' show openProblemText;
import '../home/attendance.dart' show kWaitMax;
import '../home/match_room.dart';
import '../widgets/booking_widgets.dart' show notBookedBadge;
import '../widgets/design/design.dart';
import 'join_invite_screen.dart' show inviteCount, inviteFull, inviteLimit, inviteWaitIds;

// ==================== JOIN BY CODE ====================
// The Join tab: type a booking's 4-digit code. A shared link opens
// JoinInviteScreen instead (no code to type). A full game offers its
// waiting list.
class JoinByCodeScreen extends StatefulWidget {
  /// For the design preview; the app uses Firestore.
  final DiscoverBackend? discover;
  const JoinByCodeScreen({super.key, this.discover});
  @override State<JoinByCodeScreen> createState() => _JoinByCodeScreenState();
}
class _JoinByCodeScreenState extends State<JoinByCodeScreen> {
  final _ctrl = TextEditingController();
  bool _loading=false; String _error='',_success='';
  Map<String,dynamic>? _booking; bool _joined=false;
  /// On the game's waiting list: the place in line (0: not waiting).
  int _waitPlace = 0;
  String get _myName => joinerName();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _show(Map<String, dynamic> data) {
    // In the game already (even past three teams): "you're in", not the waiting list's notice.
    setState(() { _booking=data; _joined=data['inGame'] == true;
      _waitPlace=_joined ? 0 : (data['waitPlace'] as num?)?.toInt() ?? 0; _loading=false; });
  }

  Future<void> _find() async {
    final typed = _ctrl.text.trim().toUpperCase();
    if (kPlayerGamesOn && isGameCode(typed)) {
      navigateTo(context, GameScreen(code: typed));
      return;
    }
    if (typed.length != 4) { setState(() => _error = openProblemText('bad_code')); return; }
    // The server finds the game (codes come back around, so only upcoming
    // ones) and counts the tries; guests sign in first.
    if (!await requireAccount(context) || !mounted) return;
    setState(() { _loading=true; _error=''; _booking=null; _success=''; });
    try {
      final data = await server.previewByCode(typed);
      if (mounted) _show(data);
    } catch (e) {
      if (mounted) setState(() { _error=errorMessageFor(e); _loading=false; });
    }
  }

  /// [waitlist]: a full game puts them on its waiting list.
  Future<void> _join({bool waitlist = false}) async {
    if (!await requireAccount(context) || !mounted) return;
    setState(() { _loading=true; _error=''; });
    var place = 0;
    final err = await joinBooking(code: _ctrl.text.trim(), waitlist: waitlist, waiting: (p) => place = p);
    if (!mounted) return;
    // Someone took the last spot meanwhile: the full state below offers the waiting list.
    if (err != null && err == openProblemText('full') && !waitlist) {
      setState(() { _booking = {..._booking!, 'listed': inviteLimit(_booking!)}; _loading=false; });
      return;
    }
    if (err != null) { setState(() { _error=err; _loading=false; }); return; }
    // On the waiting list: the notice below gives the place.
    if (place > 0) {
      setState(() { _waitPlace = place; _loading = false; });
      return;
    }
    final p = List<String>.from((_booking!['players'] as List?) ?? const []);
    final first = _myName.trim().split(' ').first;
    if (!p.contains(first)) p.add(first);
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
            if (notBookedBadge(b) != null) ...[const SizedBox(height: AppSpace.s8), notBookedBadge(b)!],
            const SizedBox(height: AppSpace.s12),
            Semantics(identifier: 'join_players_count', container: true,
              child: Text('${tr('שחקנים', 'Players')}: ${inviteCount(b)}/${inviteLimit(b)}'
                  '${inviteWaitIds(b).isEmpty ? '' : ' · ${tr('${inviteWaitIds(b).length} בהמתנה', '${inviteWaitIds(b).length} waiting')}'}',
                style: t.bodyStrong.tabular)),
          ])),
          const SizedBox(height: AppSpace.s16),
          if (_waitPlace > 0) ...[
            AppNotice(semanticsId: 'join_waiting', icon: Icons.hourglass_top_rounded,
              text: tr('אתה בהמתנה, מקום $_waitPlace. כשמתפנה מקום תיכנס אוטומטית ותקבל הודעה.',
                  "You're waiting, number $_waitPlace. When a spot frees up you're in automatically and told.")),
            const SizedBox(height: AppSpace.s16),
            PrimaryButton(label: tr('לחדר המשחק', 'Match room'), icon: Icons.groups_rounded, semanticsId: 'join_open_room',
              onPressed: () => navigateTo(context, MatchRoomScreen(bookingId: b['id'] as String))),
          ] else if (_success.isEmpty && !_joined && inviteFull(b)) ...[
            if (inviteWaitIds(b).length >= kWaitMax)
              AppNotice(semanticsId: 'join_full', icon: Icons.group_off_outlined,
                text: tr('המשחק מלא, וגם רשימת ההמתנה מלאה.', 'The game is full, and so is the waiting list.'))
            else ...[
              Semantics(identifier: 'join_full', header: true, child: Text(
                tr('המשחק מלא · להיכנס לרשימת ההמתנה?', 'The game is full · join the waiting list?'), style: t.h2)),
              const SizedBox(height: AppSpace.s4),
              Text(tr('כשמתפנה מקום, הראשון בהמתנה נכנס למשחק אוטומטית ומקבל הודעה.',
                  'When a spot frees up, the first in line gets it automatically and is told.'), style: t.label),
              const SizedBox(height: AppSpace.s16),
              PrimaryButton(label: tr('היכנס לרשימת ההמתנה', 'Join the waiting list'), icon: Icons.hourglass_top_rounded,
                semanticsId: 'join_waitlist', loading: _loading, onPressed: () => _join(waitlist: true)),
            ],
          ] else if (_success.isEmpty && !_joined)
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
        // No code? Groups that are missing players take requests.
        const SizedBox(height: AppSpace.s32),
        Text(tr('אין לך קוד?', 'No code?'), style: t.label, textAlign: TextAlign.center),
        const SizedBox(height: AppSpace.s8),
        OpenGamesEntry(backend: widget.discover),
      ]),
    );
  }
}
