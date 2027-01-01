import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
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
  const GameCountdown({super.key, required this.start, this.durationMinutes = 60});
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
    final StatusTone tone;
    if (left.isNegative) {
      if (now.isBefore(end)) {
        text = tr('המשחק התחיל', 'Playing now');
        tone = StatusTone.accent;
      } else {
        return const SizedBox.shrink();
      }
    } else if (left.inHours >= 24) {
      // Calendar days: a game on Thursday seen on Monday is "in 3 days".
      final days = DateTime(widget.start.year, widget.start.month, widget.start.day)
          .difference(DateTime(now.year, now.month, now.day)).inDays;
      text = days == 1 ? tr('בעוד יום', 'In 1 day') : tr('בעוד $days ימים', 'In $days days');
      tone = StatusTone.neutral;
    } else {
      // A left-to-right mark keeps "2:14:05" in order inside Hebrew text.
      final clock = '‎${left.inHours}:${two(left.inMinutes % 60)}:${two(left.inSeconds % 60)}';
      text = tr('מתחיל בעוד $clock', 'Starts in $clock');
      tone = left.inMinutes < 60 ? StatusTone.warning : StatusTone.accent;
    }
    return Semantics(
      identifier: 'game_countdown',
      container: true,
      child: StatusBadge(label: text, tone: tone, icon: Icons.timer_outlined),
    );
  }
}

/// Booking id -> booking.
typedef BookingDocs = Map<String, Map<String, dynamic>>;

/// The player's bookings, live: the ones they booked (the organizer) and the
/// ones they joined, the same two queries as My bookings. A null event means
/// nothing from the server yet (an empty local copy), so not "no bookings".
List<Stream<BookingDocs?>> myBookingLists(String uid) {
  final bookings = FirebaseFirestore.instance.collection('bookings');
  Stream<BookingDocs?> live(Query<Map<String, dynamic>> q) {
    var known = false; // once it is, empty means the last game was cancelled
    return q.snapshots(includeMetadataChanges: true).map((s) {
      known = known || s.docs.isNotEmpty || !s.metadata.isFromCache;
      return known ? {for (final d in s.docs) d.id: d.data()} : null;
    });
  }
  return [
    live(bookings.where('userId', isEqualTo: uid)),
    live(bookings.where('playerIds', arrayContains: uid)),
  ];
}

class _BookingList {
  StreamSubscription<BookingDocs?>? sub;
  BookingDocs? docs;
  bool failed = false;
}

/// The signed-in player's next game this week, booked or joined. A live list
/// that fails is over for good, so the feed opens it again: by itself a few
/// times, when Home is back on screen, and on [NextGameFeed.builder]'s retry.
class NextGameFeed extends StatefulWidget {
  final String uid;
  final Widget Function(BuildContext context, NextGameState next, VoidCallback retry) builder;
  /// Where the lists come from; tests pass their own.
  final List<Stream<BookingDocs?>> Function(String uid) lists;
  const NextGameFeed({super.key, required this.uid, required this.builder, this.lists = myBookingLists});

  @override
  State<NextGameFeed> createState() => _NextGameFeedState();
}

class _NextGameFeedState extends State<NextGameFeed> with WidgetsBindingObserver {
  static const _retryAfter = [2, 5, 15, 30, 60]; // seconds
  /// The first quick retry happens behind the skeleton.
  static const _quietTries = 1;
  /// No answer at all by now (offline): say so. My bookings waits as long.
  static const _patience = Duration(seconds: 20);

  List<_BookingList> _lists = [];
  int _tries = 0;
  bool _late = false;
  Timer? _retryTimer;
  Timer? _lateTimer;
  bool _active = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void didUpdateWidget(NextGameFeed old) {
    super.didUpdateWidget(old);
    if (old.uid != widget.uid) _start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Home is covered by another tab or screen: TickerMode is off.
    final active = TickerMode.of(context);
    if (active && !_active) _reopen();
    _active = active;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Also picks again: a game that started meanwhile isn't the next one.
    if (state == AppLifecycleState.resumed) setState(_reopen);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  void _stop() {
    _retryTimer?.cancel();
    _lateTimer?.cancel();
    for (final l in _lists) { l.sub?.cancel(); }
  }

  void _start() {
    _stop();
    _tries = 0;
    final streams = widget.lists(widget.uid);
    _lists = [for (final _ in streams) _BookingList()];
    for (var i = 0; i < streams.length; i++) { _open(_lists[i], streams[i]); }
    _wait();
  }

  void _wait() {
    _late = false;
    _lateTimer?.cancel();
    _lateTimer = Timer(_patience, () { if (mounted) setState(() => _late = true); });
  }

  void _open(_BookingList list, Stream<BookingDocs?> stream) {
    list.sub?.cancel();
    list.sub = stream.listen((docs) {
      if (docs == null || !mounted) return;
      setState(() {
        list.docs = docs;
        list.failed = false;
        if (!_lists.any((l) => l.failed)) _tries = 0;
      });
    }, onError: (Object e) {
      if (kDebugMode) debugPrint('Next game: a bookings list failed (try ${_tries + 1}): $e');
      if (!mounted) return;
      setState(() => list.failed = true);
      if (_tries < _retryAfter.length && !(_retryTimer?.isActive ?? false)) {
        _retryTimer = Timer(Duration(seconds: _retryAfter[_tries++]), _openMissing);
      }
    });
  }

  /// Opens the lists that failed or never answered; the others stay as they are.
  void _openMissing() {
    if (!mounted) return;
    _retryTimer?.cancel();
    final streams = widget.lists(widget.uid);
    for (var i = 0; i < _lists.length; i++) {
      if (_lists[i].failed || _lists[i].docs == null) _open(_lists[i], streams[i]);
    }
  }

  /// A fresh round of tries, only when something is missing.
  void _reopen() {
    if (!_lists.any((l) => l.failed) && !_late) return;
    _tries = 0;
    _wait();
    _openMissing();
  }

  NextGameState _state() {
    // A list that isn't here yet may hold a sooner game, so wait for it.
    if (_lists.any((l) => l.docs == null && !l.failed) && !_late) return const NextGameState.loading();
    final game = pickNextGame({for (final l in _lists) ...?l.docs}, DateTime.now());
    if (game != null) return NextGameState.found(game);
    if (!_lists.any((l) => l.docs == null || l.failed)) return const NextGameState.none();
    return _tries <= _quietTries && !_late ? const NextGameState.loading() : const NextGameState.failed();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _state(), () => setState(_reopen));
}

/// Home's card for [next]: a skeleton while loading, "try again" when the
/// games didn't load, "find a court" / "find a game" when there's no game,
/// else the game with the RSVP.
Widget nextGameCard(BuildContext context, {required String uid, required NextGameState next,
    required VoidCallback onFind, required VoidCallback onFindGame, required VoidCallback onRetry, VoidCallback? onOrganize}) {
  if (next.loading) return const Skeleton.card(height: 236);
  if (next.failed) return GamesFailedCard(onRetry: onRetry);
  final game = next.game;
  if (game == null) return NoGameCard(onFind: onFind, onFindGame: onFindGame, onOrganize: onOrganize);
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
