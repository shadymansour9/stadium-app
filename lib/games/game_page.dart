part of '../main.dart';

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
      if (!retry || i >= 7) rethrow;
      await Future<void>.delayed(Duration(milliseconds: 60 + DateTime.now().microsecond % 300));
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

DateTime? _ts(dynamic v) => v is Timestamp ? v.toDate() : null;

class GameScreen extends StatelessWidget {
  final String code;
  const GameScreen({super.key, required this.code});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      appBar: PlayerAppBar(title: tr('משחק', 'GAME')),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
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
          kGpConfirmed => tr('אתה בפנים! ⚽', "You're in! ⚽"),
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
    if (!await _schoolConfirm(context,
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

  Future<void> _cancelGame() async {
    if (!await _schoolConfirm(context, tr('לבטל את המשחק?', 'Cancel the game?'),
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
          final start = _ts(g['startAt']) ?? now;
          final opens = _ts(g['opensAt']);
          final max = (g['maxPlayers'] as num?)?.toInt() ?? 0;
          final waitMax = (g['waitMax'] as num?)?.toInt() ?? 0;
          final confirmed = (g['confirmedCount'] as num?)?.toInt() ?? 0;
          final waiting = (g['waitCount'] as num?)?.toInt() ?? 0;
          final state = gameState(now: now, startAt: start, opensAt: opens, status: g['status'] as String? ?? kGameOpen,
            confirmed: confirmed, max: max, waiting: waiting, waitMax: waitMax);
          final players = {for (final d in pSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) d.id: d.data()};
          int at(Map<String, dynamic> p) => _ts(p['joinedAt'])?.millisecondsSinceEpoch ?? (1 << 52);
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
                Expanded(child: Text((g['venueName'] as String?) ?? '', style: TextStyle(color: textPrimary, fontSize: 22, fontWeight: FontWeight.w900))),
                notRegisteredTag(),
              ]),
              Text('${gameWhenLabel(start)}–${_two(end.hour)}:${_two(end.minute)} · ${sportLabel(g['sport'] as String? ?? kSportFootball)}',
                style: TextStyle(color: textSecondary, fontSize: 15)),
              if (((g['venueCity'] as String?) ?? '').isNotEmpty) Text(g['venueCity'] as String, style: TextStyle(color: textSecondary)),
              Text(tr('מארגן: ${g['organizerName'] ?? ''}', 'Organizer: ${g['organizerName'] ?? ''}'), style: TextStyle(color: textSecondary)),
              if (((g['notes'] as String?) ?? '').isNotEmpty) ...[
                const SizedBox(height: spaceXs),
                _adminHint(g['notes'] as String),
              ],
              const SizedBox(height: spaceSm),
              FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                future: FirebaseFirestore.instance.collection('community_venues').doc((g['communityVenueId'] as String?) ?? '_').get(),
                builder: (context, v) => v.data?.data() == null ? const SizedBox.shrink() : navigateButtons(context, v.data!.data()!),
              ),
              const SizedBox(height: spaceMd),
              AdaptiveGrid(children: [
                _adminStatTile('$confirmed/$max', tr('בפנים', 'In'), Icons.groups_rounded, accentGreen),
                _adminStatTile('$waiting/$waitMax', tr('ברשימת המתנה', 'Waiting'), Icons.hourglass_top_rounded, colorInfo),
                if (each > 0) _adminStatTile('₪$each', tr('לשחקן', 'Each'), Icons.payments_outlined, accentAmber),
              ]),
              const SizedBox(height: spaceMd),
              // What I can do now.
              if (state == GameState.cancelled)
                _adminHint(tr('המשחק בוטל.', 'This game was cancelled.'))
              else if (myStatus == kGpConfirmed || myStatus == kGpWaitlisted) ...[
                Container(
                  padding: const EdgeInsets.all(spaceSm),
                  decoration: BoxDecoration(
                    color: (myStatus == kGpConfirmed ? accentGreen : colorInfo).withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(radiusMd),
                    border: Border.all(color: (myStatus == kGpConfirmed ? accentGreen : colorInfo).withValues(alpha: 0.4)),
                  ),
                  child: Text(myStatus == kGpConfirmed ? tr('אתה בפנים ✅', "You're in ✅")
                      : tr('אתה מספר ${line.indexOf(uid!) + 1} ברשימת ההמתנה. אם מישהו יבטל, תיכנס אוטומטית.',
                           "You're #${line.indexOf(uid) + 1} on the waitlist. If someone cancels, you're in automatically."),
                    style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
                ),
                if (state != GameState.started && !(isOrganizer && myStatus == kGpConfirmed && confirmed == 1))
                  Align(alignment: AlignmentDirectional.centerEnd, child: TextButton(
                    onPressed: _busy ? null : () => _leave(uid!),
                    child: Text(tr('ביטול השתתפות', 'Cancel my spot'), style: TextStyle(color: colorError, fontWeight: FontWeight.w800)),
                  )),
              ] else if (state == GameState.notOpenYet)
                _adminHint(tr('ההרשמה נפתחת ב${gameWhenLabel(opens!)}. שמור את הקישור וחזור אז.',
                    'Registration opens ${gameWhenLabel(opens)}. Keep the link and come back then.'))
              else if (state == GameState.started)
                _adminHint(tr('המשחק כבר התחיל.', 'The game has started.'))
              else if (state == GameState.full)
                _adminHint(tr('המשחק מלא, וגם רשימת ההמתנה.', 'The game is full, and so is the waitlist.'))
              else
                appPrimaryButton(
                  label: _busy ? tr('רושם...', 'Signing up...')
                      : confirmed < max ? tr('אני בא!', "I'm in!") : tr('לרשימת ההמתנה', 'Join the waitlist'),
                  icon: _busy ? null : Icons.how_to_reg_rounded,
                  identifier: 'game_join',
                  onPressed: _busy ? null : () => _join(g),
                ),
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
                Row(children: [
                  Expanded(child: _adminActionButton('game_org_share', Icons.share_rounded, tr('שתף שוב', 'Share again'), colorInfo,
                    () => navigateTo(context, GameShareScreen(code: widget.code)))),
                  const SizedBox(width: spaceXs),
                  if (state != GameState.cancelled && state != GameState.started)
                    Expanded(child: _adminActionButton('game_org_cancel', Icons.cancel_outlined, tr('בטל משחק', 'Cancel game'), colorError, _cancelGame)),
                ]),
              ],
              const SizedBox(height: spaceXl),
            ],
          )));
        },
      ),
    );
  }
}
