// The app on an iPad (DESIGN.md 5 and 6), upright and on its side: pages stay
// in a centered column, the bottom tabs stay together, dialogs and messages
// don't stretch, and the iPad settings Apple checks at upload.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/home/attendance.dart';
import 'package:stadium_app/home/hero_video_band.dart';
import 'package:stadium_app/home/home_widgets.dart';
import 'package:stadium_app/home/next_game.dart';
import 'package:stadium_app/services/lang.dart';
import 'package:stadium_app/widgets/adaptive_grid.dart';
import 'package:stadium_app/widgets/design/design.dart';

const iPads = {
  'iPad Pro 11" upright': Size(834, 1194),
  'iPad Pro 11" sideways': Size(1194, 834),
  'iPad Pro 12.9" upright': Size(1024, 1366),
  'iPad Pro 12.9" sideways': Size(1366, 1024),
};
const phonesSideways = {'iPhone SE': Size(667, 375), 'iPhone 15': Size(852, 393)};

const navItems = [
  AppNavItem(0, 'nav_0', Icons.home_outlined, 'בית'),
  AppNavItem(1, 'nav_1', Icons.calendar_month_outlined, 'ההזמנות שלי'),
  AppNavItem(2, 'nav_2', Icons.group_add_outlined, 'הצטרף'),
  AppNavItem(3, 'nav_3', Icons.school_outlined, 'בית ספר'),
  AppNavItem(4, 'nav_4', Icons.person_outline_rounded, 'פרופיל'),
];

/// [screen] in the app's own theme set-up (main.dart), in a window of [size].
Future<void> show(WidgetTester tester, Size size, Widget screen, {bool light = false, EdgeInsets notch = EdgeInsets.zero}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: light ? AppTheme.light() : AppTheme.dark(),
    builder: (context, child) => MediaQuery(
      // No video in tests: the poster, as on reduced motion.
      data: MediaQuery.of(context).copyWith(disableAnimations: true, padding: notch, viewPadding: notch),
      child: Directionality(
        textDirection: isHebrew ? TextDirection.rtl : TextDirection.ltr,
        child: Theme(data: AppTheme.forWidth(Theme.of(context), size.width), child: child!),
      ),
    ),
    home: screen,
  ));
  await tester.pump();
}

void expectCentered(Rect r, Size size, double width) {
  expect(r.width, moreOrLessEquals(width, epsilon: 0.5));
  expect(r.left, moreOrLessEquals(size.width - r.right, epsilon: 0.5));
}

Widget home({required int cards}) {
  final start = DateTime.now().add(const Duration(days: 2));
  final game = NextGameView(
    game: NextGame('g', const {'stadiumName': 'ארנה צפון'}, start),
    attendance: attendanceOf({
      'playerIds': ['me', 'a'], 'roster': {'me': 'יוסי', 'a': 'אבי'}, 'attending': {'a': 'yes'}, 'maxPlayers': 14,
    }, 'me'),
    now: DateTime.now(),
    onAnswer: (_) async => true,
    onOpenRoom: () {},
  );
  return Scaffold(
    body: HomeLayout(
      header: const Text('STADIUM'),
      greeting: 'ערב טוב, יוסי',
      line: 'יש לך משחק השבוע',
      cards: [game, for (var i = 1; i < cards; i++) StadiumCard(semanticsId: 'card_$i', child: const Text('כרטיס'))],
      venuesTitle: 'מגרשים קרובים',
      venues: [
        for (var i = 0; i < 5; i++)
          VenueTile(id: '$i', name: 'ארנה צפון עם שם ארוך מאוד', place: 'חיפה · 2 מגרשים', price: 200, priceFrom: true, share: 15, onTap: () {}),
      ],
    ),
    bottomNavigationBar: AppBottomNav(items: navItems, current: 0, onSelect: (_) {}),
  );
}

