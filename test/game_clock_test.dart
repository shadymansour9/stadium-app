import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stadium_app/home/attendance.dart';
import 'package:stadium_app/home/game_clock.dart';

/// The room is open while the game ends: it must move on by itself.
void main() {
  // Tonight's shape: 22:00 - 00:00, over after midnight.
  final booking = <String, dynamic>{
    'date': '1/1', 'time': '22:00 - 00:00', 'durationMinutes': 120, 'createdAt': '2027-01-01T15:23:19.886126',
  };
  late DateTime now;
  late int builds;

  Widget clock([Map<String, dynamic>? b]) => Directionality(textDirection: TextDirection.rtl, child: GameClock(
    booking: b ?? booking, clock: () => now,
    builder: (_, at) {
      builds++;
      return Text(bookingOver(b ?? booking, at) ? 'over' : 'playing');
    }));

  Future<void> pass(WidgetTester tester, Duration d) async {
    now = now.add(d);
    await tester.pump(d);
    await tester.pump();
  }

  setUp(() => builds = 0);

  test('the end: by the length, two hours without one, null when unreadable', () {
    expect(bookingEnd(booking), DateTime(2027, 1, 2));
    expect(bookingEnd({...booking, 'durationMinutes': null}), DateTime(2027, 1, 2));
    expect(bookingEnd({...booking, 'durationMinutes': 90}), DateTime(2027, 1, 1, 23, 30));
    expect(bookingEnd({'date': '1/1', 'time': '?'}), isNull);
  });

  testWidgets('switches when the game ends, with nobody touching it', (tester) async {
    now = DateTime(2027, 1, 1, 23, 59);
    await tester.pumpWidget(clock());
    expect(find.text('playing'), findsOneWidget);
    await pass(tester, const Duration(seconds: 59));
    expect(find.text('playing'), findsOneWidget);
    await pass(tester, const Duration(seconds: 2));
    expect(find.text('over'), findsOneWidget);
    // Nothing left to wait for.
    final n = builds;
    await pass(tester, const Duration(hours: 5));
    expect(builds, n);
  });

  testWidgets('opened days before: still switches', (tester) async {
    now = DateTime(2026, 12, 30, 12);
    await tester.pumpWidget(clock());
    for (var i = 0; i < 60; i++) {
      await pass(tester, const Duration(hours: 1));
    }
    expect(now, DateTime(2027, 1, 2));
    await pass(tester, const Duration(seconds: 1));
    expect(find.text('over'), findsOneWidget);
  });

  testWidgets('the phone slept through the end: switches on coming back', (tester) async {
    now = DateTime(2027, 1, 1, 23, 50);
    await tester.pumpWidget(clock());
    now = DateTime(2027, 1, 2, 0, 20); // no timer ran
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('over'), findsOneWidget);
  });

  testWidgets('a time that cannot be read waits for nothing', (tester) async {
    now = DateTime(2027, 1, 1);
    await tester.pumpWidget(clock({'date': '', 'time': ''}));
    expect(find.text('playing'), findsOneWidget);
  });
}
