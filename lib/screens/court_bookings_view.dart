import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../excel_report.dart';
import '../theme/colors.dart';
import '../services/booking_logic.dart';
import '../services/contact_share.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/booking_details_dialog.dart';
import '../widgets/manual_booking_dialog.dart';
import '../widgets/no_show_button.dart';
import '../widgets/design/design.dart';

/// "Today": how many bookings and how much income, then each booking with
/// buttons to call or message the player.
/// "Bookings": everything from today on, one section per day ("Today",
/// "Tomorrow", "Wed 25/11"…), with search by name/phone and a date picker.
class CourtBookingsView extends StatefulWidget {
  final Map<String, dynamic> court;
  final VoidCallback onOpenRequests;
  /// Above the numbers (the court's settings and link).
  final List<Widget> header;
  const CourtBookingsView({super.key, required this.court, required this.onOpenRequests, this.header = const []});
  @override State<CourtBookingsView> createState() => _CourtBookingsViewState();
}

class _CourtBookingsViewState extends State<CourtBookingsView> {
  final _searchCtrl = TextEditingController();
  String _search = '';
  /// 'all', 'today', 'tomorrow', 'week' or 'date' (then [_date]).
  String _range = 'all';
  DateTime? _date;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// "Today", "Tomorrow", "Day after tomorrow", else the weekday.
  static String dayTitle(DateTime day) {
    final diff = _day(day).difference(_day(DateTime.now())).inDays;
    if (diff == 0) return tr('היום', 'Today');
    if (diff == 1) return tr('מחר', 'Tomorrow');
    if (diff == 2) return tr('מחרתיים', 'Day after tomorrow');
    const he = ['שני', 'שלישי', 'רביעי', 'חמישי', 'שישי', 'שבת', 'ראשון'];
    const en = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    return isHebrew ? 'יום ${he[day.weekday - 1]}' : en[day.weekday - 1];
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date ?? now,
      firstDate: _day(now),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null) setState(() { _range = 'date'; _date = picked; });
  }

  bool _inRange(DateTime start) {
    final today = _day(DateTime.now());
    final day = _day(start);
    switch (_range) {
      case 'today': return day == today;
      case 'tomorrow': return day == today.add(const Duration(days: 1));
      case 'week': return day.isBefore(today.add(const Duration(days: 7)));
      case 'date': return _date != null && day == _day(_date!);
      default: return true;
    }
  }

  Widget _chip(String id, String label) => AppChip(
    label: label,
    selected: _range == id,
    onTap: () => setState(() { _range = id; if (id != 'date') _date = null; }),
    semanticsId: 'bookings_filter_$id',
  );

  /// "Today 21/12 · 3 bookings · ₪900".
  Widget _dayHeader(DateTime day, int count, int income) => Padding(
    padding: const EdgeInsetsDirectional.only(top: AppSpace.s24, bottom: AppSpace.item),
    child: SectionHeader(
      title: '${dayTitle(day)} ${day.day}/${day.month}',
      trailing: Text('${count == 1 ? tr('הזמנה אחת', '1 booking') : tr('$count הזמנות', '$count bookings')} · ₪$income',
        style: context.text.label.tabular),
    ),
  );

  Widget _bookingTile(QueryDocumentSnapshot<Map<String, dynamic>> d, DateTime start) {
    final t = context.text;
    final b = d.data();
    final phone = (b['phone'] as String? ?? '').trim();
    final userName = (b['userName'] as String? ?? '').trim();
    final players = ((b['players'] as List?) ?? const []).length;
    final over = start.isBefore(DateTime.now().subtract(Duration(minutes: (b['durationMinutes'] as int?) ?? 60)));
    final manual = b['isManual'] == true;
    void details() => showBookingDetails(context, b, isAdmin: true, docId: d.id);
    return Semantics(
      identifier: 'admin_booking_${d.id}',
      container: true,
      child: StadiumCard(onTap: details, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(((b['time'] as String?) ?? '').replaceAll(' - ', '–'), textDirection: TextDirection.ltr,
                style: t.h2.tabular.copyWith(color: over ? context.colors.textSecondary : null)),
              const SizedBox(height: AppSpace.s4),
              Text(userName.isEmpty ? tr('ללא שם', 'No name') : userName, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: t.bodyStrong),
              Text([
                if ((b['bookingCode'] ?? '').toString().isNotEmpty) '#${b['bookingCode']}',
                if (phone.isNotEmpty) phone,
                players == 1 ? tr('שחקן אחד', '1 player') : tr('$players שחקנים', '$players players'),
                if (manual) tr('נרשם ידנית', 'added by you'),
                if (over) tr('הסתיים', 'finished'),
              ].join(' · '), style: t.label.tabular),
            ])),
            const SizedBox(width: AppSpace.s12),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('₪${bookingAmount(b)}', style: t.h2.tabular),
              _payChip(d),
            ]),
          ]),
          const SizedBox(height: AppSpace.s8),
          Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
            if (phone.isNotEmpty) ...[
              CompactButton(semanticsId: 'admin_call_${d.id}', icon: Icons.call_outlined, label: tr('התקשר', 'Call'),
                onPressed: () => openExternalLink(context, Uri(scheme: 'tel', path: phone))),
              CompactButton(semanticsId: 'admin_whatsapp_${d.id}', leading: const BrandLogo(Brand.whatsapp, size: 20), label: tr('וואטסאפ', 'WhatsApp'),
                onPressed: () => sendWhatsApp(context,
                  tr('שלום $userName, לגבי ההזמנה שלך ב-${b['date']} בשעה ${b['time']} ב-${b['stadiumName']}',
                     'Hi $userName, about your booking on ${b['date']} at ${b['time']} at ${b['stadiumName']}'),
                  phone: phone)),
            ],
            CompactButton(semanticsId: 'admin_details_${d.id}', label: tr('פרטים', 'Details'), onPressed: details),
          ]),
          NoShowButton(docId: d.id, booking: b),
        ])),
    );
  }

  /// Payment status of a booking; a tap records how much came in.
  Widget _payChip(QueryDocumentSnapshot<Map<String, dynamic>> d) {
    final b = d.data();
    final state = bookingPayState(b);
    final amount = bookingAmount(b);
    final paid = bookingPaidAmount(b);
    final method = b['payMethod'] as String?;
    final label = state == 'paid'
        ? (paid > amount ? tr('שולם (+₪${paid - amount})', 'Paid (+₪${paid - amount})') : tr('שולם', 'Paid'))
        : state == 'partial'
            ? tr('חסר ₪${bookingMissingAmount(b)}', '₪${bookingMissingAmount(b)} owed')
            : method == 'paybox' ? tr('לא שולם · PayBox', 'Unpaid · PayBox') : tr('לא שולם', 'Unpaid');
    return Semantics(
      identifier: 'admin_pay_${d.id}',
      button: true,
      container: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        onTap: () => _recordPayment(d),
        // A 44 px tap area around the badge.
        child: SizedBox(height: AppSize.slot, child: Center(widthFactor: 1, child: StatusBadge(
          label: label,
          tone: state == 'paid' ? StatusTone.accent : state == 'partial' ? StatusTone.warning : StatusTone.danger,
          icon: state == 'paid' ? Icons.check_rounded : null,
        ))),
      ),
    );
  }

  /// "How much came in?": the amount (full price filled in), cash or
  /// PayBox, and what's still owed or paid extra.
  Future<void> _recordPayment(QueryDocumentSnapshot<Map<String, dynamic>> d) async {
    final b = d.data();
    final amount = bookingAmount(b);
    final state = bookingPayState(b);
    final ctrl = TextEditingController(text: '${state == 'unpaid' || state == 'none' ? amount : bookingPaidAmount(b)}');
    var method = (b['paidBy'] as String?) ?? (b['payMethod'] as String?) ?? 'cash';
    final result = await showDialog<int>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
      final got = int.tryParse(ctrl.text.trim()) ?? 0;
      final diff = got - amount;
      final note = got <= 0
          ? (tr('לא התקבל כסף', 'Nothing received'), colorError)
          : diff == 0 ? (tr('שולם במלואו', 'Paid in full'), accentGreen)
          : diff < 0 ? (tr('חסר ₪${-diff}', '₪${-diff} still owed'), colorWarning)
          : (tr('שולם ₪$diff יותר מהמחיר', '₪$diff more than the price'), colorInfo);
      return AlertDialog(
        title: Semantics(identifier: 'record_payment_dialog', container: true,
          child: Text(tr('כמה התקבל?', 'How much came in?'))),
        content: SizedBox(width: 400, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('#${b['bookingCode'] ?? ''} · ${b['userName'] ?? ''} · ${b['date']} \u2066${b['time']}\u2069',
            style: uiText.label),
          const SizedBox(height: AppSpace.s4),
          Text(tr('מחיר ההזמנה: ₪$amount', 'Booking price: ₪$amount'),
            style: uiText.bodyStrong),
          const SizedBox(height: AppSpace.s16),
          Semantics(identifier: 'record_payment_amount', container: true, child: TextField(
            controller: ctrl,
            keyboardType: TextInputType.number,
            autofocus: true,
            onChanged: (_) => setD(() {}),
            style: uiText.h1,
            decoration: const InputDecoration(prefixText: '₪ '),
          )),
          const SizedBox(height: AppSpace.s8),
          Text(note.$1, style: uiText.bodyStrong.copyWith(color: note.$2)),
          const SizedBox(height: AppSpace.s16),
          AppSegmented<String>(
            segments: [AppSegment('cash', tr('מזומן', 'Cash')), const AppSegment('paybox', 'PayBox')],
            selected: method,
            onChanged: (m) => setD(() => method = m),
          ),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
          TextButton(onPressed: () => Navigator.pop(ctx, 0), child: Text(tr('לא שולם', 'Unpaid'), style: TextStyle(color: colorError))),
          Semantics(identifier: 'record_payment_save', button: true, container: true, child: TextButton(
            onPressed: () => Navigator.pop(ctx, got < 0 ? 0 : got),
            child: Text(tr('שמור', 'Save')))),
        ],
      );
    }));
    disposeAfterDialog(ctrl);
    if (result == null) return;
    final status = result <= 0 ? 'unpaid' : result >= amount ? 'paid' : 'partial';
    try {
      await d.reference.update({
        'paidAmount': result,
        'paymentStatus': status,
        'paidBy': method,
        'paidAt': result > 0 ? DateTime.now().toIso8601String() : FieldValue.delete(),
      });
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  Widget _pendingBanner(String id) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance.collection('fixed_requests').where('stadiumId', isEqualTo: id).snapshots(),
    builder: (ctx, rSnap) {
      final pending = (rSnap.data?.docs ?? const []).where((d) => d.data()['status'] == 'pending').length;
      if (pending == 0) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsetsDirectional.only(bottom: AppSpace.item),
        child: _alertRow('admin_pending_requests', Icons.notifications_active_outlined, context.colors.warning,
          pending == 1
              ? tr('בקשה אחת לשעה קבועה מחכה לתשובה שלך', 'A fixed-slot request is waiting for you')
              : tr('$pending בקשות לשעה קבועה מחכות לתשובה שלך', '$pending fixed-slot requests are waiting for you'),
          widget.onOpenRequests),
      );
    },
  );

  /// Something that needs the admin: money owed, requests waiting.
  Widget _alertRow(String id, IconData icon, Color color, String text, VoidCallback onTap) => StadiumCard(
    semanticsId: id,
    onTap: onTap,
    padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.card, vertical: AppSpace.s12),
    child: Row(children: [
      Icon(icon, size: AppSize.icon, color: color),
      const SizedBox(width: AppSpace.s12),
      Expanded(child: Text(text, style: context.text.bodyStrong)),
      Icon(Icons.arrow_forward_ios_rounded, size: 14, color: context.colors.textSecondary),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    final id = widget.court['id'] as String;
    final name = widget.court['name'] as String;
    final price = (widget.court['price'] as num?)?.round() ?? 0;
    final today = _day(DateTime.now());
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('bookings').where('stadiumId', isEqualTo: widget.court['id']).snapshots(),
      builder: (ctx, snap) {
        // Every booking with its start time read once; most views start today.
        final all = <(QueryDocumentSnapshot<Map<String, dynamic>>, DateTime)>[];
        for (final d in snap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) {
          final start = bookingStart(d.data());
          if (start != null) all.add((d, start));
        }
        all.sort((a, b) => a.$2.compareTo(b.$2));
        final upcoming = all.where((e) => !_day(e.$2).isBefore(today)).toList();
        // Still owed, past games included: that's what the admin chases.
        final owedList = all.where((e) => bookingMissingAmount(e.$1.data()) > 0).toList();
        final owedTotal = owedList.fold<int>(0, (s, e) => s + bookingMissingAmount(e.$1.data()));

        final todayList = upcoming.where((e) => _day(e.$2) == today).toList();
        final todayIncome = todayList.fold<int>(0, (s, e) => s + bookingAmount(e.$1.data()));
        final tomorrowCount = upcoming.where((e) => _day(e.$2) == today.add(const Duration(days: 1))).length;

        final q = _search.trim().toLowerCase();
        final shown = (_range == 'unpaid' ? owedList : upcoming).where((e) {
          if (_range != 'unpaid' && !_inRange(e.$2)) return false;
          if (q.isEmpty) return true;
          final b = e.$1.data();
          final digits = q.replaceAll(RegExp(r'[^0-9]'), '');
          final phone = ((b['phone'] as String?) ?? '').replaceAll(RegExp(r'[^0-9]'), '');
          return ((b['userName'] as String?) ?? '').toLowerCase().contains(q)
              || (digits.isNotEmpty && phone.contains(digits))
              || (digits.isNotEmpty && (b['bookingCode'] ?? '').toString() == digits);
        }).toList();

        // Group by day, in order.
        final days = <DateTime, List<(QueryDocumentSnapshot<Map<String, dynamic>>, DateTime)>>{};
        for (final e in shown) {
          days.putIfAbsent(_day(e.$2), () => []).add(e);
        }

        return PageList(maxWidth: AppSize.wide, children: [
          ...widget.header,
          Row(children: [
            Expanded(child: StatTile(value: '${todayList.length}', label: tr('הזמנות היום', 'Bookings today'))),
            const SizedBox(width: AppSpace.item),
            Expanded(child: StatTile(value: '₪$todayIncome', label: tr('הכנסה היום', 'Income today'))),
          ]),
          const SizedBox(height: AppSpace.s8),
          Text(
            tomorrowCount == 0 ? tr('מחר עוד אין הזמנות', 'No bookings tomorrow yet')
              : tomorrowCount == 1 ? tr('מחר: הזמנה אחת', 'Tomorrow: 1 booking')
              : tr('מחר: $tomorrowCount הזמנות', 'Tomorrow: $tomorrowCount bookings'),
            style: context.text.label),
          const SizedBox(height: AppSpace.item),
          if (owedTotal > 0) ...[
            _alertRow('admin_owed_total', Icons.account_balance_wallet_outlined, context.colors.danger,
              owedList.length == 1
                  ? tr('חסר לגבות ₪$owedTotal · הזמנה אחת', '₪$owedTotal owed · 1 booking')
                  : tr('חסר לגבות ₪$owedTotal · ${owedList.length} הזמנות', '₪$owedTotal owed · ${owedList.length} bookings'),
              () => setState(() { _range = 'unpaid'; _date = null; })),
            const SizedBox(height: AppSpace.item),
          ],
          _pendingBanner(id),
          const SizedBox(height: AppSpace.s4),
          ButtonWidth(child: PrimaryButton(
            label: tr('הוספת הזמנה', 'Add a booking'),
            icon: Icons.add_rounded,
            semanticsId: 'admin_add_booking',
            onPressed: () => showManualBookingDialog(context, name, id, price).catchError((Object e) {
              debugPrint('Add booking failed: $e');
              if (mounted) showAppError(context, e);
            }),
          )),
          const SizedBox(height: AppSpace.section),

          // Search + filters
          AppTextField(
            controller: _searchCtrl,
            hint: tr('חיפוש לפי שם, טלפון או קוד הזמנה', 'Search by name, phone or booking code'),
            prefixIcon: Icons.search_rounded,
            onChanged: (v) => setState(() => _search = v),
            semanticsId: 'bookings_search',
            suffix: _search.isEmpty ? null : IconButton(
              icon: const Icon(Icons.close_rounded, size: AppSize.icon),
              onPressed: () => setState(() { _searchCtrl.clear(); _search = ''; }),
            ),
          ),
          const SizedBox(height: AppSpace.s4),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(spacing: AppSpace.s8, children: [
              _chip('all', tr('הכל', 'All')),
              _chip('today', tr('היום', 'Today')),
              _chip('tomorrow', tr('מחר', 'Tomorrow')),
              _chip('week', tr('7 ימים', '7 days')),
              _chip('unpaid', tr('לא שולם', 'Unpaid')),
              AppChip(
                icon: Icons.calendar_month_outlined,
                label: _range == 'date' && _date != null ? '${_date!.day}/${_date!.month}' : tr('בחר תאריך', 'Pick a date'),
                selected: _range == 'date',
                onTap: _pickDate,
                semanticsId: 'bookings_pick_date',
              ),
            ]),
          ),

          if (!snap.hasData)
            const SkeletonList(rows: 3, height: 132, padding: EdgeInsetsDirectional.symmetric(vertical: AppSpace.s16))
          else if (days.isEmpty)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: AppSpace.s24),
              child: EmptyState(
                icon: q.isNotEmpty ? Icons.search_off_rounded : Icons.event_busy_outlined,
                title: q.isNotEmpty
                    ? tr('לא נמצאה הזמנה', 'No booking found')
                    : _range == 'unpaid' ? tr('אין חובות, הכל שולם', 'Nothing owed')
                    : _range == 'all' ? tr('אין הזמנות קרובות', 'No upcoming bookings') : tr('אין הזמנות בזמן הזה', 'No bookings then'),
                subtitle: tr('הזמנות חדשות יופיעו כאן לבד', 'New bookings show up here by themselves'),
              ),
            )
          else
            for (final entry in days.entries) ...[
              _dayHeader(entry.key, entry.value.length,
                entry.value.fold<int>(0, (s, e) => s + bookingAmount(e.$1.data()))),
              AdaptiveGrid(children: [for (final e in entry.value) _bookingTile(e.$1, e.$2)]),
            ],
        ]);
      },
    );
  }
}
