import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../games/games_logic.dart' show mvpTally;
import '../games/open_games.dart';
import '../games/safety.dart';
import '../services/auth_service.dart' show isGuestUser;
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/contact_share.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/server_calls.dart' as server;
import '../widgets/booking_share_panel.dart';
import '../widgets/booking_widgets.dart' show notBookedBadge;
import '../widgets/court_info.dart';
import '../widgets/design/design.dart';
import '../widgets/push_prompt_banner.dart';
import 'attendance.dart';
import 'game_clock.dart';
import 'match_open.dart';
import 'match_picks.dart';
import 'match_pitch.dart';
import 'match_share.dart';
import 'match_teams.dart';
import 'next_game.dart';
import 'player_sheet.dart';
import 'player_stats.dart';
import 'price_split.dart';

// ==================== MATCH ROOM ====================
// DESIGN.md 8. Everything a group needs around one booking: who's coming,
// the teams on the pitch and on the bench (the booker draws them) and, after
// the game, the MVP vote. Lives on the booking doc (roster, attending,
// teamSize, teams, pairsOff, pairCount), bookings/{id}/votes and
// bookings/{id}/picks (play with a friend, match_picks.dart). A full game's
// waiting list (waitIds, written by the server) shows in order; a player on
// it sees their place ("בהמתנה, מקום X") and can leave it.

export 'attendance.dart' show bookingRoster, bookingOver, mvpOpen;

class MatchRoomScreen extends StatefulWidget {
  final String bookingId;
  /// Just joined from a link: the confirmation on top (where they stand).
  final bool joined;
  /// Where to scroll: 'open' (the organizer's switch) or 'requests'.
  final String focus;
  const MatchRoomScreen({super.key, required this.bookingId, this.joined = false, this.focus = ''});

  @override
  State<MatchRoomScreen> createState() => _MatchRoomScreenState();
}

class _MatchRoomScreenState extends State<MatchRoomScreen> {
  late final _ref = FirebaseFirestore.instance.collection('bookings').doc(widget.bookingId);
  late final String _uid = FirebaseAuth.instance.currentUser?.uid ?? '';
  // Kept across rebuilds, so a new snapshot of one doesn't restart the other.
  late final _booking = _ref.snapshots();
  late final _votes = _ref.collection('votes').snapshots();
  /// Your own friend pick (only you can read it).
  late final _pick = _uid.isEmpty ? Stream<String?>.value(null) : pickStream(_ref, _uid);
  /// The organizer's: players asking to join, through the server.
  late final _open = OpenGameActions.server(widget.bookingId);
  /// Report and block; the players you blocked (their requests don't show).
  final _safety = const SafetyBackend();
  late final _blocked = _safety.blocked();
  late final _requests = FirebaseFirestore.instance.collection('open_games').doc(widget.bookingId).collection('requests')
      .where('status', isEqualTo: kReqPending).snapshots()
      .map((s) => pendingRequests([for (final d in s.docs) JoinRequest.fromMap(d.id, d.data())]));

  @override
  Widget build(BuildContext context) {
    final ref = _ref;
    final bookingId = widget.bookingId;
    final joined = widget.joined;
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _booking,
      builder: (ctx, snap) {
        if (snap.hasError) {
          return MatchRoomFrame(child: EmptyState(icon: Icons.lock_outline_rounded,
            title: tr('אין גישה למשחק הזה', "You can't open this game"),
            subtitle: tr('רק מי שבמשחק רואה אותו', 'Only the players see it')));
        }
        if (!snap.hasData) return const MatchRoomFrame(child: _RoomSkeleton());
        final b = snap.data!.data();
        if (b == null) {
          return MatchRoomFrame(child: EmptyState(icon: Icons.event_busy_rounded, title: tr('המשחק בוטל', 'This game was cancelled')));
        }
        final uid = _uid;
        final organizer = b['userId'] == uid;
        Widget room(Map<String, String> votes, List<JoinRequest>? requests) => StreamBuilder<Map<String, String>>(
          stream: _blocked,
          builder: (ctx, blocked) => StreamBuilder<String?>(
          stream: _pick,
          builder: (ctx, pick) => MatchRoomView(
            bookingId: bookingId, b: b, uid: uid, votes: votes, joined: joined,
            focus: widget.focus,
            safety: _safety.member ? _safety : null,
            blocked: blocked.data?.keys.toSet() ?? const {},
            open: organizer ? _open : null,
            requests: requests,
            myPick: pick.hasError ? null : pick.data,
            onAnswer: (v) => setAttendance(bookingId, uid, v),
            onJoinWaitlist: () => server.joinWaitlist(bookingId),
            onLeaveWaitlist: () => server.leaveWaitlist(bookingId),
            // drawnAt only on a draw: the server pushes the lineup to everyone coming.
            onTeams: (teams, size, drawn) => ref.update({'teams': teams, 'teamSize': size,
              if (drawn) 'drawnAt': FieldValue.serverTimestamp()}),
            onClearTeams: () => ref.update({'teams': FieldValue.delete(), 'drawnAt': FieldValue.delete()}),
            // With picking on, the server draws (it alone sees every pick).
            onDraw: (size, racket) => requestDraw(ref, teamSize: size, racket: racket, drawnBefore: b['drawnAt']),
            onPick: (friend) => savePick(ref, uid, friend),
            onPairsOff: (off) => ref.update({'pairsOff': off}),
            stats: (id) async => playerStats(id, await loadPlayedGames(uid), withUid: id == uid ? null : uid),
            onVote: (forUid) => ref.collection('votes').doc(uid).set({'for': forUid, 'at': DateTime.now().toIso8601String()}),
          ),
        ));
        // Only the organizer reads the requests (the rules let only them).
        Widget view(Map<String, String> votes) => !organizer ? room(votes, const []) : StreamBuilder<List<JoinRequest>>(
          stream: _requests,
          builder: (ctx, rs) => room(votes, rs.hasError ? const [] : rs.data),
        );
        // The votes matter once the game is over (and only players see them).
        // The same widgets before and after, so the room keeps its place when
        // the game ends while it's open (GameClock redraws it then).
        return GameClock(booking: b, builder: (ctx, now) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: bookingRoster(b).containsKey(uid) && bookingOver(b, now) ? _votes : null,
          builder: (ctx, vs) => view({
            for (final d in vs.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) d.id: '${d.data()['for']}',
          }),
        ));
      },
    );
  }
}

/// The page around the room: the centered title and the share button.
class MatchRoomFrame extends StatelessWidget {
  final Widget child;
  final List<Widget> actions;
  final Widget? footer;
  const MatchRoomFrame({super.key, required this.child, this.actions = const [], this.footer});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppTopBar(title: tr('חדר המשחק', 'Match room'), showBack: true, actions: actions),
    bottomNavigationBar: footer,
    body: child,
  );
}

