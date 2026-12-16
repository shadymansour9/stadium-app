import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import '../school/school_logic.dart';
import 'games_logic.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/auth_service.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/contact_share.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/design_widgets.dart';
import '../school/school_admin.dart';
import 'community_courts.dart';

// ==================== PLAYER GAMES: ORGANIZE A GAME ====================
// A player who took a court (with the court itself, not in the app) sets up
// the game: court, day and time, how many play and how many may wait,
// price, how to pay them, one-off or every week (and when registration
// opens each week). They're in the game from the start. Then the code, the
// link and a QR go to the WhatsApp group.

/// The link a game is shared with (?game=CODE).
String gameLink(String code) {
  final origin = kIsWeb ? Uri.base.origin : 'https://stadium-d5b5f.web.app';
  return '$origin/?${Uri(queryParameters: {'game': code}).query}';
}

String twoDigits(int n) => n.toString().padLeft(2, '0');
String gameWhenLabel(DateTime d) => '${dayShort(d.weekday)} ${d.day}/${d.month} · ${twoDigits(d.hour)}:${twoDigits(d.minute)}';

/// "Organize a game" card on Home.
Widget organizeGameCard(BuildContext context) => Padding(
  padding: const EdgeInsets.only(top: spaceMd),
  child: _organizeCard(context),
);

Widget _organizeCard(BuildContext context) => Semantics(identifier: 'organize_game_open', button: true, container: true, child: Material(
    color: accentGreen.withValues(alpha: 0.08),
    borderRadius: BorderRadius.circular(radiusLg),
    child: InkWell(
      borderRadius: BorderRadius.circular(radiusLg),
      onTap: () async {
        if (!await requireAccount(context) || !context.mounted) return;
        navigateTo(context, const OrganizeGameScreen());
      },
      child: Container(
        padding: const EdgeInsets.all(spaceSm),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(radiusLg), border: Border.all(color: accentGreen.withValues(alpha: 0.35))),
        child: Row(children: [
          Icon(Icons.groups_rounded, color: accentGreen, size: 30),
          const SizedBox(width: spaceSm),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('תפסת מגרש? ארגן משחק', 'Got a court? Organize a game'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, fontSize: 15)),
            Text(tr('קישור לקבוצה, הרשמה, רשימת המתנה ותשלומים. גם במגרש שלא רשום באפליקציה',
                'A link for the group, sign-up, waitlist and payments. Even at a court not in the app'),
              style: TextStyle(color: textSecondary, fontSize: 12)),
          ])),
          Icon(isHebrew ? Icons.chevron_left : Icons.chevron_right, color: textSecondary),
        ]),
      ),
    ),
  ));

class OrganizeGameScreen extends StatefulWidget {
  const OrganizeGameScreen({super.key});
  @override State<OrganizeGameScreen> createState() => _OrganizeGameScreenState();
}

