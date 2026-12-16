import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../home/attendance.dart';
import '../home/home_widgets.dart';
import '../home/match_room.dart';
import '../home/next_game.dart';
import 'design/design.dart';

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

/// The signed-in player's next game this week, booked or joined (the same
/// two queries as My bookings). [builder] gets null while loading is
/// [loading], and null after it when there's no game.
class NextGameFeed extends StatefulWidget {
  final String uid;
  final Widget Function(BuildContext context, NextGame? game, bool loading) builder;
  const NextGameFeed({super.key, required this.uid, required this.builder});

  @override
  State<NextGameFeed> createState() => _NextGameFeedState();
}

class _NextGameFeedState extends State<NextGameFeed> {
  late Stream<QuerySnapshot<Map<String, dynamic>>> _own;
  late Stream<QuerySnapshot<Map<String, dynamic>>> _joined;

  void _listen() {
    final bookings = FirebaseFirestore.instance.collection('bookings');
    _own = bookings.where('userId', isEqualTo: widget.uid).snapshots();
    _joined = bookings.where('playerIds', arrayContains: widget.uid).snapshots();
  }

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(NextGameFeed old) {
    super.didUpdateWidget(old);
    if (old.uid != widget.uid) _listen();
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: _own,
    builder: (context, own) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _joined,
      builder: (context, joined) {
        final loading = (!own.hasData && !own.hasError) || (!joined.hasData && !joined.hasError);
        if (loading) return widget.builder(context, null, true);
        final docs = <String, Map<String, dynamic>>{
          for (final d in [...?own.data?.docs, ...?joined.data?.docs]) d.id: d.data(),
        };
        return widget.builder(context, pickNextGame(docs, DateTime.now()), false);
      },
    ),
  );
}

/// Home's card for [game]: a skeleton while loading, "find a court" when
/// there's no game, else the game with the RSVP.
Widget nextGameCard(BuildContext context, {required String uid, required NextGame? game, required bool loading,
    required VoidCallback onFind}) {
  if (loading) return const Skeleton.card(height: 236);
  if (game == null) return NoGameCard(onFind: onFind);
  return NextGameView(
    key: ValueKey(game.id),
    game: game,
    attendance: attendanceOf(game.booking, uid),
    now: DateTime.now(),
    onAnswer: (value) async {
      try {
        await setAttendance(game.id, uid, value);
        return true;
      } catch (e) {
        if (context.mounted) showAppError(context, e);
        return false;
      }
    },
    onOpenRoom: () => navigateTo(context, MatchRoomScreen(bookingId: game.id)),
  );
}
