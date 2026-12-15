import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'school_logic.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/design_widgets.dart';
import 'school_admin.dart';
import 'school_parent.dart';

// ==================== KIDS SCHOOL: PAYMENTS ====================
// Payments (school sign-ups and store orders) go through a PaymentProvider.
// Today there is one: the venue admin
// records money they received (cash, PayBox, transfer). A card provider
// (Cardcom / Grow) can be added later behind the same interface: it would
// start a checkout (and, for monthly plans, a standing charge) from a Cloud
// Function, and its webhook would write the same payments docs and receipt.
//
// school_registrations/{id}/payments/{id}: amount, method, provider, month
// ("yyyy-MM" for monthly plans), note, recordedBy, at.
// The registration keeps the totals: amountPaid, paidMonths {"yyyy-MM": n},
// paymentStatus (as of the last payment) and lastPaymentAt.

abstract class PaymentProvider {
  String get id;

  /// Whether the parent can pay in the app (card). The manual provider can't.
  bool get parentCanPay;

  /// Records a payment on [target]: a school sign-up or a store order (any
  /// doc with price, amountPaid, paymentStatus and a payments subcollection).
  Future<void> record({
    required DocumentReference<Map<String, dynamic>> target,
    required num amount,
    required String method,
    String? month,
    String note = '',
  });

  /// Removes a payment recorded by mistake.
  Future<void> remove({required DocumentReference<Map<String, dynamic>> target, required String paymentId});
}

/// Money the venue admin received themselves.
class ManualPaymentProvider implements PaymentProvider {
  const ManualPaymentProvider();

  @override
  String get id => 'manual';

  @override
  bool get parentCanPay => false;

  Future<void> _apply(Transaction tx, DocumentReference<Map<String, dynamic>> rRef, Map<String, dynamic> r,
      {required num delta, String? month}) async {
    final total = ((r['amountPaid'] as num?) ?? 0) + delta;
    final months = Map<String, dynamic>.from((r['paidMonths'] as Map?) ?? const {});
    if (month != null) {
      final m = ((months[month] as num?) ?? 0) + delta;
      if (m <= 0) {
        months.remove(month);
      } else {
        months[month] = m;
      }
    }
    final after = {...r, 'amountPaid': total < 0 ? 0 : total, 'paidMonths': months};
    tx.update(rRef, {
      'amountPaid': total < 0 ? 0 : total,
      'paidMonths': months,
      'paymentStatus': paymentState(after, DateTime.now()).status,
      'lastPaymentAt': FieldValue.serverTimestamp(),
    });
  }

  @override
  Future<void> record({required DocumentReference<Map<String, dynamic>> target, required num amount, required String method, String? month, String note = ''}) =>
      schoolDb.runTransaction((tx) async {
        final rRef = target;
        final r = (await tx.get(rRef)).data() ?? const {};
        tx.set(rRef.collection('payments').doc(), {
          'amount': amount, 'method': method, 'provider': id, 'month': month ?? '', 'note': note,
          'recordedBy': currentUid, 'at': FieldValue.serverTimestamp(),
        });
        await _apply(tx, rRef, r, delta: amount, month: month);
      });

  @override
  Future<void> remove({required DocumentReference<Map<String, dynamic>> target, required String paymentId}) => schoolDb.runTransaction((tx) async {
        final rRef = target;
        final pRef = rRef.collection('payments').doc(paymentId);
        final r = (await tx.get(rRef)).data() ?? const {};
        final p = (await tx.get(pRef)).data();
        if (p == null) return;
        final month = (p['month'] as String?) ?? '';
        tx.delete(pRef);
        await _apply(tx, rRef, r, delta: -((p['amount'] as num?) ?? 0), month: month.isEmpty ? null : month);
      });
}

/// The provider in use. Swap here when a card provider is added.
const PaymentProvider schoolPayments = ManualPaymentProvider();

String schoolPayMethodLabel(String m) => switch (m) {
  kPayCash => tr('מזומן', 'Cash'),
  kPayPaybox => 'PayBox',
  kPayTransfer => tr('העברה בנקאית', 'Bank transfer'),
  _ => tr('אחר', 'Other'),
};

const List<String> _hebMonths = ['ינואר', 'פברואר', 'מרץ', 'אפריל', 'מאי', 'יוני', 'יולי', 'אוגוסט', 'ספטמבר', 'אוקטובר', 'נובמבר', 'דצמבר'];
const List<String> _engMonths = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