/// The room itself, from the booking and the MVP votes (voter -> player).
/// Saving goes through the callbacks: the screen writes to Firestore, the
/// design preview and the tests keep it in memory.
class MatchRoomView extends StatefulWidget {
  final String bookingId;
  final Map<String, dynamic> b;
  final String uid;
  final Map<String, String> votes;
  final DateTime? now;
  /// Just joined from a link: the confirmation on top of the room.
  final bool joined;
  final Future<void> Function(String value) onAnswer;
  /// [drawn]: a new draw (the draw button), not a move or a new team size.
  final Future<void> Function(Map<String, String> teams, int size, bool drawn) onTeams;
  final Future<void> Function() onClearTeams;
  final Future<void> Function(String forUid) onVote;
  /// The numbers on a player's card; null leaves them out.
  final Future<PlayerStats> Function(String id)? stats;
  /// Play with a friend (match_picks.dart). [myPick]: your pick as saved.
  final String? myPick;
  /// Saves your pick; null clears it. Without it, picking isn't offered.
  final Future<void> Function(String? friend)? onPick;
  /// The organizer turns picking off ([off]) or on for this game.
  final Future<void> Function(bool off)? onPairsOff;
  /// The draw with picks, on the server; throws [DrawFailed]. Without it, or
  /// with picking off, the phone draws.
  final Future<void> Function(int size, bool racket)? onDraw;
  /// The organizer's open game (match_open.dart): null for everyone else.
  final OpenGameActions? open;
  /// Players asking to join, oldest first; null while they load.
  final List<JoinRequest>? requests;
  /// Where to scroll once it's there: 'open' or 'requests' (a push's link).
  final String focus;
  /// Report and block a player; null (a guest) hides them.
  final SafetyBackend? safety;
  /// The players you blocked: their requests don't show.
  final Set<String> blocked;
  /// A player who said "not coming" waits to come back while the game is
  /// full: status 'waiting' (and the place), or 'room' (a spot is free, the
  /// answer is saved instead). Null: not offered.
  final Future<({String status, int place})> Function()? onJoinWaitlist;
  /// Stops waiting for a spot.
  final Future<void> Function()? onLeaveWaitlist;
  const MatchRoomView({super.key, required this.bookingId, required this.b, required this.uid, required this.votes,
    this.now, this.joined = false, required this.onAnswer, required this.onTeams, required this.onClearTeams, required this.onVote, this.stats,
    this.myPick, this.onPick, this.onPairsOff, this.onDraw, this.open, this.requests = const [], this.focus = '',
    this.safety, this.blocked = const {}, this.onJoinWaitlist, this.onLeaveWaitlist});
  @override
  State<MatchRoomView> createState() => _MatchRoomViewState();
}

class _MatchRoomViewState extends State<MatchRoomView> {
  /// The answer being saved (shown right away).
  String? _answering;
  bool _savingTeams = false;
  /// The size picked before the first draw, until the teams are saved.
  int? _pickedSize;
  /// The "you're on the list" card was closed.
  bool _joinedClosed = false;
  /// Waiting for the server's draw.
  bool _drawing = false;
  bool _savingPick = false;
  bool _savingPairs = false;
  bool _leavingWait = false;
  final _openKey = GlobalKey();
  final _requestsKey = GlobalKey();
  /// Scrolled to [MatchRoomView.focus] already.
  bool _focused = false;

  Map<String, dynamic> get _b => widget.b;
  String get _uid => widget.uid;
  Map<String, String> get _roster => bookingRoster(_b);
  bool get _isBooker => _b['userId'] == _uid;

  bool get _racket {
    final saved = (_b['sport'] as String?) ?? '';
    return isRacketSport(saved.isNotEmpty ? saved : sportOf(bookingCourt(_b)));
  }

