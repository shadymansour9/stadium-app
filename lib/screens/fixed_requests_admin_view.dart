import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/booking_logic.dart';
import '../services/contact_share.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/design_widgets.dart';
import '../widgets/my_fixed_slots_card.dart';

/// "Requests": players ask for the same time every week; the admin approves
/// (it becomes a weekly fixed slot) or declines. Below, the fixed slots.
class FixedRequestsAdminView extends StatelessWidget {
  final Map<String, dynamic> court;
  const FixedRequestsAdminView({super.key, required this.court});

  void _toast(BuildContext context, String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), backgroundColor: error ? colorError : accentGreen));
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
        _toast(context, approve ? tr('אושר. השעה שמורה לו כל שבוע ✓', 'Approved. The slot is theirs every week ✓') : tr('הבקשה נדחתה', 'Request declined'));
      }
    } catch (e) {
      if (context.mounted) showAppError(context, e);
    }
  }

  Future<void> _cancelFixed(BuildContext context, String docId, String label) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: cardColor,
      title: Text(tr('לבטל את השעה הקבועה?', 'Cancel this fixed slot?'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
      content: Text(label, style: TextStyle(color: textSecondary)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('השאר', 'Keep'), style: TextStyle(color: textSecondary))),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('בטל שעה קבועה', 'Cancel it'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold))),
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
    String untilLine(Map<String, dynamic> b) {
      final u = fixedUntil(b);
      return u == null ? '' : '\n${tr('עד', 'Until')} ${u.day}/${u.month}/${u.year}';
    }
    String freedLine(Map<String, dynamic> b) {
      final skip = fixedSkipDates(b);
      final f = nextFixedDates(b, count: 26).map(fixedDateKey).where(skip.contains).toList();
      return f.isEmpty ? '' : '\n${tr('פנוי חד-פעמי', 'Free once')}: ${f.join(', ')}';
    }
    return ListView(padding: const EdgeInsets.all(spaceMd), children: [
      adminHint(tr('שחקנים יכולים לבקש את אותה שעה כל שבוע. כשאתה מאשר, השעה נשמרת להם קבוע ואף אחד אחר לא יכול להזמין אותה.',
          'Players can ask for the same time every week. When you approve, that time is kept for them and nobody else can book it.')),
      const SizedBox(height: spaceMd),
      appSectionTitle(tr('בקשות חדשות', 'NEW REQUESTS')),
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('fixed_requests').where('stadiumId', isEqualTo: id).snapshots(),
        builder: (ctx, snap) {
          if (snap.hasError) return Text(tr('לא הצלחנו לטעון בקשות', "Couldn't load requests"), style: TextStyle(color: colorError));
          if (!snap.hasData) return appLoading();
          final pending = snap.data!.docs.where((d) => d.data()['status'] == 'pending').toList()
            ..sort((a, b) => ((a.data()['createdAt'] as String?) ?? '').compareTo((b.data()['createdAt'] as String?) ?? ''));
          if (pending.isEmpty) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: spaceMd),
              child: Text(tr('אין בקשות חדשות', 'No new requests'), textAlign: TextAlign.center, style: TextStyle(color: textSecondary)),
            );
          }
          return AdaptiveGrid(children: [
            for (final d in pending)
              Semantics(
                identifier: 'fixed_request_${d.id}',
                container: true,
                child: Container(
                  margin: const EdgeInsets.only(bottom: spaceSm),
                  padding: const EdgeInsets.all(spaceSm),
                  decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusLg), border: Border.all(color: Colors.purple.withValues(alpha: 0.35))),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text((d.data()['userName'] as String?)?.isNotEmpty == true ? d.data()['userName'] as String : tr('ללא שם', 'No name'),
                      style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w900)),
                    const SizedBox(height: 2),
                    Text('${dayLabel(d.data()['dayOfWeek'])} · ${d.data()['time'] ?? ''}',
                      style: const TextStyle(color: Colors.purple, fontSize: 14, fontWeight: FontWeight.w800)),
                    if (((d.data()['phone'] as String?) ?? '').isNotEmpty)
                      Text(d.data()['phone'] as String, textDirection: TextDirection.ltr, textAlign: TextAlign.start,
                        style: TextStyle(color: textSecondary, fontSize: 12)),
                    if (((d.data()['note'] as String?) ?? '').isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text('"${d.data()['note']}"', style: TextStyle(color: textSecondary, fontSize: 13, fontStyle: FontStyle.italic)),
                      ),
                    const SizedBox(height: spaceSm),
                    Row(children: [
                      Expanded(child: adminActionButton('fixed_approve_${d.id}', Icons.check_circle_outline, tr('אשר', 'Approve'), accentGreen,
                        () => _decide(context, d, true))),
                      const SizedBox(width: spaceXs),
                      Expanded(child: adminActionButton('fixed_decline_${d.id}', Icons.cancel_outlined, tr('דחה', 'Decline'), colorError,
                        () => _decide(context, d, false))),
                      if (((d.data()['phone'] as String?) ?? '').isNotEmpty) ...[
                        const SizedBox(width: spaceXs),
                        Expanded(child: adminActionButton('fixed_call_${d.id}', Icons.call, tr('התקשר', 'Call'), textSecondary,
                          () => openExternalLink(context, Uri(scheme: 'tel', path: d.data()['phone'] as String)))),
                      ],
                    ]),
                  ]),
                ),
              ),
          ]);
        },
      ),
      const SizedBox(height: spaceLg),
      appSectionTitle(tr('השעות הקבועות', 'FIXED SLOTS')),
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('recurring_blocks').where('stadiumId', isEqualTo: id).snapshots(),
        builder: (ctx, snap) {
          if (!snap.hasData) return appLoading();
          final fixed = snap.data!.docs.where((d) => (d.data()['active'] ?? true) == true && nextFixedDates(d.data(), count: 1).isNotEmpty).toList()
            ..sort((a, b) {
              final c = ((a.data()['dayOfWeek'] as int?) ?? 0).compareTo((b.data()['dayOfWeek'] as int?) ?? 0);
              return c != 0 ? c : ((a.data()['time'] as String?) ?? '').compareTo((b.data()['time'] as String?) ?? '');
            });
          if (fixed.isEmpty) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: spaceMd),
              child: Text(tr('עוד אין שעות קבועות', 'No fixed slots yet'), textAlign: TextAlign.center, style: TextStyle(color: textSecondary)),
            );
          }
          return AdaptiveGrid(children: [
            for (final d in fixed)
              Container(
                margin: const EdgeInsets.only(bottom: spaceXs),
                padding: const EdgeInsets.symmetric(horizontal: spaceSm, vertical: 6),
                decoration: BoxDecoration(color: Colors.purple.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(radiusMd), border: Border.all(color: Colors.purple.withValues(alpha: 0.25))),
                child: Row(children: [
                  Icon(Icons.event_repeat, color: fixedKindColor(d.data()['kind'] as String?), size: 20),
                  const SizedBox(width: spaceXs),
                  Expanded(child: Text('${fixedKindLabel(d.data()['kind'] as String?)} · ${d.data()['reason'] ?? ''}\n${fixedDaysLabel(d.data())} · \u200E${fixedTimeLabel(d.data())}${untilLine(d.data())}${freedLine(d.data())}',
                    style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w700, height: 1.4))),
                  Semantics(identifier: 'fixed_skip_open_${d.id}', container: true, button: true, child: TextButton(
                    onPressed: () => showFixedSkipDialog(context, d.id, d.data()),
                    child: Text(tr('פנה תאריך', 'Free a date'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
                  )),
                  TextButton(
                    onPressed: () => _cancelFixed(context, d.id, '${fixedDaysLabel(d.data())} · ${fixedTimeLabel(d.data())}'),
                    child: Text(tr('בטל', 'Cancel'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w800)),
                  ),
                ]),
              ),
          ]);
        },
      ),
    ]);
  }
}
