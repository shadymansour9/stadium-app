import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../excel_report.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/booking_logic.dart';
import '../services/contact_share.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/booking_details_dialog.dart';
import '../widgets/design_widgets.dart';
import '../widgets/manual_booking_dialog.dart';
import '../widgets/no_show_button.dart';

/// "Today": how many bookings and how much income, then each booking with
/// buttons to call or message the player.
/// "Bookings": everything from today on, one section per day ("Today",
/// "Tomorrow", "Wed 25/11"…), with search by name/phone and a date picker.
class CourtBookingsView extends StatefulWidget {
  final Map<String, dynamic> court;
  final VoidCallback onOpenRequests;
  const CourtBookingsView({super.key, required this.court, required this.onOpenRequests});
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
      builder: (_, child) => Theme(data: appThemeData(), child: child!),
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

  Widget _chip(String id, String label, {IconData? icon}) {
    final sel = _range == id;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 6),
      child: Semantics(
        identifier: 'bookings_filter_$id',
        button: true,
        selected: sel,
        container: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => setState(() { _range = id; if (id != 'date') _date = null; }),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: sel ? accentGreen : cardColor,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: sel ? accentGreen : borderColor),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[Icon(icon, size: 15, color: sel ? bgColor : textSecondary), const SizedBox(width: 4)],
              Text(label, style: TextStyle(color: sel ? bgColor : textPrimary, fontSize: 13, fontWeight: FontWeight.w800)),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _dayHeader(DateTime day, int count, int income) => Padding(
    padding: const EdgeInsets.only(top: spaceMd, bottom: spaceSm),
    child: Row(children: [
      Container(
        width: 46, height: 46,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _day(day) == _day(DateTime.now()) ? accentGreen : cardColor,
          borderRadius: BorderRadius.circular(radiusMd),
          border: Border.all(color: _day(day) == _day(DateTime.now()) ? accentGreen : borderColor),
        ),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text('${day.day}', style: TextStyle(
            color: _day(day) == _day(DateTime.now()) ? bgColor : textPrimary, fontSize: 17, fontWeight: FontWeight.w900, height: 1)),
          Text('/${day.month}', style: TextStyle(
            color: _day(day) == _day(DateTime.now()) ? bgColor : textSecondary, fontSize: 10, fontWeight: FontWeight.w700)),
        ]),
      ),
      const SizedBox(width: spaceSm),
      Expanded(child: Text(dayTitle(day), style: TextStyle(color: textPrimary, fontSize: 17, fontWeight: FontWeight.w900))),
      Text(count == 1 ? tr('הזמנה אחת', '1 booking') : tr('$count הזמנות', '$count bookings'),
        style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w700)),
      const SizedBox(width: 8),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: colorInfo.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(radiusSm)),
        child: Text('₪$income', style: TextStyle(color: colorInfo, fontSize: 12, fontWeight: FontWeight.w900)),
      ),
    ]),
  );

  Widget _bookingTile(QueryDocumentSnapshot<Map<String, dynamic>> d, DateTime start) {
    final b = d.data();
    final phone = (b['phone'] as String? ?? '').trim();
    final userName = (b['userName'] as String? ?? '').trim();
    final players = ((b['players'] as List?) ?? const []).length;
    final over = start.isBefore(DateTime.now().subtract(Duration(minutes: (b['durationMinutes'] as int?) ?? 60)));
    final manual = b['isManual'] == true;
    return Semantics(
      identifier: 'admin_booking_${d.id}',
      container: true,
      child: Opacity(
        opacity: over ? 0.55 : 1,
        child: Container(
          margin: const EdgeInsets.only(bottom: spaceSm),
          padding: const EdgeInsets.all(spaceSm),
          decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusLg), border: Border.all(color: borderColor)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(radiusMd)),
                child: Text((b['time'] as String?) ?? '', textDirection: TextDirection.ltr,
                  style: TextStyle(color: accentGreen, fontSize: 15, fontWeight: FontWeight.w900)),
              ),
              const SizedBox(width: spaceSm),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(userName.isEmpty ? tr('ללא שם', 'No name') : userName, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 2),
                  Text([
                    if ((b['bookingCode'] ?? '').toString().isNotEmpty) '#${b['bookingCode']}',
                    if (phone.isNotEmpty) phone,
                    players == 1 ? tr('שחקן אחד', '1 player') : tr('$players שחקנים', '$players players'),
                    if (manual) tr('נרשם ידנית', 'added by you'),
                    if (over) tr('הסתיים', 'finished'),
                  ].join(' · '), style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w600)),
                ]),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text('₪${bookingAmount(b)}', style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w900)),
                const SizedBox(height: 4),
                _payChip(d),
              ]),
            ]),
            const SizedBox(height: spaceSm),
            Row(children: [
              if (phone.isNotEmpty) ...[
                Expanded(child: adminActionButton('admin_call_${d.id}', Icons.call, tr('התקשר', 'Call'), accentGreen,
                  () => openExternalLink(context, Uri(scheme: 'tel', path: phone)))),
                const SizedBox(width: spaceXs),
                Expanded(child: adminActionButton('admin_whatsapp_${d.id}', Icons.chat, 'WhatsApp', const Color(0xFF25D366),
                  () => sendWhatsApp(context,
                    tr('שלום $userName, לגבי ההזמנה שלך ב-${b['date']} בשעה ${b['time']} ב-${b['stadiumName']}',
                       'Hi $userName, about your booking on ${b['date']} at ${b['time']} at ${b['stadiumName']}'),
                    phone: phone))),
                const SizedBox(width: spaceXs),
              ],
              Expanded(child: adminActionButton('admin_details_${d.id}', Icons.info_outline, tr('פרטים', 'Details'), textSecondary,
                () => showBookingDetails(context, b, isAdmin: true, docId: d.id))),
            ]),
            NoShowButton(docId: d.id, booking: b),
          ]),
        ),
      ),
    );
  }

  /// Payment status of a booking; a tap records how much came in.
  Widget _payChip(QueryDocumentSnapshot<Map<String, dynamic>> d) {
    final b = d.data();
    final state = bookingPayState(b);
    final amount = bookingAmount(b);
    final paid = bookingPaidAmount(b);
    final method = b['payMethod'] as String?;
    final color = state == 'paid' ? accentGreen : state == 'partial' ? colorWarning : colorError;
    final label = state == 'paid'
        ? (paid > amount ? tr('שולם (+₪${paid - amount})', 'Paid (+₪${paid - amount})') : tr('שולם ✓', 'Paid ✓'))
        : state == 'partial'
            ? tr('חסר ₪${bookingMissingAmount(b)}', '₪${bookingMissingAmount(b)} owed')
            : method == 'paybox' ? tr('לא שולם · PayBox', 'Unpaid · PayBox') : tr('לא שולם', 'Unpaid');
    return Semantics(
      identifier: 'admin_pay_${d.id}',
      button: true,
      container: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(radiusSm),
        onTap: () => _recordPayment(d),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(radiusSm),
            border: Border.all(color: color.withValues(alpha: 0.4))),
          child: Text(label, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w900)),
        ),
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
          : diff == 0 ? (tr('שולם במלואו ✓', 'Paid in full ✓'), accentGreen)
          : diff < 0 ? (tr('חסר ₪${-diff}', '₪${-diff} still owed'), colorWarning)
          : (tr('שולם ₪$diff יותר מהמחיר', '₪$diff more than the price'), colorInfo);
      Widget methodBtn(String m, String text) => Expanded(child: InkWell(
        borderRadius: BorderRadius.circular(radiusMd),
        onTap: () => setD(() => method = m),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: method == m ? accentGreen.withValues(alpha: 0.15) : bgColor,
            borderRadius: BorderRadius.circular(radiusMd),
            border: Border.all(color: method == m ? accentGreen : borderColor, width: method == m ? 2 : 1),
          ),
          child: Text(text, style: TextStyle(color: method == m ? accentGreen : textPrimary, fontWeight: FontWeight.w800)),
        ),
      ));
      return AlertDialog(
        backgroundColor: cardColor,
        title: Semantics(identifier: 'record_payment_dialog', container: true,
          child: Text(tr('כמה התקבל?', 'How much came in?'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900))),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('#${b['bookingCode'] ?? ''} · ${b['userName'] ?? ''} · ${b['date']} ${b['time']}',
            style: TextStyle(color: textSecondary, fontSize: 13)),
          const SizedBox(height: 4),
          Text(tr('מחיר ההזמנה: ₪$amount', 'Booking price: ₪$amount'),
            style: TextStyle(color: textPrimary, fontSize: 15, fontWeight: FontWeight.w900)),
          const SizedBox(height: spaceSm),
          Semantics(identifier: 'record_payment_amount', container: true, child: TextField(
            controller: ctrl,
            keyboardType: TextInputType.number,
            autofocus: true,
            onChanged: (_) => setD(() {}),
            style: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900),
            decoration: InputDecoration(prefixText: '₪ ', labelText: tr('סכום שהתקבל', 'Amount received'),
              labelStyle: TextStyle(color: textSecondary)),
          )),
          const SizedBox(height: 6),
          Text(note.$1, style: TextStyle(color: note.$2, fontWeight: FontWeight.w800)),
          const SizedBox(height: spaceSm),
          Row(children: [methodBtn('cash', tr('מזומן', 'Cash')), const SizedBox(width: 8), methodBtn('paybox', 'PayBox')]),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
          TextButton(onPressed: () => Navigator.pop(ctx, 0), child: Text(tr('לא שולם', 'Unpaid'), style: TextStyle(color: colorError))),
          Semantics(identifier: 'record_payment_save', button: true, container: true, child: TextButton(
            onPressed: () => Navigator.pop(ctx, got < 0 ? 0 : got),
            child: Text(tr('שמור', 'Save'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900)))),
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
        padding: const EdgeInsets.only(bottom: spaceMd),
        child: Semantics(
          identifier: 'admin_pending_requests',
          button: true,
          container: true,
          child: Material(
            color: colorWarning.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(radiusLg),
            child: InkWell(
              onTap: widget.onOpenRequests,
              borderRadius: BorderRadius.circular(radiusLg),
              child: Padding(
                padding: const EdgeInsets.all(spaceSm),
                child: Row(children: [
                  Icon(Icons.notifications_active_outlined, color: colorWarning),
                  const SizedBox(width: spaceSm),
                  Expanded(child: Text(
                    pending == 1
                        ? tr('בקשה אחת לשעה קבועה מחכה לתשובה שלך', 'A fixed-slot request is waiting for you')
                        : tr('$pending בקשות לשעה קבועה מחכות לתשובה שלך', '$pending fixed-slot requests are waiting for you'),
                    style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w800))),
                  Icon(isHebrew ? Icons.chevron_left : Icons.chevron_right, color: colorWarning),
                ]),
              ),
            ),
          ),
        ),
      );
    },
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

        return ListView(padding: const EdgeInsets.all(spaceMd), children: [
          Row(children: [
            Expanded(child: adminStatTile('${todayList.length}', tr('הזמנות היום', 'Bookings today'), Icons.event_available, accentGreen)),
            const SizedBox(width: spaceSm),
            Expanded(child: adminStatTile('₪$todayIncome', tr('הכנסה היום', 'Income today'), Icons.payments_outlined, colorInfo)),
          ]),
          const SizedBox(height: spaceSm),
          Center(child: Text(
            tomorrowCount == 0 ? tr('מחר עוד אין הזמנות', 'No bookings tomorrow yet')
              : tomorrowCount == 1 ? tr('מחר: הזמנה אחת', 'Tomorrow: 1 booking')
              : tr('מחר: $tomorrowCount הזמנות', 'Tomorrow: $tomorrowCount bookings'),
            style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w700))),
          if (owedTotal > 0) ...[
            const SizedBox(height: spaceSm),
            Semantics(identifier: 'admin_owed_total', button: true, container: true, child: Material(
              color: colorError.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(radiusLg),
              child: InkWell(
                borderRadius: BorderRadius.circular(radiusLg),
                onTap: () => setState(() { _range = 'unpaid'; _date = null; }),
                child: Padding(
                  padding: const EdgeInsets.all(spaceSm),
                  child: Row(children: [
                    Icon(Icons.account_balance_wallet_outlined, color: colorError),
                    const SizedBox(width: spaceSm),
                    Expanded(child: Text(
                      owedList.length == 1
                          ? tr('חסר לגבות ₪$owedTotal · הזמנה אחת', '₪$owedTotal owed · 1 booking')
                          : tr('חסר לגבות ₪$owedTotal · ${owedList.length} הזמנות', '₪$owedTotal owed · ${owedList.length} bookings'),
                      style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w800))),
                    Icon(isHebrew ? Icons.chevron_left : Icons.chevron_right, color: colorError),
                  ]),
                ),
              ),
            )),
          ],
          const SizedBox(height: spaceMd),
          _pendingBanner(id),
          appPrimaryButton(
            label: tr('הוספת הזמנה', 'Add a booking'),
            icon: Icons.add_circle_outline,
            identifier: 'admin_add_booking',
            onPressed: () => showManualBookingDialog(context, name, id, price).catchError((Object e) {
              debugPrint('Add booking failed: $e');
              if (mounted) showAppError(context, e);
            }),
          ),
          const SizedBox(height: 4),
          Text(tr('למשל כשמישהו מזמין בטלפון', 'For example when someone books by phone'),
            textAlign: TextAlign.center, style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: spaceLg),

          // Search + filters
          Semantics(
            identifier: 'bookings_search',
            container: true,
            child: TextField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _search = v),
              style: TextStyle(color: textPrimary, fontSize: 14),
              decoration: InputDecoration(
                hintText: tr('חיפוש לפי שם, טלפון או קוד הזמנה', 'Search by name, phone or booking code'),
                hintStyle: TextStyle(color: textTertiary, fontSize: 13),
                prefixIcon: Icon(Icons.search, color: textSecondary, size: 20),
                suffixIcon: _search.isEmpty ? null : IconButton(
                  icon: Icon(Icons.close, color: textSecondary, size: 18),
                  onPressed: () => setState(() { _searchCtrl.clear(); _search = ''; }),
                ),
                filled: true, fillColor: cardColor,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: accentGreen, width: 1.5)),
              ),
            ),
          ),
          const SizedBox(height: spaceSm),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              _chip('all', tr('הכל', 'All')),
              _chip('today', tr('היום', 'Today')),
              _chip('tomorrow', tr('מחר', 'Tomorrow')),
              _chip('week', tr('7 ימים', '7 days')),
              _chip('unpaid', tr('לא שולם', 'Unpaid')),
              Semantics(
                identifier: 'bookings_pick_date',
                button: true,
                container: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: _pickDate,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: _range == 'date' ? accentGreen : cardColor,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: _range == 'date' ? accentGreen : borderColor),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.calendar_month_outlined, size: 15, color: _range == 'date' ? bgColor : textSecondary),
                      const SizedBox(width: 4),
                      Text(_range == 'date' && _date != null ? '${_date!.day}/${_date!.month}' : tr('בחר תאריך', 'Pick a date'),
                        style: TextStyle(color: _range == 'date' ? bgColor : textPrimary, fontSize: 13, fontWeight: FontWeight.w800)),
                    ]),
                  ),
                ),
              ),
            ]),
          ),

          if (!snap.hasData)
            Padding(padding: const EdgeInsets.only(top: spaceLg), child: appLoading())
          else if (days.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: spaceLg),
              child: appEmptyState(
                icon: q.isNotEmpty ? Icons.search_off : Icons.event_busy_outlined,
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