class _OrganizeGameScreenState extends State<OrganizeGameScreen> {
  Map<String, dynamic>? _court;
  String _sport = kSportFootball;
  DateTime _date = DateTime.now().add(const Duration(days: 1));
  String _time = '18:00';
  int _duration = 120;
  int _max = 15;
  int _waitMax = 4;
  bool _weekly = false;
  int _openWeekday = DateTime.sunday;
  String _openTime = '20:00';
  String _priceMode = kPriceTotal;
  final _price = TextEditingController();
  final _bit = TextEditingController();
  final _paybox = TextEditingController();
  final _notes = TextEditingController();
  bool _cash = true;
  bool _iPlay = true;
  bool _public = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _price.addListener(() => setState(() {}));
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      FirebaseFirestore.instance.collection('users').doc(uid).get().then((d) {
        final phone = (d.data()?['phone'] as String?) ?? '';
        if (mounted && _bit.text.isEmpty && phone.isNotEmpty) setState(() => _bit.text = phone);
      }).catchError((_) {});
    }
  }

  @override
  void dispose() {
    for (final c in [_price, _bit, _paybox, _notes]) { c.dispose(); }
    super.dispose();
  }

  String get _moreSummary => [
    tr('עד $_waitMax בהמתנה', 'up to $_waitMax waiting'),
    _iPlay ? tr('אני משחק', "I'm playing") : tr('אני לא משחק', "I'm not playing"),
    if (_public) tr('פתוח לכולם', 'open to everyone'),
    _weekly ? tr('קבוע כל שבוע', 'every week') : tr('חד-פעמי', 'one-off'),
    (num.tryParse(_price.text.trim()) ?? 0) > 0 ? '₪${_price.text.trim()}' : tr('בלי מחיר', 'no price'),
  ].join(' · ');

  DateTime get _start {
    final p = _time.split(':');
    return DateTime(_date.year, _date.month, _date.day, int.parse(p[0]), int.parse(p[1]));
  }

  DateTime? get _opensAt {
    if (!_weekly) return null;
    final p = _openTime.split(':');
    return opensAtFor(_start, openWeekday: _openWeekday, openHour: int.parse(p[0]), openMinute: int.parse(p[1]));
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 90)),
      builder: (_, child) => Theme(data: appThemeData(), child: child!),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Widget _dropdown<T>(String id, String label, T value, List<(T, String)> items, ValueChanged<T> onChanged) => Semantics(
    identifier: id,
    container: true,
    child: DropdownButtonFormField<T>(
      value: value,
      isExpanded: true,
      dropdownColor: cardColor,
      style: TextStyle(color: textPrimary, fontSize: 15, fontWeight: FontWeight.w700),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: textSecondary),
        filled: true,
        fillColor: cardColor,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
      ),
      items: [for (final i in items) DropdownMenuItem<T>(value: i.$1, child: Text(i.$2, overflow: TextOverflow.ellipsis))],
      onChanged: (v) { if (v != null) onChanged(v); },
    ),
  );

  Widget _stepper(String id, String label, int value, int min, int max, ValueChanged<int> onChanged) => Semantics(
    identifier: id,
    container: true,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: spaceSm, vertical: 4),
      decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusMd), border: Border.all(color: borderColor)),
      child: Row(children: [
        Expanded(child: Text(label, style: TextStyle(color: textSecondary, fontWeight: FontWeight.w700))),
        IconButton(onPressed: value > min ? () => onChanged(value - 1) : null, icon: Icon(Icons.remove_circle_outline, color: accentGreen)),
        SizedBox(width: 36, child: Text('$value', textAlign: TextAlign.center, style: TextStyle(color: textPrimary, fontSize: 18, fontWeight: FontWeight.w900))),
        IconButton(onPressed: value < max ? () => onChanged(value + 1) : null, icon: Icon(Icons.add_circle_outline, color: accentGreen)),
      ]),
    ),
  );

  /// Other open games at the same court whose times cross ours.
  Future<List<Map<String, dynamic>>> _clashes() async {
    final snap = await FirebaseFirestore.instance.collection('games')
        .where('communityVenueId', isEqualTo: _court!['id']).get();
    return [
      for (final d in snap.docs)
        if (d.data()['status'] == kGameOpen && d.data()['startAt'] is Timestamp
            && gamesOverlap(_start, _duration, (d.data()['startAt'] as Timestamp).toDate(), (d.data()['durationMin'] as num?)?.toInt() ?? 60))
          d.data(),
    ];
  }

  Future<void> _create() async {
    if (_court == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('בחר מגרש', 'Pick a court')), backgroundColor: colorError));
      return;
    }
    if (!_start.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('בחר זמן עתידי', 'Pick a time ahead')), backgroundColor: colorError));
      return;
    }
    setState(() => _busy = true);
    try {
      final clashes = await _clashes();
      if (clashes.isNotEmpty && mounted) {
        final c = clashes.first;
        final at = (c['startAt'] as Timestamp).toDate();
        final end = at.add(Duration(minutes: (c['durationMin'] as num?)?.toInt() ?? 60));
        final go = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
          backgroundColor: cardColor,
          title: Text(tr('שים לב', 'Heads up'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
          content: Text(tr(
              'כבר יש משחק במגרש הזה ב${gameWhenLabel(at)}–${twoDigits(end.hour)}:${twoDigits(end.minute)} (מארגן: ${c['organizerName'] ?? ''}). בטוח שתפסת את המגרש?',
              'There is already a game at this court on ${gameWhenLabel(at)}–${twoDigits(end.hour)}:${twoDigits(end.minute)} (organizer: ${c['organizerName'] ?? ''}). Sure you took the court?'),
            style: TextStyle(color: textSecondary, height: 1.5)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('חזור', 'Back'))),
            TextButton(onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('כן, המשך', 'Yes, go on'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900))),
          ],
        ));
        if (go != true) {
          if (mounted) setState(() => _busy = false);
          return;
        }
      }
      final code = await _write();
      if (!mounted) return;
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => GameShareScreen(code: code)));
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppError(context, e);
    }
  }

  /// Writes the game (with its secret code, and the organizer in if they
  /// play) in one batch. A code already taken is tried again with another.
  Future<String> _write() async {
    final db = FirebaseFirestore.instance;
    final user = FirebaseAuth.instance.currentUser!;
    final profile = (await db.collection('users').doc(user.uid).get()).data() ?? const {};
    final fullName = (profile['name'] as String?) ?? user.displayName ?? '';
    final first = fullName.trim().split(RegExp(r'\s+')).first;
    final p = _openTime.split(':');
    for (var attempt = 0; ; attempt++) {
      final code = newGameCode();
      final gRef = db.collection('games').doc();
      final batch = db.batch();
      batch.set(gRef, {
        'organizerId': user.uid,
        'organizerName': first,
        'communityVenueId': _court!['id'],
        'venueName': _court!['name'] ?? '',
        'venueCity': _court!['city'] ?? '',
        'sport': _sport,
        'startAt': Timestamp.fromDate(_start),
        'durationMin': _duration,
        'maxPlayers': _max,
        'waitMax': _waitMax,
        'opensAt': _opensAt == null ? null : Timestamp.fromDate(_opensAt!),
        'weekly': _weekly ? {'openWeekday': _openWeekday, 'openHour': int.parse(p[0]), 'openMinute': int.parse(p[1])} : null,
        'weeklyPending': _weekly,
        'price': {'mode': _priceMode, 'amount': num.tryParse(_price.text.trim()) ?? 0},
        'payBit': _bit.text.trim(),
        'payPaybox': _paybox.text.trim(),
        'payCash': _cash,
        'notes': _notes.text.trim(),
        'public': _public,
        'counted': false,
        'status': kGameOpen,
        'confirmedCount': _iPlay ? 1 : 0,
        'waitCount': 0,
        if (_iPlay) 'lastSeat': user.uid,
        'createdAt': FieldValue.serverTimestamp(),
      });
      batch.set(gRef.collection('private').doc('meta'), {'code': code});
      batch.set(db.collection('game_codes').doc(code), {'gameId': gRef.id});
      if (_iPlay) {
        batch.set(gRef.collection('players').doc(user.uid), {
          'name': first.isEmpty ? tr('המארגן', 'Organizer') : first,
          'status': kGpConfirmed,
          'joinedAt': FieldValue.serverTimestamp(),
          'guest': false,
        });
        batch.set(gRef.collection('contacts').doc(user.uid), {
          'fullName': fullName,
          'phone': (profile['phone'] as String?) ?? '',
          'email': user.email ?? '',
        });
      }
      try {
        await batch.commit().timeout(const Duration(seconds: 20));
        return code;
      } on FirebaseException catch (e) {
        // The code was already in use (that write is refused): another code.
        if (e.code != 'permission-denied' || attempt >= 2) rethrow;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final opens = _opensAt;
    return Scaffold(
      backgroundColor: bgColor,
      appBar: schoolAppBar(tr('ארגן משחק', 'Organize a game'), 'organize_game_screen'),
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 600), child: ListView(
        padding: const EdgeInsets.all(spaceMd),
        children: [
          choiceLabel(tr('איפה?', 'Where?')),
          Semantics(identifier: 'organize_court', button: true, container: true, child: InkWell(
            borderRadius: BorderRadius.circular(radiusMd),
            onTap: () async {
              final c = await navigateTo<Map<String, dynamic>>(context, const CommunityCourtPickerScreen());
              if (c != null && mounted) setState(() => _court = c);
            },
            child: Container(
              padding: const EdgeInsets.all(spaceSm),
              decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusMd),
                border: Border.all(color: _court == null ? accentGreen : borderColor, width: _court == null ? 2 : 1)),
              child: Row(children: [
                Icon(Icons.place_rounded, color: accentGreen),
                const SizedBox(width: spaceSm),
                Expanded(child: Text(_court == null ? tr('בחר מגרש', 'Pick a court') : '${_court!['name']}${courtSubtitle(_court!).isEmpty ? '' : ' · ${courtSubtitle(_court!)}'}',
                  style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800))),
                Icon(isHebrew ? Icons.chevron_left : Icons.chevron_right, color: textSecondary),
              ]),
            ),
          )),
          const SizedBox(height: spaceSm),
          Semantics(identifier: 'organize_sport', container: true, child: choiceRow<String>(
            [(kSportFootball, sportLabel(kSportFootball)), (kSportPadel, sportLabel(kSportPadel)), (kSportTennis, sportLabel(kSportTennis))],
            _sport, (s) => setState(() => _sport = s))),
          const SizedBox(height: spaceLg),
          choiceLabel(tr('מתי?', 'When?')),
          Row(children: [
            Expanded(child: Semantics(identifier: 'organize_date', button: true, container: true, child: InkWell(
              borderRadius: BorderRadius.circular(radiusMd),
              onTap: _pickDate,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: spaceSm, vertical: 16),
                decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusMd), border: Border.all(color: borderColor)),
                child: Row(children: [
                  Icon(Icons.event_rounded, size: 18, color: textSecondary),
                  const SizedBox(width: 6),
                  Text('${dayShort(_date.weekday)} ${_date.day}/${_date.month}', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
                ]),
              ),
            ))),
            const SizedBox(width: spaceSm),
            Expanded(child: _dropdown<String>('organize_time', tr('שעה', 'Time'), _time,
              [for (final t in kCourtTimes.where((t) => t != '00:00')) (t, t)], (t) => setState(() => _time = t))),
          ]),
          const SizedBox(height: spaceSm),
          _dropdown<int>('organize_duration', tr('כמה זמן', 'How long'), _duration,
            [for (final m in [60, 90, 120, 150, 180]) (m, slotLengthLabel(m))], (m) => setState(() => _duration = m)),
          const SizedBox(height: spaceLg),
          choiceLabel(tr('כמה שחקנים?', 'How many players?')),
          _stepper('organize_max', tr('משחקים', 'Playing'), _max, 2, 40, (v) => setState(() => _max = v)),
          const SizedBox(height: spaceMd),
          // Everything else, closed by default with sensible choices.
          Semantics(identifier: 'organize_more', container: true, child: Container(
            decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusMd), border: Border.all(color: borderColor)),
            child: Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: const EdgeInsets.symmetric(horizontal: spaceSm),
                childrenPadding: const EdgeInsets.fromLTRB(spaceSm, 0, spaceSm, spaceSm),
                iconColor: accentGreen,
                collapsedIconColor: textSecondary,
                title: Text(tr('הגדרות נוספות', 'More settings'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
                subtitle: Text(_moreSummary, style: TextStyle(color: textSecondary, fontSize: 12)),
                children: [
                const SizedBox(height: spaceXs),
                _stepper('organize_wait', tr('רשימת המתנה', 'Waitlist'), _waitMax, 0, 20, (v) => setState(() => _waitMax = v)),
                const SizedBox(height: 4),
                Text(tr('הראשונים שנרשמים בפנים, אחריהם עד $_waitMax ממתינים. מי שמבטל, הראשון בהמתנה נכנס במקומו.',
                    'The first to sign up are in, then up to $_waitMax wait. When someone cancels, the first waiting gets in.'),
                  style: TextStyle(color: textSecondary, fontSize: 12)),
                const SizedBox(height: spaceSm),
                schoolSwitch('organize_i_play', _iPlay, (v) => setState(() => _iPlay = v),
                  tr('גם אני משחק', "I'm playing too"), tr('אתה בפנים מההתחלה, לפני כולם', "You're in from the start, before everyone")),
                const SizedBox(height: spaceSm),
                schoolSwitch('organize_public', _public, (v) => setState(() => _public = v),
                  tr('פתוח לכולם', 'Open to everyone'), tr('יופיע בדף המגרש, וכל מי שיש לו חשבון יוכל להצטרף גם בלי הקישור',
                      'Shows on the court page; anyone with an account can join without the link')),
                const SizedBox(height: spaceLg),
                schoolSwitch('organize_weekly', _weekly, (v) => setState(() => _weekly = v),
                  tr('קבוע כל שבוע', 'Every week'), tr('כל שבוע נוצר משחק חדש עם קישור חדש, ואתה מקבל התראה לשלוח אותו לקבוצה',
                      'Each week a new game with a new link is made, and you get a reminder to send it to the group')),
                if (_weekly) ...[
                  const SizedBox(height: spaceSm),
                  choiceLabel(tr('ההרשמה נפתחת כל שבוע ב...', 'Registration opens each week on...')),
                  Row(children: [
                    Expanded(child: _dropdown<int>('organize_open_day', tr('יום', 'Day'), _openWeekday,
                      [for (final d in kWeekOrderIL) (d, dayShort(d))], (d) => setState(() => _openWeekday = d))),
                    const SizedBox(width: spaceSm),
                    Expanded(child: _dropdown<String>('organize_open_time', tr('שעה', 'Time'), _openTime,
                      [for (final t in kCourtTimes.where((t) => t != '00:00')) (t, t)], (t) => setState(() => _openTime = t))),
                  ]),
                  if (opens != null) ...[
                    const SizedBox(height: 4),
                    Text(tr('למשחק הראשון: ההרשמה נפתחת ב${gameWhenLabel(opens)}', 'First game: registration opens ${gameWhenLabel(opens)}'),
                      style: TextStyle(color: accentGreen, fontSize: 13, fontWeight: FontWeight.w700)),
                  ],
                ],
                const SizedBox(height: spaceLg),
                choiceLabel(tr('כמה זה עולה? (לא חובה)', 'What does it cost? (optional)')),
                Semantics(identifier: 'organize_price_mode', container: true, child: choiceRow<String>(
                  [(kPriceTotal, tr('סכום כולל למגרש', 'Total for the court')), (kPricePerPlayer, tr('לכל שחקן', 'Per player'))],
                  _priceMode, (m) => setState(() => _priceMode = m))),
                const SizedBox(height: spaceSm),
                appTextField(controller: _price, label: tr('סכום (₪)', 'Amount (₪)'), icon: Icons.payments_outlined,
                  keyboardType: TextInputType.number, identifier: 'organize_price'),
                if (_priceMode == kPriceTotal && (num.tryParse(_price.text.trim()) ?? 0) > 0) ...[
                  const SizedBox(height: 4),
                  Text(tr('עם $_max שחקנים: ₪${pricePerPlayer(mode: kPriceTotal, amount: num.parse(_price.text.trim()), players: _max)} לשחקן. מתחלק לפי מי שבאמת נרשם.',
                      'With $_max players: ₪${pricePerPlayer(mode: kPriceTotal, amount: num.parse(_price.text.trim()), players: _max)} each. Split by who actually signs up.'),
                    style: TextStyle(color: textSecondary, fontSize: 12)),
                ],
                const SizedBox(height: spaceLg),
                choiceLabel(tr('איך משלמים לך?', 'How do players pay you?')),
                appTextField(controller: _bit, label: tr('מספר ל-bit (לא חובה)', 'Number for bit (optional)'), icon: Icons.phone_iphone,
                  keyboardType: TextInputType.phone, identifier: 'organize_bit'),
                const SizedBox(height: spaceSm),
                appTextField(controller: _paybox, label: tr('קישור PayBox (לא חובה)', 'PayBox link (optional)'), icon: Icons.link_rounded,
                  keyboardType: TextInputType.url, identifier: 'organize_paybox'),
                const SizedBox(height: spaceSm),
                schoolSwitch('organize_cash', _cash, (v) => setState(() => _cash = v), tr('מזומן במגרש', 'Cash at the court'), ''),
                const SizedBox(height: spaceLg),
                schoolMultiline(_notes, tr('הערה לשחקנים (לא חובה): להביא כדור, צבע חולצה...', 'A note (optional): bring a ball, shirt colour...'), 'organize_notes'),
                ],
              ),
            ),
          )),
          const SizedBox(height: spaceSm),
          adminHint(tr('המשחק לא תופס את המגרש באפליקציה ולא חוסם אף אחד. את המגרש סוגרים מול המגרש עצמו.',
              "The game doesn't book the court in the app or block anyone. You arrange the court with the court itself.")),
          const SizedBox(height: spaceLg),
          appPrimaryButton(
            label: _busy ? tr('יוצר...', 'Creating...') : tr('צור משחק וקבל קישור', 'Create the game and get the link'),
            icon: _busy ? null : Icons.send_rounded,
            identifier: 'organize_create',
            onPressed: _busy ? null : _create,
          ),
          const SizedBox(height: spaceXl),
        ],
      ))),
    );
  }
}

