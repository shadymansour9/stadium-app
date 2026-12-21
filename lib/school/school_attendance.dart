import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'school_logic.dart';
import '../theme/colors.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/adaptive_grid.dart';
import 'school_admin.dart';
import 'school_registrations.dart';
import 'school_parent.dart';
import '../widgets/design/design.dart';

// ==================== KIDS SCHOOL: ATTENDANCE (optional) ====================
// The venue admin or the group's coach can mark who came to a session. It is
// never required. On a punch card, marking present uses one session; undoing
// gives it back. school_sessions/{groupId_yyyy-MM-dd}: attendance {regId: bool},
// charged {regId: bool} (which marks took a session off the card).

Future<void> setAttendance({
  required String venueId,
  required String groupId,
  required DateTime day,
  required String regId,
  required bool present,
}) => withSeatRetry(() => schoolDb.runTransaction((tx) async {
  final sRef = schoolDb.collection('school_sessions').doc(sessionId(groupId, day));
  final rRef = schoolDb.collection('school_registrations').doc(regId);
  final s = await tx.get(sRef);
  final r = (await tx.get(rRef)).data() ?? const {};
  final att = (s.data()?['attendance'] as Map?) ?? const {};
  final charged = ((s.data()?['charged'] as Map?) ?? const {})[regId] == true;
  if ((att[regId] == true) == present) return;
  var nowCharged = charged;
  if (r['planType'] == kPlanPunch) {
    final p = punchAfterMark(left: (r['sessionsLeft'] as num?)?.toInt() ?? 0, charged: charged, present: present);
    nowCharged = p.charged;
    if (p.charged != charged) {
      final used = (r['sessionsUsed'] as num?)?.toInt() ?? 0;
      tx.update(rRef, {'sessionsLeft': p.left, 'sessionsUsed': (used + (p.charged ? 1 : -1)).clamp(0, 1 << 30)});
    }
  }
  final mark = {'markedBy': currentUid, 'updatedAt': FieldValue.serverTimestamp()};
  if (s.exists) {
    tx.update(sRef, {'attendance.$regId': present, 'charged.$regId': nowCharged, ...mark});
  } else {
    tx.set(sRef, {
      'venueId': venueId, 'groupId': groupId, 'date': ymd(day),
      'attendance': {regId: present}, 'charged': {regId: nowCharged}, ...mark,
    });
  }
}));

/// Pick a group to mark (venue admin: all; coach: theirs).
class SchoolAttendanceGroupsScreen extends StatelessWidget {
  final String venueId;
  final List<String>? coachGroupIds;
  const SchoolAttendanceGroupsScreen({super.key, required this.venueId, this.coachGroupIds});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: schoolAppBar(tr('נוכחות', 'Attendance'), 'school_attendance_groups_screen'),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: schoolDb.collection('school_groups').where('venueId', isEqualTo: venueId).snapshots(),
        builder: (context, snap) {
          if (snap.hasError) return EmptyState(icon: Icons.error_outline_rounded, title: tr('שגיאה בטעינה', "Couldn't load"));
          if (!snap.hasData) return const SkeletonList();
          final today = DateTime.now().weekday;
          final groups = snap.data!.docs
              .where((g) => g.data()['active'] != false && (coachGroupIds == null || coachGroupIds!.contains(g.id)))
              .toList()
            ..sort((a, b) {
              // Today's groups first, then by start time.
              final ta = ((a.data()['days'] as List?) ?? const []).contains(today) ? 0 : 1;
              final tb = ((b.data()['days'] as List?) ?? const []).contains(today) ? 0 : 1;
              if (ta != tb) return ta - tb;
              return ((a.data()['startTime'] as String?) ?? '').compareTo((b.data()['startTime'] as String?) ?? '');
            });
          if (groups.isEmpty) return EmptyState(icon: Icons.groups_outlined, title: tr('אין קבוצות פעילות', 'No active groups'));
          return PageList(maxWidth: AppSize.wide, top: AppSpace.s16, children: [
              AppNotice(tone: StatusTone.info, text: tr('לא חובה לסמן נוכחות. כשמסמנים, בכרטיסייה יורד אימון אוטומטית וההורה רואה כמה נשארו.',
                  "Marking attendance is optional. When you mark it, punch cards go down by one and parents see what's left.")),
              const SizedBox(height: AppSpace.s16),
              AdaptiveGrid(children: [
                for (final g in groups)
                  schoolMenuTile(context,
                    id: 'school_attendance_${g.id}',
                    icon: ((g.data()['days'] as List?) ?? const []).contains(today) ? Icons.today_outlined : Icons.groups_outlined,
                    title: groupTitle(g.data()),
                    subtitle: groupWhenLabel(g.data()),
                    onTap: () => navigateTo(context, SchoolAttendanceScreen(venueId: venueId, groupId: g.id, group: g.data())),
                  ),
              ]),
            ]);
        },
      ),
    );
  }
}

