import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'games_logic.dart';
import '../theme/colors.dart';
import '../services/auth_service.dart';
import '../services/catalog.dart';
import '../services/contact_share.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/app_bars.dart';
import '../widgets/court_info.dart';
import 'community_courts.dart';
import 'game_create.dart';
import '../school/school_admin.dart';
import '../widgets/design/design.dart';

// ==================== PLAYER GAMES: THE GAME PAGE ====================
// What the shared link opens (?game=CODE): the game, who's in, who waits,
// and join / leave. Joining is one transaction: a seat while there is room,
// else the waitlist, else full (firestore.rules checks the counters). A guest
// joins with a name and a phone. When someone leaves, the server moves the
// first waiting player in (functions/games.js).

Future<T> _retrySeat<T>(Future<T> Function() run) async {
  for (var i = 0; ; i++) {
    try {
      return await run();
    } on FirebaseException catch (e) {
      final retry = e.code == 'permission-denied' || e.code == 'aborted' || e.code == 'failed-precondition' || e.code == 'unavailable';
      if (!retry || i >= 11) rethrow;
      // Back off longer each time (with jitter), so a burst of players
      // joining the moment registration opens all get through.
      final cap = 80 * (1 << (i < 5 ? i : 5));
      await Future<void>.delayed(Duration(milliseconds: cap ~/ 2 + DateTime.now().microsecond % cap));
    }
  }
}

/// Joins [gameId]: returns confirmed / waitlisted / full.
Future<String> joinPlayerGame({
  required String gameId,
  required String code,
  required String name,
  required String fullName,
  String phone = '',
  String email = '',
}) {
  final db = FirebaseFirestore.instance;
  final uid = FirebaseAuth.instance.currentUser!.uid;
  final gRef = db.collection('games').doc(gameId);
  final pRef = gRef.collection('players').doc(uid);
  return _retrySeat(() => db.runTransaction<String>((tx) async {
    final g = (await tx.get(gRef)).data() ?? const {};
    final before = await tx.get(pRef);
    final status = joinDecision(
      confirmed: (g['confirmedCount'] as num?)?.toInt() ?? 0,
      max: (g['maxPlayers'] as num?)?.toInt() ?? 0,
      waiting: (g['waitCount'] as num?)?.toInt() ?? 0,
      waitMax: (g['waitMax'] as num?)?.toInt() ?? 0,
    );
    if (status == 'full') return 'full';
    tx.set(gRef.collection('contacts').doc(uid), {
      'fullName': fullName,
      'phone': phone,
      'email': email,
      'code': code,
    });
    final player = {'name': name, 'status': status, 'joinedAt': FieldValue.serverTimestamp(), 'guest': isGuestUser};
    if (before.exists) {
      tx.update(pRef, player);
    } else {
      tx.set(pRef, player);
    }
    tx.update(gRef, status == kGpConfirmed
        ? {'confirmedCount': ((g['confirmedCount'] as num?)?.toInt() ?? 0) + 1, 'lastSeat': uid}
        : {'waitCount': ((g['waitCount'] as num?)?.toInt() ?? 0) + 1, 'lastSeat': uid});
    return status;
  }).timeout(const Duration(seconds: 20)));
}

/// [uid] leaves (themselves, or taken out by the organizer): the seat goes
/// back in the same write.
Future<void> leavePlayerGame(String gameId, String uid, {bool byOrganizer = false}) {
  final db = FirebaseFirestore.instance;
  final gRef = db.collection('games').doc(gameId);
  final pRef = gRef.collection('players').doc(uid);
  return _retrySeat(() => db.runTransaction((tx) async {
    final g = (await tx.get(gRef)).data() ?? const {};
    final p = (await tx.get(pRef)).data() ?? const {};
    final status = p['status'] as String? ?? '';
    if (status != kGpConfirmed && status != kGpWaitlisted) return;
    tx.update(pRef, {
      'status': kGpCancelled,
      'cancelledAt': FieldValue.serverTimestamp(),
      if (byOrganizer) 'removedBy': 'organizer',
    });
    tx.update(gRef, status == kGpConfirmed
        ? {'confirmedCount': ((g['confirmedCount'] as num?)?.toInt() ?? 1) - 1, 'lastSeat': uid}
        : {'waitCount': ((g['waitCount'] as num?)?.toInt() ?? 1) - 1, 'lastSeat': uid});
  }).timeout(const Duration(seconds: 20)));
}

DateTime? ts(dynamic v) => v is Timestamp ? v.toDate() : null;

