import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'school_logic.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/contact_share.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/design_widgets.dart';
import 'school_admin.dart';
import 'school_attendance.dart';
import 'school_parent.dart';
import 'school_payments.dart';

// ==================== KIDS SCHOOL: SIGN-UPS (admin and coach) ====================
// The venue admin and the group's coach approve or reject sign-ups and bring
// children up from the waitlist; only the venue admin moves a child to another
// group or takes them out. Every change of seat moves the group's seatCount
// in the same transaction (firestore.rules checks it).

class GroupFullError implements Exception {
  @override
  String toString() => tr('הקבוצה מלאה. הגדל את מספר המקומות או חכה שיתפנה מקום.',
      'The group is full. Add places or wait for one to open.');
}

Future<T> withSeatRetry<T>(Future<T> Function() run) async {
  for (var i = 0; ; i++) {
    try {
      return await run();
    } on FirebaseException catch (e) {
      if (!isRetryableRegError(e.code) || i >= 5) rethrow;
      await Future<void>.delayed(Duration(milliseconds: 60 + DateTime.now().microsecond % 240));
    }
  }
}

/// Approve / reject / take out ([status] approved, rejected or cancelled).
Future<void> decideRegistration(String regId, String status) => withSeatRetry(() => schoolDb.runTransaction((tx) async {
  final rRef = schoolDb.collection('school_registrations').doc(regId);
  final r = (await tx.get(rRef)).data() ?? const {};
  final gRef = schoolDb.collection('school_groups').doc(r['groupId'] as String);
  final g = (await tx.get(gRef)).data() ?? const {};
  final was = r['holdsSeat'] == true;
  final now = holdsSeat(status);
  final seats = (g['seatCount'] as num?)?.toInt() ?? 0;
  if (now && !was && seats >= ((g['capacity'] as num?)?.toInt() ?? 0)) throw GroupFullError();
  tx.update(rRef, {'status': status, 'holdsSeat': now, 'decidedAt': FieldValue.serverTimestamp(), 'decidedBy': currentUid});
  if (now != was) tx.update(gRef, {'seatCount': seats + (now ? 1 : -1), 'lastSeatReg': regId});
}));

/// Venue admin: moves a child to another group. With room there they keep a
/// seat (a waiting child is approved); otherwise they wait in the new group.
/// Returns the new status.
Future<String> moveRegistration(String regId, String toGroupId) => withSeatRetry(() => schoolDb.runTransaction((tx) async {
  final rRef = schoolDb.collection('school_registrations').doc(regId);
  final r = (await tx.get(rRef)).data() ?? const {};
  final fromId = r['groupId'] as String;
  final fromRef = schoolDb.collection('school_groups').doc(fromId);
  final toRef = schoolDb.collection('school_groups').doc(toGroupId);
  final from = (await tx.get(fromRef)).data() ?? const {};
  final to = (await tx.get(toRef)).data() ?? const {};
  final was = r['holdsSeat'] == true;
  final toSeats = (to['seatCount'] as num?)?.toInt() ?? 0;
  final room = toSeats < ((to['capacity'] as num?)?.toInt() ?? 0);
  final status = room ? (was ? r['status'] as String : kRegApproved) : kRegWaitlisted;
  tx.update(rRef, {
    'groupId': toGroupId, 'movedFrom': fromId, 'status': status, 'holdsSeat': room,
    'decidedAt': FieldValue.serverTimestamp(), 'decidedBy': currentUid,
  });
  if (was) tx.update(fromRef, {'seatCount': (((from['seatCount'] as num?)?.toInt() ?? 1) - 1).clamp(0, 1 << 30), 'lastSeatReg': regId});
  if (room) tx.update(toRef, {'seatCount': toSeats + 1, 'lastSeatReg': regId});
  return status;
}));

/// Live union of several queries (a coach reads one query per group).
Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>> mergeQueries(List<Query<Map<String, dynamic>>> queries) {
  if (queries.isEmpty) return Stream.value(const []);
  final latest = <int, List<QueryDocumentSnapshot<Map<String, dynamic>>>>{};
  final subs = <StreamSubscription>[];
  late final StreamController<List<QueryDocumentSnapshot<Map<String, dynamic>>>> c;
  c = StreamController(
    onListen: () {
      for (var i = 0; i < queries.length; i++) {
        subs.add(queries[i].snapshots().listen((s) {
          latest[i] = s.docs;
          if (latest.length == queries.length) c.add([for (final l in latest.values) ...l]);
        }, onError: c.addError));
      }
    },
    onCancel: () async {
      for (final s in subs) {
        await s.cancel();
      }
    },
  );
  return c.stream;
}

