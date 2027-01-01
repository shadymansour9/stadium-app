import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart' show bookingNotWithCourt;
import '../services/errors.dart';
import '../services/lang.dart';
import 'booking_widgets.dart' show notBookedBadge;
import 'design/design.dart';

/// Picks the dates a fixed slot is free once (court admin or the player it
/// belongs to). A date someone already booked can't be taken back.
Future<void> showFixedSkipDialog(BuildContext context, String blockId, Map<String, dynamic> block) async {
  final dates = nextFixedDates(block);
  // Nobody can book there: skipping a date only stops its reminders.
  final notWithCourt = bookingNotWithCourt(block);
  final before = fixedSkipDates(block).toSet();
  final chosen = await showDialog<Set<String>>(context: context, builder: (dctx) {
    final sel = {...before};
    return StatefulBuilder(builder: (dctx, setD) => AlertDialog(
      title: Text(notWithCourt ? tr('לא משחקים? לדלג על תאריך', 'Not playing? Skip a date')
          : tr('לא מגיעים? לפנות את השעה', 'Not coming? Free the slot')),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(notWithCourt
            ? tr('בתאריך שתסמן לא תקבל תזכורת. את המגרש עצמו מבטלים מול המגרש.',
                'No reminder on the dates you mark. Cancel the court itself with the court.')
            : tr('בתאריך שתסמן, השעות \u200E${fixedTimeLabel(block)}\u200F יהיו פנויות וכל אחד יוכל להזמין. בשבוע שאחרי הן חוזרות להיות קבועות.',
            'On the dates you mark, ${fixedTimeLabel(block)} is free for anyone to book. The week after, it is fixed again.'),
          style: uiText.label),
        const SizedBox(height: AppSpace.s16),
        Wrap(spacing: AppSpace.s8, children: [
          for (final d in dates)
            AppChip(
              label: '${hebrewWeekday(d.weekday, isHebrew)} ${d.day}/${d.month}',
              icon: sel.contains(fixedDateKey(d)) ? Icons.check_rounded : null,
              selected: sel.contains(fixedDateKey(d)),
              semanticsId: 'fixed_skip_${d.day}_${d.month}',
              onTap: () => setD(() => sel.contains(fixedDateKey(d)) ? sel.remove(fixedDateKey(d)) : sel.add(fixedDateKey(d))),
            ),
        ]),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dctx), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
        Semantics(identifier: 'fixed_skip_save', container: true, button: true, child: ElevatedButton(
          onPressed: () => Navigator.pop(dctx, sel),
          child: Text(tr('שמור', 'Save')),
        )),
      ],
    ));
  });
  if (chosen == null) return;
  // Only upcoming dates are kept, so old ones don't pile up.
  final upcoming = nextFixedDates(block, count: 26).map(fixedDateKey).toSet();
  final keep = chosen.where(upcoming.contains).toSet();
  try {
    final takenBack = before.difference(keep).where(upcoming.contains).toList();
    if (takenBack.isNotEmpty) {
      final booked = await FirebaseFirestore.instance.collection('booking_slots')
          .where('stadiumId', isEqualTo: block['stadiumId']).get();
      final range = fixedRange(block);
      final clash = takenBack.where((dk) => booked.docs.any((b) => b.data()['date'] == dk
          && range != null && labelOverlaps(b.data()['time'] as String?, range))).toList();
      if (clash.isNotEmpty) {
        keep.addAll(clash);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(tr('ב-${clash.join(', ')} מישהו כבר הזמין את השעה, אז היא נשארת פנויה', 'Someone already booked ${clash.join(', ')}, so it stays free')),
            backgroundColor: colorWarning,
          ));
        }
        return saveSkips(context, blockId, keep, quiet: true);
      }
    }
    await saveSkips(context, blockId, keep);
  } catch (e) {
    if (context.mounted) showAppError(context, e);
  }
}

/// On My bookings: the player's own weekly fixed slots, with "not coming"
/// to free a date for others.
class MyFixedSlotsCard extends StatelessWidget {
  const MyFixedSlotsCard({super.key});

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return const SizedBox.shrink();
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('recurring_blocks').where('userId', isEqualTo: uid).snapshots(),
      builder: (ctx, snap) {
        final mine = (snap.data?.docs ?? const []).where((d) =>
            (d.data()['active'] ?? true) == true && nextFixedDates(d.data(), count: 1).isNotEmpty).toList();
        if (mine.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final d in mine) _slot(context, d.id, d.data())]);
      },
    );
  }

  Widget _slot(BuildContext context, String id, Map<String, dynamic> b) {
    final next = nextFixedDates(b, count: 1).first;
    final notBooked = notBookedBadge(b);
    final freed = fixedSkipDates(b).toSet();
    final upcomingFreed = nextFixedDates(b, count: 26).map(fixedDateKey).where(freed.contains).toList();
    final nextFree = freed.contains(fixedDateKey(next));
    final c = context.colors;
    final t = context.text;
    return Padding(padding: const EdgeInsetsDirectional.only(bottom: AppSpace.item), child: StadiumCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        StatusBadge(label: tr('השעה הקבועה שלך', 'Your fixed slot'), tone: StatusTone.info, icon: Icons.event_repeat_rounded),
        const SizedBox(height: AppSpace.s8),
        Text((b['stadiumName'] as String?) ?? '', style: t.bodyStrong),
        Text('${fixedDaysLabel(b)} · \u200E${fixedTimeLabel(b)}', style: t.label.tabular),
        Text(nextFree
              ? notBooked != null ? tr('ב-${fixedDateKey(next)} לא משחקים', 'Not playing on ${fixedDateKey(next)}') : tr('ב-${fixedDateKey(next)} פינית את השעה לאחרים', 'On ${fixedDateKey(next)} you freed it for others')
              : tr('הבא: ${hebrewWeekday(next.weekday, isHebrew)} ${fixedDateKey(next)}', 'Next: ${hebrewWeekday(next.weekday, isHebrew)} ${fixedDateKey(next)}'),
          style: t.label.copyWith(color: nextFree ? c.warning : c.textPrimary)),
        if (upcomingFreed.isNotEmpty && !(upcomingFreed.length == 1 && nextFree))
          Text(notBooked != null ? tr('לא משחקים: ${upcomingFreed.join(', ')}', 'Not playing: ${upcomingFreed.join(', ')}')
              : tr('פנוי לאחרים: ${upcomingFreed.join(', ')}', 'Free for others: ${upcomingFreed.join(', ')}'), style: t.label),
        if (notBooked != null) ...[const SizedBox(height: AppSpace.s8), notBooked],
        const SizedBox(height: AppSpace.s12),
        CompactButton(label: notBooked != null ? tr('לא משחקים? לדלג על תאריך', 'Not playing? Skip a date')
            : tr('לא מגיעים? לפנות תאריך', 'Not coming? Free a date'), icon: Icons.event_busy_outlined,
          semanticsId: 'my_fixed_skip_$id', onPressed: () => showFixedSkipDialog(context, id, b)),
      ]),
    ));
  }
}
