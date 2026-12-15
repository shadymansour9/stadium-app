import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/booking_logic.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../home/match_room.dart';

/// Home reminder: the player's next game, today or tomorrow.
/// "Starts in 2:14:05", ticking every second; days when it's further off,
/// "Playing now" during the game.
class GameCountdown extends StatefulWidget {
  final DateTime start;
  final int durationMinutes;
  final bool big;
  const GameCountdown({super.key, required this.start, this.durationMinutes = 60, this.big = false});
  @override State<GameCountdown> createState() => _GameCountdownState();
}

class _GameCountdownState extends State<GameCountdown> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) { if (mounted) setState(() {}); });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final left = widget.start.difference(now);
    final end = widget.start.add(Duration(minutes: widget.durationMinutes));
    String two(int n) => n.toString().padLeft(2, '0');
    final String text;
    final Color color;
    if (left.isNegative) {
      if (now.isBefore(end)) {
        text = tr('המשחק התחיל', 'Playing now');
        color = accentGreen;
      } else {
        return const SizedBox.shrink();
      }
    } else if (left.inHours >= 24) {
      // Calendar days: a game on Thursday seen on Monday is "in 3 days".
      final days = DateTime(widget.start.year, widget.start.month, widget.start.day)
          .difference(DateTime(now.year, now.month, now.day)).inDays;
      text = days == 1 ? tr('בעוד יום', 'In 1 day') : tr('בעוד $days ימים', 'In $days days');
      color = textSecondary;
    } else {
      // A left-to-right mark keeps "2:14:05" in order inside Hebrew text.
      final clock = '‎${left.inHours}:${two(left.inMinutes % 60)}:${two(left.inSeconds % 60)}';
      text = tr('מתחיל בעוד $clock', 'Starts in $clock');
      color = left.inMinutes < 60 ? colorWarning : accentGreen;
    }
    return Semantics(
      identifier: 'game_countdown',
      container: true,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: widget.big ? 12 : 8, vertical: widget.big ? 6 : 3),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.timer_outlined, size: widget.big ? 18 : 14, color: color),
          const SizedBox(width: 4),
          Text(text, style: TextStyle(color: color, fontSize: widget.big ? 16 : 12, fontWeight: FontWeight.w900,
            fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
      ),
    );
  }
}

class NextGameCard extends StatelessWidget {
  const NextGameCard({super.key});

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.isAnonymous) return const SizedBox.shrink();
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('bookings').where('userId', isEqualTo: user.uid).snapshots(),
      builder: (ctx, snap) {
        final now = DateTime.now();
        final until = DateTime(now.year, now.month, now.day + 2);
        Map<String, dynamic>? next;
        DateTime? nextStart;
        String? nextId;
        for (final d in snap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) {
          final s = bookingStart(d.data());
          if (s == null || s.isBefore(now) || !s.isBefore(until)) continue;
          if (nextStart == null || s.isBefore(nextStart)) {
            next = d.data();
            nextId = d.id;
            nextStart = s;
          }
        }
        if (next == null || nextStart == null) return const SizedBox.shrink();
        final isToday = nextStart.day == now.day && nextStart.month == now.month;
        final hhmm = '${nextStart.hour.toString().padLeft(2, '0')}:${nextStart.minute.toString().padLeft(2, '0')}';
        return Padding(
          padding: const EdgeInsets.only(top: spaceMd),
          child: Semantics(
            identifier: 'next_game_card',
            button: true,
            container: true,
            child: Material(
              color: accentGreen.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(radiusLg),
              child: InkWell(
                onTap: () => navigateTo(context, MatchRoomScreen(bookingId: nextId!)),
                borderRadius: BorderRadius.circular(radiusLg),
                child: Padding(
                  padding: const EdgeInsets.all(spaceSm),
                  child: Row(children: [
                    Icon(Icons.alarm, color: accentGreen, size: 28),
                    const SizedBox(width: spaceSm),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(isToday ? tr('יש לך משחק היום ב-$hhmm', 'You have a game today at $hhmm')
                                   : tr('יש לך משחק מחר ב-$hhmm', 'You have a game tomorrow at $hhmm'),
                        style: TextStyle(color: textPrimary, fontSize: 15, fontWeight: FontWeight.w900)),
                      const SizedBox(height: 2),
                      Text((next['stadiumName'] as String?) ?? '', style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      GameCountdown(start: nextStart, durationMinutes: (next['durationMinutes'] as int?) ?? 60, big: true),
                    ])),
                    Icon(isHebrew ? Icons.chevron_left : Icons.chevron_right, color: accentGreen),
                  ]),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
