import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'games_logic.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/auth_service.dart';
import '../services/catalog.dart';
import '../services/contact_share.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/app_bars.dart';
import '../widgets/court_info.dart';
import '../widgets/design_widgets.dart';
import 'community_courts.dart';
import 'game_create.dart';
import '../school/school_admin.dart';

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
      backgroundColor: bgColor,
      appBar: PlayerAppBar(title: tr('משחק', 'GAME')),
      body: gameId != null ? _GameBody(gameId: gameId!, code: code) : StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('game_codes').doc(code.toUpperCase()).snapshots(),
        builder: (context, cSnap) {
          if (cSnap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
          if (!cSnap.hasData) return appLoading();
          final gameId = cSnap.data!.data()?['gameId'] as String?;
          if (gameId == null) {
            return appEmptyState(icon: Icons.search_off_rounded, title: tr('לא מצאנו משחק עם הקוד הזה', 'No game with this code'));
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
      backgroundColor: cardColor,
      title: Text(tr('הרשמה למשחק', 'Sign up for the game'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
      content: Form(key: key, child: Column(mainAxisSize: MainAxisSize.min, children: [
        appTextField(controller: name, label: tr('שם מלא', 'Full name'), icon: Icons.person_outline, identifier: 'game_guest_name',
          validator: (v) => (v ?? '').trim().isEmpty ? tr('כתוב שם', 'Enter a name') : null),
        const SizedBox(height: spaceSm),
        appTextField(controller: phone, label: tr('טלפון', 'Phone'), icon: Icons.phone_outlined, keyboardType: TextInputType.phone,
          identifier: 'game_guest_phone',
          validator: (v) => (v ?? '').replaceAll(RegExp(r'\D'), '').length < 9 ? tr('כתוב מספר טלפון', 'Enter a phone number') : null),
        const SizedBox(height: spaceSm),
        appTextField(controller: email, label: tr('מייל לתזכורת (לא חובה)', 'Email for a reminder (optional)'), icon: Icons.alternate_email,
          keyboardType: TextInputType.emailAddress, identifier: 'game_guest_email'),
        const SizedBox(height: spaceXs),
        Text(tr('הטלפון גלוי רק למארגן.', 'Only the organizer sees your phone.'), style: TextStyle(color: textSecondary, fontSize: 12)),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ביטול', 'Cancel'))),
        TextButton(onPressed: () { if (key.currentState!.validate()) Navigator.pop(ctx, true); },
          child: Text(tr('הירשם', 'Sign up'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900))),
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
        Expanded(child: adminActionButton('game_pay_$id', icon, label, color, onTap));
    return Container(
      margin: const EdgeInsets.only(top: spaceSm),
      padding: const EdgeInsets.all(spaceSm),
      decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusMd), border: Border.all(color: borderColor)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(tr('לשלם ל$organizer: ₪$each', 'Pay $organizer: ₪$each'),
            style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w900))),
          schoolTag(switch (paid) {
            kPaidYes => tr('שולם ✓', 'Paid ✓'),
            kPaidClaimed => tr('ממתין לאישור המארגן', 'Waiting for the organizer'),
            _ => tr('לא שולם', 'Not paid'),
          }, paid == kPaidYes ? accentGreen : paid == kPaidClaimed ? accentAmber : colorError),
        ]),
        Text(tr('מחולק לפי מי שבאמת נרשם, אז הסכום יכול להשתנות עד המשחק.', 'Split by who actually signed up, so it can change until the game.'),
          style: TextStyle(color: textSecondary, fontSize: 12)),
        if (paid != kPaidYes) ...[
          const SizedBox(height: spaceXs),
          Row(children: [
            if (bit.isNotEmpty)
              method('bit', Icons.phone_iphone, 'bit', const Color(0xFF0BB5A7), () async {
                await Clipboard.setData(ClipboardData(text: bit));
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(tr('המספר $bit הועתק. פתח את bit ושלח ₪$each, ואז לחץ "שילמתי".', 'Number $bit copied. Open bit, send ₪$each, then tap "I paid".')),
                    backgroundColor: accentGreen, duration: const Duration(seconds: 5)));
                }
              }),
            if (bit.isNotEmpty && paybox.isNotEmpty) const SizedBox(width: spaceXs),
            if (paybox.isNotEmpty)
              method('paybox', Icons.link_rounded, 'PayBox', const Color(0xFF00A3E0),
                () => openExternalLink(context, Uri.parse(paybox.startsWith('http') ? paybox : 'https://$paybox'))),
          ]),
          const SizedBox(height: spaceXs),
          if (paid == kPaidNo)
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final m in [if (bit.isNotEmpty) 'bit', if (paybox.isNotEmpty) 'paybox', if (cash) 'cash'])
                Semantics(identifier: 'game_paid_$m', button: true, container: true, child: OutlinedButton(
                  onPressed: () => _setPaid(uid, {'paid': kPaidClaimed, 'paidMethod': m}),
                  child: Text(switch (m) {
                    'bit' => tr('שילמתי ב-bit', 'I paid with bit'),
                    'paybox' => tr('שילמתי ב-PayBox', 'I paid with PayBox'),
                    _ => tr('אשלם במזומן במגרש', "I'll pay cash at the court"),
                  }, style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
                )),
            ])
          else
            Align(alignment: AlignmentDirectional.centerEnd, child: TextButton(
              onPressed: () => _setPaid(uid, {'paid': kPaidNo}),
              child: Text(tr('עוד לא שילמתי', "I haven't paid yet"), style: TextStyle(color: textSecondary)),
            )),
        ],
      ]),
    );
  }

  /// The organizer: who paid, who says they did, who didn't; tap to mark.
  Widget _organizerPayments(List<MapEntry<String, Map<String, dynamic>>> ins, int each) {
    final sum = paymentSummary(ins.map((e) => e.value), each);
    return Container(
      padding: const EdgeInsets.all(spaceSm),
      decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusMd), border: Border.all(color: borderColor)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('שילמו ${sum.paid} מתוך ${ins.length} · ₪${sum.collected} מתוך ₪${sum.expected}',
            '${sum.paid} of ${ins.length} paid · ₪${sum.collected} of ₪${sum.expected}'),
          style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
        if (sum.claimed > 0)
          Text(tr('${sum.claimed} אומרים ששילמו: בדוק ואשר', '${sum.claimed} say they paid: check and confirm'),
            style: TextStyle(color: accentAmber, fontSize: 12, fontWeight: FontWeight.w700)),
        const SizedBox(height: spaceXs),
        for (final e in ins)
          Builder(builder: (_) {
            final paid = e.value['paid'] as String? ?? kPaidNo;
            final method = e.value['paidMethod'] as String? ?? '';
            return ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('${e.value['name'] ?? ''}', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w700)),
              subtitle: paid == kPaidClaimed || (paid == kPaidYes && method.isNotEmpty)
                  ? Text(switch (method) { 'bit' => 'bit', 'paybox' => 'PayBox', 'cash' => tr('מזומן', 'cash'), _ => '' },
                      style: TextStyle(color: textSecondary, fontSize: 12))
                  : null,
              trailing: Semantics(identifier: 'game_org_paid_${e.key}', button: true, container: true, child: FilterChip(
                selected: paid == kPaidYes,
                onSelected: (v) => _setPaid(e.key, {'paid': v ? kPaidYes : kPaidNo}),
                label: Text(paid == kPaidYes ? tr('שולם ✓', 'Paid ✓') : paid == kPaidClaimed ? tr('אשר', 'Confirm') : tr('לא שולם', 'Not paid')),
                showCheckmark: false,
                selectedColor: accentGreen,
                backgroundColor: paid == kPaidClaimed ? accentAmber.withValues(alpha: 0.15) : cardColor,
                labelStyle: TextStyle(color: paid == kPaidYes ? onAccent : paid == kPaidClaimed ? accentAmber : textSecondary, fontWeight: FontWeight.w800),
                side: BorderSide(color: paid == kPaidYes ? accentGreen : paid == kPaidClaimed ? accentAmber : borderColor),
              )),
            );
          }),
      ]),
    );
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
      backgroundColor: cardColor,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(title: Text(tr('להעביר את $name ל...', 'Move $name to...'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900))),
        for (final t in options)
          ListTile(
            leading: Icon(letters.contains(t) ? Icons.swap_horiz_rounded : Icons.group_add_outlined, color: accentGreen),
            title: Text(letters.contains(t) ? _teamLabel(t) : tr('${_teamLabel(t)} (חדשה)', '${_teamLabel(t)} (new)'),
              style: TextStyle(color: textPrimary)),
            onTap: () => Navigator.pop(ctx, t)),
        if (current != null)
          ListTile(leading: Icon(Icons.person_remove_outlined, color: textSecondary),
            title: Text(tr('בלי קבוצה', 'No team'), style: TextStyle(color: textPrimary)),
            onTap: () => Navigator.pop(ctx, '')),
        const SizedBox(height: spaceSm),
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
      final label = Text('${nameOf(e)}${e.key == uid ? tr(' (אתה)', ' (you)') : ''}', style: TextStyle(color: textPrimary));
      if (!isOrganizer) return label;
      return Semantics(identifier: 'game_move_${e.key}', button: true, container: true, child: InkWell(
        onTap: () => _movePlayer(e.key, nameOf(e), team, letters),
        borderRadius: BorderRadius.circular(6),
        child: Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [
          Expanded(child: label),
          Icon(Icons.swap_horiz_rounded, size: 16, color: textSecondary),
        ])),
      ));
    }
    Widget box(String title, List<MapEntry<String, Map<String, dynamic>>> people, String? team, Color color) => Container(
      padding: const EdgeInsets.all(spaceSm),
      decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusMd), border: Border.all(color: borderColor)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('$title (${people.length})', style: TextStyle(color: color, fontWeight: FontWeight.w900)),
        const SizedBox(height: 4),
        for (final e in people) person(e, team),
      ]),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      choiceLabel(tr('קבוצות', 'Teams')),
      if (letters.isEmpty)
        Text(isOrganizer ? tr('אפשר לחלק את מי שבפנים לקבוצות באקראי.', 'You can split who is in into random teams.')
            : tr('המארגן עוד לא חילק לקבוצות.', "The organizer hasn't made teams yet."),
          style: TextStyle(color: textSecondary, fontSize: 13))
      else ...[
        if (isOrganizer)
          Padding(padding: const EdgeInsets.only(bottom: spaceXs), child: Text(
            tr('לא אהבת את החלוקה? לחץ על שחקן כדי להעביר אותו לקבוצה אחרת.', "Don't like the split? Tap a player to move them to another team."),
            style: TextStyle(color: textSecondary, fontSize: 13))),
        AdaptiveGrid(children: [
          for (final t in letters) box(_teamLabel(t), teams[t]!, t, accentGreen),
          if (noTeam.isNotEmpty) box(tr('בלי קבוצה', 'No team yet'), noTeam, null, accentAmber),
        ]),
      ],
      if (isOrganizer && ins.length >= 2) ...[
        const SizedBox(height: spaceXs),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final n in [2, 3])
            Semantics(identifier: 'game_teams_$n', button: true, container: true, child: OutlinedButton.icon(
              onPressed: () => _makeTeams([for (final e in ins) e.key], n),
              icon: Icon(Icons.shuffle_rounded, size: 18, color: accentGreen),
              label: Text(letters.isEmpty ? tr('חלק ל-$n קבוצות', 'Split into $n teams') : tr('הגרלה מחדש ל-$n', 'Re-draw into $n'),
                style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
            )),
          if (letters.isNotEmpty)
            TextButton(onPressed: () => _makeTeams([for (final e in ins) e.key], 0),
              child: Text(tr('בטל חלוקה', 'Clear teams'), style: TextStyle(color: textSecondary))),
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
          padding: const EdgeInsets.all(spaceSm),
          decoration: BoxDecoration(
            color: accentAmber.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(radiusMd),
            border: Border.all(color: accentAmber.withValues(alpha: 0.4)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(tr('מי היה ה-MVP?', 'Who was the MVP?'), style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w900)),
            const SizedBox(height: spaceXs),
            if (mine == null)
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final e in ins.where((e) => e.key != uid))
                  Semantics(identifier: 'game_mvp_${e.key}', button: true, container: true, child: ActionChip(
                    onPressed: () async {
                      try {
                        await _ref.collection('votes').doc(uid).set({'target': e.key, 'at': FieldValue.serverTimestamp()});
                      } catch (err) {
                        if (mounted) showAppError(this.context, err);
                      }
                    },
                    label: Text('${e.value['name'] ?? ''}'),
                    backgroundColor: cardColor,
                    side: BorderSide(color: borderColor),
                    labelStyle: TextStyle(color: textPrimary, fontWeight: FontWeight.w700),
                  )),
              ])
            else ...[
              Text(tr('הצבעת ל${names[mine] ?? ''}. התוצאות עד עכשיו:', 'You voted for ${names[mine] ?? ''}. Results so far:'),
                style: TextStyle(color: textSecondary, fontSize: 13)),
              for (final c in tally.counts.take(5))
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(children: [
                    Expanded(child: Text(names[c.key] ?? '', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800))),
                    Text(tr('${c.value} קולות', '${c.value} votes'), style: TextStyle(color: textSecondary)),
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
          if (gSnap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
          final g = gSnap.data?.data();
          if (g == null) return appLoading();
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
              child: Text('$n', style: TextStyle(color: waitingRow ? colorInfo : accentGreen, fontSize: 12, fontWeight: FontWeight.w900))),
            title: Text('${p['name'] ?? ''}${id == g['organizerId'] ? tr(' (מארגן)', ' (organizer)') : ''}${id == uid ? tr(' · אתה', ' · you') : ''}',
              style: TextStyle(color: textPrimary, fontWeight: id == uid ? FontWeight.w900 : FontWeight.w600)),
            trailing: isOrganizer && id != uid && state != GameState.started
                ? IconButton(tooltip: tr('הוצא', 'Take out'), onPressed: _busy ? null : () => _leave(id, byOrganizer: true, who: '${p['name'] ?? ''}'),
                    icon: Icon(Icons.person_remove_outlined, color: textSecondary, size: 20))
                : null,
          );

          return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: ListView(
            padding: const EdgeInsets.all(spaceMd),
            children: [
              Row(children: [
                Expanded(child: InkWell(
                  onTap: ((g['communityVenueId'] as String?) ?? '').isEmpty ? null
                      : () => navigateTo(context, CommunityVenueScreen(venueId: g['communityVenueId'] as String)),
                  child: Text((g['venueName'] as String?) ?? '', style: TextStyle(color: textPrimary, fontSize: 22, fontWeight: FontWeight.w900)),
                )),
                notRegisteredTag(),
              ]),
              Text('${gameWhenLabel(start)}–${twoDigits(end.hour)}:${twoDigits(end.minute)} · ${sportLabel(g['sport'] as String? ?? kSportFootball)}',
                style: TextStyle(color: textSecondary, fontSize: 15)),
              if (((g['venueCity'] as String?) ?? '').isNotEmpty) Text(g['venueCity'] as String, style: TextStyle(color: textSecondary)),
              Text(tr('מארגן: ${g['organizerName'] ?? ''}', 'Organizer: ${g['organizerName'] ?? ''}'), style: TextStyle(color: textSecondary)),
              if (((g['notes'] as String?) ?? '').isNotEmpty) ...[
                const SizedBox(height: spaceXs),
                adminHint(g['notes'] as String),
              ],
              const SizedBox(height: spaceSm),
              FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                future: FirebaseFirestore.instance.collection('community_venues').doc((g['communityVenueId'] as String?) ?? '_').get(),
                builder: (context, v) => v.data?.data() == null ? const SizedBox.shrink() : navigateButtons(context, v.data!.data()!),
              ),
              const SizedBox(height: spaceMd),
              AdaptiveGrid(children: [
                adminStatTile('$confirmed/$max', tr('בפנים', 'In'), Icons.groups_rounded, accentGreen),
                adminStatTile('$waiting/$waitMax', tr('ברשימת המתנה', 'Waiting'), Icons.hourglass_top_rounded, colorInfo),
                if (each > 0) adminStatTile('₪$each', tr('לשחקן', 'Each'), Icons.payments_outlined, accentAmber),
              ]),
              const SizedBox(height: spaceMd),
              // What I can do now.
              if (state == GameState.cancelled)
                adminHint(tr('המשחק בוטל.', 'This game was cancelled.'))
              else if (myStatus == kGpConfirmed || myStatus == kGpWaitlisted) ...[
                Container(
                  padding: const EdgeInsets.all(spaceSm),
                  decoration: BoxDecoration(
                    color: (myStatus == kGpConfirmed ? accentGreen : colorInfo).withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(radiusMd),
                    border: Border.all(color: (myStatus == kGpConfirmed ? accentGreen : colorInfo).withValues(alpha: 0.4)),
                  ),
                  child: Text(myStatus == kGpConfirmed ? tr('אתה בפנים', "You're in")
                      : tr('אתה מספר ${line.indexOf(uid!) + 1} ברשימת ההמתנה. אם מישהו יבטל, תיכנס אוטומטית.',
                           "You're #${line.indexOf(uid) + 1} on the waitlist. If someone cancels, you're in automatically."),
                    style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
                ),
                if (myStatus == kGpConfirmed && each > 0 && !isOrganizer) _payBox(g, me!, uid!, each),
                if (state != GameState.started && !(isOrganizer && myStatus == kGpConfirmed && confirmed == 1))
                  Align(alignment: AlignmentDirectional.centerEnd, child: TextButton(
                    onPressed: _busy ? null : () => _leave(uid!),
                    child: Text(tr('ביטול השתתפות', 'Cancel my spot'), style: TextStyle(color: colorError, fontWeight: FontWeight.w800)),
                  )),
              ] else if (state == GameState.notOpenYet)
                adminHint(tr('ההרשמה נפתחת ב${gameWhenLabel(opens!)}. שמור את הקישור וחזור אז.',
                    'Registration opens ${gameWhenLabel(opens)}. Keep the link and come back then.'))
              else if (state == GameState.started)
                adminHint(tr('המשחק כבר התחיל.', 'The game has started.'))
              else if (state == GameState.full)
                adminHint(tr('המשחק מלא, וגם רשימת ההמתנה.', 'The game is full, and so is the waitlist.'))
              else if (widget.code.isEmpty && isGuestUser)
                appPrimaryButton(label: tr('התחבר כדי להירשם', 'Sign in to join'), icon: Icons.login_rounded,
                  identifier: 'game_join_login', onPressed: () => requireAccount(context))
              else
                appPrimaryButton(
                  label: _busy ? tr('רושם...', 'Signing up...')
                      : confirmed < max ? tr('אני בא!', "I'm in!") : tr('לרשימת ההמתנה', 'Join the waitlist'),
                  icon: _busy ? null : Icons.how_to_reg_rounded,
                  identifier: 'game_join',
                  onPressed: _busy ? null : () => _join(g),
                ),
              if (state != GameState.cancelled && myStatus == kGpConfirmed && now.isAfter(end)
                  && now.isBefore(start.add(const Duration(days: 3))) && ins.length >= 2) ...[
                const SizedBox(height: spaceMd),
                _mvpBox(ins, uid!),
              ],
              if (state != GameState.cancelled && ins.length >= 2) ...[
                const SizedBox(height: spaceLg),
                _teamsBox(ins, isOrganizer, uid),
              ],
              const SizedBox(height: spaceLg),
              choiceLabel(tr('בפנים ($confirmed/$max)', 'In ($confirmed/$max)')),
              if (ins.isEmpty) Text(tr('עוד אין נרשמים', 'Nobody yet'), style: TextStyle(color: textSecondary)),
              for (var i = 0; i < ins.length; i++) playerRow(ins[i].key, ins[i].value, i + 1),
              if (line.isNotEmpty) ...[
                const SizedBox(height: spaceSm),
                choiceLabel(tr('רשימת המתנה', 'Waitlist')),
                for (var i = 0; i < line.length; i++) playerRow(line[i], players[line[i]]!, i + 1, waitingRow: true),
              ],
              if (isOrganizer) ...[
                const SizedBox(height: spaceLg),
                choiceLabel(tr('למארגן', 'Organizer')),
                if (each > 0 && ins.isNotEmpty) ...[
                  _organizerPayments([for (final e in ins) if (e.key != uid) e], each),
                  const SizedBox(height: spaceSm),
                ],
                Row(children: [
                  Expanded(child: adminActionButton('game_org_share', Icons.share_rounded, tr('שתף שוב', 'Share again'), colorInfo,
                    () => navigateTo(context, GameShareScreen(code: widget.code)))),
                  const SizedBox(width: spaceXs),
                  if (state != GameState.cancelled && state != GameState.started)
                    Expanded(child: adminActionButton('game_org_cancel', Icons.cancel_outlined, tr('בטל משחק', 'Cancel game'), colorError, _cancelGame)),
                ]),
                if (g['weekly'] != null && g['weeklyPending'] == true) ...[
                  const SizedBox(height: spaceXs),
                  adminHint(tr('משחק קבוע: אחרי המשחק ייווצר לבד המשחק של השבוע הבא, עם קישור חדש, ותקבל התראה לשלוח אותו.',
                      "Weekly: after the game, next week's game is made with a new link and you'll get a reminder to send it.")),
                  Align(alignment: AlignmentDirectional.centerEnd, child: TextButton(
                    onPressed: () async {
                      if (!await schoolConfirm(context, tr('להפסיק את המשחק הקבוע?', 'Stop the weekly game?'),
                          tr('המשחק הזה נשאר, אבל לא ייווצר משחק לשבוע הבא.', "This game stays, but next week's won't be made."), tr('הפסק', 'Stop'))) {
                        return;
                      }
                      try {
                        await _ref.update({'weekly': null, 'weeklyPending': false});
                      } catch (e) {
                        if (context.mounted) showAppError(context, e);
                      }
                    },
                    child: Text(tr('הפסק משחק קבוע', 'Stop the weekly game'), style: TextStyle(color: textSecondary)),
                  )),
                ],
              ],
              const SizedBox(height: spaceXl),
            ],
          )));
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
            padding: const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceMd, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(upcoming ? tr('משחקים שאורגנו בקבוצה', 'Group games') : tr('משחקים שהיו', 'Past games'),
                style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w800)),
              const SizedBox(height: spaceXs),
              // Never more than a third of the screen; the bookings stay in view.
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.33),
                child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (final g in list.take(upcoming ? 20 : 10))
                    Padding(padding: const EdgeInsets.only(bottom: spaceXs),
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
    return Semantics(identifier: 'my_game_${g['gameId']}', button: true, container: true, child: Material(
      color: cardColor,
      borderRadius: BorderRadius.circular(radiusLg),
      child: InkWell(
        borderRadius: BorderRadius.circular(radiusLg),
        onTap: () async {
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
        },
        child: Container(
          padding: const EdgeInsets.all(spaceSm),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(radiusLg), border: Border.all(color: borderColor)),
          child: Row(children: [
            Icon(Icons.groups_rounded, color: cancelled ? textTertiary : accentGreen),
            const SizedBox(width: spaceSm),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text((g['venueName'] as String?) ?? '', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
              Text(gameWhenLabel(ts(g['startAt']) ?? now), style: TextStyle(color: textSecondary, fontSize: 13)),
            ])),
            if (cancelled) schoolTag(tr('בוטל', 'Cancelled'), textSecondary)
            else if (organizer) schoolTag(tr('מארגן', 'Organizer'), accentAmber)
            else if (status == kGpWaitlisted) schoolTag(tr('בהמתנה', 'Waiting'), colorInfo)
            else if (status == kGpConfirmed) schoolTag(tr('בפנים', 'In'), accentGreen),
          ]),
        ),
      ),
    ));
  }
}