/// "דצמבר 2026" from "2026-12".
String monthLabel(String key) {
  final y = int.tryParse(key.length >= 4 ? key.substring(0, 4) : '');
  final m = int.tryParse(key.length >= 7 ? key.substring(5, 7) : '');
  if (y == null || m == null || m < 1 || m > 12) return key;
  return '${(isHebrew ? _hebMonths : _engMonths)[m - 1]} $y';
}

/// "Paid", "₪150 left", ... for a registration now.
(String, Color) paymentStateLabel(Map<String, dynamic> r) {
  final s = paymentState(r, DateTime.now());
  final monthly = r['planType'] == kPlanMonthly;
  return switch (s.status) {
    kPayPaid => (monthly ? tr('שולם החודש', 'Paid this month') : tr('שולם', 'Paid'), accentGreen),
    kPayPartial => (tr('נשאר ₪${s.due.round()}', '₪${s.due.round()} left'), accentAmber),
    _ => (monthly ? tr('לא שולם החודש', 'Not paid this month') : tr('לא שולם', 'Not paid'), colorError),
  };
}

/// Venue admin: a registration's payments and "record a payment".
Future<void> openPaymentSheet(BuildContext context, String regId, Map<String, dynamic> reg) =>
    openPaymentSheetFor(context, schoolDb.collection('school_registrations').doc(regId));

/// The payment sheet for any payable doc (school sign-up, store order).
Future<void> openPaymentSheetFor(BuildContext context, DocumentReference<Map<String, dynamic>> target) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: cardColor,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (_) => _PaymentSheet(target: target),
  );
}

class _PaymentSheet extends StatefulWidget {
  final DocumentReference<Map<String, dynamic>> target;
  const _PaymentSheet({required this.target});
  @override State<_PaymentSheet> createState() => _PaymentSheetState();
}