class SchoolAttendanceScreen extends StatefulWidget {
  final String venueId;
  final String groupId;
  final Map<String, dynamic> group;
  const SchoolAttendanceScreen({super.key, required this.venueId, required this.groupId, required this.group});
  @override State<SchoolAttendanceScreen> createState() => _SchoolAttendanceScreenState();
}

class _SchoolAttendanceScreenState extends State<SchoolAttendanceScreen> {
  late DateTime _day;
  late final List<DateTime> _recent;
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _regs;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _recent = recentSessions(
      days: ((widget.group['days'] as List?) ?? const []).cast<int>(),
      today: DateTime.now(),
      count: 8,
      seasonStart: parseYmd(widget.group['seasonStart'] as String?),
    );
    final now = DateTime.now();
    _day = _recent.isNotEmpty ? _recent.first : DateTime(now.year, now.month, now.day);
    _regs = schoolDb.collection('school_registrations')
        .where('venueId', isEqualTo: widget.venueId)
        .where('groupId', isEqualTo: widget.groupId)
        .snapshots();
  }

  String _dayLabel(DateTime d) {
    final now = DateTime.now();
    if (d == DateTime(now.year, now.month, now.day)) return tr('היום', 'Today');
    return '${dayShort(d.weekday)} ${d.day}/${d.month}';
  }

  Future<void> _pickDay() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(now.year - 1),
      lastDate: now,
    );
    if (picked != null) setState(() => _day = picked);
  }

  Future<void> _mark(String regId, bool present) async {
    setState(() => _busy.add(regId));
    try {
      await setAttendance(venueId: widget.venueId, groupId: widget.groupId, day: _day, regId: regId, present: present);
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
    if (mounted) setState(() => _busy.remove(regId));
  }

  @override
  Widget build(BuildContext context) {
    final days = {..._recent, _day}.toList()..sort((a, b) => b.compareTo(a));
    return Scaffold(
      appBar: schoolAppBar('${tr('נוכחות', 'Attendance')} · ${groupTitle(widget.group)}', 'school_attendance_screen', maxWidth: AppSize.column),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _regs,
        builder: (context, rSnap) => StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: schoolDb.collection('school_sessions').doc(sessionId(widget.groupId, _day)).snapshots(),
          builder: (context, sSnap) {
            if (rSnap.hasError) return EmptyState(icon: Icons.error_outline_rounded, title: tr('שגיאה בטעינה', "Couldn't load"));
            if (!rSnap.hasData) return const SkeletonList();
            final kids = rSnap.data!.docs.where((r) {
              final s = r.data()['status'] as String? ?? '';
              return s == kRegApproved || s == kRegPending;
            }).toList()
              ..sort((a, b) => ((a.data()['childName'] as String?) ?? '').compareTo((b.data()['childName'] as String?) ?? ''));
            final att = (sSnap.data?.data()?['attendance'] as Map?) ?? const {};
            final here = kids.where((k) => att[k.id] == true).toList();
            return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: AppSize.column), child: Column(children: [
              SizedBox(height: 56, child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.screen, vertical: AppSpace.s8),
                children: [
                  for (final d in days)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: AppSpace.s8),
                      child: AppChip(label: _dayLabel(d), selected: d == _day, onTap: () => setState(() => _day = d)),
                    ),
                  AppChip(semanticsId: 'school_attendance_pick_day', label: tr('תאריך אחר', 'Other date'), icon: Icons.calendar_month_outlined, onTap: _pickDay),
                ],
              )),
              Padding(
                padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.screen),
                child: Row(children: [
                  Expanded(child: Text(tr('${here.length} מתוך ${kids.length} הגיעו', '${here.length} of ${kids.length} came'),
                    style: uiText.bodyStrong)),
                  if (kids.isNotEmpty && here.length < kids.length)
                    GhostButton(semanticsId: 'school_attendance_all', label: tr('כולם הגיעו', 'Everyone came'), icon: Icons.done_all_rounded, onPressed: () async {
                        for (final k in kids.where((k) => att[k.id] != true)) {
                          await _mark(k.id, true);
                        }
                      }),
                ]),
              ),
              Expanded(child: kids.isEmpty
                  ? EmptyState(icon: Icons.groups_outlined, title: tr('אין עדיין ילדים בקבוצה', 'No children in this group yet'))
                  : ListView(padding: const EdgeInsetsDirectional.fromSTEB(AppSpace.screen, AppSpace.s8, AppSpace.screen, AppSpace.s32), children: [
                      for (final k in kids) _row(k.id, k.data(), att[k.id] == true),
                    ])),
            ])));
          },
        ),
      ),
    );
  }

  Widget _row(String id, Map<String, dynamic> r, bool present) {
    final punch = r['planType'] == kPlanPunch;
    final left = (r['sessionsLeft'] as num?)?.toInt() ?? 0;
    final busy = _busy.contains(id);
    final c = context.colors;
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: AppSpace.s8),
      child: StadiumCard(
        semanticsId: 'school_attendance_$id',
        selected: present,
        padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s16, vertical: AppSpace.s12),
        onTap: busy ? null : () => _mark(id, !present),
        child: Row(children: [
          busy
              ? const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2))
              : Icon(present ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, color: present ? c.accentText : c.textSecondary, size: 24),
          const SizedBox(width: AppSpace.s12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text((r['childName'] as String?) ?? '', style: context.text.bodyStrong),
            if (r['status'] == kRegPending)
              Text(tr('עוד לא אושר', 'Not approved yet'), style: context.text.label.copyWith(color: c.warning)),
          ])),
          if (punch)
            schoolTag(left > 0 ? tr('נשארו $left', '$left left') : tr('הכרטיסייה נגמרה', 'Card used up'), left > 0 ? colorInfo : colorError),
        ]),
      ),
    );
  }
}

