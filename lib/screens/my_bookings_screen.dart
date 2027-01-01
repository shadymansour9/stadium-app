import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../excel_report.dart';
import '../games/games_logic.dart';
import '../theme/colors.dart';
import '../models/tab_memory.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/app_bars.dart';
import '../widgets/booking_details_dialog.dart';
import '../widgets/booking_share_panel.dart';
import '../widgets/booking_widgets.dart' show notBookedBadge;
import '../widgets/my_fixed_slots_card.dart';
import '../widgets/next_game_card.dart';
import '../games/game_page.dart';
import '../home/match_room.dart';
import '../home/price_split.dart';
import '../widgets/design/design.dart';
import '../services/server_calls.dart' show newJoinLink, leaveWaitlist;
import '../home/attendance.dart' show bookingOnList, bookingWaitIds;
import '../home/match_teams.dart' show waitPlace;

// ==================== MY BOOKINGS ====================
class MyBookingsScreen extends StatefulWidget {
  const MyBookingsScreen({super.key});
  @override State<MyBookingsScreen> createState() => _MyBookingsScreenState();
}
class _MyBookingsScreenState extends State<MyBookingsScreen> with SingleTickerProviderStateMixin {
  static final _memory = TabMemory<List<QuerySnapshot>>();
  late TabController _tab;
  late Future<List<QuerySnapshot>> _future;

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 2, vsync: this);
    _refresh();
  }

  void _refresh() {
    final user = FirebaseAuth.instance.currentUser;
    final col = FirebaseFirestore.instance.collection('bookings');
    _future = Future.wait([
      col.where('userId', isEqualTo: user?.uid).get(),
      if (user != null) col.where('playerIds', arrayContains: user.uid).get(),
      // Full games you wait for a spot in.
      if (user != null) col.where('waitIds', arrayContains: user.uid).get(),
    ]).timeout(const Duration(seconds: 20));
  }

  Future<void> _cancelBooking(String docId, {bool own = false}) async {
    try {
      await FirebaseFirestore.instance.collection('bookings').doc(docId).delete();
      if (!mounted) return;
      setState(_refresh);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(own ? tr('המשחק בוטל', 'Game cancelled') : tr('ההזמנה בוטלה', 'Booking cancelled')),
        duration: const Duration(seconds: 2),
      ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('שגיאה בביטול', 'Error cancelling')),
        backgroundColor: colorError,
      ));
    }
  }

  Future<void> _leaveGame(String docId, String myName) async {
    try {
      await FirebaseFirestore.instance.collection('bookings').doc(docId).update({
        'players': FieldValue.arrayRemove([myName]),
        'playerIds': FieldValue.arrayRemove([FirebaseAuth.instance.currentUser?.uid ?? '']),
        'roster.${FirebaseAuth.instance.currentUser?.uid ?? ''}': FieldValue.delete(),
        'attending.${FirebaseAuth.instance.currentUser?.uid ?? ''}': FieldValue.delete(),
      });
      if (!mounted) return;
      setState(_refresh);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('עזבת את המשחק', 'You left the game')),
        duration: const Duration(seconds: 2),
      ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('שגיאה בעזיבה', 'Error leaving')),
        backgroundColor: colorError,
      ));
    }
  }

  Future<void> _leaveWaitlist(String docId) async {
    try {
      await leaveWaitlist(docId);
      if (!mounted) return;
      setState(_refresh);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('יצאת מרשימת ההמתנה', 'You left the waiting list')),
        duration: const Duration(seconds: 2),
      ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('שגיאה ביציאה מהרשימה', 'Error leaving the list')),
        backgroundColor: colorError,
      ));
    }
  }

  /// Asks first; saying no keeps everything as it is.
  Future<bool> _sure(String title, String text, String yes) async => await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
      content: Text(text),
      actions: [
        GhostButton(label: tr('השאר', 'Keep'), onPressed: () => Navigator.pop(dialog, false)),
        DangerButton(label: yes, expand: false, onPressed: () => Navigator.pop(dialog, true)),
      ],
    ),
  ) ?? false;

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final myName = user?.displayName ?? user?.email ?? '';
    return Scaffold(
      appBar: PlayerAppBar(
        title: tr('ההזמנות שלי', 'My bookings'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(AppSize.button + AppSpace.s16),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(AppSpace.screen, AppSpace.s4, AppSpace.screen, AppSpace.s12),
            child: AnimatedBuilder(animation: _tab, builder: (_, __) => AppSegmented<int>(
              selected: _tab.index,
              onChanged: _tab.animateTo,
              segments: [
                AppSegment(0, tr('עתידיות', 'Upcoming'), semanticsId: 'bookings_upcoming'),
                AppSegment(1, tr('היסטוריה', 'Past'), semanticsId: 'bookings_past'),
              ],
            )),
          ),
        ),
      ),
      body: FutureBuilder(
        future: _future,
        builder: (ctx, AsyncSnapshot<List<QuerySnapshot>> snap) {
          if (snap.hasData) _memory.save(snap.data!);
          final waiting = snap.connectionState == ConnectionState.waiting;
          final results = snap.hasData ? snap.data : (waiting ? _memory.value : null);
          if (waiting && results == null) return const PageList(children: [SkeletonList(rows: 3, height: 220, padding: EdgeInsets.zero)]);
          if (results == null) {
            return EmptyState(icon: Icons.wifi_off_rounded, title: tr('לא הצלחנו לטעון את ההזמנות', "Couldn't load your bookings"),
              actionLabel: tr('נסה שוב', 'Try again'), onAction: () => setState(_refresh));
          }
          final docs = <String, QueryDocumentSnapshot>{for (final q in results) for (final d in q.docs) d.id: d}.values;
          final now = DateTime.now();
          final upcoming = <(DateTime?, QueryDocumentSnapshot)>[];
          final past = <(DateTime?, QueryDocumentSnapshot)>[];
          for (final d in docs) {
            final start = bookingStart(d.data() as Map<String, dynamic>);
            (start == null || start.isAfter(now) ? upcoming : past).add((start, d));
          }
          // The next game first; in the history the last one first.
          int by((DateTime?, QueryDocumentSnapshot) a, (DateTime?, QueryDocumentSnapshot) b) => (a.$1 ?? now).compareTo(b.$1 ?? now);
          upcoming.sort(by);
          past.sort((a, b) => by(b, a));
          Widget page(List<Widget> above, List<(DateTime?, QueryDocumentSnapshot)> list, Widget empty, {bool isPast = false}) => RefreshIndicator(
            onRefresh: () async => setState(_refresh),
            child: PageList(children: [
              ...above,
              if (list.isEmpty) empty,
              for (final (start, d) in list) Padding(
                padding: const EdgeInsetsDirectional.only(bottom: AppSpace.item),
                child: _card(d.id, d.data() as Map<String, dynamic>, start, myName, user, isPast: isPast),
              ),
            ]),
          );
          return TabBarView(controller: _tab, children: [
            page([const MyFixedSlotsCard(), if (kPlayerGamesOn) const MyGamesSection(upcoming: true)], upcoming,
              EmptyState(icon: Icons.calendar_today_outlined, title: tr('אין הזמנות עתידיות', 'No upcoming bookings'),
                subtitle: tr('כאן יופיעו המשחקים שארגנת, הזמנת או שהצטרפת אליהם', 'Games you book, organize or join show up here'))),
            page([if (kPlayerGamesOn) const MyGamesSection(upcoming: false)], past,
              EmptyState(icon: Icons.history_rounded, title: tr('אין היסטוריה', 'No past bookings')), isPast: true),
          ]);
        },
      ),
    );
  }

  /// The day at the start: weekday, day number, month.
  Widget _date(Map<String, dynamic> b, DateTime? start, bool isPast) {
    final t = context.text;
    return SizedBox(width: AppSpace.s48, child: Column(children: [
      Text(start == null ? '${b['day'] ?? ''}' : hebrewWeekday(start.weekday, isHebrew), style: t.caption),
      Text(start == null ? '${b['date'] ?? ''}' : '${start.day}', maxLines: 1,
        style: t.h1.tabular.copyWith(color: isPast ? context.colors.textSecondary : null)),
      if (start != null) Text(shortMonth(start.month), style: t.caption),
    ]));
  }

  Widget _card(String id, Map<String, dynamic> b, DateTime? start, String myName, User? user, {required bool isPast}) {
    final c = context.colors;
    final t = context.text;
    final players = (b['players'] as List?) ?? const [];
    final isOrg = b['userId'] == user?.uid;
    // Waiting for a spot: not in the game (or said "not coming" and waits to come back).
    final waiting = !isPast && bookingWaitIds(b).contains(user?.uid) ? waitPlace(b, user?.uid ?? '') : 0;
    final inGame = isOrg || ((b['playerIds'] as List?) ?? const []).contains(user?.uid);
    final code = '${b['bookingCode'] ?? ''}';
    final canCancel = !isPast && (start == null || start.difference(DateTime.now()).inHours >= 3);
    final mvp = isPast && mvpOpen(b, DateTime.now());
    // Not with the court: no price and nothing to pay it, only the length.
    final notBooked = notBookedBadge(b);
    final own = isOwnGame(b);
    // "₪200 · שעתיים" rather than the stored "₪200/2h".
    final price = notBooked != null
        ? (b['durationMinutes'] is int ? slotLengthLabel(b['durationMinutes'] as int) : '')
        : b['durationMinutes'] is int
        ? '₪${bookingAmount(b)} · ${slotLengthLabel(b['durationMinutes'] as int)}'
        : (b['price'] ?? '').toString();
    return StadiumCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _date(b, start, isPast),
        const SizedBox(width: AppSpace.s12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${b['stadiumName'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis,
            style: t.bodyStrong.copyWith(color: isPast ? c.textSecondary : null)),
          Text('\u2066${b['time'] ?? ''}\u2069', style: t.label.tabular.copyWith(color: isPast ? null : c.textPrimary)),
          if (price.isNotEmpty) Text(price, style: t.label.tabular),
          if (notBooked != null && !isPast) ...[const SizedBox(height: AppSpace.s8), notBooked],
        ])),
        const SizedBox(width: AppSpace.s8),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          if (waiting > 0)
            StatusBadge(label: tr('בהמתנה, מקום $waiting', 'Waiting, number $waiting'), tone: StatusTone.warning)
          else
            StatusBadge(
              label: isPast ? tr('הסתיים', 'Played') : isOrg ? tr('מארגן', 'Organizer') : tr('שחקן', 'Player'),
              tone: !isPast && isOrg ? StatusTone.accent : StatusTone.neutral),
          if (isOrg && code.isNotEmpty) Padding(padding: const EdgeInsetsDirectional.only(top: AppSpace.s4),
            child: Text(code, textDirection: TextDirection.ltr, style: t.label.tabular.copyWith(letterSpacing: 2))),
        ]),
      ]),
      if (!isPast && start != null) ...[
        const SizedBox(height: AppSpace.s12),
        Align(alignment: AlignmentDirectional.centerStart,
          child: GameCountdown(start: start, durationMinutes: (b['durationMinutes'] as int?) ?? 60)),
      ],
      if (players.isNotEmpty) ...[
        const SizedBox(height: AppSpace.s12),
        if (isPast) Text('${players.length}/${b['maxPlayers'] ?? 15} ${tr('שחקנים', 'players')}', style: t.label.tabular)
        // Who holds a spot: "not coming" doesn't.
        else playersFill(have: bookingOnList(b).length, max: (b['maxPlayers'] as num?)?.toInt() ?? 15, amount: shownAmount(b),
          waiting: bookingWaitIds(b).length),
      ],
      if (isOrg && b['payMethod'] != null && notBooked == null) ..._payment(id, b, isPast),
      const SizedBox(height: AppSpace.s16),
      if (!isPast || mvp) ...[
        SecondaryButton(
          label: isPast ? tr('הצבעה על MVP', 'Vote for the MVP') : tr('חדר המשחק', 'Match room'),
          icon: isPast ? Icons.emoji_events_outlined : Icons.groups_outlined,
          semanticsId: 'match_room_$id',
          onPressed: () => navigateTo(context, MatchRoomScreen(bookingId: id))),
        const SizedBox(height: AppSpace.s8),
      ],
      Row(children: [
        if (isOrg && !isPast) ...[
          Expanded(child: CompactButton(label: tr('שתף', 'Share'), icon: Icons.share_outlined, semanticsId: 'booking_share',
            onPressed: () => showAppSheet<void>(context, title: tr('הזמן חברים', 'Invite friends'), builder: (_) => SingleChildScrollView(
              child: BookingSharePanel(bookingId: id, code: code, token: '${b['joinToken'] ?? ''}',
                onNewLink: () => newJoinLink(id),
                summary: '${b['stadiumName'] ?? ''} • ${b['day'] ?? ''} ${b['date'] ?? ''} • \u2066${b['time'] ?? ''}\u2069'))))),
          const SizedBox(width: AppSpace.s8),
        ],
        Expanded(child: CompactButton(label: tr('פרטים', 'Details'), icon: Icons.info_outline_rounded, semanticsId: 'booking_details_$id',
          onPressed: () => showBookingDetails(context, b))),
      ]),
      if (!isPast && !inGame) ...[
        const SizedBox(height: AppSpace.s4),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: c.danger),
          onPressed: () => _leaveWaitlist(id),
          child: Text(tr('לצאת מרשימת ההמתנה', 'Leave the waiting list'), style: t.label.copyWith(color: c.danger))),
      ] else if (!isPast) ...[
        const SizedBox(height: AppSpace.s4),
        if (!canCancel)
          Padding(padding: const EdgeInsetsDirectional.only(top: AppSpace.s8), child: Text(
            isOrg ? tr('לא ניתן לבטל (פחות מ-3 שעות למשחק)', "Can't cancel (less than 3 hours to the game)")
                  : tr('לא ניתן לעזוב (פחות מ-3 שעות למשחק)', "Can't leave (less than 3 hours to the game)"), style: t.label))
        else
          TextButton(
            style: TextButton.styleFrom(foregroundColor: c.danger),
            onPressed: () async {
              if (!isOrg) return _leaveGame(id, myName);
              if (await _sure(own ? tr('לבטל את המשחק?', 'Cancel the game?') : tr('ביטול הזמנה?', 'Cancel booking?'),
                  own ? tr('המשחק יבוטל לכל השחקנים. אם סגרת מגרש, בטל אותו גם מול המגרש.',
                          'This cancels the game for all the players. If you took a court, cancel it with the court too.')
                      : tr('זה יבטל את ההזמנה לכל השחקנים.', 'This cancels it for all the players.'),
                  own ? tr('בטל משחק', 'Cancel game') : tr('בטל הזמנה', 'Cancel booking'))) {
                await _cancelBooking(id, own: own);
              }
            },
            child: Text(isOrg ? (own ? tr('בטל משחק', 'Cancel game') : tr('בטל הזמנה', 'Cancel booking')) : tr('עזוב משחק', 'Leave game'), style: t.label.copyWith(color: c.danger))),
      ],
    ]));
  }

  /// Paid, what's left, or the PayBox button.
  List<Widget> _payment(String id, Map<String, dynamic> b, bool isPast) {
    final c = context.colors;
    final t = context.text;
    final partial = bookingPayState(b) == 'partial';
    return [
      const SizedBox(height: AppSpace.s12),
      if (bookingPaid(b))
        Align(alignment: AlignmentDirectional.centerStart, child: StatusBadge(label: tr('שולם', 'Paid'), icon: Icons.check_rounded))
      else ...[
        if (partial)
          Text(tr('שילמת ₪${bookingPaidAmount(b)} · נשאר ₪${bookingMissingAmount(b)}',
                  'You paid ₪${bookingPaidAmount(b)} · ₪${bookingMissingAmount(b)} left'), style: t.label.copyWith(color: c.warning))
        else if (b['payMethod'] != 'paybox' || isPast)
          Text(tr('לתשלום ₪${bookingAmount(b)} · ${payMethodLabel(b['payMethod'] as String?)}',
                  'To pay ₪${bookingAmount(b)} · ${payMethodLabel(b['payMethod'] as String?)}'), style: t.label.copyWith(color: c.warning)),
        if (b['payMethod'] == 'paybox') ...[
          Text(tr('בהערה בתשלום כתוב: ${b['bookingCode'] ?? ''}', 'In the payment note write: ${b['bookingCode'] ?? ''}'), style: t.label),
          if (!isPast) ...[
            const SizedBox(height: AppSpace.s8),
            PayboxButton(semanticsId: 'my_booking_pay_$id',
              label: partial
                  ? tr('שלם את היתרה ₪${bookingMissingAmount(b)} ב-PayBox', 'Pay the ₪${bookingMissingAmount(b)} left with PayBox')
                  : tr('שלם ₪${bookingAmount(b)} ב-PayBox', 'Pay ₪${bookingAmount(b)} with PayBox'),
              onPressed: () => openPaybox(context, stadiumById((b['stadiumId'] as String?) ?? ''))),
          ],
        ],
      ],
    ];
  }
}