/// After creating: the code, the link, WhatsApp / copy / share and a QR.
class GameShareScreen extends StatelessWidget {
  final String code;
  const GameShareScreen({super.key, required this.code});

  @override
  Widget build(BuildContext context) {
    final link = gameLink(code);
    return Scaffold(
      backgroundColor: bgColor,
      appBar: schoolAppBar(tr('המשחק מוכן', 'Your game is ready'), 'game_share_screen'),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('game_codes').doc(code).snapshots(),
        builder: (context, cSnap) {
          final gameId = cSnap.data?.data()?['gameId'] as String?;
          if (gameId == null) return appLoading();
          return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance.collection('games').doc(gameId).snapshots(),
            builder: (context, gSnap) {
              final g = gSnap.data?.data();
              if (g == null) return appLoading();
              final start = (g['startAt'] as Timestamp).toDate();
              final opens = g['opensAt'] is Timestamp ? (g['opensAt'] as Timestamp).toDate() : null;
              final opensLine = opens != null && opens.isAfter(DateTime.now())
                  ? tr('\nההרשמה נפתחת ב${gameWhenLabel(opens)}', '\nRegistration opens ${gameWhenLabel(opens)}') : '';
              final message = tr(
                '⚽ ${g['venueName'] ?? ''} · ${gameWhenLabel(start)}\n${g['maxPlayers']} שחקנים$opensLine\nהרשמה: $link',
                '⚽ ${g['venueName'] ?? ''} · ${gameWhenLabel(start)}\n${g['maxPlayers']} players$opensLine\nSign up: $link');
              return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 480), child: ListView(
                padding: const EdgeInsets.all(spaceMd),
                children: [
                  Text('${g['venueName'] ?? ''}', textAlign: TextAlign.center, style: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900)),
                  Text(gameWhenLabel(start), textAlign: TextAlign.center, style: TextStyle(color: textSecondary)),
                  const SizedBox(height: spaceMd),
                  Center(child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(radiusMd)),
                    child: QrImageView(data: link, size: 200, backgroundColor: Colors.white, padding: EdgeInsets.zero),
                  )),
                  const SizedBox(height: spaceSm),
                  Center(child: SelectableText(code, style: TextStyle(color: accentGreen, fontSize: 28, fontWeight: FontWeight.w900, letterSpacing: 4))),
                  Text(tr('קוד המשחק (אפשר גם להקליד אותו במסך "הצטרף")', 'Game code (can also be typed in "Join")'),
                    textAlign: TextAlign.center, style: TextStyle(color: textSecondary, fontSize: 12)),
                  const SizedBox(height: spaceMd),
                  Semantics(identifier: 'game_share_whatsapp', button: true, container: true, child: ElevatedButton.icon(
                    onPressed: () => sendWhatsApp(context, message),
                    icon: const Icon(Icons.chat),
                    label: Text(tr('שלח לקבוצה בוואטסאפ', 'Send to the WhatsApp group'), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF25D366), foregroundColor: Colors.white, iconColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd))),
                  )),
                  const SizedBox(height: spaceXs),
                  Row(children: [
                    Expanded(child: adminActionButton('game_share_copy', Icons.link, tr('העתק קישור', 'Copy link'), colorInfo, () async {
                      await Clipboard.setData(ClipboardData(text: link));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('הקישור הועתק', 'Link copied')), backgroundColor: accentGreen));
                      }
                    })),
                    const SizedBox(width: spaceXs),
                    Expanded(child: adminActionButton('game_share_share', Icons.share_outlined, tr('שתף', 'Share'), colorInfo, () async {
                      try {
                        await SharePlus.instance.share(ShareParams(text: message));
                      } catch (_) {
                        await Clipboard.setData(ClipboardData(text: message));
                      }
                    })),
                  ]),
                  if (g['weekly'] != null) ...[
                    const SizedBox(height: spaceMd),
                    adminHint(tr('משחק קבוע: בכל שבוע ייווצר משחק חדש עם קישור חדש, ותקבל התראה לשלוח אותו לקבוצה.',
                        "Weekly game: each week a new game with a new link is made, and you'll get a reminder to send it.")),
                  ],
                ],
              )));
            },
          );
        },
      ),
    );
  }
}