void main() {
  tearDown(() => isHebrew = true);

  group('how wide a page is', () {
    test('a phone uses all of it, a tablet keeps a margin, a computer stops at 1100', () {
      expect(AppSize.columnFor(390, AppSize.wide), 390);
      expect(AppSize.columnFor(720, AppSize.wide), 720);
      expect(AppSize.columnFor(834, AppSize.wide), 720);
      expect(AppSize.columnFor(1024, AppSize.wide), closeTo(880.6, 0.1));
      expect(AppSize.columnFor(1194, AppSize.wide), closeTo(1026.8, 0.1));
      expect(AppSize.columnFor(1366, AppSize.wide), 1100);
      expect(AppSize.columnFor(2560, AppSize.wide), 1100);
    });

    test('inner screens and forms keep their own width', () {
      expect(AppSize.columnFor(390), 390);
      expect(AppSize.columnFor(834), 720);
      expect(AppSize.columnFor(1366), 720);
      expect(AppSize.columnFor(1366, 440), 440);
      expect(AppSize.columnFor(400, 440), 400);
    });

    test('a wider window never makes the page narrower', () {
      for (var w = 320.0; w < 2000; w++) {
        expect(AppSize.columnFor(w + 1, AppSize.wide), greaterThanOrEqualTo(AppSize.columnFor(w, AppSize.wide)));
      }
    });
  });

  for (final MapEntry(key: name, value: size) in iPads.entries) {
    group(name, () {
      final page = AppSize.columnFor(size.width, AppSize.wide);

      for (final light in [false, true]) {
        for (final hebrew in [true, false]) {
          testWidgets('Home, ${light ? 'light' : 'dark'}, ${hebrew ? 'Hebrew' : 'English'}', (tester) async {
            isHebrew = hebrew;
            await show(tester, size, home(cards: 2), light: light);
            expect(tester.takeException(), isNull);
            // The video runs from edge to edge, 260 high; the page doesn't.
            final hero = tester.getRect(find.byType(HeroVideoBand));
            expect(hero.width, size.width);
            expect(hero.height, kHeroMaxHeight);
            final cards = find.byType(AdaptiveGrid);
            expectCentered(tester.getRect(cards.first), size, page - AppSpace.screen * 2);
            // Side by side they are equally tall.
            final a = tester.getRect(find.byType(StadiumCard).at(0)), b = tester.getRect(find.byType(StadiumCard).at(1));
            if (a.top == b.top) expect(a.height, b.height);
            expect(a.top == b.top, page > 860);
          });
        }
      }

      testWidgets('a lone card: its buttons do not stretch with it', (tester) async {
        await show(tester, size, home(cards: 1));
        expect(tester.takeException(), isNull);
        expect(tester.getSize(find.byType(PrimaryButton)).width, lessThanOrEqualTo(ButtonWidth.pair / 2));
      });

      testWidgets('the bottom tabs stay together in the middle', (tester) async {
        int? tapped;
        await show(tester, size, Scaffold(bottomNavigationBar: AppBottomNav(items: navItems, current: 0, onSelect: (i) => tapped = i)));
        expect(tester.getSize(find.byType(AppBottomNav)).width, size.width);
        final tabs = find.descendant(of: find.byType(AppBottomNav), matching: find.byType(InkWell));
        final all = [for (var i = 0; i < 5; i++) tester.getRect(tabs.at(i))].reduce((a, b) => a.expandToInclude(b));
        expectCentered(all, size, AppSize.column);
        await tester.tap(tabs.at(4));
        expect(tapped, 4);
      });

      for (final max in [AppSize.column, AppSize.wide]) {
        testWidgets('a page of $max: the bar, the page and the button below share its edges', (tester) async {
          await show(tester, size, Scaffold(
            appBar: AppTopBar(title: 'קבוצות', maxWidth: max, showBack: true),
            body: PageList(maxWidth: max, children: const [SizedBox(key: Key('row'), height: 40, width: double.infinity)]),
            bottomNavigationBar: AppBottomBar(maxWidth: max, child: const SizedBox(key: Key('action'), height: 40, width: double.infinity)),
          ));
          final row = tester.getRect(find.byKey(const Key('row')));
          expectCentered(row, size, AppSize.columnFor(size.width, max) - AppSpace.screen * 2);
          final action = tester.getRect(find.byKey(const Key('action')));
          expect(action.left, moreOrLessEquals(row.left, epsilon: 0.5));
          expect(action.right, moreOrLessEquals(row.right, epsilon: 0.5));
          // The button's 44 circle sits on the page's start edge.
          final back = tester.getRect(find.byType(CircleIconButton));
          expect(back.center.dx + 22, moreOrLessEquals(row.right, epsilon: 0.5));
        });
      }

      testWidgets('dialogs, sheets and messages stop in the middle', (tester) async {
        final long = 'טקסט ארוך מאוד ' * 30;
        await show(tester, size, Scaffold(body: Builder(builder: (context) => Column(children: [
          TextButton(onPressed: () => showDialog<void>(context: context, builder: (_) => AlertDialog(title: const Text('כותרת'), content: Text(long))), child: const Text('dialog')),
          TextButton(onPressed: () => showAppSheet<void>(context, title: 'גיליון', builder: (_) => Text(long)), child: const Text('sheet')),
          TextButton(onPressed: () => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(long))), child: const Text('message')),
        ]))));
        Rect surface(Type t) => tester.getRect(find.descendant(of: find.byType(t), matching: find.byType(Material)).first);

        await tester.tap(find.text('dialog'));
        await tester.pumpAndSettle();
        expectCentered(surface(AlertDialog), size, AppSize.dialog);
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();

        await tester.tap(find.text('sheet'));
        await tester.pumpAndSettle();
        expectCentered(surface(BottomSheet), size, 640);
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();

        await tester.tap(find.text('message'));
        await tester.pumpAndSettle();
        expectCentered(surface(SnackBar), size, AppSize.dialog);
      });
    });
  }

  for (final MapEntry(key: name, value: size) in phonesSideways.entries) {
    testWidgets('$name on its side: nothing under the notch, the bar lines up', (tester) async {
      final notch = size.width > 800 ? const EdgeInsets.fromLTRB(59, 0, 59, 21) : EdgeInsets.zero;
      await show(tester, size, Scaffold(
        appBar: const AppTopBar(title: 'קבוצות', maxWidth: AppSize.wide, showBack: true),
        body: const PageList(maxWidth: AppSize.wide, children: [SizedBox(key: Key('row'), height: 40, width: double.infinity)]),
        bottomNavigationBar: AppBottomNav(items: navItems, current: 0, onSelect: (_) {}),
      ), notch: notch);
      expect(tester.takeException(), isNull);
      final row = tester.getRect(find.byKey(const Key('row')));
      expect(row.left, greaterThanOrEqualTo(notch.left));
      final back = tester.getRect(find.byType(CircleIconButton));
      expect(back.center.dx + 22, moreOrLessEquals(row.right, epsilon: 0.5));

      await show(tester, size, home(cards: 2), notch: notch);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a phone upright is as before: dialogs and messages use its width', (tester) async {
    late BuildContext inside;
    await show(tester, const Size(390, 844), Builder(builder: (c) { inside = c; return const Scaffold(); }));
    expect(Theme.of(inside).dialogTheme.insetPadding, isNull);
    expect(Theme.of(inside).snackBarTheme.width, isNull);
  });

  test('the iPad settings the App Store checks', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    // iPad apps share the screen with others, so all four ways up are needed.
    final iPad = RegExp(r'UISupportedInterfaceOrientations~ipad</key>\s*<array>([\s\S]*?)</array>').firstMatch(plist)![1]!;
    for (final o in ['Portrait', 'PortraitUpsideDown', 'LandscapeLeft', 'LandscapeRight']) {
      expect(iPad, contains('<string>UIInterfaceOrientation$o</string>'));
    }
    expect(plist, contains('<key>UILaunchStoryboardName</key>'));
    expect(plist, isNot(contains('UIRequiresFullScreen')));
    final families = RegExp(r'TARGETED_DEVICE_FAMILY = ([^;]*);')
        .allMatches(File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync()).map((m) => m[1]).toSet();
    expect(families, {'"1,2"'});
  });
}
