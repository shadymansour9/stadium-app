import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../services/booking_logic.dart';
import '../services/contact_share.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/my_fixed_slots_card.dart';
import '../widgets/design/design.dart';

/// "Requests": players ask for the same time every week; the admin approves
/// (it becomes a weekly fixed slot) or declines. Below, the fixed slots.
class FixedRequestsAdminView extends StatelessWidget {
  final Map<String, dynamic> court;
  const FixedRequestsAdminView({super.key, required this.court});

  void _toast(BuildContext context, String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), backgroundColor: error ? colorError : null));
  }

  Future<void> _decide(BuildContext context, QueryDocumentSnapshot<Map<String, dynamic>> d, bool approve) async {
    final r = d.data();
    final db = FirebaseFirestore.instance;
    final day = (r['dayOfWeek'] as int?) ?? 0;
    final dayName = isHebrew ? trainingDayNames[day] : trainingDayNamesEn[day];
    try {
      if (approve) {
        final existing = await db.collection('recurring_blocks').where('stadiumId', isEqualTo: r['stadiumId']).get();
        final want = fixedRange({'time': r['time']});
        final clash = want != null && fixedClash([for (final x in existing.docs) x.data()], [day], want.$1, want.$2) != null;
        if (clash) {
          if (context.mounted) _toast(context, tr('השעה הזאת כבר קבועה למישהו אחר', 'This time is already someone else\'s fixed slot'), error: true);
          return;
        }
        await db.collection('recurring_blocks').add({
          'stadiumId': r['stadiumId'],
          'stadiumName': r['stadiumName'],
          'dayOfWeek': day,
          'dayName': trainingDayNames[day],
          'time': r['time'],
          'reason': ((r['userName'] as String?) ?? '').isEmpty ? tr('קבוע', 'Fixed') : r['userName'],
          'kind': 'group',
          'weeks': -1,
          'createdAt': DateTime.now().toIso8601String(),
          'active': true,
          'requestId': d.id,
          'userId': r['userId'],
          'phone': r['phone'],
        });
      }
      await d.reference.update({'status': approve ? 'approved' : 'declined', 'decidedAt': DateTime.now().toIso8601String()});
      try {
        await db.collection('notifications').add({
          'userId': r['userId'],
          'title': approve
              ? tr('השעה הקבועה שלך אושרה', 'Your fixed slot was approved')
              : tr('הבקשה לשעה קבועה לא אושרה', 'Your fixed-slot request was declined'),
          'body': tr('${r['stadiumName']} · כל יום $dayName · ${r['time']}', '${r['stadiumName']} · every $dayName · ${r['time']}'),
          'read': false,
          'createdAt': DateTime.now().toIso8601String(),
        });
      } catch (_) {/* the decision is saved either way */}
      if (context.mounted) {
        _toast(context, approve ? tr('אושר. השעה שמורה לו כל שבוע', 'Approved. The slot is theirs every week') : tr('הבקשה נדחתה', 'Request declined'));
      }
    } catch (e) {
      if (context.mounted) showAppError(context, e);
    }
  }

  Future<void> _cancelFixed(BuildContext context, String docId, String label) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(tr('לבטל את השעה הקבועה?', 'Cancel this fixed slot?')),
      content: Text(label),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('השאר', 'Keep'), style: TextStyle(color: textSecondary))),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('בטל שעה קבועה', 'Cancel it'), style: TextStyle(color: colorError))),
      ],
    ));
    if (ok != true) return;
    try {
      await FirebaseFirestore.instance.collection('recurring_blocks').doc(docId).delete();
      if (context.mounted) _toast(context, tr('השעה הקבועה בוטלה', 'Fixed slot cancelled'));
    } catch (e) {
      if (context.mounted) showAppError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = court['id'] as String;
    String dayLabel(Object? d) {
      final i = (d as int?) ?? 0;
      return isHebrew ? 'כל יום ${trainingDayNames[i]}' : 'Every ${trainingDayNamesEn[i]}';
    }
    // "until 1/3/2027 · free once: 25/12"
    String extra(Map<String, dynamic> b) {
      final u = fixedUntil(b);
      final skip = fixedSkipDates(b);
      final freed = nextFixedDates(b, count: 26).map(fixedDateKey).where(skip.contains).toList();
      return [
        if (u != null) tr('עד ${u.day}/${u.month}/${u.year}', 'until ${u.day}/${u.month}/${u.year}'),
        if (freed.isNotEmpty) tr('פנוי חד-פעמי: ${freed.join(', ')}', 'free once: ${freed.join(', ')}'),
      ].join(' · ');
    }
    final t = context.text;
    final muted = t.body.copyWith(color: context.colors.textSecondary);
    return PageList(maxWidth: AppSize.wide, top: AppSpace.s16, children: [
      SectionHeader(title: tr('בקשות חדשות', 'New requests')),
      Text(tr('שחקנים יכולים לבקש את אותה שעה כל שבוע. כשאתה מאשר, השעה נשמרת להם קבוע ואף אחד אחר לא יכול להזמין אותה.',
          'Players can ask for the same time every week. When you approve, that time is kept for them and nobody else can book it.'), style: t.label),
      const SizedBox(height: AppSpace.item),
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('fixed_requests').where('stadiumId', isEqualTo: id).snapshots(),
        builder: (ctx, snap) {
          if (snap.hasError) return AppNotice(text: tr('לא הצלחנו לטעון בקשות', "Couldn't load requests"), tone: StatusTone.danger, icon: Icons.error_outline_rounded);
          if (!snap.hasData) return const Skeleton.card(height: 132);
          final pending = snap.data!.docs.where((d) => d.data()['status'] == 'pending').toList()
            ..sort((a, b) => ((a.data()['createdAt'] as String?) ?? '').compareTo((b.data()['createdAt'] as String?) ?? ''));
          if (pending.isEmpty) return Text(tr('אין בקשות חדשות', 'No new requests'), style: muted);
          return AdaptiveGrid(children: [for (final d in pending) _requestCard(context, d, dayLabel(d.data()['dayOfWeek']))]);
        },
      ),
      const SizedBox(height: AppSpace.section),
      SectionHeader(title: tr('השעות הקבועות', 'Fixed slots')),
      const SizedBox(height: AppSpace.item),
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('recurring_blocks').where('stadiumId', isEqualTo: id).snapshots(),
        builder: (ctx, snap) {
          if (!snap.hasData) return const Skeleton.card(height: 96);
          final fixed = snap.data!.docs.where((d) => (d.data()['active'] ?? true) == true && nextFixedDates(d.data(), count: 1).isNotEmpty).toList()
            ..sort((a, b) {
              final c = ((a.data()['dayOfWeek'] as int?) ?? 0).compareTo((b.data()['dayOfWeek'] as int?) ?? 0);
              return c != 0 ? c : ((a.data()['time'] as String?) ?? '').compareTo((b.data()['time'] as String?) ?? '');
            });
          if (fixed.isEmpty) return Text(tr('עוד אין שעות קבועות', 'No fixed slots yet'), style: muted);
          return AdaptiveGrid(children: [for (final d in fixed) _fixedCard(context, d.id, d.data(), extra(d.data()))]);
        },
      ),
    ]);
  }

  Widget _requestCard(BuildContext context, QueryDocumentSnapshot<Map<String, dynamic>> d, String day) {
    final t = context.text;
    final r = d.data();
    final name = (r['userName'] as String?) ?? '';
    final phone = (r['phone'] as String?) ?? '';
    final note = (r['note'] as String?) ?? '';
    return StadiumCard(
      semanticsId: 'fixed_request_${d.id}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$day · \u2066${r['time'] ?? ''}\u2069', style: t.h2.tabular),
        const SizedBox(height: AppSpace.s4),
        Text([name.isEmpty ? tr('ללא שם', 'No name') : name, if (phone.isNotEmpty) phone].join(' · '), style: t.body.tabular),
        if (note.isNotEmpty) Text('"$note"', style: t.label),
        const SizedBox(height: AppSpace.s12),
        Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
          CompactButton(semanticsId: 'fixed_approve_${d.id}', icon: Icons.check_rounded, label: tr('אשר', 'Approve'), onPressed: () => _decide(context, d, true)),
          CompactButton(semanticsId: 'fixed_decline_${d.id}', icon: Icons.close_rounded, label: tr('דחה', 'Decline'), danger: true, onPressed: () => _decide(context, d, false)),
          if (phone.isNotEmpty) CompactButton(semanticsId: 'fixed_call_${d.id}', icon: Icons.call_outlined, label: tr('התקשר', 'Call'),
            onPressed: () => openExternalLink(context, Uri(scheme: 'tel', path: phone))),
        ]),
      ]),
    );
  }

  Widget _fixedCard(BuildContext context, String blockId, Map<String, dynamic> b, String extra) {
    final t = context.text;
    return StadiumCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('${fixedDaysLabel(b)} · \u2066${fixedTimeLabel(b)}\u2069', style: t.bodyStrong.tabular)),
          StatusBadge(label: fixedKindLabel(b['kind'] as String?), tone: StatusTone.neutral, icon: Icons.event_repeat_outlined),
        ]),
        const SizedBox(height: AppSpace.s4),
        Text('${b['reason'] ?? ''}', style: t.body),
        if (extra.isNotEmpty) Text(extra, style: t.label),
        const SizedBox(height: AppSpace.s12),
        Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
          CompactButton(semanticsId: 'fixed_skip_open_$blockId', label: tr('פנה תאריך', 'Free a date'), onPressed: () => showFixedSkipDialog(context, blockId, b)),
          CompactButton(label: tr('בטל', 'Cancel'), danger: true,
            onPressed: () => _cancelFixed(context, blockId, '${fixedDaysLabel(b)} · ${fixedTimeLabel(b)}')),
        ]),
      ]),
    );
  }
}
