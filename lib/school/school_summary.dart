import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'school_logic.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/lang.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/design_widgets.dart';
import 'school_admin.dart';

// ==================== KIDS SCHOOL: SUMMARY (venue admin) ====================
// The school at a glance: how many signed up, waiting, who owes money, the
// last week's sign-ups, and per group places, waitlist and attendance.

class SchoolSummaryScreen extends StatefulWidget {
  final String venueId;
  const SchoolSummaryScreen({super.key, required this.venueId});
  @override State<SchoolSummaryScreen> createState() => _SchoolSummaryScreenState();
}

class _SchoolSummaryScreenState extends State<SchoolSummaryScreen> {
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _regs, _groups, _sessions;

  @override
  void initState() {
    super.initState();
    _regs = schoolDb.collection('school_registrations').where('venueId', isEqualTo: widget.venueId).snapshots();
    _groups = schoolDb.collection('school_groups').where('venueId', isEqualTo: widget.venueId).snapshots();
    _sessions = schoolDb.collection('school_sessions').where('venueId', isEqualTo: widget.venueId).snapshots();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      appBar: schoolAppBar(tr('סיכום בית הספר', 'School summary'), 'school_summary_screen'),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _groups,
        builder: (context, gSnap) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _regs,
          builder: (context, rSnap) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _sessions,
            builder: (context, sSnap) {
              if (gSnap.hasError || rSnap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
              if (!gSnap.hasData || !rSnap.hasData) return appLoading();
              final now = DateTime.now();
              final groups = {for (final g in gSnap.data!.docs) g.id: g.data()};
              final regs = rSnap.data!.docs.map((d) => d.data()).where((r) => groups.containsKey(r['groupId'])).toList();
              int count(String status) => regs.where((r) => r['status'] == status).length;
              final unpaid = regs.where((r) => owesMoney(r, now)).toList();
              final owed = unpaid.fold<num>(0, (total, r) => total + paymentState(r, now).due);
              final weekAgo = now.subtract(const Duration(days: 7)).millisecondsSinceEpoch;
              final newThisWeek = regs.where((r) => r['createdAt'] is Timestamp && (r['createdAt'] as Timestamp).millisecondsSinceEpoch >= weekAgo).length;
              final paidThisMonth = regs.fold<num>(0, (total, r) => total + (((r['paidMonths'] as Map?) ?? const {})[monthKey(now)] as num? ?? 0));
              final since = ymd(now.subtract(const Duration(days: 28)));
              final sessions = (sSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[])
                  .map((d) => d.data()).where((d) => ((d['date'] as String?) ?? '').compareTo(since) >= 0).toList();

              final active = groups.entries.where((e) => e.value['active'] != false).toList()
                ..sort((a, b) => ((b.value['birthYearFrom'] as int?) ?? 0).compareTo((a.value['birthYearFrom'] as int?) ?? 0));

              return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: kAdminMaxWidth), child: ListView(
                padding: const EdgeInsets.all(spaceMd),
                children: [
                  AdaptiveGrid(children: [
                    adminStatTile('${count(kRegApproved)}', tr('ילדים רשומים', 'Children signed up'), Icons.groups_rounded, accentGreen),
                    adminStatTile('${count(kRegPending)}', tr('ממתינים לאישור', 'Waiting for approval'), Icons.hourglass_top_rounded, accentAmber),
                    adminStatTile('${count(kRegWaitlisted)}', tr('ברשימת המתנה', 'On the waitlist'), Icons.format_list_numbered_rounded, colorInfo),
                    adminStatTile(unpaid.isEmpty ? '0' : '${unpaid.length} · ₪${owed.round()}', tr('לא שילמו', "Didn't pay"), Icons.money_off_rounded, colorError),
                    adminStatTile('$newThisWeek', tr('נרשמו ב-7 הימים האחרונים', 'Signed up in the last 7 days'), Icons.person_add_alt_1_rounded, accentTeal),
                    adminStatTile('₪${paidThisMonth.round()}', tr('נגבה החודש (מנויים חודשיים)', 'Paid this month (monthly plans)'), Icons.payments_outlined, accentGreen),
                  ]),
                  const SizedBox(height: spaceSm),
                  adminHint(tr('כל בוקר ב-07:00 הדוח היומי במייל כולל גם את בית הספר, ובכל יום ראשון ב-08:00 מגיע סיכום שבועי.',
                      'The 07:00 daily email includes the school, and a weekly summary arrives every Sunday at 08:00.')),
                  const SizedBox(height: spaceLg),
                  choiceLabel(tr('לפי קבוצה', 'By group')),
                  if (active.isEmpty)
                    Text(tr('אין קבוצות פעילות', 'No active groups'), style: TextStyle(color: textSecondary))
                  else
                    AdaptiveGrid(children: [
                      for (final e in active) _groupSummary(e.key, e.value, regs, sessions, now),
                    ]),
                  const SizedBox(height: spaceXl),
                ],
              )));
            },
          ),
        ),
      ),
    );
  }

  Widget _groupSummary(String id, Map<String, dynamic> g, List<Map<String, dynamic>> regs, List<Map<String, dynamic>> sessions, DateTime now) {
    final mine = regs.where((r) => r['groupId'] == id).toList();
    final kids = mine.where((r) => holdsSeat(r['status'] as String? ?? '')).length;
    final waiting = mine.where((r) => r['status'] == kRegWaitlisted).length;
    final owing = mine.where((r) => owesMoney(r, now)).length;
    final cap = (g['capacity'] as num?)?.toInt() ?? 0;
    final avg = averagePresent([for (final s in sessions) if (s['groupId'] == id) ((s['attendance'] as Map?) ?? const {})]);
    Widget line(IconData icon, String text, Color color) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 6),
        Expanded(child: Text(text, style: TextStyle(color: color, fontSize: 13, fontWeight: FontWeight.w600))),
      ]),
    );
    return Container(
      padding: const EdgeInsets.all(spaceMd),
      decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusXl), border: Border.all(color: borderColor)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(groupTitle(g), style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w900)),
        Text(groupWhenLabel(g), style: TextStyle(color: textSecondary, fontSize: 12)),
        const SizedBox(height: spaceXs),
        Row(children: [
          Expanded(child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: cap > 0 ? (kids / cap).clamp(0.0, 1.0) : 0,
              minHeight: 8,
              backgroundColor: borderColor,
              color: kids >= cap ? colorWarning : accentGreen,
            ),
          )),
          const SizedBox(width: spaceSm),
          Text('$kids/$cap', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
        ]),
        if (waiting > 0) line(Icons.format_list_numbered_rounded, tr('$waiting ברשימת המתנה', '$waiting waiting'), colorInfo),
        if (owing > 0) line(Icons.money_off_rounded, tr('$owing לא שילמו', "$owing didn't pay"), colorError),
        line(Icons.fact_check_rounded,
          avg == null ? tr('לא סומנה נוכחות בחודש האחרון', 'No attendance marked this month')
              : tr('בממוצע ${avg.toStringAsFixed(avg % 1 == 0 ? 0 : 1)} ילדים באימון (4 שבועות)', '${avg.toStringAsFixed(avg % 1 == 0 ? 0 : 1)} kids per session on average (4 weeks)'),
          textSecondary),
      ]),
    );
  }
}