class _PaymentSheetState extends State<_PaymentSheet> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String _method = kPayCash;
  String? _month;
  bool _busy = false;
  bool _filled = false;

  DocumentReference<Map<String, dynamic>> get _ref => widget.target;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  List<String> _months() {
    final now = DateTime.now();
    return [for (var i = -2; i <= 3; i++) monthKey(DateTime(now.year, now.month + i, 1))];
  }

  Future<void> _save(Map<String, dynamic> r) async {
    final amount = num.tryParse(_amount.text.trim());
    if (amount == null || amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('כתוב סכום', 'Enter an amount')), backgroundColor: colorError));
      return;
    }
    setState(() => _busy = true);
    try {
      await schoolPayments.record(
        target: _ref,
        amount: amount,
        method: _method,
        month: r['planType'] == kPlanMonthly ? (_month ?? monthKey(DateTime.now())) : null,
        note: _note.text.trim(),
      );
      if (!mounted) return;
      _amount.clear();
      _note.clear();
      _filled = false;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('התשלום נרשם ✓', 'Payment recorded ✓')), backgroundColor: accentGreen));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _remove(String payId, num amount) async {
    if (!await schoolConfirm(context, tr('למחוק את התשלום?', 'Delete this payment?'),
        tr('₪${amount.round()} יורדו מהסכום ששולם.', '₪${amount.round()} comes off what was paid.'), tr('מחק', 'Delete'))) {
      return;
    }
    try {
      await schoolPayments.remove(target: _ref, paymentId: payId);
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: _ref.snapshots(),
        builder: (context, rSnap) {
          final r = rSnap.data?.data();
          if (r == null) return const SizedBox(height: 200, child: Center(child: CircularProgressIndicator()));
          final monthly = r['planType'] == kPlanMonthly;
          final state = paymentState(r, DateTime.now());
          final label = paymentStateLabel(r);
          _month ??= monthKey(DateTime.now());
          if (!_filled && state.due > 0) {
            _amount.text = '${state.due.round()}';
            _filled = true;
          }
          return ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(spaceMd), children: [
              Row(children: [
                Expanded(child: Text(tr('תשלום · ${r['childName'] ?? r['userName'] ?? ''}', 'Payment · ${r['childName'] ?? r['userName'] ?? ''}'),
                  style: TextStyle(color: textPrimary, fontSize: 18, fontWeight: FontWeight.w900))),
                schoolTag(label.$1, label.$2),
              ]),
              const SizedBox(height: 4),
              Text('${r['planName'] ?? tr('הזמנה מהחנות', 'Store order')} · ₪${(r['price'] as num?)?.round() ?? 0}${monthly ? tr(' לחודש', ' a month') : ''}'
                  '  ·  ${tr('שולם', 'paid')} ₪${state.paid.round()}${monthly ? tr(' החודש', ' this month') : ''}',
                style: TextStyle(color: textSecondary, fontSize: 13)),
              const SizedBox(height: spaceMd),
              choiceLabel(tr('רישום תשלום שקיבלת', 'Record a payment you received')),
              Row(children: [
                Expanded(child: appTextField(
                  controller: _amount,
                  label: tr('סכום (₪)', 'Amount (₪)'),
                  icon: Icons.payments_outlined,
                  keyboardType: TextInputType.number,
                  identifier: 'school_pay_amount',
                )),
                if (monthly) ...[
                  const SizedBox(width: spaceSm),
                  Expanded(child: Semantics(identifier: 'school_pay_month', container: true, child: DropdownButtonFormField<String>(
                    value: _month,
                    isExpanded: true,
                    dropdownColor: cardColor,
                    style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w700),
                    decoration: InputDecoration(
                      labelText: tr('עבור חודש', 'For month'),
                      labelStyle: TextStyle(color: textSecondary),
                      filled: true,
                      fillColor: cardColor,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
                    ),
                    items: [for (final m in _months()) DropdownMenuItem(value: m, child: Text(monthLabel(m)))],
                    onChanged: (v) => setState(() => _month = v),
                  ))),
                ],
              ]),
              const SizedBox(height: spaceSm),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final m in [kPayCash, kPayPaybox, kPayTransfer, kPayOther])
                  Semantics(identifier: 'school_pay_method_$m', button: true, selected: _method == m, container: true, child: ChoiceChip(
                    selected: _method == m,
                    onSelected: (_) => setState(() => _method = m),
                    label: Text(schoolPayMethodLabel(m)),
                    showCheckmark: false,
                    selectedColor: accentGreen,
                    backgroundColor: cardColor,
                    labelStyle: TextStyle(color: _method == m ? onAccent : textPrimary, fontWeight: FontWeight.w800),
                    side: BorderSide(color: _method == m ? accentGreen : borderColor),
                  )),
              ]),
              const SizedBox(height: spaceSm),
              appTextField(controller: _note, label: tr('הערה (לא חובה)', 'Note (optional)'), icon: Icons.notes_rounded, identifier: 'school_pay_note'),
              const SizedBox(height: spaceSm),
              appPrimaryButton(
                label: _busy ? tr('שומר...', 'Saving...') : tr('רשום תשלום', 'Record payment'),
                icon: _busy ? null : Icons.check_rounded,
                identifier: 'school_pay_save',
                onPressed: _busy ? null : () => _save(r),
              ),
              const SizedBox(height: spaceLg),
              choiceLabel(tr('תשלומים קודמים', 'Earlier payments')),
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: _ref.collection('payments').orderBy('at', descending: true).snapshots(),
                builder: (context, pSnap) {
                  final pays = pSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[];
                  if (pays.isEmpty) return Text(tr('עוד אין תשלומים', 'No payments yet'), style: TextStyle(color: textSecondary));
                  return Column(children: [
                    for (final p in pays)
                      Builder(builder: (_) {
                        final d = p.data();
                        final at = d['at'] is Timestamp ? (d['at'] as Timestamp).toDate() : null;
                        final month = (d['month'] as String?) ?? '';
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.receipt_long_rounded, color: accentGreen),
                          title: Text('₪${((d['amount'] as num?) ?? 0).round()} · ${schoolPayMethodLabel(d['method'] as String? ?? '')}',
                            style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
                          subtitle: Text([
                            if (at != null) '${at.day}/${at.month}/${at.year}',
                            if (month.isNotEmpty) tr('עבור ${monthLabel(month)}', 'for ${monthLabel(month)}'),
                            if (((d['note'] as String?) ?? '').isNotEmpty) d['note'] as String,
                          ].join(' · '), style: TextStyle(color: textSecondary, fontSize: 12)),
                          trailing: IconButton(
                            tooltip: tr('מחק', 'Delete'),
                            onPressed: () => _remove(p.id, (d['amount'] as num?) ?? 0),
                            icon: Icon(Icons.delete_outline, color: textSecondary),
                          ),
                        );
                      }),
                  ]);
                },
              ),
              const SizedBox(height: spaceMd),
            ]),
          );
        },
      )),
    );
  }
}
