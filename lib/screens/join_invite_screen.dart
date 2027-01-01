import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../games/open_games.dart' show openProblemText;
import '../excel_report.dart' show reportBookingStart;
import '../home/attendance.dart' show kAttendMaybe, kAttendYes, kWaitMax;
import '../home/match_room.dart';
import '../home/next_game.dart' show gameDayLabel, hhmm, missingLabel;
import '../services/auth_service.dart' show requireAccount;
import '../services/booking_logic.dart' show bookingDateIsUpcoming;
import '../services/catalog.dart' show bookingNotWithCourt, bookingPlaceId, notConnectedNote, venueForStadium;
import '../services/join_game.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/design/design.dart';
import 'login_screen.dart';

// ==================== JOIN FROM A LINK ====================
// What ?join=<booking id> opens, in the app and on the website: whose game,
// when and who's on the list (from its public copy, booking_slots), then
// one question, "put you on the list?". Yes or maybe puts them in (through
// the server, with the link's secret) and opens the match room with where
// they stand on top; "not this time" goes Home. Already in the game (or on
// its waiting list): straight to the match room. A full game offers its
// waiting list instead ("המשחק מלא · להיכנס לרשימת ההמתנה?"). A link
// without a secret (sent before links had one, or replaced by the
// organizer) asks for the 4-digit code.

enum InviteState { open, inGame, full, cancelled, past, signedOut }

/// Players the game takes: the booking's limit, else 15 (older football
/// bookings, as joining with a code allows).
int inviteLimit(Map<String, dynamic> b) => (b['maxPlayers'] as num?)?.toInt() ?? 15;

/// First names of who's in, in sign-up order.
List<String> invitePlayers(Map<String, dynamic> b) =>
    [for (final n in (b['players'] as List?) ?? const []) if ('$n'.trim().isNotEmpty) '$n'.trim()];

/// Who's on the list in one line: the first [shown] names, then "ועוד X"
/// for the rest of the [count] players (names or not).
String inviteNames(List<String> names, int count, {int shown = 6}) {
  final first = names.take(shown).toList();
  final more = count - first.length;
  if (first.isEmpty) return '';
  final list = first.join(', ');
  return more > 0 ? tr('$list ועוד $more', '$list and $more more') : list;
}

/// Players holding a spot: the server's count of those who didn't say "not
/// coming" (listed), else everyone on the list.
int inviteCount(Map<String, dynamic> b) {
  final listed = (b['listed'] as num?)?.toInt();
  if (listed != null) return listed;
  final ids = (b['playerIds'] as List?) ?? const [];
  return ids.isNotEmpty ? ids.length : invitePlayers(b).length;
}

/// Who waits for a spot in a full game.
List<String> inviteWaitIds(Map<String, dynamic> b) => [for (final id in (b['waitIds'] as List?) ?? const []) '$id'];

/// No spot left: everyone waiting comes before a new player.
bool inviteFull(Map<String, dynamic> b) => inviteCount(b) + inviteWaitIds(b).length >= inviteLimit(b);

/// The game is over: a day gone by, or today past its end ("20:00 - 21:30";
/// two hours from the start when the end isn't there).
bool invitePast(Map<String, dynamic> b, DateTime now) {
  if (!bookingDateIsUpcoming(b['date'] as String?, now)) return true;
  final start = reportBookingStart(b, now);
  if (start == null) return false;
  var end = start.add(const Duration(hours: 2));
  final to = '${b['time'] ?? ''}'.split('-');
  final hm = to.length == 2 ? to[1].trim().split(':') : const <String>[];
  if (hm.length == 2 && int.tryParse(hm[0]) != null && int.tryParse(hm[1]) != null) {
    end = DateTime(start.year, start.month, start.day, int.parse(hm[0]), int.parse(hm[1]));
    if (!end.isAfter(start)) end = end.add(const Duration(days: 1)); // past midnight
  }
  return now.isAfter(end);
}

