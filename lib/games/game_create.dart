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
import '../services/auth_service.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/contact_share.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../school/school_admin.dart';
import 'community_courts.dart';
import '../widgets/design/design.dart';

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
  padding: const EdgeInsetsDirectional.only(top: AppSpace.s16),
  child: _organizeCard(context),
);

Widget _organizeCard(BuildContext context) => Semantics(identifier: 'organize_game_open', button: true, container: true, child: Material(
    color: accentGreen.withValues(alpha: 0.08),
    borderRadius: BorderRadius.circular(AppRadius.md),
    child: InkWell(
      borderRadius: BorderRadius.circular(AppRadius.md),
      onTap: () async {
        if (!await requireAccount(context) || !context.mounted) return;
        navigateTo(context, const OrganizeGameScreen());
      },
      child: Container(
        padding: const EdgeInsets.all(AppSpace.s12),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(AppRadius.md), border: Border.all(color: accentGreen.withValues(alpha: 0.35))),
        child: Row(children: [
          Icon(Icons.groups_outlined, color: accentGreen, size: 30),
          const SizedBox(width: AppSpace.s12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('תפסת מגרש? ארגן משחק', 'Got a court? Organize a game'), style: uiText.bodyStrong),
            Text(tr('קישור לקבוצה, הרשמה, רשימת המתנה ותשלומים. גם במגרש שלא רשום באפליקציה',
                'A link for the group, sign-up, waitlist and payments. Even at a court not in the app'),
              style: uiText.label),
          ])),
          Icon(isHebrew ? Icons.chevron_left_rounded : Icons.chevron_right_rounded, color: textSecondary),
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
    );
    if (picked != null) setState(() => _date = picked);
  }

  Widget _dropdown<T>(String id, String label, T value, List<(T, String)> items, ValueChanged<T> onChanged) => AppDropdown(semanticsId: id, label: label, value: value, options: [for (final i in items) (i.$1, i.$2)], onChanged: (v) { if (v != null) onChanged(v); });

  Widget _stepper(String id, String label, int value, int min, int max, ValueChanged<int> onChanged) =>
      AppStepper(semanticsId: id, value: value, min: min, max: max, label: (v) => '$label: $v', onChanged: onChanged);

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
          title: Text(tr('שים לב', 'Heads up')),
          content: Text(tr(
              'כבר יש משחק במגרש הזה ב${gameWhenLabel(at)}–${twoDigits(end.hour)}:${twoDigits(end.minute)} (מארגן: ${c['organizerName'] ?? ''}). בטוח שתפסת את המגרש?',
              'There is already a game at this court on ${gameWhenLabel(at)}–${twoDigits(end.hour)}:${twoDigits(end.minute)} (organizer: ${c['organizerName'] ?? ''}). Sure you took the court?')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('חזור', 'Back'))),
            TextButton(onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('כן, המשך', 'Yes, go on'))),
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
      appBar: schoolAppBar(tr('ארגן משחק', 'Organize a game'), 'organize_game_screen'),
      body: PageList(maxWidth: 600, top: AppSpace.s16, children: [
          FieldLabel(tr('איפה?', 'Where?')),
          RowGroup(children: [AppRow(
            semanticsId: 'organize_court',
            icon: Icons.place_outlined,
            title: _court == null ? tr('בחר מגרש', 'Pick a court') : '${_court!['name']}',
            subtitle: _court == null || courtSubtitle(_court!).isEmpty ? null : courtSubtitle(_court!),
            onTap: () async {
              final c = await navigateTo<Map<String, dynamic>>(context, const CommunityCourtPickerScreen());
              if (c != null && mounted) setState(() => _court = c);
            },
          )]),
          const SizedBox(height: AppSpace.s12),
          Semantics(identifier: 'organize_sport', container: true, child: AppChoice<String>(
            [(kSportFootball, sportLabel(kSportFootball)), (kSportPadel, sportLabel(kSportPadel)), (kSportTennis, sportLabel(kSportTennis))],
            _sport, (s) => setState(() => _sport = s))),
          const SizedBox(height: AppSpace.s24),
          FieldLabel(tr('מתי?', 'When?')),
          RowGroup(children: [AppRow(
            semanticsId: 'organize_date',
            icon: Icons.event_outlined,
            title: tr('תאריך', 'Date'),
            subtitle: '${dayShort(_date.weekday)} ${_date.day}/${_date.month}',
            onTap: _pickDate,
          )]),
          const SizedBox(height: AppSpace.s12),
          _dropdown<String>('organize_time', tr('שעה', 'Time'), _time,
            [for (final t in kCourtTimes.where((t) => t != '00:00')) (t, t)], (t) => setState(() => _time = t)),
          const SizedBox(height: AppSpace.s12),
          _dropdown<int>('organize_duration', tr('כמה זמן', 'How long'), _duration,
            [for (final m in [60, 90, 120, 150, 180]) (m, slotLengthLabel(m))], (m) => setState(() => _duration = m)),
          const SizedBox(height: AppSpace.s24),
          FieldLabel(tr('כמה שחקנים?', 'How many players?')),
          _stepper('organize_max', tr('משחקים', 'Playing'), _max, 2, 40, (v) => setState(() => _max = v)),
          const SizedBox(height: AppSpace.s16),
          // Everything else, closed by default with sensible choices.
          StadiumCard(semanticsId: 'organize_more', child: Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: const EdgeInsets.symmetric(horizontal: AppSpace.s12),
                childrenPadding: const EdgeInsetsDirectional.fromSTEB(AppSpace.s12, 0, AppSpace.s12, AppSpace.s12),
                iconColor: textSecondary,
                collapsedIconColor: textSecondary,
                title: Text(tr('הגדרות נוספות', 'More settings'), style: uiText.bodyStrong),
                subtitle: Text(_moreSummary, style: uiText.label),
                children: [
                const SizedBox(height: AppSpace.s8),
                _stepper('organize_wait', tr('רשימת המתנה', 'Waitlist'), _waitMax, 0, 20, (v) => setState(() => _waitMax = v)),
                const SizedBox(height: AppSpace.s4),
                Text(tr('הראשונים שנרשמים בפנים, אחריהם עד $_waitMax ממתינים. מי שמבטל, הראשון בהמתנה נכנס במקומו.',
                    'The first to sign up are in, then up to $_waitMax wait. When someone cancels, the first waiting gets in.'),
                  style: uiText.label),
                const SizedBox(height: AppSpace.s12),
                schoolSwitch('organize_i_play', _iPlay, (v) => setState(() => _iPlay = v),
                  tr('גם אני משחק', "I'm playing too"), tr('אתה בפנים מההתחלה, לפני כולם', "You're in from the start, before everyone")),
                const SizedBox(height: AppSpace.s12),
                schoolSwitch('organize_public', _public, (v) => setState(() => _public = v),
                  tr('פתוח לכולם', 'Open to everyone'), tr('יופיע בדף המגרש, וכל מי שיש לו חשבון יוכל להצטרף גם בלי הקישור',
                      'Shows on the court page; anyone with an account can join without the link')),
                const SizedBox(height: AppSpace.s24),
                schoolSwitch('organize_weekly', _weekly, (v) => setState(() => _weekly = v),
                  tr('קבוע כל שבוע', 'Every week'), tr('כל שבוע נוצר משחק חדש עם קישור חדש, ואתה מקבל התראה לשלוח אותו לקבוצה',
                      'Each week a new game with a new link is made, and you get a reminder to send it to the group')),
                if (_weekly) ...[
                  const SizedBox(height: AppSpace.s12),
                  FieldLabel(tr('ההרשמה נפתחת כל שבוע ב...', 'Registration opens each week on...')),
                  Row(children: [
                    Expanded(child: _dropdown<int>('organize_open_day', tr('יום', 'Day'), _openWeekday,
                      [for (final d in kWeekOrderIL) (d, dayShort(d))], (d) => setState(() => _openWeekday = d))),
                    const SizedBox(width: AppSpace.s12),
                    Expanded(child: _dropdown<String>('organize_open_time', tr('שעה', 'Time'), _openTime,
                      [for (final t in kCourtTimes.where((t) => t != '00:00')) (t, t)], (t) => setState(() => _openTime = t))),
                  ]),
                  if (opens != null) ...[
                    const SizedBox(height: AppSpace.s4),
                    Text(tr('למשחק הראשון: ההרשמה נפתחת ב${gameWhenLabel(opens)}', 'First game: registration opens ${gameWhenLabel(opens)}'),
                      style: uiText.label.copyWith(color: accentGreen)),
                  ],
                ],
                const SizedBox(height: AppSpace.s24),
                FieldLabel(tr('כמה זה עולה? (לא חובה)', 'What does it cost? (optional)')),
                Semantics(identifier: 'organize_price_mode', container: true, child: AppChoice<String>(
                  [(kPriceTotal, tr('סכום כולל למגרש', 'Total for the court')), (kPricePerPlayer, tr('לכל שחקן', 'Per player'))],
                  _priceMode, (m) => setState(() => _priceMode = m))),
                const SizedBox(height: AppSpace.s12),
                AppTextField(controller: _price, label: tr('סכום (₪)', 'Amount (₪)'), prefixIcon: Icons.payments_outlined,
                  keyboardType: TextInputType.number, semanticsId: 'organize_price'),
                if (_priceMode == kPriceTotal && (num.tryParse(_price.text.trim()) ?? 0) > 0) ...[
                  const SizedBox(height: AppSpace.s4),
                  Text(tr('עם $_max שחקנים: ₪${pricePerPlayer(mode: kPriceTotal, amount: num.parse(_price.text.trim()), players: _max)} לשחקן. מתחלק לפי מי שבאמת נרשם.',
                      'With $_max players: ₪${pricePerPlayer(mode: kPriceTotal, amount: num.parse(_price.text.trim()), players: _max)} each. Split by who actually signs up.'),
                    style: uiText.label),
                ],
                const SizedBox(height: AppSpace.s24),
                FieldLabel(tr('איך משלמים לך?', 'How do players pay you?')),
                AppTextField(controller: _bit, label: tr('מספר ל-bit (לא חובה)', 'Number for bit (optional)'), prefixIcon: Icons.phone_iphone_rounded,
                  keyboardType: TextInputType.phone, semanticsId: 'organize_bit'),
                const SizedBox(height: AppSpace.s12),
                AppTextField(controller: _paybox, label: tr('קישור PayBox (לא חובה)', 'PayBox link (optional)'), prefixIcon: Icons.link_rounded,
                  keyboardType: TextInputType.url, semanticsId: 'organize_paybox'),
                const SizedBox(height: AppSpace.s12),
                schoolSwitch('organize_cash', _cash, (v) => setState(() => _cash = v), tr('מזומן במגרש', 'Cash at the court'), ''),
                const SizedBox(height: AppSpace.s24),
                schoolMultiline(_notes, tr('הערה לשחקנים (לא חובה): להביא כדור, צבע חולצה...', 'A note (optional): bring a ball, shirt colour...'), 'organize_notes'),
                ],
              ),
            )),
          const SizedBox(height: AppSpace.s12),
          AppNotice(tone: StatusTone.info, text: tr('המשחק לא תופס את המגרש באפליקציה ולא חוסם אף אחד. את המגרש סוגרים מול המגרש עצמו.',
              "The game doesn't book the court in the app or block anyone. You arrange the court with the court itself.")),
          const SizedBox(height: AppSpace.s24),
          PrimaryButton(label: tr('צור משחק וקבל קישור', 'Create the game and get the link'), icon: Icons.send_rounded, loading: _busy, semanticsId: 'organize_create', onPressed: _create),
          const SizedBox(height: AppSpace.s32),
        ]),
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
      appBar: schoolAppBar(tr('המשחק מוכן', 'Your game is ready'), 'game_share_screen'),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('game_codes').doc(code).snapshots(),
        builder: (context, cSnap) {
          final gameId = cSnap.data?.data()?['gameId'] as String?;
          if (gameId == null) return const SkeletonList();
          return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance.collection('games').doc(gameId).snapshots(),
            builder: (context, gSnap) {
              final g = gSnap.data?.data();
              if (g == null) return const SkeletonList();
              final start = (g['startAt'] as Timestamp).toDate();
              final opens = g['opensAt'] is Timestamp ? (g['opensAt'] as Timestamp).toDate() : null;
              final opensLine = opens != null && opens.isAfter(DateTime.now())
                  ? tr('\nההרשמה נפתחת ב${gameWhenLabel(opens)}', '\nRegistration opens ${gameWhenLabel(opens)}') : '';
              final message = tr(
                '⚽ ${g['venueName'] ?? ''} · ${gameWhenLabel(start)}\n${g['maxPlayers']} שחקנים$opensLine\nהרשמה: $link',
                '⚽ ${g['venueName'] ?? ''} · ${gameWhenLabel(start)}\n${g['maxPlayers']} players$opensLine\nSign up: $link');
              return PageList(maxWidth: 480, top: AppSpace.s16, children: [
                  Text('${g['venueName'] ?? ''}', textAlign: TextAlign.center, style: uiText.h1),
                  Text(gameWhenLabel(start), textAlign: TextAlign.center, style: uiText.body.copyWith(color: textSecondary)),
                  const SizedBox(height: AppSpace.s16),
                  Center(child: Container(
                    padding: const EdgeInsets.all(AppSpace.s12),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.md)),
                    child: QrImageView(data: link, size: 200, backgroundColor: Colors.white, padding: EdgeInsets.zero),
                  )),
                  const SizedBox(height: AppSpace.s12),
                  Center(child: SelectableText(code, style: uiText.display.copyWith(color: accentGreen))),
                  Text(tr('קוד המשחק (אפשר גם להקליד אותו במסך "הצטרף")', 'Game code (can also be typed in "Join")'),
                    textAlign: TextAlign.center, style: uiText.label),
                  const SizedBox(height: AppSpace.s16),
                  BrandButton(
                    brand: Brand.whatsapp,
                    semanticsId: 'game_share_whatsapp',
                    label: tr('שלח לקבוצה בוואטסאפ', 'Send to the WhatsApp group'),
                    onPressed: () => sendWhatsApp(context, message),
                  ),
                  const SizedBox(height: AppSpace.s8),
                  Row(children: [
                    Expanded(child: CompactButton(semanticsId: 'game_share_copy', icon: Icons.link_rounded, label: tr('העתק קישור', 'Copy link'), onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: link));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('הקישור הועתק', 'Link copied'))));
                      }
                    })),
                    const SizedBox(width: AppSpace.s8),
                    Expanded(child: Builder(builder: (button) => CompactButton(semanticsId: 'game_share_share', icon: Icons.share_outlined, label: tr('שתף', 'Share'), onPressed: () async {
                      try {
                        await SharePlus.instance.share(ShareParams(text: message, sharePositionOrigin: shareOrigin(button)));
                      } catch (_) {
                        await Clipboard.setData(ClipboardData(text: message));
                      }
                    }))),
                  ]),
                  if (g['weekly'] != null) ...[
                    const SizedBox(height: AppSpace.s16),
                    AppNotice(tone: StatusTone.info, text: tr('משחק קבוע: בכל שבוע ייווצר משחק חדש עם קישור חדש, ותקבל התראה לשלוח אותו לקבוצה.',
                        "Weekly game: each week a new game with a new link is made, and you'll get a reminder to send it.")),
                  ],
                ]);
            },
          );
        },
      ),
    );
  }
}
