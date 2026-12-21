import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'school_logic.dart';
import '../theme/colors.dart';
import '../services/contact_share.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../widgets/adaptive_grid.dart';
import 'school_admin.dart';
import 'school_attendance.dart';
import 'school_parent.dart';
import 'school_payments.dart';
import '../widgets/design/design.dart';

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
      appBar: schoolAppBar(tr('הרשמות', 'Sign-ups'), 'school_registrations_screen'),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _groups,
        builder: (context, gSnap) => StreamBuilder<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
          stream: _regs,
          builder: (context, rSnap) {
            if (rSnap.hasError || gSnap.hasError) return EmptyState(icon: Icons.error_outline_rounded, title: tr('שגיאה בטעינה', "Couldn't load"));
            if (!rSnap.hasData || !gSnap.hasData) return const SkeletonList();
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

            return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: AppSize.wide), child: Column(children: [
              SizedBox(height: 56, child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.screen, vertical: AppSpace.s8),
                children: [
                  for (final t in tabs)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: AppSpace.s8),
                      child: AppChip(semanticsId: 'school_regs_tab_${t.$1}', label: t.$1 == 'past' ? t.$2 : '${t.$2} (${of(t.$1).length})', selected: _tab == t.$1, onTap: () => setState(() => _tab = t.$1)),
                    ),
                ],
              )),
              if (groups.length > 1)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.screen),
                  child: AppDropdown(semanticsId: 'school_regs_group', icon: Icons.filter_list_rounded, value: _groupFilter ?? '', options: [
                      ('', tr('כל הקבוצות', 'All groups')),
                      for (final e in groups.entries) (e.key, groupTitle(e.value)),
                    ], onChanged: (v) => setState(() => _groupFilter = (v ?? '').isEmpty ? null : v)),
                ),
              Expanded(child: ListView(padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.screen, vertical: AppSpace.s16), children: [
                if (_tab == kRegWaitlisted)
                  for (final e in freed)
                    Padding(padding: const EdgeInsetsDirectional.only(bottom: AppSpace.s12), child: AppNotice(tone: StatusTone.info, text: tr(
                      'ב${groupTitle(e.value)} יש מקום פנוי ו-${perGroup[e.key]} ממתינים. אשר את הראשון ברשימה כדי לתת לו את המקום.',
                      '${groupTitle(e.value)} has a free place and ${perGroup[e.key]} waiting. Approve the first in line to give them the place.'))),
                if (_tab == 'unpaid' && shown.isNotEmpty)
                  Padding(padding: const EdgeInsetsDirectional.only(bottom: AppSpace.s12), child: AppNotice(tone: StatusTone.info, text: tr(
                    '${shown.length} לא שילמו עדיין, סה"כ ₪${unpaidTotal.round()}. במנוי חודשי נבדק החודש הנוכחי.',
                    "${shown.length} haven't paid yet, ₪${unpaidTotal.round()} in all. Monthly plans: this month."))),
                if (shown.isEmpty)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(top: AppSpace.s32),
                    child: EmptyState(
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
                const SizedBox(height: AppSpace.s32),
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
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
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

  Future<void> _approve() => _run(() => decideRegistration(widget.id, kRegApproved), tr('$_child אושר', '$_child approved'));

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
    final to = await showAppSheet<String>(context,
      title: tr('להעביר את $_child ל...', 'Move $_child to...'),
      builder: (ctx) => SingleChildScrollView(child: RowGroup(children: [
        for (final e in options)
          AppRow(
            icon: Icons.groups_outlined,
            title: groupTitle(e.value),
            subtitle: [
              groupWhenLabel(e.value),
              if (!birthYearFits(year, e.value['birthYearFrom'] as int?, e.value['birthYearTo'] as int?))
                tr('לא השנתון של הילד', "not the child's birth year"),
            ].join(' · '),
            trailing: schoolTag(placesLabel(e.value).$1, placesLabel(e.value).$2),
            onTap: () => Navigator.pop(ctx, e.key),
          ),
      ])));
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
      title: Row(children: [
        Icon(Icons.medical_information_outlined, color: colorError),
        const SizedBox(width: AppSpace.s8),
        Expanded(child: Text(_child)),
      ]),
      content: Text(notes.isEmpty ? tr('ההורה לא כתב הערות.', 'No notes from the parent.') : notes),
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

    Widget action(String id, String label, Color color, VoidCallback onTap) =>
        Expanded(child: CompactButton(semanticsId: '${id}_${widget.id}', label: label, danger: color == colorError, onPressed: _busy ? () {} : onTap));

    return StadiumCard(semanticsId: 'school_reg_${widget.id}', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            if (widget.waitPosition != null) ...[
              StatusBadge(label: '${widget.waitPosition}', tone: StatusTone.info),
              const SizedBox(width: AppSpace.s8),
            ],
            Expanded(child: Text('$_child${year == null ? '' : '  ·  $year'}', maxLines: 1, overflow: TextOverflow.ellipsis,
              style: uiText.bodyStrong)),
            schoolTag(st.$1, st.$2),
          ]),
          const SizedBox(height: AppSpace.s4),
          Text([g == null ? tr('קבוצה שנמחקה', 'Deleted group') : groupTitle(g), if (((r['planName'] as String?) ?? '').isNotEmpty) r['planName'], '₪${(r['price'] as num?)?.round() ?? 0}'].join(' · '),
            style: uiText.label),
          if (!widget.isCoach && (status == kRegApproved || status == kRegPending))
            Row(children: [
              schoolTag(paymentStateLabel(r).$1, paymentStateLabel(r).$2),
              GhostButton(semanticsId: 'school_reg_pay_${widget.id}', label: tr('תשלום', 'Payment'), icon: Icons.payments_outlined, onPressed: () => openPaymentSheet(context, widget.id, r)),
            ]),
          if (r['planType'] == kPlanPunch && status != kRegWaitlisted)
            Row(children: [
              schoolTag(tr('נשארו ${(r['sessionsLeft'] as num?)?.toInt() ?? 0} אימונים', '${(r['sessionsLeft'] as num?)?.toInt() ?? 0} sessions left'),
                ((r['sessionsLeft'] as num?) ?? 0) > 0 ? colorInfo : colorError),
              if (!widget.isCoach && (status == kRegApproved || status == kRegPending))
                GhostButton(semanticsId: 'school_reg_punch_${widget.id}', label: tr('עדכן', 'Update'), onPressed: () => editPunchCard(context, widget.id, r)),
            ]),
          if (!fits)
            Text(tr('שימו לב: לא בשנתון של הקבוצה', "Note: not the group's birth year"), style: uiText.label.copyWith(color: colorWarning)),
          const SizedBox(height: AppSpace.s4),
          Row(children: [
            Icon(Icons.person_outline_rounded, size: 16, color: textSecondary),
            const SizedBox(width: AppSpace.s4),
            Expanded(child: Text('${r['parentName'] ?? ''}${phone.isEmpty ? '' : ' · $phone'}${when.isEmpty ? '' : ' · ${tr('נרשם', 'signed up')} $when'}',
              maxLines: 3, overflow: TextOverflow.ellipsis, style: uiText.label)),
            if (phone.isNotEmpty) ...[
              IconButton(
                tooltip: tr('התקשר', 'Call'),
                onPressed: () => openExternalLink(context, Uri.parse('tel:$phone')),
                icon: Icon(Icons.phone_outlined, size: 20, color: context.colors.textSecondary),
              ),
              IconButton(
                tooltip: 'WhatsApp',
                onPressed: () => sendWhatsApp(context, tr('שלום ${r['parentName'] ?? ''}, לגבי ההרשמה של $_child', 'Hi ${r['parentName'] ?? ''}, about $_child\'s sign-up'), phone: phone),
                icon: const BrandLogo(Brand.whatsapp, size: 20),
              ),
            ],
            IconButton(
              tooltip: tr('הערות רפואיות', 'Medical notes'),
              onPressed: _showMedical,
              icon: Icon(Icons.medical_information_outlined, size: 20, color: textSecondary),
            ),
          ]),
          if (open || (!widget.isCoach && status == kRegApproved)) ...[
            const SizedBox(height: AppSpace.s8),
            Row(children: [
              if (open) ...[
                action('school_reg_approve', status == kRegWaitlisted ? tr('תן מקום', 'Give a place') : tr('אשר', 'Approve'), accentGreen, _approve),
                const SizedBox(width: AppSpace.s8),
                action('school_reg_reject', tr('דחה', 'Reject'), colorError, _reject),
              ],
              if (!widget.isCoach) ...[
                if (open) const SizedBox(width: AppSpace.s8),
                action('school_reg_move', tr('העבר', 'Move'), colorInfo, _move),
                if (status == kRegApproved) ...[
                  const SizedBox(width: AppSpace.s8),
                  action('school_reg_remove', tr('הוצא', 'Take out'), colorError, _remove),
                ],
              ],
            ]),
          ],
        ]));
  }
}