class GameScreen extends StatelessWidget {
  final String code;
  /// An open-to-everyone game opened from its court page (no code needed).
  final String? gameId;
  const GameScreen({super.key, this.code = '', this.gameId});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: PlayerAppBar(title: tr('משחק', 'Game')),
      body: gameId != null ? _GameBody(gameId: gameId!, code: code) : StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('game_codes').doc(code.toUpperCase()).snapshots(),
        builder: (context, cSnap) {
          if (cSnap.hasError) return EmptyState(icon: Icons.error_outline_rounded, title: tr('שגיאה בטעינה', "Couldn't load"));
          if (!cSnap.hasData) return const SkeletonList();
          final gameId = cSnap.data!.data()?['gameId'] as String?;
          if (gameId == null) {
            return EmptyState(icon: Icons.search_off_rounded, title: tr('לא מצאנו משחק עם הקוד הזה', 'No game with this code'));
          }
          return _GameBody(gameId: gameId, code: code.toUpperCase());
        },
      ),
    );
  }
}

class _GameBody extends StatefulWidget {
  final String gameId;
  final String code;
  const _GameBody({required this.gameId, required this.code});
  @override State<_GameBody> createState() => _GameBodyState();
}

class _GameBodyState extends State<_GameBody> {
  late final DocumentReference<Map<String, dynamic>> _ref = FirebaseFirestore.instance.collection('games').doc(widget.gameId);
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _game = _ref.snapshots();
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _players = _ref.collection('players').snapshots();
  Timer? _tick;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // Re-checks "registration opens at..." while the page is open.
    _tick = Timer.periodic(const Duration(seconds: 20), (_) { if (mounted) setState(() {}); });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _join(Map<String, dynamic> g) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    String name, fullName, phone, email;
    if (isGuestUser) {
      final form = await _guestForm();
      if (form == null || !mounted) return;
      (fullName, phone, email) = form;
      name = fullName.trim().split(RegExp(r'\s+')).first;
    } else {
      final profile = (await FirebaseFirestore.instance.collection('users').doc(user.uid).get()).data() ?? const {};
      fullName = (profile['name'] as String?) ?? user.displayName ?? '';
      name = fullName.trim().split(RegExp(r'\s+')).first;
      phone = (profile['phone'] as String?) ?? '';
      email = user.email ?? '';
    }
    if (name.isEmpty) name = tr('שחקן', 'Player');
    setState(() => _busy = true);
    try {
      final status = await joinPlayerGame(gameId: widget.gameId, code: widget.code, name: name, fullName: fullName, phone: phone, email: email);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(switch (status) {
          kGpConfirmed => tr('אתה בפנים!', "You're in!"),
          kGpWaitlisted => tr('נכנסת לרשימת ההמתנה. אם מישהו יבטל, תיכנס אוטומטית.', "You're on the waitlist. If someone cancels, you're in automatically."),
          _ => tr('המשחק מלא, גם רשימת ההמתנה', 'The game is full, waitlist too'),
        }),
        backgroundColor: status == 'full' ? colorWarning : accentGreen,
      ));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
    if (mounted) setState(() => _busy = false);
  }

  /// A guest's name, phone and (optional) email for reminders.
  Future<(String, String, String)?> _guestForm() async {
    final name = TextEditingController(), phone = TextEditingController(), email = TextEditingController();
    final key = GlobalKey<FormState>();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(tr('הרשמה למשחק', 'Sign up for the game')),
      content: Form(key: key, child: Column(mainAxisSize: MainAxisSize.min, children: [
        AppTextField(controller: name, label: tr('שם מלא', 'Full name'), prefixIcon: Icons.person_outline_rounded, semanticsId: 'game_guest_name',
          validator: (v) => (v ?? '').trim().isEmpty ? tr('כתוב שם', 'Enter a name') : null),
        const SizedBox(height: AppSpace.s12),
        AppTextField(controller: phone, label: tr('טלפון', 'Phone'), prefixIcon: Icons.phone_outlined, keyboardType: TextInputType.phone,
          semanticsId: 'game_guest_phone',
          validator: (v) => (v ?? '').replaceAll(RegExp(r'\D'), '').length < 9 ? tr('כתוב מספר טלפון', 'Enter a phone number') : null),
        const SizedBox(height: AppSpace.s12),
        AppTextField(controller: email, label: tr('מייל לתזכורת (לא חובה)', 'Email for a reminder (optional)'), prefixIcon: Icons.alternate_email_rounded,
          keyboardType: TextInputType.emailAddress, semanticsId: 'game_guest_email'),
        const SizedBox(height: AppSpace.s8),
        Text(tr('הטלפון גלוי רק למארגן.', 'Only the organizer sees your phone.'), style: uiText.label),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ביטול', 'Cancel'))),
        TextButton(onPressed: () { if (key.currentState!.validate()) Navigator.pop(ctx, true); },
          child: Text(tr('הירשם', 'Sign up'))),
      ],
    ));
    final out = ok == true ? (name.text.trim(), phone.text.trim(), email.text.trim()) : null;
    name.dispose();
    phone.dispose();
    email.dispose();
    return out;
  }

  Future<void> _leave(String uid, {bool byOrganizer = false, String who = ''}) async {
    if (!await schoolConfirm(context,
        byOrganizer ? tr('להוציא את $who מהמשחק?', 'Take $who out of the game?') : tr('לבטל את ההשתתפות?', 'Cancel your spot?'),
        tr('המקום יעבור לראשון ברשימת ההמתנה.', 'The spot goes to the first on the waitlist.'),
        byOrganizer ? tr('הוצא', 'Take out') : tr('בטל', 'Cancel'))) {
      return;
    }
    setState(() => _busy = true);
    try {
      await leavePlayerGame(widget.gameId, uid, byOrganizer: byOrganizer);
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
    if (mounted) setState(() => _busy = false);
  }

  DocumentReference<Map<String, dynamic>> _player(String uid) => _ref.collection('players').doc(uid);

  Future<void> _setPaid(String uid, Map<String, dynamic> data) async {
    try {
      await _player(uid).update(data);
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  /// The player: what they owe and how to pay the organizer; "I paid".
  Widget _payBox(Map<String, dynamic> g, Map<String, dynamic> me, String uid, int each) {
    final paid = me['paid'] as String? ?? kPaidNo;
    final bit = ((g['payBit'] as String?) ?? '').trim();
    final paybox = ((g['payPaybox'] as String?) ?? '').trim();
    final cash = g['payCash'] == true;
    final organizer = (g['organizerName'] as String?) ?? '';
    Widget method(String id, IconData icon, String label, Color color, VoidCallback onTap) =>
        Expanded(child: CompactButton(semanticsId: 'game_pay_$id', icon: icon, label: label, danger: color == colorError, onPressed: onTap));
    return Padding(padding: const EdgeInsetsDirectional.only(top: AppSpace.s12), child: StadiumCard(padding: const EdgeInsetsDirectional.all(AppSpace.s12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(tr('לשלם ל$organizer: ₪$each', 'Pay $organizer: ₪$each'),
            style: uiText.bodyStrong)),
          schoolTag(switch (paid) {
            kPaidYes => tr('שולם', 'Paid'),
            kPaidClaimed => tr('ממתין לאישור המארגן', 'Waiting for the organizer'),
            _ => tr('לא שולם', 'Not paid'),
          }, paid == kPaidYes ? accentGreen : paid == kPaidClaimed ? accentAmber : colorError),
        ]),
        Text(tr('מחולק לפי מי שבאמת נרשם, אז הסכום יכול להשתנות עד המשחק.', 'Split by who actually signed up, so it can change until the game.'),
          style: uiText.label),
        if (paid != kPaidYes) ...[
          const SizedBox(height: AppSpace.s8),
          Row(children: [
            if (bit.isNotEmpty)
              method('bit', Icons.phone_iphone_rounded, 'bit', const Color(0xFF0BB5A7), () async {
                await Clipboard.setData(ClipboardData(text: bit));
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(tr('המספר $bit הועתק. פתח את bit ושלח ₪$each, ואז לחץ "שילמתי".', 'Number $bit copied. Open bit, send ₪$each, then tap "I paid".')),
                    duration: const Duration(seconds: 5)));
                }
              }),
            if (bit.isNotEmpty && paybox.isNotEmpty) const SizedBox(width: AppSpace.s8),
            if (paybox.isNotEmpty)
              method('paybox', Icons.link_rounded, 'PayBox', const Color(0xFF00A3E0),
                () => openExternalLink(context, Uri.parse(paybox.startsWith('http') ? paybox : 'https://$paybox'))),
          ]),
          const SizedBox(height: AppSpace.s8),
          if (paid == kPaidNo)
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final m in [if (bit.isNotEmpty) 'bit', if (paybox.isNotEmpty) 'paybox', if (cash) 'cash'])
                Semantics(identifier: 'game_paid_$m', button: true, container: true, child: OutlinedButton(
                  onPressed: () => _setPaid(uid, {'paid': kPaidClaimed, 'paidMethod': m}),
                  child: Text(switch (m) {
                    'bit' => tr('שילמתי ב-bit', 'I paid with bit'),
                    'paybox' => tr('שילמתי ב-PayBox', 'I paid with PayBox'),
                    _ => tr('אשלם במזומן במגרש', "I'll pay cash at the court"),
                  }),
                )),
            ])
          else
            Align(alignment: AlignmentDirectional.centerEnd, child: GhostButton(label: tr('עוד לא שילמתי', "I haven't paid yet"), onPressed: () => _setPaid(uid, {'paid': kPaidNo}))),
        ],
      ])));
  }

  /// The organizer: who paid, who says they did, who didn't; tap to mark.
  Widget _organizerPayments(List<MapEntry<String, Map<String, dynamic>>> ins, int each) {
    final sum = paymentSummary(ins.map((e) => e.value), each);
    return StadiumCard(padding: const EdgeInsetsDirectional.all(AppSpace.s12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('שילמו ${sum.paid} מתוך ${ins.length} · ₪${sum.collected} מתוך ₪${sum.expected}',
            '${sum.paid} of ${ins.length} paid · ₪${sum.collected} of ₪${sum.expected}'),
          style: uiText.bodyStrong),
        if (sum.claimed > 0)
          Text(tr('${sum.claimed} אומרים ששילמו: בדוק ואשר', '${sum.claimed} say they paid: check and confirm'),
            style: uiText.label.copyWith(color: accentAmber)),
        const SizedBox(height: AppSpace.s8),
        for (final e in ins)
          Builder(builder: (_) {
            final paid = e.value['paid'] as String? ?? kPaidNo;
            final method = e.value['paidMethod'] as String? ?? '';
            return ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('${e.value['name'] ?? ''}', style: uiText.bodyStrong),
              subtitle: paid == kPaidClaimed || (paid == kPaidYes && method.isNotEmpty)
                  ? Text(switch (method) { 'bit' => 'bit', 'paybox' => 'PayBox', 'cash' => tr('מזומן', 'cash'), _ => '' },
                      style: uiText.label)
                  : null,
              trailing: AppChip(semanticsId: 'game_org_paid_${e.key}', label: paid == kPaidYes ? tr('שולם', 'Paid') : paid == kPaidClaimed ? tr('אשר', 'Confirm') : tr('לא שולם', 'Not paid'), selected: paid == kPaidYes, onTap: () => _setPaid(e.key, {'paid': !(paid == kPaidYes) ? kPaidYes : kPaidNo})),
            );
          }),
      ]));
  }

  static const _teamLetters = ['A', 'B', 'C', 'D'];
  String _teamLabel(String t) => switch (t) {
    'A' => tr("קבוצה א'", 'Team A'),
    'B' => tr("קבוצה ב'", 'Team B'),
    'C' => tr("קבוצה ג'", 'Team C'),
    _ => tr("קבוצה ד'", 'Team D'),
  };

  /// The organizer: random even teams from who's in (or clear them).
  Future<void> _makeTeams(List<String> ids, int teams) async {
    try {
      final batch = FirebaseFirestore.instance.batch();
      if (teams == 0) {
        for (final id in ids) {
          batch.update(_player(id), {'team': FieldValue.delete()});
        }
      } else {
        final split = splitTeams(ids, teams: teams);
        for (var t = 0; t < split.length; t++) {
          for (final id in split[t]) {
            batch.update(_player(id), {'team': _teamLetters[t]});
          }
        }
      }
      await batch.commit();
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  /// The organizer: moves one player to another team (or out of the teams).
  Future<void> _movePlayer(String id, String name, String? current, List<String> letters) async {
    final options = [
      for (final t in letters) if (t != current) t,
      if (letters.length < _teamLetters.length && !letters.contains(_teamLetters[letters.length])) _teamLetters[letters.length],
    ];
    final to = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(title: Text(tr('להעביר את $name ל...', 'Move $name to...'), style: uiText.bodyStrong)),
        for (final t in options)
          ListTile(
            leading: Icon(letters.contains(t) ? Icons.swap_horiz_rounded : Icons.group_add_outlined, color: accentGreen),
            title: Text(letters.contains(t) ? _teamLabel(t) : tr('${_teamLabel(t)} (חדשה)', '${_teamLabel(t)} (new)'),
              style: uiText.body),
            onTap: () => Navigator.pop(ctx, t)),
        if (current != null)
          ListTile(leading: Icon(Icons.person_remove_outlined, color: textSecondary),
            title: Text(tr('בלי קבוצה', 'No team'), style: uiText.body),
            onTap: () => Navigator.pop(ctx, '')),
        const SizedBox(height: AppSpace.s12),
      ])),
    );
    if (to == null || !mounted) return;
    try {
      await _player(id).update({'team': to.isEmpty ? FieldValue.delete() : to});
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  Widget _teamsBox(List<MapEntry<String, Map<String, dynamic>>> ins, bool isOrganizer, String? uid) {
    final teams = <String, List<MapEntry<String, Map<String, dynamic>>>>{};
    final noTeam = <MapEntry<String, Map<String, dynamic>>>[];
    for (final e in ins) {
      final t = e.value['team'] as String?;
      if (t != null && t.isNotEmpty) {
        teams.putIfAbsent(t, () => []).add(e);
      } else {
        noTeam.add(e);
      }
    }
    final letters = teams.keys.toList()..sort();
    String nameOf(MapEntry<String, Map<String, dynamic>> e) => '${e.value['name'] ?? ''}';
    // A name; the organizer taps it to move the player.
    Widget person(MapEntry<String, Map<String, dynamic>> e, String? team) {
      final label = Text('${nameOf(e)}${e.key == uid ? tr(' (אתה)', ' (you)') : ''}', style: uiText.body);
      if (!isOrganizer) return label;
      return Semantics(identifier: 'game_move_${e.key}', button: true, container: true, child: InkWell(
        onTap: () => _movePlayer(e.key, nameOf(e), team, letters),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Padding(padding: const EdgeInsets.symmetric(vertical: AppSpace.s4), child: Row(children: [
          Expanded(child: label),
          Icon(Icons.swap_horiz_rounded, size: 16, color: textSecondary),
        ])),
      ));
    }
    Widget box(String title, List<MapEntry<String, Map<String, dynamic>>> people, String? team, Color color) => StadiumCard(padding: const EdgeInsetsDirectional.all(AppSpace.s12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('$title (${people.length})', style: uiText.bodyStrong.copyWith(color: color)),
        const SizedBox(height: AppSpace.s4),
        for (final e in people) person(e, team),
      ]));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FieldLabel(tr('קבוצות', 'Teams')),
      if (letters.isEmpty)
        Text(isOrganizer ? tr('אפשר לחלק את מי שבפנים לקבוצות באקראי.', 'You can split who is in into random teams.')
            : tr('המארגן עוד לא חילק לקבוצות.', "The organizer hasn't made teams yet."),
          style: uiText.label)
      else ...[
        if (isOrganizer)
          Padding(padding: const EdgeInsetsDirectional.only(bottom: AppSpace.s8), child: Text(
            tr('לא אהבת את החלוקה? לחץ על שחקן כדי להעביר אותו לקבוצה אחרת.', "Don't like the split? Tap a player to move them to another team."),
            style: uiText.label)),
        AdaptiveGrid(children: [
          for (final t in letters) box(_teamLabel(t), teams[t]!, t, accentGreen),
          if (noTeam.isNotEmpty) box(tr('בלי קבוצה', 'No team yet'), noTeam, null, accentAmber),
        ]),
      ],
      if (isOrganizer && ins.length >= 2) ...[
        const SizedBox(height: AppSpace.s8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final n in [2, 3])
            CompactButton(semanticsId: 'game_teams_$n', label: letters.isEmpty ? tr('חלק ל-$n קבוצות', 'Split into $n teams') : tr('הגרלה מחדש ל-$n', 'Re-draw into $n'), icon: Icons.shuffle_rounded, onPressed: () => _makeTeams([for (final e in ins) e.key], n)),
          if (letters.isNotEmpty)
            GhostButton(label: tr('בטל חלוקה', 'Clear teams'), onPressed: () => _makeTeams([for (final e in ins) e.key], 0)),
        ]),
      ],
    ]);
  }

  /// After the game (for 3 days): who was the MVP? One vote each, not for
  /// yourself; the results show once you voted.
  Widget _mvpBox(List<MapEntry<String, Map<String, dynamic>>> ins, String uid) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _ref.collection('votes').snapshots(),
      builder: (context, vSnap) {
        final votes = {for (final d in vSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) d.id: (d.data()['target'] as String?) ?? ''};
        final mine = votes[uid];
        final names = {for (final e in ins) e.key: (e.value['name'] as String?) ?? ''};
        final tally = mvpTally(votes);
        return Container(
          padding: const EdgeInsets.all(AppSpace.s12),
          decoration: BoxDecoration(
            color: accentAmber.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: accentAmber.withValues(alpha: 0.4)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(tr('מי היה ה-MVP?', 'Who was the MVP?'), style: uiText.bodyStrong),
            const SizedBox(height: AppSpace.s8),
            if (mine == null)
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final e in ins.where((e) => e.key != uid))
                  AppChip(semanticsId: 'game_mvp_${e.key}', label: '${e.value['name'] ?? ''}', onTap: () async {
                      try {
                        await _ref.collection('votes').doc(uid).set({'target': e.key, 'at': FieldValue.serverTimestamp()});
                      } catch (err) {
                        if (mounted) showAppError(this.context, err);
                      }
                    }),
              ])
            else ...[
              Text(tr('הצבעת ל${names[mine] ?? ''}. התוצאות עד עכשיו:', 'You voted for ${names[mine] ?? ''}. Results so far:'),
                style: uiText.label),
              for (final c in tally.counts.take(5))
                Padding(
                  padding: const EdgeInsetsDirectional.only(top: AppSpace.s4),
                  child: Row(children: [
                    Expanded(child: Text(names[c.key] ?? '', style: uiText.bodyStrong)),
                    Text(tr('${c.value} קולות', '${c.value} votes'), style: uiText.body.copyWith(color: textSecondary)),
                  ]),
                ),
            ],
          ]),
        );
      },
    );
  }

  Future<void> _cancelGame() async {
    if (!await schoolConfirm(context, tr('לבטל את המשחק?', 'Cancel the game?'),
        tr('כל מי שנרשם יקבל הודעה.', 'Everyone signed up will be told.'), tr('בטל משחק', 'Cancel game'))) {
      return;
    }
    try {
      await _ref.update({'status': kGameCancelled});
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _game,
      builder: (context, gSnap) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _players,
        builder: (context, pSnap) {
          if (gSnap.hasError) return EmptyState(icon: Icons.error_outline_rounded, title: tr('שגיאה בטעינה', "Couldn't load"));
          final g = gSnap.data?.data();
          if (g == null) return const SkeletonList();
          final now = DateTime.now();
          final start = ts(g['startAt']) ?? now;
          final opens = ts(g['opensAt']);
          final max = (g['maxPlayers'] as num?)?.toInt() ?? 0;
          final waitMax = (g['waitMax'] as num?)?.toInt() ?? 0;
          final confirmed = (g['confirmedCount'] as num?)?.toInt() ?? 0;
          final waiting = (g['waitCount'] as num?)?.toInt() ?? 0;
          final state = gameState(now: now, startAt: start, opensAt: opens, status: g['status'] as String? ?? kGameOpen,
            confirmed: confirmed, max: max, waiting: waiting, waitMax: waitMax);
          final players = {for (final d in pSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) d.id: d.data()};
          int at(Map<String, dynamic> p) => ts(p['joinedAt'])?.millisecondsSinceEpoch ?? (1 << 52);
          final ins = players.entries.where((e) => e.value['status'] == kGpConfirmed).toList()
            ..sort((a, b) => at(a.value).compareTo(at(b.value)));
          final line = waitlistOrder({for (final e in players.entries) e.key: {...e.value, 'joinedAt': at(e.value)}});
          final me = uid == null ? null : players[uid];
          final myStatus = me?['status'] as String?;
          final isOrganizer = uid != null && uid == g['organizerId'];
          final price = g['price'] as Map? ?? const {};
          final each = pricePerPlayer(mode: price['mode'] as String? ?? kPriceTotal, amount: (price['amount'] as num?) ?? 0,
            players: confirmed > 0 ? confirmed : max);
          final end = start.add(Duration(minutes: (g['durationMin'] as num?)?.toInt() ?? 60));

          Widget playerRow(String id, Map<String, dynamic> p, int n, {bool waitingRow = false}) => ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(radius: 14, backgroundColor: (waitingRow ? colorInfo : accentGreen).withValues(alpha: 0.15),
              child: Text('$n', style: uiText.label.copyWith(color: waitingRow ? colorInfo : accentGreen))),
            title: Text('${p['name'] ?? ''}${id == g['organizerId'] ? tr(' (מארגן)', ' (organizer)') : ''}${id == uid ? tr(' · אתה', ' · you') : ''}',
              style: uiText.bodyStrong),
            trailing: isOrganizer && id != uid && state != GameState.started
                ? IconButton(tooltip: tr('הוצא', 'Take out'), onPressed: _busy ? null : () => _leave(id, byOrganizer: true, who: '${p['name'] ?? ''}'),
                    icon: Icon(Icons.person_remove_outlined, color: textSecondary, size: 20))
                : null,
          );

          return PageList(maxWidth: 640, top: AppSpace.s16, children: [
              Row(children: [
                Expanded(child: InkWell(
                  onTap: ((g['communityVenueId'] as String?) ?? '').isEmpty ? null
                      : () => navigateTo(context, CommunityVenueScreen(venueId: g['communityVenueId'] as String)),
                  child: Text((g['venueName'] as String?) ?? '', style: uiText.h1),
                )),
                notRegisteredTag(),
              ]),
              Text('${gameWhenLabel(start)}–${twoDigits(end.hour)}:${twoDigits(end.minute)} · ${sportLabel(g['sport'] as String? ?? kSportFootball)}',
                style: uiText.body.copyWith(color: textSecondary)),
              if (((g['venueCity'] as String?) ?? '').isNotEmpty) Text(g['venueCity'] as String, style: uiText.body.copyWith(color: textSecondary)),
              Text(tr('מארגן: ${g['organizerName'] ?? ''}', 'Organizer: ${g['organizerName'] ?? ''}'), style: uiText.body.copyWith(color: textSecondary)),
              if (((g['notes'] as String?) ?? '').isNotEmpty) ...[
                const SizedBox(height: AppSpace.s8),
                AppNotice(tone: StatusTone.info, text: g['notes'] as String),
              ],
              const SizedBox(height: AppSpace.s12),
              FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                future: FirebaseFirestore.instance.collection('community_venues').doc((g['communityVenueId'] as String?) ?? '_').get(),
                builder: (context, v) => v.data?.data() == null ? const SizedBox.shrink() : navigateButtons(context, v.data!.data()!),
              ),
              const SizedBox(height: AppSpace.s16),
              AdaptiveGrid(children: [
                StatTile(value: '$confirmed/$max', label: tr('בפנים', 'In')),
                StatTile(value: '$waiting/$waitMax', label: tr('ברשימת המתנה', 'Waiting')),
                if (each > 0) StatTile(value: '₪$each', label: tr('לשחקן', 'Each')),
              ]),
              const SizedBox(height: AppSpace.s16),
              // What I can do now.
              if (state == GameState.cancelled)
                AppNotice(tone: StatusTone.info, text: tr('המשחק בוטל.', 'This game was cancelled.'))
              else if (myStatus == kGpConfirmed || myStatus == kGpWaitlisted) ...[
                Container(
                  padding: const EdgeInsets.all(AppSpace.s12),
                  decoration: BoxDecoration(
                    color: (myStatus == kGpConfirmed ? accentGreen : colorInfo).withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    border: Border.all(color: (myStatus == kGpConfirmed ? accentGreen : colorInfo).withValues(alpha: 0.4)),
                  ),
                  child: Text(myStatus == kGpConfirmed ? tr('אתה בפנים', "You're in")
                      : tr('אתה מספר ${line.indexOf(uid!) + 1} ברשימת ההמתנה. אם מישהו יבטל, תיכנס אוטומטית.',
                           "You're #${line.indexOf(uid) + 1} on the waitlist. If someone cancels, you're in automatically."),
                    style: uiText.bodyStrong),
                ),
                if (myStatus == kGpConfirmed && each > 0 && !isOrganizer) _payBox(g, me!, uid!, each),
                if (state != GameState.started && !(isOrganizer && myStatus == kGpConfirmed && confirmed == 1))
                  Align(alignment: AlignmentDirectional.centerEnd, child: DangerButton(label: tr('ביטול השתתפות', 'Cancel my spot'), onPressed: _busy ? null : () => _leave(uid!))),
              ] else if (state == GameState.notOpenYet)
                AppNotice(tone: StatusTone.info, text: tr('ההרשמה נפתחת ב${gameWhenLabel(opens!)}. שמור את הקישור וחזור אז.',
                    'Registration opens ${gameWhenLabel(opens)}. Keep the link and come back then.'))
              else if (state == GameState.started)
                AppNotice(tone: StatusTone.info, text: tr('המשחק כבר התחיל.', 'The game has started.'))
              else if (state == GameState.full)
                AppNotice(tone: StatusTone.info, text: tr('המשחק מלא, וגם רשימת ההמתנה.', 'The game is full, and so is the waitlist.'))
              else if (widget.code.isEmpty && isGuestUser)
                PrimaryButton(label: tr('התחבר כדי להירשם', 'Sign in to join'), icon: Icons.login_rounded,
                  semanticsId: 'game_join_login', onPressed: () => requireAccount(context))
              else
                PrimaryButton(label: confirmed < max ? tr('אני בא!', "I'm in!") : tr('לרשימת ההמתנה', 'Join the waitlist'), icon: Icons.how_to_reg_outlined, loading: _busy, semanticsId: 'game_join', onPressed: () => _join(g)),
              if (state != GameState.cancelled && myStatus == kGpConfirmed && now.isAfter(end)
                  && now.isBefore(start.add(const Duration(days: 3))) && ins.length >= 2) ...[
                const SizedBox(height: AppSpace.s16),
                _mvpBox(ins, uid!),
              ],
              if (state != GameState.cancelled && ins.length >= 2) ...[
                const SizedBox(height: AppSpace.s24),
                _teamsBox(ins, isOrganizer, uid),
              ],
              const SizedBox(height: AppSpace.s24),
              FieldLabel(tr('בפנים ($confirmed/$max)', 'In ($confirmed/$max)')),
              if (ins.isEmpty) Text(tr('עוד אין נרשמים', 'Nobody yet'), style: uiText.body.copyWith(color: textSecondary)),
              for (var i = 0; i < ins.length; i++) playerRow(ins[i].key, ins[i].value, i + 1),
              if (line.isNotEmpty) ...[
                const SizedBox(height: AppSpace.s12),
                FieldLabel(tr('רשימת המתנה', 'Waitlist')),
                for (var i = 0; i < line.length; i++) playerRow(line[i], players[line[i]]!, i + 1, waitingRow: true),
              ],
              if (isOrganizer) ...[
                const SizedBox(height: AppSpace.s24),
                FieldLabel(tr('למארגן', 'Organizer')),
                if (each > 0 && ins.isNotEmpty) ...[
                  _organizerPayments([for (final e in ins) if (e.key != uid) e], each),
                  const SizedBox(height: AppSpace.s12),
                ],
                Row(children: [
                  Expanded(child: CompactButton(semanticsId: 'game_org_share', icon: Icons.share_rounded, label: tr('שתף שוב', 'Share again'), onPressed: () => navigateTo(context, GameShareScreen(code: widget.code)))),
                  const SizedBox(width: AppSpace.s8),
                  if (state != GameState.cancelled && state != GameState.started)
                    Expanded(child: CompactButton(semanticsId: 'game_org_cancel', icon: Icons.cancel_outlined, label: tr('בטל משחק', 'Cancel game'), danger: true, onPressed: _cancelGame)),
                ]),
                if (g['weekly'] != null && g['weeklyPending'] == true) ...[
                  const SizedBox(height: AppSpace.s8),
                  AppNotice(tone: StatusTone.info, text: tr('משחק קבוע: אחרי המשחק ייווצר לבד המשחק של השבוע הבא, עם קישור חדש, ותקבל התראה לשלוח אותו.',
                      "Weekly: after the game, next week's game is made with a new link and you'll get a reminder to send it.")),
                  Align(alignment: AlignmentDirectional.centerEnd, child: GhostButton(label: tr('הפסק משחק קבוע', 'Stop the weekly game'), onPressed: () async {
                      if (!await schoolConfirm(context, tr('להפסיק את המשחק הקבוע?', 'Stop the weekly game?'),
                          tr('המשחק הזה נשאר, אבל לא ייווצר משחק לשבוע הבא.', "This game stays, but next week's won't be made."), tr('הפסק', 'Stop'))) {
                        return;
                      }
                      try {
                        await _ref.update({'weekly': null, 'weeklyPending': false});
                      } catch (e) {
                        if (context.mounted) showAppError(context, e);
                      }
                    })),
                ],
              ],
              const SizedBox(height: AppSpace.s32),
            ]);
        },
      ),
    );
  }
}