int _createdMs(Map<String, dynamic> r) {
  final t = r['createdAt'];
  return t is Timestamp ? t.millisecondsSinceEpoch : 1 << 52;
}

/// Sign-ups for the venue admin (whole venue) or a coach ([coachGroupIds]).
class SchoolRegistrationsScreen extends StatefulWidget {
  final String venueId;
  final List<String>? coachGroupIds;
  const SchoolRegistrationsScreen({super.key, required this.venueId, this.coachGroupIds});
  @override State<SchoolRegistrationsScreen> createState() => _SchoolRegistrationsScreenState();
}

class _SchoolRegistrationsScreenState extends State<SchoolRegistrationsScreen> {
  late final Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>> _regs;
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _groups;
  String _tab = kRegPending;
  String? _groupFilter;

  bool get _isCoach => widget.coachGroupIds != null;

  @override
  void initState() {
    super.initState();
    final col = schoolDb.collection('school_registrations');
    _regs = _isCoach
        ? mergeQueries([for (final g in widget.coachGroupIds!) col.where('groupId', isEqualTo: g)])
        : col.where('venueId', isEqualTo: widget.venueId).snapshots().map((s) => s.docs);
    _groups = schoolDb.collection('school_groups').where('venueId', isEqualTo: widget.venueId).snapshots();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      appBar: schoolAppBar(tr('הרשמות', 'Sign-ups'), 'school_registrations_screen'),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _groups,
        builder: (context, gSnap) => StreamBuilder<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
          stream: _regs,
          builder: (context, rSnap) {
            if (rSnap.hasError || gSnap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
            if (!rSnap.hasData || !gSnap.hasData) return appLoading();
            final groups = {
              for (final g in gSnap.data!.docs)
                if (!_isCoach || widget.coachGroupIds!.contains(g.id)) g.id: g.data(),
            };
            if (_groupFilter != null && !groups.containsKey(_groupFilter)) _groupFilter = null;
            final all = rSnap.data!.where((r) => _groupFilter == null || r.data()['groupId'] == _groupFilter).toList()
              ..sort((a, b) => _createdMs(a.data()).compareTo(_createdMs(b.data())));
            final now = DateTime.now();
            List<QueryDocumentSnapshot<Map<String, dynamic>>> of(String tab) => all.where((r) {
              final s = r.data()['status'] as String? ?? '';
              if (tab == 'unpaid') return owesMoney(r.data(), now);
              return tab == 'past' ? (s == kRegRejected || s == kRegCancelled) : s == tab;
            }).toList();
            final tabs = [
              (kRegPending, tr('ממתינים לאישור', 'To approve')),
              (kRegWaitlisted, tr('רשימת המתנה', 'Waitlist')),
              (kRegApproved, tr('רשומים', 'Signed up')),
              if (!_isCoach) ('unpaid', tr('לא שילמו', "Didn't pay")),
              ('past', tr('נדחו / בוטלו', 'Rejected / cancelled')),
            ];
            final unpaidTotal = _tab == 'unpaid'
                ? of('unpaid').fold<num>(0, (total, r) => total + paymentState(r.data(), now).due) : 0;
            final shown = of(_tab);
            if (_tab == 'past') shown.sort((a, b) => _createdMs(b.data()).compareTo(_createdMs(a.data())));
            // Waiting children's place in their group's line.
            final waitPos = <String, int>{};
            final perGroup = <String, int>{};
            for (final r in all.where((r) => r.data()['status'] == kRegWaitlisted)) {
              final g = r.data()['groupId'] as String? ?? '';
              waitPos[r.id] = perGroup[g] = (perGroup[g] ?? 0) + 1;
            }
            final freed = [
              for (final e in groups.entries)
                if ((perGroup[e.key] ?? 0) > 0 && ((e.value['seatCount'] as num?) ?? 0) < ((e.value['capacity'] as num?) ?? 0)) e,
            ];

            return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: kAdminMaxWidth), child: Column(children: [
              SizedBox(height: 56, child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: spaceMd, vertical: 8),
                children: [
                  for (final t in tabs)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 8),
                      child: Semantics(identifier: 'school_regs_tab_${t.$1}', button: true, selected: _tab == t.$1, container: true,
                        child: ChoiceChip(
                          selected: _tab == t.$1,
                          onSelected: (_) => setState(() => _tab = t.$1),
                          label: Text(t.$1 == 'past' ? t.$2 : '${t.$2} (${of(t.$1).length})'),
                          showCheckmark: false,
                          selectedColor: accentGreen,
                          backgroundColor: cardColor,
                          labelStyle: TextStyle(color: _tab == t.$1 ? onAccent : textPrimary, fontWeight: FontWeight.w800),
                          side: BorderSide(color: _tab == t.$1 ? accentGreen : borderColor),
                        )),
                    ),
                ],
              )),
              if (groups.length > 1)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: spaceMd),
                  child: Semantics(identifier: 'school_regs_group', container: true, child: DropdownButtonFormField<String>(
                    value: _groupFilter ?? '',
                    isExpanded: true,
                    dropdownColor: cardColor,
                    style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w700),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: cardColor,
                      prefixIcon: Icon(Icons.filter_list_rounded, color: textSecondary),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
                    ),
                    items: [
                      DropdownMenuItem(value: '', child: Text(tr('כל הקבוצות', 'All groups'))),
                      for (final e in groups.entries) DropdownMenuItem(value: e.key, child: Text(groupTitle(e.value), overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (v) => setState(() => _groupFilter = (v ?? '').isEmpty ? null : v),
                  )),
                ),
              Expanded(child: ListView(padding: const EdgeInsets.all(spaceMd), children: [
                if (_tab == kRegWaitlisted)
                  for (final e in freed)
                    Padding(padding: const EdgeInsets.only(bottom: spaceSm), child: adminHint(tr(
                      'ב${groupTitle(e.value)} יש מקום פנוי ו-${perGroup[e.key]} ממתינים. אשר את הראשון ברשימה כדי לתת לו את המקום.',
                      '${groupTitle(e.value)} has a free place and ${perGroup[e.key]} waiting. Approve the first in line to give them the place.'))),
                if (_tab == 'unpaid' && shown.isNotEmpty)
                  Padding(padding: const EdgeInsets.only(bottom: spaceSm), child: adminHint(tr(
                    '${shown.length} לא שילמו עדיין, סה"כ ₪${unpaidTotal.round()}. במנוי חודשי נבדק החודש הנוכחי.',
                    "${shown.length} haven't paid yet, ₪${unpaidTotal.round()} in all. Monthly plans: this month."))),
                if (shown.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: spaceXl),
                    child: appEmptyState(
                      icon: Icons.inbox_outlined,
                      title: switch (_tab) {
                        kRegPending => tr('אין הרשמות שמחכות לאישור', 'Nothing waiting for approval'),
                        kRegWaitlisted => tr('אין אף אחד ברשימת המתנה', 'Nobody on the waitlist'),
                        kRegApproved => tr('עוד אין ילדים רשומים', 'No children signed up yet'),
                        'unpaid' => tr('כולם שילמו', 'Everyone paid'),
                        _ => tr('אין', 'None'),
                      },
                    ),
                  )
                else
                  AdaptiveGrid(children: [
                    for (final r in shown)
                      _RegistrationCard(
                        id: r.id,
                        data: r.data(),
                        group: groups[r.data()['groupId']],
                        groups: groups,
                        waitPosition: waitPos[r.id],
                        isCoach: _isCoach,
                      ),
                  ]),
                const SizedBox(height: spaceXl),
              ])),
            ])));
          },
        ),
      ),
    );
  }
}