  Future<void> _try(Future<void> Function() save) async {
    try {
      await save();
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  /// No spot for anyone new: the server's flag (the rules go by it), or the list as it is now.
  bool get _full => _b['full'] == true || bookingNoRoom(_b);

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 3)));

  Future<void> _answer(String value) async {
    if (_answering != null) return;
    final mine = bookingAttendance(_b)[_uid];
    // "Not coming" gave the spot away: while the game is full, the way back is the waiting list.
    if (mine == kAttendNo && value != kAttendNo && _full && widget.onJoinWaitlist != null) return _toWaitlist(value);
    setState(() => _answering = value);
    await _try(() => widget.onAnswer(value));
    if (mounted) setState(() => _answering = null);
  }

  Future<void> _toWaitlist(String value) async {
    final place = waitPlace(_b, _uid, racket: _racket);
    if (place > 0) return _snack(tr('אתה בהמתנה, מקום $place', "You're waiting, number $place"));
    final ok = await confirmAction(context, semanticsId: 'room_waitlist_confirm', danger: false,
      title: tr('המשחק מלא · להיכנס לרשימת ההמתנה?', 'The game is full · join the waiting list?'),
      text: tr('כשמתפנה מקום, הראשון בהמתנה נכנס למשחק אוטומטית ומקבל הודעה.',
          'When a spot frees up, the first in line gets it automatically and is told.'),
      yes: tr('להיכנס לרשימת ההמתנה', 'Join the waiting list'));
    if (!ok || !mounted) return;
    setState(() => _answering = kAttendNo);
    await _try(() async {
      final r = await widget.onJoinWaitlist!();
      // A spot freed up meanwhile: the answer is enough.
      if (r.status == 'room') return widget.onAnswer(value);
      if (r.status == 'waiting' && mounted) _snack(tr('נכנסת לרשימת ההמתנה · מקום ${r.place}', "You're on the waiting list · number ${r.place}"));
    });
    if (mounted) setState(() => _answering = null);
  }

  Future<void> _leaveWaitlist() async {
    final ok = await confirmAction(context, semanticsId: 'room_leave_waitlist_confirm',
      title: tr('לצאת מרשימת ההמתנה?', 'Leave the waiting list?'),
      text: tr('המקום שלך בתור יעבור לבא אחריך.', 'Your place in line goes to the next one.'),
      yes: tr('צא מהרשימה', 'Leave'), no: tr('השאר', 'Stay'));
    if (!ok || !mounted) return;
    setState(() => _leavingWait = true);
    await _try(widget.onLeaveWaitlist!);
    if (mounted) setState(() => _leavingWait = false);
  }

  /// The organizer takes [id] off the waiting list (asked first).
  Future<void> _removeWaiting(String id, String name) async {
    final ok = await confirmAction(context, semanticsId: 'remove_waiting_confirm',
      title: tr('להוציא את $name מרשימת ההמתנה?', 'Take $name off the waiting list?'),
      text: tr('הוא יקבל הודעה, ולא יוכל להצטרף שוב למשחק הזה.', "They'll be told, and can't join this game again."),
      yes: tr('הוצא', 'Take off'));
    if (!ok || !mounted) return;
    await _try(() => widget.open!.remove(id));
  }

  Future<void> _saveTeams(Map<String, String> teams, int size, {bool drawn = false}) async {
    if (_savingTeams) return;
    setState(() => _savingTeams = true);
    await _try(() => widget.onTeams(teams, size, drawn));
    if (mounted) setState(() { _savingTeams = false; _pickedSize = null; });
  }

  /// The draw button. With picking on, the server draws and the room waits
  /// for it; otherwise (or without a server) the phone draws, as always.
  Future<void> _draw(Lineup l, int size) async {
    final onDraw = widget.onDraw;
    if (onDraw == null || !picksOn(_b)) {
      // Racket games: everyone plays, two sides.
      return _saveTeams(drawTeams(l.coming, _racket ? (l.coming.length + 1) ~/ 2 : size), size, drawn: true);
    }
    if (_savingTeams) return;
    setState(() { _savingTeams = true; _drawing = true; });
    try {
      await onDraw(size, _racket);
    } on DrawFailed {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('ההגרלה לא הושלמה, נסה שוב', "The draw didn't finish. Try again."))));
      }
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
    if (mounted) setState(() { _savingTeams = false; _drawing = false; _pickedSize = null; });
  }

  // ---------- play with a friend ----------

  Future<void> _openPicks(Lineup l, String? current) async {
    final t = context.text;
    final c = context.colors;
    final chosen = await showAppSheet<String>(context, title: tr('רוצה לשחק עם...', 'Want to play with...'),
      builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('בחר חבר אחד מהמגיעים. אם שניכם בוחרים זה בזה, ההגרלה תשאיר אתכם באותה קבוצה. בחירה של צד אחד נשמרת כשיש מקום.',
            'Pick one friend who is coming. If you pick each other, the draw keeps you on the same team. A one-way pick is kept when there is room.'),
          style: t.label),
        const SizedBox(height: AppSpace.s8),
        Flexible(child: ListView(shrinkWrap: true, children: [
          for (final id in pickable(l, _uid))
            Semantics(identifier: 'room_pick_$id', button: true, selected: id == current, container: true, child: ListTile(
              contentPadding: EdgeInsetsDirectional.zero,
              leading: AppAvatar(name: _roster[id] ?? ''),
              title: Text(_roster[id] ?? '', style: t.body.copyWith(color: c.textPrimary)),
              trailing: id == current ? Icon(Icons.check_rounded, color: c.accentText) : null,
              onTap: () => Navigator.pop(ctx, id),
            )),
        ])),
        if (current != null) ...[
          const SizedBox(height: AppSpace.s8),
          Center(child: GhostButton(label: tr('בלי חבר', 'No one'), semanticsId: 'room_pick_none', onPressed: () => Navigator.pop(ctx, ''))),
        ],
      ]));
    if (chosen == null || !mounted) return;
    final friend = chosen.isEmpty ? null : chosen;
    if (friend == current) return;
    setState(() => _savingPick = true);
    await _try(() => widget.onPick!(friend));
    if (mounted) setState(() => _savingPick = false);
  }

  /// Under the RSVP, for a player coming: who you'd like to play with.
  Widget _pickRow(Lineup l) {
    final pick = livePick(l, _uid, widget.myPick);
    final name = pick == null ? '' : _roster[pick] ?? '';
    return RowGroup(children: [
      AppRow(
        semanticsId: 'room_pick',
        icon: pick == null ? Icons.group_add_outlined : null,
        leading: pick == null ? null : AppAvatar(name: name, size: 32),
        title: pick == null ? tr('רוצה לשחק עם...', 'Want to play with...') : tr('רוצה לשחק עם $name', 'You want to play with $name'),
        subtitle: pick == null
            ? tr('בחר חבר מהמגיעים. רק אתה רואה את הבחירה.', 'Pick a friend who is coming. Only you see it.')
            : tr('רק אתה רואה. אם גם הוא יבחר בך, תהיו באותה קבוצה.', "Only you see it. If they pick you too, you'll be on the same team."),
        onTap: _savingPick ? null : () => _openPicks(l, pick),
      ),
    ]);
  }

  Future<void> _setPairsOff(bool off) async {
    setState(() => _savingPairs = true);
    await _try(() => widget.onPairsOff!(off));
    if (mounted) setState(() => _savingPairs = false);
  }

  Future<void> _pickSize(Lineup l, int size) async {
    if (size == (_pickedSize ?? l.size)) return;
    if (!l.drawn) {
      setState(() => _pickedSize = size);
      return;
    }
    await _saveTeams(resizeTeams(l, size), size);
  }

  // ---------- a player ----------

  Future<void> _openPlayer(Lineup l, String id) async {
    final team = l.teamOf(id);
    final name = _roster[id] ?? '';
    final now = widget.now ?? DateTime.now();
    final canMove = _isBooker && l.drawn && team != null && !bookingOver(_b, now);
    // The organizer, about someone else in the game.
    final manage = _isBooker && widget.open != null && id != _uid && _roster.containsKey(id);
    // Only the game's players: they're the ones with games in common.
    final stats = _roster.containsKey(_uid) ? widget.stats?.call(id) : null;
    final to = await showAppSheet<String>(context, builder: (ctx) => PlayerSheet(
      name: name,
      isYou: id == _uid,
      stats: stats,
      status: _statusOf(l, id),
      isBooker: id == _b['userId'],
      team: team,
      // The booker moves players; racket games have two sides, no bench.
      moveTo: canMove ? [for (final t in [kTeamA, kTeamB, if (!_racket) kTeamC]) if (t != team) t] : const [],
      canRemove: manage && !bookingOver(_b, now),
      missed: manage && canMarkMissed(_b, now) ? missedIds(_b).contains(id) : null,
      blocked: widget.safety != null && id != _uid ? widget.blocked.contains(id) : null,
    ));
    if (to == null || !mounted) return;
    if (to == kSheetRemove) return _remove(id, name);
    final safety = widget.safety;
    if (safety != null) {
      if (to == kSheetReport) {
        await reportPlayer(context, safety, uid: id, name: name, where: 'player', bookingId: widget.bookingId);
        return;
      }
      if (to == kSheetBlock) {
        await blockPlayer(context, safety, uid: id, name: name,
          also: _isBooker ? tr('הוא נשאר במשחק הזה. כדי להוציא אותו, לחץ עליו ובחר "הוצא מהמשחק".',
              'They stay in this game. To take them out, tap them and pick "Remove from the game".') : null);
        return;
      }
      if (to == kSheetUnblock) return unblockPlayer(context, safety, uid: id, name: name);
    }
    if (to == kSheetMissed || to == kSheetNotMissed) return _markMissed(id, name, to == kSheetMissed);
    String? swap;
    final target = to == kTeamA ? l.a : to == kTeamB ? l.b : const <String>[];
    if (target.length >= l.size && !_racket) {
      // The team is full: someone there takes this player's place.
      swap = await showAppSheet<String>(context,
        title: tr('${teamName(to)} מלאה. מי מתחלף עם $name?', '${teamName(to)} is full. Who swaps with $name?'),
        builder: (ctx) => ListView(shrinkWrap: true, children: [
          for (final other in target)
            ListTile(
              contentPadding: EdgeInsetsDirectional.zero,
              leading: AppAvatar(name: _roster[other] ?? '', color: teamColor(to)),
              title: Text(_roster[other] ?? ''),
              onTap: () => Navigator.pop(ctx, other)),
        ]));
      if (swap == null || !mounted) return;
    }
    await _saveTeams(l.moved(id, to, swapWith: swap), l.size);
  }

  /// Block a player who asked to join: their request is declined too.
  Future<void> _blockRequest(JoinRequest r) async {
    final done = await blockPlayer(context, widget.safety!, uid: r.uid, name: r.name,
      also: tr('הבקשה שלו למשחק הזה תידחה.', 'Their request for this game is declined.'));
    if (!done || !mounted) return;
    try {
      await widget.open!.answer(r.uid, false);
    } catch (_) {/* blocked anyway: the request no longer shows */}
  }

  /// The organizer takes [id] out of the game (asked first).
  Future<void> _remove(String id, String name) async {
    final ok = await confirmAction(context, semanticsId: 'remove_confirm',
      title: tr('להוציא את $name מהמשחק?', 'Remove $name from the game?'),
      text: tr('הוא יקבל הודעה, ולא יוכל להצטרף שוב למשחק הזה.', "They'll be told, and can't join this game again."),
      yes: tr('הוצא', 'Remove'));
    if (!ok || !mounted) return;
    await _try(() => widget.open!.remove(id));
  }

  /// After the game: [id] didn't come, or take the mark back.
  Future<void> _markMissed(String id, String name, bool missed) async {
    if (missed) {
      final ok = await confirmAction(context, semanticsId: 'missed_confirm',
        title: tr('$name לא הגיע?', "$name didn't come?"),
        text: [
          tr('זה יוריד את אחוז ההגעה שלו. אפשר לבטל עד שבוע אחרי המשחק.', 'It lowers their attendance. You can undo it until a week after the game.'),
          if (cameThroughOpenGame(_b, id))
            tr('הוא הצטרף דרך משחק פתוח: אחרי פעמיים כאלה בחודש הוא לא יוכל לבקש להצטרף למשחקים ל-14 יום.',
               "They joined through an open game: twice in a month and they can't ask to join games for 14 days."),
        ].join('\n\n'),
        yes: tr('סמן שלא הגיע', 'Mark as not coming'));
      if (!ok || !mounted) return;
    }
    await _try(() => widget.open!.markMissed(id, missed));
  }

  StatusBadge _statusOf(Lineup l, String id) => _isBooker && missedIds(_b).contains(id)
      ? StatusBadge(label: tr('לא הגיע', "Didn't come"), tone: StatusTone.danger)
      : l.waiting.contains(id)
      ? StatusBadge(label: tr('בהמתנה', 'Waiting'), tone: StatusTone.warning)
      : l.coming.contains(id) ? StatusBadge(label: tr('מגיע', 'Coming'), icon: Icons.check_rounded)
      : l.maybe.contains(id) ? StatusBadge(label: tr('אולי', 'Maybe'), tone: StatusTone.warning)
      : l.out.contains(id) ? StatusBadge(label: tr('לא מגיע', 'Not coming'), tone: StatusTone.danger)
      : movedUpWaiting(_b).contains(id) ? StatusBadge(label: tr('עלה מההמתנה · עוד לא ענה', 'Moved up · no answer yet'), tone: StatusTone.warning)
      : StatusBadge(label: tr('עוד לא ענה', 'No answer yet'), tone: StatusTone.neutral);

  // ---------- invite ----------

  // The time range stays left-to-right inside the Hebrew line.
  String get _summary => '${_b['stadiumName'] ?? ''} • ${_b['day'] ?? ''} ${_b['date'] ?? ''} • \u2066${_b['time'] ?? ''}\u2069';

  /// To the group on WhatsApp: who's coming, or (two full teams drawn) the
  /// lineup as shown. [button] places the share sheet on an iPad.
  Future<void> _toWhatsApp(BuildContext button) async {
    final venue = bookingVenueName(_b);
    final list = attendanceText(_b, link: bookingInviteLink(widget.bookingId, _b), venue: venue);
    final lineup = lineupText(_b, venue: venue, racket: _racket);
    if (lineup == null) return sendWhatsApp(button, list);
    // Sent from the tap itself: a browser opens WhatsApp only right after one.
    void send(BuildContext sheet, String text) {
      Navigator.pop(sheet);
      sendWhatsApp(button, text);
    }
    await showAppSheet<void>(context, title: tr('מה לשלוח לקבוצה?', 'What to send to the group?'),
      builder: (ctx) => RowGroup(children: [
        AppRow(icon: Icons.checklist_rounded, title: tr('רשימת הגעה', "Who's coming"), semanticsId: 'room_whatsapp_list',
          subtitle: tr('מגיעים, אולי, בהמתנה ולא מגיעים, עם הקישור', 'Coming, maybe, waiting and not coming, with the link'),
          onTap: () => send(ctx, list)),
        AppRow(icon: Icons.groups_2_outlined, title: tr('הרכבים', 'Teams'), semanticsId: 'room_whatsapp_lineup',
          subtitle: tr('הקבוצות כמו שהוגרלו, והספסל', 'The teams as drawn, and the bench'),
          onTap: () => send(ctx, lineup)),
      ]));
  }

  void _invite() => showAppSheet<void>(context,
    title: tr('הזמן חברים', 'Invite friends'),
    builder: (ctx) => SingleChildScrollView(child: BookingSharePanel(
      bookingId: widget.bookingId, code: '${_b['bookingCode'] ?? ''}', summary: _summary,
      token: '${_b['joinToken'] ?? ''}',
      // The organizer can make a new secret: links sent before stop working.
      onNewLink: _isBooker ? widget.open?.newLink : null)));

  // ---------- just joined ----------

  /// On top of the room after joining from a link: where you stand, from the
  /// booking as it is now (it follows a change of answer).
  Widget _joinedCard(JoinedNote n) {
    final c = context.colors;
    final t = context.text;
    final team = n.team;
    final (IconData icon, Color color, String title, String line) = switch (n.kind) {
      JoinedKind.listed => (Icons.check_circle_rounded, c.accentText,
        tr('נכנסת לרשימה · מקום ${n.place} מתוך ${n.of}', "You're on the list · spot ${n.place} of ${n.of}"),
        team == null
            ? tr('אישרת הגעה. אפשר לשנות את התשובה כאן בחדר.', "You said you're coming. You can change your answer here.")
            : tr('אתה ב${teamName(team)}${team == kTeamC ? ' · על הספסל' : ''}',
                 "You're in ${teamName(team)}${team == kTeamC ? ' · on the bench' : ''}")),
      JoinedKind.waiting => (Icons.hourglass_top_rounded, c.warning,
        tr('נכנסת לרשימה · בהמתנה, מקום ${n.place}', "You're on the list · waiting, number ${n.place}"),
        tr('שלוש הקבוצות מלאות. מי שמוותר מפנה מקום לבא בתור.', 'The three teams are full. When someone drops out, the next in line moves up.')),
      JoinedKind.maybe => (Icons.help_outline_rounded, c.warning,
        tr('סומנת כאולי', 'Marked as maybe'),
        tr('אתה ברשימה, אבל לא בקבוצות עד שתסמן מגיע.', "You're on the list, but not in the teams until you say you're coming.")),
    };
    return Semantics(identifier: 'room_joined', container: true, liveRegion: true, child: Container(
      padding: const EdgeInsetsDirectional.only(start: AppSpace.s16, top: AppSpace.s4, bottom: AppSpace.s4),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: color, width: 1.5),
      ),
      child: Row(children: [
        Icon(icon, color: color, size: AppSize.icon),
        const SizedBox(width: AppSpace.s12),
        Expanded(child: Padding(
          padding: const EdgeInsetsDirectional.symmetric(vertical: AppSpace.s12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: t.bodyStrong.tabular),
            const SizedBox(height: AppSpace.s4),
            Text(line, style: t.label),
          ]),
        )),
        IconButton(
          icon: Icon(Icons.close_rounded, size: 20, color: c.textSecondary),
          tooltip: tr('סגור', 'Close'),
          onPressed: () => setState(() => _joinedClosed = true),
        ),
      ]),
    ));
  }

  /// On the waiting list of the full game: your place in line, and leaving it.
  Widget _waitCard(int place) {
    final c = context.colors;
    final t = context.text;
    return StadiumCard(semanticsId: 'room_waiting', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Icon(Icons.hourglass_top_rounded, color: c.warning, size: AppSize.icon),
        const SizedBox(width: AppSpace.s12),
        Expanded(child: Text(tr('בהמתנה, מקום $place', 'Waiting, number $place'), style: t.h2.tabular)),
      ]),
      const SizedBox(height: AppSpace.s8),
      Text(tr('המשחק מלא. כשמתפנה מקום, הראשון בהמתנה נכנס למשחק אוטומטית ומקבל הודעה, ואז מאשר הגעה.',
          'The game is full. When a spot frees up, the first in line gets it automatically, is told, and then answers "I\'m in".'),
        style: t.label),
      if (widget.onLeaveWaitlist != null) ...[
        const SizedBox(height: AppSpace.s8),
        Align(alignment: AlignmentDirectional.centerStart, child: GhostButton(
          label: tr('לצאת מרשימת ההמתנה', 'Leave the waiting list'), semanticsId: 'room_leave_waitlist',
          onPressed: _leavingWait ? null : _leaveWaitlist)),
      ],
    ]));
  }

  /// Your own place in a list: "אתה" on the accent tint (lime is for "you").
  Widget _youTag({Widget? avatar}) => DecoratedBox(
    decoration: BoxDecoration(color: context.colors.accentSoft, borderRadius: BorderRadius.circular(AppRadius.full)),
    child: Padding(
      padding: EdgeInsetsDirectional.only(start: avatar == null ? AppSpace.s8 : 0, end: AppSpace.s8),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (avatar != null) ...[avatar, const SizedBox(width: AppSpace.s8)],
        Text(tr('אתה', 'You'), style: context.text.label.copyWith(color: context.colors.accentText)),
      ]),
    ),
  );

  // ---------- pieces ----------

  Widget _header(DateTime now) {
    final c = context.colors;
    final t = context.text;
    final start = bookingStart(_b);
    final code = '${_b['bookingCode'] ?? ''}';
    final over = bookingOver(_b, now);
    final playing = start != null && !over && !now.isBefore(start);
    final place = ['${_b['stadiumName'] ?? ''}', if (isTypedPlace(_b)) bookingVenueName(_b)].where((s) => s.isNotEmpty).join(' · ');
    final notWithCourt = bookingNotWithCourt(_b);
    return StadiumCard(
      semanticsId: 'match_header',
      child: Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(start == null ? '${_b['time'] ?? ''}' : hhmm(start), style: t.display, textDirection: TextDirection.ltr),
          const SizedBox(height: AppSpace.s4),
          Text([if (start != null) gameDayLabel(start), if (place.isNotEmpty) place].join(' · '),
            style: t.label, maxLines: 2, overflow: TextOverflow.ellipsis),
          if (notWithCourt) ...[const SizedBox(height: AppSpace.s8), notBookedBadge(_b)!],
        ])),
        const SizedBox(width: AppSpace.s12),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          if (over) StatusBadge(label: tr('המשחק נגמר', 'Game over'), tone: StatusTone.neutral)
          else if (playing) StatusBadge(label: tr('משחקים עכשיו', 'Playing now'))
          // Nobody confirmed the court: only when it is.
          else if (start != null || !notWithCourt) StatusBadge(label: [if (!notWithCourt) tr('מאושר', 'Confirmed'), if (start != null) whenLabel(daysUntil(start, now))].join(' · ')),
          if (code.isNotEmpty) ...[
            const SizedBox(height: AppSpace.s4),
            Semantics(identifier: 'room_code', button: true, container: true, child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              onTap: () {
                Clipboard.setData(ClipboardData(text: code));
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('הקוד הועתק', 'Code copied'))));
              },
              child: Padding(padding: const EdgeInsetsDirectional.symmetric(vertical: AppSpace.s4), child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(tr('קוד הצטרפות', 'Join code'), style: t.label),
                const SizedBox(width: AppSpace.s8),
                Text(code, textDirection: TextDirection.ltr, style: t.bodyStrong.tabular.copyWith(letterSpacing: 2)),
                const SizedBox(width: AppSpace.s4),
                Icon(Icons.copy_rounded, size: 16, color: c.textSecondary),
              ])),
            )),
          ],
        ]),
      ]),
    );
  }

  Widget _rsvp(String? mine) => AppSegmented<String>(
    selected: _answering ?? mine,
    onChanged: _answering != null ? null : _answer,
    segments: [
      AppSegment(kAttendYes, tr('מגיע', "I'm in"), semanticsId: 'room_coming'),
      AppSegment(kAttendMaybe, tr('אולי', 'Maybe'), semanticsId: 'room_maybe'),
      AppSegment(kAttendNo, tr('לא מגיע', "Can't"), semanticsId: 'room_not_coming'),
    ],
  );

  /// Three teams of this size don't fit in the game: said out loud instead
  /// of quietly leaving players out. The limit itself is the court owner's.
  Widget _limitNote(int max) {
    // The organizer's own number, not a limit of the court.
    if (isOwnGame(_b)) {
      return AppNotice(semanticsId: 'room_limit_note',
        text: tr('המשחק נקבע ל-$max שחקנים, אז שלוש קבוצות בגודל הזה לא ייכנסו.',
            'This game is set for $max players, so three teams of this size won\'t fit.'));
    }
    final court = bookingCourt(_b);
    final raised = court != null && courtMaxPlayers(court) > max;
    return AppNotice(
      semanticsId: 'room_limit_note',
      text: raised
          // A booking keeps the limit it was made with.
          ? tr('המשחק הזה הוזמן עם מקום ל-$max שחקנים. הגבול החדש של המגרש יחול על הזמנות חדשות.',
               "This game was booked for up to $max players. The court's new limit applies to new bookings.")
          : tr('המגרש מוגבל ל-$max שחקנים — בקש מבעל המגרש להגדיל.',
               'This court is limited to $max players. Ask the court owner to raise it.'),
    );
  }

  Widget _teams(Lineup l, List<String> mvp, bool over) {
    final t = context.text;
    final names = shortNames(_roster);
    final size = _pickedSize ?? l.size;
    final max = bookingMaxPlayers(_b);
    final canEdit = _isBooker && !over;
    final sizes = {5: tr('חמישיות', 'Fives'), 6: tr('שישיות', 'Sixes'), 7: tr('שביעיות', 'Sevens')};
    // The booker picks; everyone else sees the size in play.
    final shown = canEdit ? kTeamSizes : [size];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: AppSpace.s8, runSpacing: AppSpace.s4, children: [
        Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(tr('קבוצות', 'Teams'), style: t.h2),
          Text(l.drawn
              ? tr('${l.placedCount} שחקנים · ${l.teamCount} קבוצות', '${l.placedCount} players · ${l.teamCount} teams')
              : tr('${l.coming.length} אישרו הגעה', '${l.coming.length} coming'), style: t.caption),
        ]),
        if (!_racket) Wrap(spacing: AppSpace.s8, children: [
          for (final n in shown)
            AppChip(label: sizes[n]!, selected: n == size, dense: true, semanticsId: 'room_size_$n',
              onTap: canEdit && !_savingTeams ? () => _pickSize(l, n) : null),
        ]),
      ]),
      if (!_racket && !over && size * 3 > max) ...[
        const SizedBox(height: AppSpace.s8),
        _limitNote(max),
      ],
      const SizedBox(height: AppSpace.s8),
      if (_racket)
        _sides(l, names)
      else ...[
        const PitchLegend(),
        const SizedBox(height: AppSpace.s8),
        MatchPitch(
          a: l.a, b: l.b, names: names, mvp: mvp, me: _uid,
          onPlayer: (id) => _openPlayer(l, id),
          emptyText: l.drawn ? null : canEdit
              ? tr('עוד לא הוגרלו קבוצות. ההגרלה כוללת רק את מי שאישר הגעה.', 'No teams yet. The draw uses only players who said they are coming.')
              : tr('עוד לא הוגרלו קבוצות', 'No teams yet'),
        ),
        if (l.bench.isNotEmpty) ...[
          const SizedBox(height: AppSpace.s12),
          _benchCard(l, names, mvp, over),
        ],
      ],
      if (canEdit && !l.drawn && widget.onPairsOff != null) ...[
        const SizedBox(height: AppSpace.s12),
        RowGroup(children: [
          SwitchRow(
            semanticsId: 'room_pairs',
            icon: Icons.group_add_outlined,
            title: tr('שחקנים יכולים לבחור חבר', 'Players can pick a friend'),
            subtitle: pairsLine(_b),
            value: picksOn(_b),
            onChanged: _savingPairs || _savingTeams ? null : (on) => _setPairsOff(!on),
          ),
        ]),
      ],
      if (canEdit) ...[
        const SizedBox(height: AppSpace.s12),
        Row(children: [
          Expanded(child: SecondaryButton(
            label: _drawing ? tr('מגרילים...', 'Drawing...')
                : l.drawn ? tr('הגרלה מחדש', 'Draw again') : tr('הגרל קבוצות', 'Draw teams'),
            icon: _drawing ? null : Icons.shuffle_rounded,
            leading: _drawing ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: context.colors.textDisabled)) : null,
            semanticsId: 'room_draw',
            onPressed: l.coming.length < 2 || _savingTeams ? null : () => _draw(l, size),
          )),
          if (l.drawn) ...[
            const SizedBox(width: AppSpace.s8),
            GhostButton(label: tr('בטל חלוקה', 'Clear teams'), semanticsId: 'room_clear_teams',
              onPressed: _savingTeams ? null : () => _try(widget.onClearTeams)),
          ],
        ]),
        if (l.coming.length < 2) Padding(
          padding: const EdgeInsetsDirectional.only(top: AppSpace.s8),
          child: Text(tr('אפשר להגריל אחרי ששני שחקנים לפחות מאשרים הגעה.', 'You can draw once at least two players are coming.'),
            style: t.label),
        ),
      ],
    ]);
  }

  /// Padel and tennis: two sides, no pitch lineup and no bench.
  Widget _sides(Lineup l, Map<String, String> names) => StadiumCard(child: !l.drawn
    ? Text(tr('עוד לא הוגרלו קבוצות', 'No teams yet'), style: context.text.body.copyWith(color: context.colors.textSecondary))
    : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (i, (t, ids)) in [(kTeamA, l.a), (kTeamB, l.b), if (l.bench.isNotEmpty) (kTeamC, l.bench)].indexed) ...[
          if (i > 0) const SizedBox(height: AppSpace.s16),
          TeamDot(color: teamColor(t), label: teamName(t)),
          const SizedBox(height: AppSpace.s8),
          Wrap(spacing: AppSpace.s12, runSpacing: AppSpace.s8, children: [
            for (final id in ids) _face(l, id, names[id] ?? '', color: teamColor(t)),
          ]),
        ],
      ]));

  Widget _benchCard(Lineup l, Map<String, String> names, List<String> mvp, bool over) {
    final t = context.text;
    return StadiumCard(
      semanticsId: 'match_bench',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: TeamDot(color: TeamColors.c, label: '${teamName(kTeamC)} · ${tr('על הספסל', 'on the bench')}')),
          if (!over) Text(tr('עולה נגד המנצחת', 'Plays the winners'), style: t.caption),
        ]),
        const SizedBox(height: AppSpace.s12),
        Wrap(spacing: AppSpace.s4, runSpacing: AppSpace.s12, children: [
          for (final id in l.bench) _face(l, id, names[id] ?? '', color: TeamColors.c, ring: mvp.contains(id)),
        ]),
        if (l.waiting.isNotEmpty) ...[
          const SizedBox(height: AppSpace.s12),
          Divider(height: 1, color: context.colors.border),
          const SizedBox(height: AppSpace.s12),
          Semantics(identifier: 'match_waiting', container: true, child: Row(children: [
            StatusBadge(label: tr('בהמתנה', 'Waiting'), tone: StatusTone.warning),
            const SizedBox(width: AppSpace.s8),
            Expanded(child: Text(tr('לפי סדר ההרשמה', 'In sign-up order'), style: t.caption)),
          ])),
          const SizedBox(height: AppSpace.s12),
          Wrap(spacing: AppSpace.s4, runSpacing: AppSpace.s12, children: [
            for (final id in l.waiting) _face(l, id, names[id] ?? ''),
          ]),
        ],
      ]),
    );
  }

  /// A circle with the name under it; without a [color], the neutral one.
  /// Yours says "אתה" on the accent tint.
  Widget _face(Lineup l, String id, String name, {Color? color, bool ring = false}) => InkWell(
    onTap: () => _openPlayer(l, id),
    borderRadius: BorderRadius.circular(AppRadius.sm),
    child: SizedBox(width: AppSize.touch, child: Column(mainAxisSize: MainAxisSize.min, children: [
      AppAvatar(name: name, color: color, ring: ring),
      const SizedBox(height: AppSpace.s4),
      if (id == _uid)
        DecoratedBox(
          decoration: BoxDecoration(color: context.colors.accentSoft, borderRadius: BorderRadius.circular(AppRadius.sm)),
          child: Padding(padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s4),
            child: Text(tr('אתה', 'You'), maxLines: 1, textAlign: TextAlign.center,
              style: context.text.caption.copyWith(color: context.colors.accentText))))
      else
        Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
          style: context.text.caption.copyWith(color: context.colors.textPrimary)),
    ])),
  );

  /// Who answered what, each in its own small row.
  Widget _answers(Lineup l, bool amIn, bool over) {
    final c = context.colors;
    final t = context.text;
    final marked = missedIds(_b);
    final missed = [for (final id in _roster.keys) if (marked.contains(id)) id];
    final movedUp = movedUpWaiting(_b);
    final waitNames = bookingWaitNames(_b);
    final waitFrom = pastTeams(_b, racket: _racket).length;
    Widget row(String id, String label, List<String> ids) => Padding(
      padding: const EdgeInsetsDirectional.only(top: AppSpace.s16),
      child: Semantics(identifier: id, container: true, explicitChildNodes: true, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$label · ${ids.length}', style: t.label),
        const SizedBox(height: AppSpace.s8),
        Wrap(spacing: AppSpace.s12, runSpacing: AppSpace.s8, children: [
          for (final p in ids)
            Semantics(identifier: 'player_$p', container: true, child: InkWell(
              onTap: () => _openPlayer(l, p),
              borderRadius: BorderRadius.circular(AppRadius.full),
              child: p == _uid ? _youTag(avatar: AppAvatar(name: _roster[p] ?? '', size: 24)) : Row(mainAxisSize: MainAxisSize.min, children: [
                AppAvatar(name: _roster[p] ?? '', size: 24),
                const SizedBox(width: AppSpace.s8),
                ConstrainedBox(constraints: const BoxConstraints(maxWidth: 200), child: Text(
                  '${_roster[p]}', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.label.copyWith(color: c.textPrimary))),
              ]),
            )),
        ]),
      ])),
    );
    return StadiumCard(
      semanticsId: 'match_answers',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(over ? tr('מי אישר הגעה', 'Who said yes') : tr('מי מגיע?', "Who's coming?"), style: t.h2),
        const SizedBox(height: AppSpace.s12),
        playersFill(have: l.coming.length, max: bookingMaxPlayers(_b), amount: shownAmount(_b), over: over, waiting: waitNames.length),
        // Once drawn, everyone coming is on the pitch or the bench above.
        if (!l.drawn && l.coming.isNotEmpty) row('answers_yes', tr('מגיעים', 'Coming'), l.coming),
        if (l.maybe.isNotEmpty) row('answers_maybe', tr('אולי', 'Maybe'), l.maybe),
        // Moved up from the waiting list: the organizer can take them out, and the next one moves up.
        if (movedUp.isNotEmpty) row('answers_moved_up', tr('עלה מההמתנה · עוד לא ענה', 'Moved up · no answer yet'), movedUp),
        if (l.noAnswer.any((id) => !movedUp.contains(id)))
          row('answers_none', tr('עוד לא ענו', 'No answer yet'), [for (final id in l.noAnswer) if (!movedUp.contains(id)) id]),
        if (waitNames.isNotEmpty) _waitingRow(waitNames, waitFrom, over),
        if (l.out.isNotEmpty) row('answers_no', tr('לא מגיעים', 'Not coming'), l.out),
        if (over && _isBooker && missed.isNotEmpty) row('answers_missed', tr('לא הגיעו', "Didn't come"), missed),
        if (amIn && !over) ...[
          const SizedBox(height: AppSpace.s16),
          Builder(builder: (button) => BrandButton(brand: Brand.whatsapp, label: tr('שלח לווטסאפ', 'Send to WhatsApp'),
            semanticsId: 'room_whatsapp', onPressed: () => _toWhatsApp(button))),
        ],
      ]),
    );
  }

  /// The full game's waiting list, numbered in line (after any past three
  /// teams, [from]). The organizer taps a name to take it off.
  Widget _waitingRow(Map<String, String> names, int from, bool over) {
    final c = context.colors;
    final t = context.text;
    final manage = _isBooker && widget.open != null && !over;
    return Padding(
      padding: const EdgeInsetsDirectional.only(top: AppSpace.s16),
      child: Semantics(identifier: 'answers_waiting', container: true, explicitChildNodes: true, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${tr('בהמתנה', 'Waiting')} · ${tr('לפי סדר ההרשמה', 'in sign-up order')}', style: t.label),
        const SizedBox(height: AppSpace.s8),
        Wrap(spacing: AppSpace.s12, runSpacing: AppSpace.s8, children: [
          for (final (i, e) in names.entries.indexed)
            Semantics(identifier: 'waiting_${e.key}', container: true, button: manage, child: InkWell(
              onTap: manage ? () => _removeWaiting(e.key, e.value) : null,
              borderRadius: BorderRadius.circular(AppRadius.full),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text('${from + i + 1}.', style: t.label.tabular),
                const SizedBox(width: AppSpace.s4),
                if (e.key == _uid) _youTag(avatar: AppAvatar(name: e.value, size: 24)) else ...[
                  AppAvatar(name: e.value, size: 24),
                  const SizedBox(width: AppSpace.s8),
                  ConstrainedBox(constraints: const BoxConstraints(maxWidth: 200), child: Text(
                    e.value, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.label.copyWith(color: c.textPrimary))),
                ],
              ]),
            )),
        ]),
      ])),
    );
  }

  /// The vote (one each, for three days), then the result.
  Widget _mvpBox(bool open) {
    final c = context.colors;
    final t = context.text;
    final votes = widget.votes;
    if (open && !votes.containsKey(_uid)) {
      return StadiumCard(semanticsId: 'mvp_vote', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('מי ה-MVP של המשחק?', 'Who was the MVP?'), style: t.h2),
        const SizedBox(height: AppSpace.s4),
        Text(tr('הצבעה אחת לכל שחקן, ואי אפשר לשנות אחר כך.', "One vote each. It can't be changed later."), style: t.label),
        const SizedBox(height: AppSpace.s8),
        Wrap(spacing: AppSpace.s8, children: [
          for (final e in _roster.entries)
            if (e.key != _uid)
              AppChip(label: e.value, icon: Icons.star_outline_rounded, semanticsId: 'mvp_vote_${e.key}',
                onTap: () => _try(() => widget.onVote(e.key))),
        ]),
      ]));
    }
    final tally = mvpTally(votes);
    return StadiumCard(semanticsId: 'mvp_result', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Icon(Icons.emoji_events_outlined, color: c.accentText, size: AppSize.icon),
        const SizedBox(width: AppSpace.s8),
        Expanded(child: Text('MVP: ${tally.winners.map((w) => _roster[w] ?? '').join(', ')}', style: t.h2)),
      ]),
      const SizedBox(height: AppSpace.s12),
      for (final e in tally.counts)
        Padding(padding: const EdgeInsetsDirectional.only(bottom: AppSpace.s4), child: Row(children: [
          Expanded(child: Text(_roster[e.key] ?? '', style: t.body)),
          Text(e.value == 1 ? tr('קול אחד', '1 vote') : tr('${e.value} קולות', '${e.value} votes'), style: t.label.tabular),
        ])),
      Text(tr('${votes.length} מתוך ${_roster.length} הצביעו', '${votes.length} of ${_roster.length} voted'), style: t.caption),
    ]));
  }

  /// A push's link opens the room at the switch or the requests: scrolled
  /// there once, after the frame that shows it. Requests that were already
  /// answered fall back to the switch.
  void _scrollToFocus() {
    final focus = widget.focus;
    if (_focused || focus.isEmpty) return;
    if (focus == 'requests' && widget.requests == null) return; // still loading
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_focused || !mounted) return;
      final target = (focus == 'requests' ? _requestsKey.currentContext : null) ?? _openKey.currentContext;
      if (target == null) return;
      _focused = true;
      Scrollable.ensureVisible(target, alignment: 0.1, duration: const Duration(milliseconds: 250), curve: Curves.easeOutCubic);
    });
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.now ?? DateTime.now();
    final l = lineupOf(_b);
    final amIn = _roster.containsKey(_uid);
    final over = bookingOver(_b, now);
    final open = amIn && mvpOpen(_b, now) && _roster.length >= 2;
    // While the vote is open, the result waits until you voted yourself.
    final showMvp = over && widget.votes.isNotEmpty && (!open || widget.votes.containsKey(_uid));
    final mvp = showMvp ? mvpTally(widget.votes).winners : const <String>[];
    final court = bookingCourt(_b);
    final joined = widget.joined && !_joinedClosed && !over ? joinedNote(_b, _uid, racket: _racket) : null;
    final openGame = _isBooker ? widget.open : null;
    final requests = [for (final r in widget.requests ?? const <JoinRequest>[]) if (!widget.blocked.contains(r.uid)) r];
    // On the waiting list (also a player who said "not coming" and waits to come back).
    final waiting = bookingWaitIds(_b).contains(_uid) ? waitPlace(_b, _uid, racket: _racket) : 0;
    _scrollToFocus();

    return MatchRoomFrame(
      actions: [
        if (amIn && !over)
          Builder(builder: (button) => CircleIconButton(
            icon: sharesLinks ? Icons.share_outlined : Icons.link_rounded,
            tooltip: sharesLinks ? tr('שתף את המשחק', 'Share game') : tr('העתק קישור למשחק', 'Copy game link'),
            semanticsId: 'room_share',
            onPressed: () => shareOrCopyLink(button, link: bookingInviteLink(widget.bookingId, _b),
              title: '${_b['stadiumName'] ?? ''} ${_b['date'] ?? ''}'.trim(),
              copied: tr('הקישור למשחק הועתק', 'Game link copied')))),
      ],
      footer: !(amIn && !over) ? null : AppBottomBar(child: PrimaryButton(label: tr('הזמן חברים', 'Invite friends'),
        icon: Icons.person_add_alt_rounded, semanticsId: 'room_invite', onPressed: _invite)),
      child: ListView(padding: const EdgeInsetsDirectional.only(top: AppSpace.s8, bottom: AppSpace.section), children: [
        Center(child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: AppSize.column),
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.screen),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (joined != null) ...[
                _joinedCard(joined),
                const SizedBox(height: AppSpace.s12),
              ],
              _header(now),
              if (bookingNotWithCourt(_b) && !over) ...[
                const SizedBox(height: AppSpace.s12),
                AppNotice(semanticsId: 'room_not_connected', tone: StatusTone.info, text: notConnectedNote),
              ],
              // There's no "booking done" window here, so reminders are offered in the room.
              if (isOwnGame(_b) && amIn && !over && !isGuestUser) const PushPromptBanner(),
              if (waiting > 0 && !over) ...[
                const SizedBox(height: AppSpace.s16),
                _waitCard(waiting),
              ],
              if (amIn && !over) ...[
                // Moved up from the waiting list: the spot is theirs once they say "coming".
                if (movedUpWaiting(_b).contains(_uid)) ...[
                  const SizedBox(height: AppSpace.s16),
                  AppNotice(semanticsId: 'room_moved_up_note', tone: StatusTone.accent, icon: Icons.celebration_outlined,
                    text: tr('התפנה מקום ונכנסת למשחק! ענה "מגיע" כדי לשמור את המקום.',
                        'A spot freed up and you\'re in! Answer "I\'m in" to keep it.')),
                ]
                // Approved through the open game: the organizer counts on an answer.
                else if (cameThroughOpenGame(_b, _uid) && bookingAttendance(_b)[_uid] == null) ...[
                  const SizedBox(height: AppSpace.s16),
                  AppNotice(semanticsId: 'room_approved_note', tone: StatusTone.accent, icon: Icons.check_circle_outline_rounded,
                    text: tr('אושרת למשחק. ענה "מגיע" כדי שהמארגן יספור עליך.',
                        "You're approved for the game. Answer \"I'm in\" so the organizer counts you.")),
                ],
                const SizedBox(height: AppSpace.s16),
                _rsvp(bookingAttendance(_b)[_uid]),
              ],
              if (amIn && widget.onPick != null && canPick(_b, l, _uid, over: over)) ...[
                const SizedBox(height: AppSpace.s12),
                _pickRow(l),
              ],
              if (openGame != null && showOpenSwitch(_b, _uid, now)) ...[
                const SizedBox(height: AppSpace.s16),
                KeyedSubtree(key: _openKey, child: OpenGameSwitch(b: _b, uid: _uid, now: now, racket: _racket,
                  pending: requests.length, actions: openGame)),
              ],
              if (openGame != null && requests.isNotEmpty && !over) ...[
                const SizedBox(height: AppSpace.s24),
                KeyedSubtree(key: _requestsKey, child: OpenRequests(requests: requests, b: _b, actions: openGame,
                  onReport: widget.safety == null ? null : (r) => reportPlayer(context, widget.safety!, uid: r.uid, name: r.name,
                    where: 'request', bookingId: widget.bookingId),
                  onBlock: widget.safety == null ? null : _blockRequest)),
              ],
              if (open || showMvp) ...[
                const SizedBox(height: AppSpace.s16),
                _mvpBox(open),
              ],
              const SizedBox(height: AppSpace.s16),
              _teams(l, mvp, over),
              const SizedBox(height: AppSpace.s12),
              _answers(l, amIn, over),
              if (court != null && courtHasLocation(court) && !over) ...[
                const SizedBox(height: AppSpace.s12),
                navigateButtons(context, court),
              ],
            ]),
          ),
        )),
      ]),
    );
  }
}

class _RoomSkeleton extends StatelessWidget {
  const _RoomSkeleton();

  @override
  Widget build(BuildContext context) => Center(child: ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: AppSize.column),
    child: ListView(padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.screen, vertical: AppSpace.s8), children: const [
      Skeleton.card(height: 96),
      SizedBox(height: AppSpace.s16),
      Skeleton.card(height: AppSize.button),
      SizedBox(height: AppSpace.s32),
      Skeleton.card(height: MatchPitch.height),
      SizedBox(height: AppSpace.s12),
      Skeleton.card(height: 104),
    ]),
  ));
}