/// What the link shows to [uid] (null: nobody signed in). [b] null: the
/// booking is gone (cancelled). Someone in the game goes to the room, also
/// after it (the MVP vote is there).
InviteState inviteState(Map<String, dynamic>? b, {required String? uid, required DateTime now}) {
  if (uid == null) return InviteState.signedOut;
  if (b == null) return InviteState.cancelled;
  if (b['userId'] == uid || ((b['playerIds'] as List?) ?? const []).contains(uid) || inviteWaitIds(b).contains(uid)) {
    return InviteState.inGame;
  }
  if (invitePast(b, now)) return InviteState.past;
  if (inviteFull(b)) return InviteState.full;
  return InviteState.open;
}

/// Firestore, sign-in and the next screens. Tests replace it.
class InviteBackend {
  const InviteBackend();
  String? get uid => FirebaseAuth.instance.currentUser?.uid;
  /// A real account (not a guest).
  bool get member => !(FirebaseAuth.instance.currentUser?.isAnonymous ?? true);
  /// The booking's public copy with its id; null when it's gone.
  Future<Map<String, dynamic>?> load(String id) async {
    final d = await FirebaseFirestore.instance.collection('booking_slots').doc(id).get();
    return d.exists ? {'id': d.id, ...d.data()!} : null;
  }
  /// Null when it worked, else what to show; [joined] gets the game's id.
  Future<String?> join(Map<String, dynamic> b, String answer, {String token = '', String code = '',
      void Function(String bookingId)? joined}) =>
      joinBooking(bookingId: '${b['id'] ?? ''}', token: token, code: code, answer: answer, joined: joined);
  /// The waiting list of a full game (or a spot, if one freed up): null
  /// when it worked, else what to show; [waiting] gets the place in line.
  Future<String?> wait(Map<String, dynamic> b, {String token = '', String code = '',
      void Function(String bookingId)? joined, void Function(int place)? waiting}) =>
      joinBooking(bookingId: '${b['id'] ?? ''}', token: token, code: code, waitlist: true, joined: joined, waiting: waiting);
  /// Guests are asked to sign in, accounts without a phone to add one.
  Future<bool> account(BuildContext context) => requireAccount(context);
  /// [joinedAs]: the answer they just joined with (the confirmation on top);
  /// [focus]: where the room scrolls to ('open', 'requests').
  Widget room(String bookingId, {String? joinedAs, String focus = ''}) =>
      MatchRoomScreen(bookingId: bookingId, joined: joinedAs != null, focus: focus);
  Widget signIn() => const LoginScreen();
}

@visibleForTesting
InviteBackend inviteBackend = const InviteBackend();

/// What the waiting-list button sends as its "answer".
const String kWait = 'wait';

class JoinInviteScreen extends StatefulWidget {
  final String bookingId;
  /// The link's secret (&k=): the server lets a new player in with it.
  final String token;
  /// Where the match room opens (&focus=), for someone already in the game.
  final String focus;
  /// Today, for the preview and the tests.
  final DateTime? now;
  /// Sample data for the design preview; else [inviteBackend].
  final InviteBackend? backend;
  const JoinInviteScreen({super.key, required this.bookingId, this.token = '', this.focus = '', this.now, this.backend});
  @override
  State<JoinInviteScreen> createState() => _JoinInviteScreenState();
}

class _JoinInviteScreenState extends State<JoinInviteScreen> {
  InviteBackend get _api => widget.backend ?? inviteBackend;
  Map<String, dynamic>? _b;
  InviteState? _state;
  bool _failed = false;
  String? _saving;
  String _error = '';
  /// No secret in the link (or the server didn't know it): the code instead.
  late bool _needCode = widget.token.isEmpty;
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  bool get _codeOk => RegExp(r'^\d{4}$').hasMatch(_code.text.trim());