/// Venue admin: set what's left on a punch card by hand (attendance is optional).
Future<void> editPunchCard(BuildContext context, String regId, Map<String, dynamic> r) async {
  var left = (r['sessionsLeft'] as num?)?.toInt() ?? 0;
  final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
    title: Text(tr('כרטיסייה של ${r['childName'] ?? ''}', "${r['childName'] ?? ''}'s punch card")),
    content: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(tr('כמה אימונים נשארו?', 'Sessions left?')),
      const SizedBox(height: AppSpace.s12),
      AppStepper(value: left, max: 200, onChanged: (v) => setD(() => left = v)),
      const SizedBox(height: AppSpace.s8),
      Text(tr('למשל כשההורה קנה כרטיסייה חדשה, או כשלא סימנתם נוכחות.', 'E.g. when the parent bought a new card, or attendance wasn\'t marked.'),
        textAlign: TextAlign.center, style: uiText.label),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ביטול', 'Cancel'))),
      TextButton(onPressed: () => Navigator.pop(ctx, true),
        child: Text(tr('שמור', 'Save'))),
    ],
  )));
  if (ok != true) return;
  try {
    await schoolDb.collection('school_registrations').doc(regId).update({'sessionsLeft': left}).timeout(const Duration(seconds: 15));
  } catch (e) {
    if (context.mounted) showAppError(context, e);
  }
}
