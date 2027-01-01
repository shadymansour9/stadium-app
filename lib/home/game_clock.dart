import 'dart:async';
import 'package:flutter/material.dart';
import 'attendance.dart';
import '../services/booking_logic.dart' show bookingStart;

/// Redraws [builder] when the game starts and when it ends, so a room that is
/// open then moves on by itself (the RSVP goes, the MVP vote comes), and when
/// the phone comes back to the app (its timers sleep with the screen off).
class GameClock extends StatefulWidget {
  final Map<String, dynamic> booking;
  final Widget Function(BuildContext context, DateTime now) builder;
  /// Tests replace it.
  final DateTime Function() clock;
  const GameClock({super.key, required this.booking, required this.builder, this.clock = DateTime.now});
  @override
  State<GameClock> createState() => _GameClockState();
}

class _GameClockState extends State<GameClock> with WidgetsBindingObserver {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _wait();
  }

  @override
  void didUpdateWidget(GameClock old) {
    super.didUpdateWidget(old);
    _wait();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _tick();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  void _tick() {
    if (!mounted) return;
    setState(() {});
    _wait();
  }

  void _wait() {
    _timer?.cancel();
    final now = widget.clock();
    final next = [bookingStart(widget.booking), bookingEnd(widget.booking)]
        .whereType<DateTime>().where((t) => !t.isBefore(now)).fold<DateTime?>(null, (a, t) => a == null || t.isBefore(a) ? t : a);
    if (next == null) return;
    // Just past the moment; a far one in steps (a browser's timer can't wait weeks).
    final left = next.difference(now) + const Duration(milliseconds: 500);
    _timer = Timer(left > const Duration(hours: 1) ? const Duration(hours: 1) : left, _tick);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, widget.clock());
}