  DateTime get _now => widget.now ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _failed = false; _state = null; });
    final uid = _api.uid;
    if (uid == null) {
      setState(() => _state = InviteState.signedOut);
      return;
    }
    try {
      final b = await _api.load(widget.bookingId);
      if (!mounted) return;
      final state = inviteState(b, uid: uid, now: _now);
      setState(() { _b = b; _state = state; });
      if (state == InviteState.inGame) _toRoom();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _toRoom({String? joinedAs, String? id}) => Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => _api.room(id ?? widget.bookingId, joinedAs: joinedAs, focus: joinedAs == null ? widget.focus : '')));

  /// Back to this invite after signing in (openPendingJoin), with its secret.
  void _comeBack() {
    pendingJoinBookingId = widget.bookingId;
    pendingJoinToken = widget.token;
    pendingJoinFocus = widget.focus;
  }

  void _home() => Navigator.of(context).popUntil((r) => r.isFirst);

  /// Sign in, then this invite again (openPendingJoin after signing in).
  void _signIn() {
    _comeBack();
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => _api.signIn()));
  }

  /// [answer]: 'yes' or 'maybe'; [kWait]: the waiting list of a full game.
  Future<void> _answer(String answer) async {
    // A guest signs in first; signing in brings them back here.
    _comeBack();
    final ok = await _api.account(context);
    if (ok || _api.member) {
      pendingJoinBookingId = null;
      pendingJoinToken = '';
      pendingJoinFocus = '';
    }
    if (!ok || !mounted) return;
    setState(() { _saving = answer; _error = ''; });
    var id = widget.bookingId;
    final token = _needCode ? '' : widget.token;
    final code = _needCode ? _code.text.trim() : '';
    final err = answer == kWait
        ? await _api.wait(_b!, token: token, code: code, joined: (joinedId) => id = joinedId)
        : await _api.join(_b!, answer, token: token, code: code, joined: (joinedId) => id = joinedId);
    if (!mounted) return;
    if (err == null) {
      _toRoom(joinedAs: answer, id: id);
      return;
    }
    // The organizer made a new link since: the code still works (the
    // notice above the field says so).
    final badLink = err == openProblemText('bad_link');
    // A game that just filled up: the full state below offers the waiting list instead.
    final full = err == openProblemText('full');
    setState(() { _saving = null; _error = badLink || full ? '' : err; if (badLink) _needCode = true; });
    // Someone may have taken the last spot: show the game as it is now.
    try {
      final b = await _api.load(widget.bookingId);
      if (mounted) setState(() { _b = b; _state = inviteState(b, uid: _api.uid, now: _now); });
    } catch (_) {/* keep what's shown */}
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppTopBar(title: tr('הזמנה למשחק', 'Game invite'), showBack: true, maxWidth: 480),
    body: _body(),
  );

  Widget _body() {
    if (_failed) {
      return EmptyState(icon: Icons.wifi_off_rounded, semanticsId: 'invite_failed',
        title: tr('לא הצלחנו לפתוח את ההזמנה', "Couldn't open the invite"),
        subtitle: tr('בדוק את החיבור ונסה שוב', 'Check your connection and try again'),
        actionLabel: tr('נסה שוב', 'Try again'), onAction: _load);
    }
    switch (_state) {
      case null || InviteState.inGame:
        return const PageList(maxWidth: 480, children: [Skeleton(height: 32, width: 200), SizedBox(height: AppSpace.s16), Skeleton.card(height: 180)]);
      case InviteState.signedOut:
        return EmptyState(icon: Icons.login_rounded, semanticsId: 'invite_sign_in',
          title: tr('הוזמנת למשחק', "You're invited to a game"),
          subtitle: tr('כדי לראות את המשחק ולהצטרף צריך להתחבר', 'Sign in to see the game and join'),
          actionLabel: tr('כניסה', 'Sign in'), onAction: _signIn);
      case InviteState.cancelled:
        return EmptyState(icon: Icons.event_busy_rounded, semanticsId: 'invite_cancelled',
          title: tr('המשחק בוטל', 'This game was cancelled'),
          subtitle: tr('ההזמנה הזו כבר לא קיימת', 'This booking no longer exists'),
          actionLabel: tr('לדף הבית', 'Go to Home'), onAction: _home);
      case InviteState.past:
        return EmptyState(icon: Icons.event_busy_rounded, semanticsId: 'invite_past',
          title: tr('המשחק כבר הסתיים', 'This game is over'),
          subtitle: tr('אפשר למצוא משחק אחר בדף הבית', 'Find another game on Home'),
          actionLabel: tr('לדף הבית', 'Go to Home'), onAction: _home);
      case InviteState.open || InviteState.full:
        return _invite(_state == InviteState.full);
    }
  }

  Widget _invite(bool full) {
    final c = context.colors;
    final t = context.text;
    final b = _b!;
    final start = reportBookingStart(b, _now);
    final court = '${b['stadiumName'] ?? ''}'.trim();
    final venue = '${venueForStadium(bookingPlaceId(b))?['name'] ?? ''}'.trim();
    final organizer = '${b['userName'] ?? ''}'.trim();
    final players = invitePlayers(b);
    final count = inviteCount(b);
    final limit = inviteLimit(b);
    final names = inviteNames(players, count);
    final busy = _saving != null;
    final waiting = inviteWaitIds(b).length;
    return PageList(maxWidth: 480, children: [
      Text(organizer.isEmpty ? tr('הוזמנת למשחק', "You're invited to a game")
          : tr('הוזמנת למשחק של $organizer', "You're invited to $organizer's game"), style: t.h1),
      const SizedBox(height: AppSpace.s16),
      StadiumCard(semanticsId: 'invite_card', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(start == null ? '${b['time'] ?? ''}' : hhmm(start), style: t.display, textDirection: TextDirection.ltr),
            const SizedBox(height: AppSpace.s4),
            Text([
              if (start != null) gameDayLabel(start) else '${b['day'] ?? ''} ${b['date'] ?? ''}'.trim(),
              if (court.isNotEmpty) court,
              if (venue.isNotEmpty && venue != court) venue,
            ].join(' · '), style: t.label, maxLines: 2, overflow: TextOverflow.ellipsis),
          ])),
          const SizedBox(width: AppSpace.s12),
          Semantics(identifier: 'invite_count', container: true, child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text.rich(TextSpan(children: [
              TextSpan(text: '$count', style: t.h1.tabular),
              TextSpan(text: '/$limit', style: t.h2.tabular.copyWith(color: c.textSecondary)),
            ]), textDirection: TextDirection.ltr),
            Text(tr('שחקנים', 'players'), style: t.caption),
          ])),
        ]),
        if (names.isNotEmpty) ...[
          const SizedBox(height: AppSpace.s16),
          Divider(height: 1, color: c.border),
          const SizedBox(height: AppSpace.s16),
          Text(tr('ברשימה', 'On the list'), style: t.label),
          const SizedBox(height: AppSpace.s8),
          Semantics(identifier: 'invite_names', container: true, child: Row(children: [
            // No "+N" circle: the names line says how many more.
            AvatarStack(names: players.take(4).toList(), max: 4),
            const SizedBox(width: AppSpace.s12),
            Expanded(child: Text(names, style: t.bodyStrong, maxLines: 2, overflow: TextOverflow.ellipsis)),
          ])),
        ],
        const SizedBox(height: AppSpace.s12),
        Text(full && waiting > 0
            ? tr('$waiting בהמתנה', '$waiting waiting')
            : missingLabel(limit - count), style: t.label),
      ])),
      if (bookingNotWithCourt(b)) ...[
        const SizedBox(height: AppSpace.s12),
        AppNotice(semanticsId: 'invite_not_connected', tone: StatusTone.info, text: notConnectedNote),
      ],
      const SizedBox(height: AppSpace.s24),
      if (_error.isNotEmpty) ...[
        AppNotice(tone: StatusTone.danger, icon: Icons.error_outline_rounded, text: _error),
        const SizedBox(height: AppSpace.s16),
      ],
      if (full && waiting >= kWaitMax) ...[
        AppNotice(semanticsId: 'invite_full', icon: Icons.group_off_outlined,
          text: tr('המשחק מלא ($count/$limit), וגם רשימת ההמתנה מלאה.', 'The game is full ($count/$limit), and so is the waiting list.')),
        const SizedBox(height: AppSpace.s16),
        ButtonWidth(child: SecondaryButton(label: tr('לדף הבית', 'Go to Home'), semanticsId: 'invite_home', onPressed: _home)),
      ] else ...[
        if (_needCode) ...[
          AppNotice(semanticsId: 'invite_old_link', icon: Icons.link_off_rounded,
            text: tr('הקישור הזה כבר לא מכניס למשחק. הקלד את קוד ההצטרפות (4 ספרות) שקיבלת מהמארגן.',
                "This link no longer lets you in. Type the 4-digit join code the organizer sent you.")),
          const SizedBox(height: AppSpace.s16),
          AppTextField(controller: _code, label: tr('קוד הצטרפות', 'Join code'), hint: '0000', semanticsId: 'invite_code',
            keyboardType: TextInputType.number, forceLtr: true, maxLength: 4,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly], onChanged: (_) => setState(() {})),
          const SizedBox(height: AppSpace.s16),
        ],
        if (full) ...[
          Semantics(identifier: 'invite_full', header: true, child: Text(
            tr('המשחק מלא · להיכנס לרשימת ההמתנה?', 'The game is full · join the waiting list?'), style: t.h2)),
          const SizedBox(height: AppSpace.s4),
          Text(tr('כשמתפנה מקום, הראשון בהמתנה נכנס למשחק אוטומטית ומקבל הודעה. עד $kWaitMax בהמתנה.',
              'When a spot frees up, the first in line gets it automatically and is told. Up to $kWaitMax can wait.'), style: t.label),
          const SizedBox(height: AppSpace.s16),
          ButtonWidth(child: PrimaryButton(label: tr('היכנס לרשימת ההמתנה', 'Join the waiting list'), semanticsId: 'invite_waitlist',
            icon: Icons.hourglass_top_rounded,
            loading: _saving == kWait, onPressed: busy || (_needCode && !_codeOk) ? null : () => _answer(kWait))),
          const SizedBox(height: AppSpace.s8),
          Center(child: GhostButton(label: tr('לא הפעם', 'Not this time'), semanticsId: 'invite_not_now',
            onPressed: busy ? null : _home)),
        ] else ...[
          Semantics(header: true, child: Text(tr('להכניס אותך לרשימה?', 'Put you on the list?'), style: t.h2)),
          const SizedBox(height: AppSpace.s4),
          Text(tr('אפשר לשנות את התשובה אחר כך בחדר המשחק.', 'You can change your answer later in the match room.'), style: t.label),
          const SizedBox(height: AppSpace.s16),
          ButtonWidth(child: PrimaryButton(label: tr('כן, אני מגיע', "Yes, I'm in"), semanticsId: 'invite_yes',
            loading: _saving == kAttendYes, onPressed: busy || (_needCode && !_codeOk) ? null : () => _answer(kAttendYes))),
          const SizedBox(height: AppSpace.s12),
          ButtonWidth(child: SecondaryButton(label: tr('אולי', 'Maybe'), semanticsId: 'invite_maybe',
            onPressed: busy || (_needCode && !_codeOk) ? null : () => _answer(kAttendMaybe))),
          const SizedBox(height: AppSpace.s8),
          Center(child: GhostButton(label: tr('לא הפעם', 'Not this time'), semanticsId: 'invite_not_now',
            onPressed: busy ? null : _home)),
        ],
      ],
    ]);
  }
}
