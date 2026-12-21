// Booking (DESIGN.md 8): what a player sees on each time, the day strip,
// the sticky bar and the page layout, in both themes and RTL.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/services/lang.dart';
import 'package:stadium_app/widgets/booking_widgets.dart';
import 'package:stadium_app/widgets/design/design.dart';

Widget app(Widget child, {bool light = false, Size size = const Size(390, 844)}) => MaterialApp(
  theme: light ? AppTheme.light() : AppTheme.dark(),
  home: MediaQuery(
    data: MediaQueryData(size: size),
    child: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: child)),
  ),
);

void main() {
  tearDown(() => isHebrew = true);

  test('a time is free, picked, taken or yours', () {
    expect(slotStateFor(status: 'available', selected: false, mine: false), SlotState.free);
    expect(slotStateFor(status: 'available', selected: true, mine: false), SlotState.selected);
    // Why it's taken is the admin's business: all "booked".
    for (final s in ['booked', 'blocked', 'training', 'fixed']) {
      expect(slotStateFor(status: s, selected: false, mine: false), SlotState.booked);
    }
    // Your own booking shows as yours, also on a court with open booking.
    expect(slotStateFor(status: 'booked', selected: false, mine: true), SlotState.mine);
    expect(slotStateFor(status: 'available', selected: false, mine: true), SlotState.mine);
    expect(slotRange({'start': '20:00', 'end': '21:30'}), '20:00–21:30');
  });

  testWidgets('day strip: seven days fill a phone, the picked one is lime', (tester) async {
    final days = List.generate(14, (i) => DateTime(2026, 12, 16 + i));
    final picked = <int>[];
    await tester.pumpWidget(app(Padding(padding: const EdgeInsets.all(20),
      child: DateStrip(days: days, selected: 2, onSelect: picked.add))));
    // Seven whole tiles in 350px; RTL: the first day at the right.
    expect(find.text('16'), findsOneWidget);
    expect(find.text('22'), findsOneWidget);
    // The seventh tile ends inside the padding: nothing cut off.
    final seventh = tester.getRect(find.ancestor(of: find.text('22'), matching: find.byType(AnimatedContainer)));
    expect(seventh.left, greaterThanOrEqualTo(20 - 0.5));
    expect(tester.getCenter(find.text('16')).dx, greaterThan(tester.getCenter(find.text('22')).dx));
    expect(find.text("ד'"), findsWidgets); // Wednesday 16.12.2026
    final tile = tester.widget<AnimatedContainer>(find.ancestor(of: find.text('18'), matching: find.byType(AnimatedContainer)));
    expect((tile.decoration as BoxDecoration).color, AppColors.dark.accent);
    await tester.tap(find.text('19'));
    expect(picked, [3]);
  });

  testWidgets('book bar: waits for a time, then books', (tester) async {
    var booked = 0;
    await tester.pumpWidget(app(Align(alignment: Alignment.bottomCenter,
      child: BookBar(price: '₪350', range: null, onBook: () => booked++))));
    expect(find.text('₪350'), findsOneWidget);
    expect(find.text('בחר שעה'), findsOneWidget);
    await tester.tap(find.text('המשך להזמנה'));
    expect(booked, 0);

    await tester.pumpWidget(app(Align(alignment: Alignment.bottomCenter,
      child: BookBar(price: '₪350', range: '20:00–21:30', onBook: () => booked++))));
    expect(find.text('20:00–21:30'), findsOneWidget);
    await tester.tap(find.text('המשך להזמנה'));
    expect(booked, 1);
    // RTL: the button at the start (right), the price at the end (left).
    expect(tester.getCenter(find.byType(PrimaryButton)).dx, greaterThan(tester.getCenter(find.text('₪350')).dx));
  });

  for (final (light, size, cols) in [(false, const Size(390, 844), 3), (true, const Size(390, 844), 3), (true, const Size(1280, 900), 4)]) {
    testWidgets('booking page ${light ? 'light' : 'dark'} at ${size.width.toInt()}: $cols slot columns, legend',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const times = ['11:00', '12:30', '14:00', '15:30', '17:00', '18:30', '20:00', '21:30', '23:00'];
      await tester.pumpWidget(app(BookingLayout(
        cover: const MiniPitch(),
        name: 'ארנה צפון',
        place: 'חיפה · כדורגל · חניה',
        dateStrip: DateStrip(days: List.generate(14, (i) => DateTime(2026, 12, 16 + i)), selected: 0, onSelect: (_) {}),
        minutesLabel: "משחק של 90 דק'",
        slots: [
          for (var i = 0; i < times.length; i++)
            SlotPill(time: times[i], state: i == 6 ? SlotState.selected : i == 7 ? SlotState.mine : i.isEven ? SlotState.booked : SlotState.free),
        ],
      ), light: light, size: size));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('שעות פנויות'), findsOneWidget);
      expect(find.text("משחק של 90 דק'"), findsOneWidget);
      expect(find.byType(SlotLegend), findsOneWidget);
      expect(find.text('שלך'), findsOneWidget);
      final xs = {for (final e in find.byType(SlotPill).evaluate()) tester.getCenter(find.byWidget(e.widget)).dx.round()};
      expect(xs.length, cols);
      // The cover is 16:9 on a phone, capped on wide screens.
      final cover = tester.getSize(find.byType(MiniPitch));
      if (size.width < 600) {
        expect(cover.width / cover.height, moreOrLessEquals(16 / 9, epsilon: 0.01));
      } else {
        expect(cover.height, BookingLayout.maxCoverHeight);
      }
    });
  }

  testWidgets('English: left to right, the same pieces', (tester) async {
    isHebrew = false;
    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: Scaffold(body: Column(children: [
      DateStrip(days: List.generate(7, (i) => DateTime(2026, 12, 16 + i)), selected: 0, onSelect: (_) {}),
      const SlotLegend(),
    ]))));
    expect(find.text('Wed'), findsOneWidget);
    expect(find.text('Your booking'), findsOneWidget);
    expect(tester.getCenter(find.text('16')).dx, lessThan(tester.getCenter(find.text('22')).dx));
  });
}