// ---------------- my games ----------------

/// The player-organized games I joined (users/{uid}/my_games, kept by the
/// server) and the ones I organize, as a section inside "My bookings":
/// coming up ([upcoming]) or past. Nothing when there are none.
class MyGamesSection extends StatelessWidget {
  final bool upcoming;
  const MyGamesSection({super.key, required this.upcoming});

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '_';
    final db = FirebaseFirestore.instance;
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: db.collection('users').doc(uid).collection('my_games').snapshots(),
      builder: (context, mSnap) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: db.collection('games').where('organizerId', isEqualTo: uid).snapshots(),
        builder: (context, oSnap) {
          final now = DateTime.now();
          final byId = <String, Map<String, dynamic>>{};
          for (final d in oSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) {
            byId[d.id] = {...d.data(), 'gameId': d.id, 'organizer': true};
          }
          for (final d in mSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) {
            byId[d.id] = {...?byId[d.id], ...d.data(), 'gameId': d.id};
          }
          DateTime at(Map<String, dynamic> g) => ts(g['startAt']) ?? now;
          bool ahead(Map<String, dynamic> g) => at(g).add(const Duration(hours: 3)).isAfter(now);
          final list = byId.values.where((g) => (g['myStatus'] != kGpCancelled || g['organizer'] == true) && ahead(g) == upcoming).toList()
            ..sort((a, b) => upcoming ? at(a).compareTo(at(b)) : at(b).compareTo(at(a)));
          if (list.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(AppSpace.s16, AppSpace.s12, AppSpace.s16, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(upcoming ? tr('משחקים שאורגנו בקבוצה', 'Group games') : tr('משחקים שהיו', 'Past games'),
                style: uiText.label),
              const SizedBox(height: AppSpace.s8),
              // Never more than a third of the screen; the bookings stay in view.
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.33),
                child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (final g in list.take(upcoming ? 20 : 10))
                    Padding(padding: const EdgeInsetsDirectional.only(bottom: AppSpace.s8),
                      child: Opacity(opacity: upcoming ? 1 : 0.7, child: _gameCard(context, g, uid))),
                ])),
              ),
            ]),
          );
        },
      ),
    );
  }

  Widget _gameCard(BuildContext context, Map<String, dynamic> g, String uid) {
    final now = DateTime.now();
    final status = g['myStatus'] as String?;
    final organizer = g['organizer'] == true || g['organizerId'] == uid;
    final cancelled = g['status'] == kGameCancelled;
    return StadiumCard(semanticsId: 'my_game_${g['gameId']}', onTap: () async {
          var code = (g['code'] as String?) ?? '';
          if (code.isEmpty && organizer) {
            code = ((await FirebaseFirestore.instance.collection('games').doc(g['gameId'] as String).collection('private').doc('meta').get())
                .data()?['code'] as String?) ?? '';
          }
          if (!context.mounted) return;
          if (code.isNotEmpty) {
            navigateTo(context, GameScreen(code: code));
          } else {
            navigateTo(context, GameScreen(gameId: g['gameId'] as String));
          }
        }, padding: const EdgeInsetsDirectional.all(AppSpace.s12), child: Row(children: [
            Icon(Icons.groups_outlined, color: cancelled ? textTertiary : accentGreen),
            const SizedBox(width: AppSpace.s12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text((g['venueName'] as String?) ?? '', style: uiText.bodyStrong),
              Text(gameWhenLabel(ts(g['startAt']) ?? now), style: uiText.label),
            ])),
            if (cancelled) schoolTag(tr('בוטל', 'Cancelled'), textSecondary)
            else if (organizer) schoolTag(tr('מארגן', 'Organizer'), accentAmber)
            else if (status == kGpWaitlisted) schoolTag(tr('בהמתנה', 'Waiting'), colorInfo)
            else if (status == kGpConfirmed) schoolTag(tr('בפנים', 'In'), accentGreen),
          ]));
  }
}
