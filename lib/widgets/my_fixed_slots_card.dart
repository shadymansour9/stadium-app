import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../services/booking_logic.dart';
import '../services/errors.dart';
import '../services/lang.dart';

/// Picks the dates a fixed slot is free once (court admin or the player it
/// belongs to). A date someone already booked can't be taken back.
Future<void> showFixedSkipDialog(BuildContext context, String blockId, Map<String, dynamic> block) async {
  final dates = nextFixedDates(block);
  final before = fixedSkipDates(block).toSet();
  final chosen = await showDialog<Set<String>>(context: context, builder: (dctx) {
    final sel = {...before};
    return StatefulBuilder(builder: (dctx, setD) => AlertDialog(
      backgroundColor: cardColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(tr('לא מגיעים? לפנות את השעה', 'Not coming? Free the slot'),
        style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('בתאריך שתסמן, השעות \u200E${fixedTimeLabel(block)}\u200F יהיו פנויות וכל אחד יוכל להזמין. בשבוע שאחרי הן חוזרות להיות קבועות.',
            'On the dates you mark, ${fixedTimeLabel(block)} is free for anyone to book. The week after, it is fixed again.'),
          style: TextStyle(color: textSecondary, fontSize: 13, height: 1.4)),
        const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final d in dates)
            Semantics(identifier: 'fixed_skip_${d.day}_${d.month}', container: true, button: true, child: FilterChip(
              label: Text('${hebrewWeekday(d.weekday, isHebrew)} ${d.day}/${d.month}'),
              selected: sel.contains(fixedDateKey(d)),
              onSelected: (v) => setD(() => v ? sel.add(fixedDateKey(d)) : sel.remove(fixedDateKey(d))),
              backgroundColor: bgSecondary,
              selectedColor: accentGreen,
              checkmarkColor: onAccent,
              labelStyle: TextStyle(color: sel.contains(fixedDateKey(d)) ? onAccent : textPrimary, fontWeight: FontWeight.w700),
              side: BorderSide(color: sel.contains(fixedDateKey(d)) ? accentGreen : borderColor),
            )),
        ]),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dctx), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
        Semantics(identifier: 'fixed_skip_save', container: true, button: true, child: ElevatedButton(
          onPressed: () => Navigator.pop(dctx, sel),
          style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: onAccent, iconColor: onAccent),
          child: Text(tr('שמור', 'Save'), style: const TextStyle(fontWeight: FontWeight.w900)),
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
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(children: [
            for (final d in mine) _slot(context, d.id, d.data()),
          ]),
        );
      },
    );
  }

  Widget _slot(BuildContext context, String id, Map<String, dynamic> b) {
    final next = nextFixedDates(b, count: 1).first;
    final freed = fixedSkipDates(b).toSet();
    final upcomingFreed = nextFixedDates(b, count: 26).map(fixedDateKey).where(freed.contains).toList();
    final nextFree = freed.contains(fixedDateKey(next));
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.purple.withValues(alpha: 0.4))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.event_repeat, color: Colors.purple, size: 18),
          const SizedBox(width: 6),
          Text(tr('השעה הקבועה שלך', 'YOUR FIXED SLOT'), style: const TextStyle(color: Colors.purple, fontSize: 11, fontWeight: FontWeight.w900)),
        ]),
        const SizedBox(height: 6),
        Text((b['stadiumName'] as String?) ?? '', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, fontSize: 16)),
        const SizedBox(height: 2),
        Text('${fixedDaysLabel(b)} · \u200E${fixedTimeLabel(b)}',
          style: TextStyle(color: textSecondary, fontSize: 13)),
        const SizedBox(height: 4),
        Text(nextFree
              ? tr('ב-${fixedDateKey(next)} פינית את השעה לאחרים', 'On ${fixedDateKey(next)} you freed it for others')
              : tr('הבא: ${hebrewWeekday(next.weekday, isHebrew)} ${fixedDateKey(next)}', 'Next: ${hebrewWeekday(next.weekday, isHebrew)} ${fixedDateKey(next)}'),
          style: TextStyle(color: nextFree ? colorWarning : accentGreen, fontSize: 13, fontWeight: FontWeight.w800)),
        if (upcomingFreed.isNotEmpty && !(upcomingFreed.length == 1 && nextFree))
          Text(tr('פנוי לאחרים: ${upcomingFreed.join(', ')}', 'Free for others: ${upcomingFreed.join(', ')}'),
            style: TextStyle(color: textSecondary, fontSize: 12)),
        const SizedBox(height: 8),
        Semantics(identifier: 'my_fixed_skip_$id', container: true, button: true, child: OutlinedButton.icon(
          onPressed: () => showFixedSkipDialog(context, id, b),
          icon: Icon(Icons.event_busy_outlined, size: 18, color: accentGreen),
          label: Text(tr('לא מגיעים? לפנות תאריך', 'Not coming? Free a date'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
          style: OutlinedButton.styleFrom(side: BorderSide(color: accentGreen.withValues(alpha: 0.5)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
        )),
      ]),
    );
  }
}