class _RegistrationCard extends StatefulWidget {
  final String id;
  final Map<String, dynamic> data;
  final Map<String, dynamic>? group;
  final Map<String, Map<String, dynamic>> groups;
  final int? waitPosition;
  final bool isCoach;
  const _RegistrationCard({required this.id, required this.data, required this.group, required this.groups, this.waitPosition, required this.isCoach});
  @override State<_RegistrationCard> createState() => _RegistrationCardState();
}

class _RegistrationCardState extends State<_RegistrationCard> {
  bool _busy = false;

  Map<String, dynamic> get r => widget.data;
  String get _child => (r['childName'] as String?) ?? '';

  Future<void> _run(Future<void> Function() action, String done) async {
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done), backgroundColor: accentGreen));
      }
    } catch (e) {
      if (!mounted) return;
      if (e is GroupFullError) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()), backgroundColor: colorWarning));
      } else {
        showAppError(context, e);
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _approve() => _run(() => decideRegistration(widget.id, kRegApproved), tr('$_child אושר ✓', '$_child approved ✓'));

  Future<void> _reject() async {
    if (!await schoolConfirm(context, tr('לדחות את ההרשמה?', 'Reject this sign-up?'),
        tr('$_child לא ייכנס לקבוצה וההורה יקבל הודעה.', "$_child won't join the group and the parent is told."), tr('דחה', 'Reject'))) {
      return;
    }
    await _run(() => decideRegistration(widget.id, kRegRejected), tr('ההרשמה נדחתה', 'Sign-up rejected'));
  }

  Future<void> _remove() async {
    if (!await schoolConfirm(context, tr('להוציא מהקבוצה?', 'Take out of the group?'),
        tr('המקום של $_child יתפנה וההורה יקבל הודעה.', "$_child's place opens up and the parent is told."), tr('הוצא', 'Take out'))) {
      return;
    }
    await _run(() => decideRegistration(widget.id, kRegCancelled), tr('הוצא מהקבוצה', 'Taken out of the group'));
  }

  Future<void> _move() async {
    final year = birthYearOf(r['childBirthDate'] as String?);
    final options = widget.groups.entries.where((e) => e.key != r['groupId'] && e.value['active'] != false).toList();
    if (options.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('אין קבוצה אחרת להעביר אליה', 'No other group to move to'))));
      return;
    }
    final to = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: cardColor,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(spaceMd), children: [
        Text(tr('להעביר את $_child ל...', 'Move $_child to...'), style: TextStyle(color: textPrimary, fontSize: 18, fontWeight: FontWeight.w900)),
        const SizedBox(height: spaceSm),
        for (final e in options)
          Builder(builder: (_) {
            final fits = birthYearFits(year, e.value['birthYearFrom'] as int?, e.value['birthYearTo'] as int?);
            final places = placesLabel(e.value);
            return ListTile(
              onTap: () => Navigator.pop(ctx, e.key),
              leading: Icon(Icons.groups_rounded, color: accentGreen),
              title: Text(groupTitle(e.value), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
              subtitle: Text([groupWhenLabel(e.value), if (!fits) tr('לא השנתון של הילד', "not the child's birth year")].join(' · '),
                style: TextStyle(color: fits ? textSecondary : colorWarning, fontSize: 12)),
              trailing: schoolTag(places.$1, places.$2),
            );
          }),
      ])),
    );
    if (to == null || !mounted) return;
    final target = widget.groups[to]!;
    final full = ((target['seatCount'] as num?) ?? 0) >= ((target['capacity'] as num?) ?? 0);
    if (full && !await schoolConfirm(context, tr('הקבוצה מלאה', 'That group is full'),
        tr('$_child ייכנס לרשימת ההמתנה של ${groupTitle(target)} ויפנה את המקום שלו כאן.',
           "$_child joins the ${groupTitle(target)} waitlist and gives up their place here."), tr('העבר', 'Move'))) {
      return;
    }
    await _run(() => moveRegistration(widget.id, to), tr('הועבר ל${groupTitle(target)}', 'Moved to ${groupTitle(target)}'));
  }

  Future<void> _showMedical() async {
    String notes = '';
    try {
      final d = await schoolDb.collection('school_registrations').doc(widget.id).collection('private').doc('medical').get();
      notes = ((d.data()?['notes'] as String?) ?? '').trim();
    } catch (e) {
      if (mounted) showAppError(context, e);
      return;
    }
    if (!mounted) return;
    showDialog(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: cardColor,
      title: Row(children: [
        Icon(Icons.medical_information_outlined, color: colorError),
        const SizedBox(width: 8),
        Expanded(child: Text(_child, style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900))),
      ]),
      content: Text(notes.isEmpty ? tr('ההורה לא כתב הערות.', 'No notes from the parent.') : notes,
        style: TextStyle(color: textPrimary, height: 1.5)),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('סגור', 'Close')))],
    ));
  }

  @override
  Widget build(BuildContext context) {
    final status = r['status'] as String? ?? '';
    final st = regStatusLabel(status);
    final phone = (r['parentPhone'] as String?) ?? '';
    final year = birthYearOf(r['childBirthDate'] as String?);
    final g = widget.group;
    final fits = g == null || birthYearFits(year, g['birthYearFrom'] as int?, g['birthYearTo'] as int?);
    final t = r['createdAt'];
    final when = t is Timestamp ? '${t.toDate().day}/${t.toDate().month}' : '';
    final open = status == kRegPending || status == kRegWaitlisted;

    Widget action(String id, IconData icon, String label, Color color, VoidCallback onTap) =>
        Expanded(child: adminActionButton('${id}_${widget.id}', icon, label, color, _busy ? () {} : onTap));

    return Semantics(
      identifier: 'school_reg_${widget.id}',
      container: true,
      child: Container(
        padding: const EdgeInsets.all(spaceMd),
        decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusXl), border: Border.all(color: borderColor)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            if (widget.waitPosition != null) ...[
              CircleAvatar(radius: 13, backgroundColor: colorInfo.withValues(alpha: 0.15),
                child: Text('${widget.waitPosition}', style: TextStyle(color: colorInfo, fontSize: 12, fontWeight: FontWeight.w900))),
              const SizedBox(width: 8),
            ],
            Expanded(child: Text('$_child${year == null ? '' : '  ·  $year'}', maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w900))),
            schoolTag(st.$1, st.$2),
          ]),
          const SizedBox(height: 4),
          Text('${g == null ? tr('קבוצה שנמחקה', 'Deleted group') : groupTitle(g)}  ·  ${r['planName'] ?? ''} ₪${(r['price'] as num?)?.round() ?? 0}',
            style: TextStyle(color: textSecondary, fontSize: 13)),
          if (!widget.isCoach && (status == kRegApproved || status == kRegPending))
            Row(children: [
              schoolTag(paymentStateLabel(r).$1, paymentStateLabel(r).$2),
              Semantics(identifier: 'school_reg_pay_${widget.id}', button: true, container: true, child: TextButton.icon(
                onPressed: () => openPaymentSheet(context, widget.id, r),
                icon: Icon(Icons.payments_outlined, size: 18, color: accentGreen),
                label: Text(tr('תשלום', 'Payment'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
              )),
            ]),
          if (r['planType'] == kPlanPunch && status != kRegWaitlisted)
            Row(children: [
              schoolTag(tr('נשארו ${(r['sessionsLeft'] as num?)?.toInt() ?? 0} אימונים', '${(r['sessionsLeft'] as num?)?.toInt() ?? 0} sessions left'),
                ((r['sessionsLeft'] as num?) ?? 0) > 0 ? colorInfo : colorError),
              if (!widget.isCoach && (status == kRegApproved || status == kRegPending))
                Semantics(identifier: 'school_reg_punch_${widget.id}', button: true, container: true, child: TextButton(
                  onPressed: () => editPunchCard(context, widget.id, r),
                  child: Text(tr('עדכן', 'Update'), style: TextStyle(color: colorInfo, fontWeight: FontWeight.w800)),
                )),
            ]),
          if (!fits)
            Text(tr('שימו לב: לא בשנתון של הקבוצה', "Note: not the group's birth year"), style: TextStyle(color: colorWarning, fontSize: 12, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Row(children: [
            Icon(Icons.person_outline, size: 16, color: textSecondary),
            const SizedBox(width: 4),
            Expanded(child: Text('${r['parentName'] ?? ''}${phone.isEmpty ? '' : ' · $phone'}${when.isEmpty ? '' : ' · ${tr('נרשם', 'signed up')} $when'}',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textSecondary, fontSize: 12))),
            if (phone.isNotEmpty) ...[
              IconButton(
                tooltip: tr('התקשר', 'Call'),
                visualDensity: VisualDensity.compact,
                onPressed: () => openExternalLink(context, Uri.parse('tel:$phone')),
                icon: Icon(Icons.phone_rounded, size: 20, color: accentGreen),
              ),
              IconButton(
                tooltip: 'WhatsApp',
                visualDensity: VisualDensity.compact,
                onPressed: () => sendWhatsApp(context, tr('שלום ${r['parentName'] ?? ''}, לגבי ההרשמה של $_child', 'Hi ${r['parentName'] ?? ''}, about $_child\'s sign-up'), phone: phone),
                icon: const Icon(Icons.chat_rounded, size: 20, color: Color(0xFF25D366)),
              ),
            ],
            IconButton(
              tooltip: tr('הערות רפואיות', 'Medical notes'),
              visualDensity: VisualDensity.compact,
              onPressed: _showMedical,
              icon: Icon(Icons.medical_information_outlined, size: 20, color: textSecondary),
            ),
          ]),
          if (open || (!widget.isCoach && status == kRegApproved)) ...[
            const SizedBox(height: spaceXs),
            Row(children: [
              if (open) ...[
                action('school_reg_approve', Icons.check_rounded, status == kRegWaitlisted ? tr('תן מקום', 'Give a place') : tr('אשר', 'Approve'), accentGreen, _approve),
                const SizedBox(width: spaceXs),
                action('school_reg_reject', Icons.close_rounded, tr('דחה', 'Reject'), colorError, _reject),
              ],
              if (!widget.isCoach) ...[
                if (open) const SizedBox(width: spaceXs),
                action('school_reg_move', Icons.swap_horiz_rounded, tr('העבר', 'Move'), colorInfo, _move),
                if (status == kRegApproved) ...[
                  const SizedBox(width: spaceXs),
                  action('school_reg_remove', Icons.person_remove_outlined, tr('הוצא', 'Take out'), colorError, _remove),
                ],
              ],
            ]),
          ],
        ]),
      ),
    );
  }
}
