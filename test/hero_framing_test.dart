// Home hero (DESIGN.md 8): how tall the band is, where the kick sits in it,
// the shades over the video, and the next-game card on the first screen.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/home/attendance.dart';
import 'package:stadium_app/home/hero_video_band.dart';
import 'package:stadium_app/home/home_widgets.dart';
import 'package:stadium_app/home/next_game.dart';
import 'package:stadium_app/services/lang.dart';
import 'package:stadium_app/widgets/design/design.dart';

/// Where a point of the picture (fractions of its width and height) lands in
/// a band of [box], with the band's own alignment.
Offset landsAt(Size box, Offset point, [TextDirection dir = TextDirection.rtl]) {
  final a = heroAlignmentFor(box, dir);
  final h = math.max(box.width / kHeroAspect, box.height), w = h * kHeroAspect;
  return Offset((box.width - w) * (a.x + 1) / 2 + point.dx * w, (box.height - h) * (a.y + 1) / 2 + point.dy * h);
}

/// The ball in the opening frames and the runner, as fractions of the picture.
const ball = Rect.fromLTRB(0.50, 0.565, 0.67, 0.855);
const runnerX = 0.39;

const iPhone14 = Size(390, 844), iPhone15 = Size(393, 852);
const notch14 = EdgeInsets.only(top: 47, bottom: 34), notch15 = EdgeInsets.only(top: 59, bottom: 34);

/// Home as the app shows it: the band, the next-game card, the bottom bar.
Future<void> home(WidgetTester tester, Size size, {EdgeInsets pad = EdgeInsets.zero, bool light = false,
    bool hebrew = true}) async {
  isHebrew = hebrew;
  addTearDown(() => isHebrew = true);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final start = DateTime(2026, 12, 18, 20);
  await tester.pumpWidget(MaterialApp(
    theme: light ? AppTheme.light() : AppTheme.dark(),
    home: MediaQuery(
      // No video in tests: the poster, as on reduced motion.
      data: MediaQueryData(size: size, padding: pad, viewPadding: pad, disableAnimations: true),
      child: Directionality(textDirection: hebrew ? TextDirection.rtl : TextDirection.ltr, child: Scaffold(
        bottomNavigationBar: AppBottomNav(current: 0, onSelect: (_) {}, items: const [
          AppNavItem(0, 'nav_home', Icons.home_outlined, 'בית'),
          AppNavItem(1, 'nav_bookings', Icons.calendar_month_outlined, 'ההזמנות שלי'),
          AppNavItem(3, 'nav_join', Icons.group_add_outlined, 'הצטרף'),
          AppNavItem(4, 'nav_profile', Icons.person_outline_rounded, 'פרופיל'),
        ]),
        body: HomeLayout(
          header: HomeHeader(actions: [HeaderButton(icon: Icons.menu_rounded, tooltip: 'menu', onTap: () {})]),
          greeting: hebrew ? 'ערב טוב, יוסי' : 'Good evening, Yossi',
          line: hebrew ? 'יש לך משחק השבוע' : 'You have a game this week',
          cards: [NextGameView(
            game: NextGame('g1', {'stadiumName': 'ארנה צפון'}, start),
            attendance: GameAttendance(coming: List.generate(12, (i) => 'P$i'), max: 14, mine: null),
            now: DateTime(2026, 12, 16, 19),
            onAnswer: (_) async => true,
            onOpenRoom: () {},
          )],
          venuesTitle: 'מגרשים קרובים',
        ),
      )),
    ),
  ));
  await tester.pump();
}

/// The gradients painted over the video, by key.
Set<String> shades(WidgetTester tester) => {
  for (final w in tester.widgetList<DecoratedBox>(find.descendant(of: find.byType(HeroVideoBand), matching: find.byType(DecoratedBox))))
    if ((w.decoration as BoxDecoration?)?.gradient != null) (w.key as ValueKey<String>?)?.value ?? 'unnamed',
};

void main() {
  group('height', () {
    test('an upright phone: 40% of the screen, 300 to 420', () {
      expect(heroHeightFor(390, 844), moreOrLessEquals(337.6)); // iPhone 14
      expect(heroHeightFor(393, 852), moreOrLessEquals(340.8)); // iPhone 15
      expect(heroHeightFor(430, 932), moreOrLessEquals(372.8)); // Pro Max
      expect(heroHeightFor(375, 667), kHeroPhoneMin); // iPhone SE: 267 would be too small
      expect(heroHeightFor(360, 640), kHeroPhoneMin);
      expect(heroHeightFor(500, 1200), kHeroPhoneMax); // a tall narrow window
    });

    test('tablets, desktop and phones on their side: as before, 236 to 260', () {
      for (final s in const [Size(834, 1194), Size(1194, 834), Size(1024, 1366), Size(1280, 900), Size(1920, 1080),
          Size(667, 375), Size(852, 393)]) {
        expect(heroHeightFor(s.width, s.height), kHeroMaxHeight, reason: '$s');
      }
      expect(heroHeightFor(kHeroPhoneWidth, 1000), lessThanOrEqualTo(kHeroMaxHeight));
    });
  });

  group('framing on the kick', () {
    for (final s in const [Size(375, 667), iPhone14, iPhone15, Size(430, 932)]) {
      test('upright phone $s: the whole height, the ball and the runner in view, off the text side', () {
        final box = Size(s.width, heroHeightFor(s.width, s.height));
        // Nothing cut off top or bottom.
        expect(heroAlignmentFor(box).y, 0);
        for (final dir in TextDirection.values) {
          final ballLeft = landsAt(box, ball.topLeft, dir).dx, ballRight = landsAt(box, ball.bottomRight, dir).dx;
          expect(ballLeft, greaterThan(0), reason: '$dir');
          expect(ballRight, lessThan(box.width), reason: '$dir');
          expect(landsAt(box, const Offset(runnerX, 0.5), dir).dx, greaterThan(20), reason: '$dir');
          // The kick a little off the middle, away from the greeting.
          final kick = landsAt(box, kHeroAction, dir).dx;
          if (dir == TextDirection.rtl) {
            expect(kick, lessThan(box.width / 2));
          } else {
            expect(kick, greaterThan(box.width / 2));
          }
        }
      });
    }

    for (final w in const [667.0, 834.0, 852.0, 1024.0, 1194.0, 1280.0, 1366.0, 1440.0]) {
      test('wide band $w: the whole width, the whole ball in view', () {
        final box = Size(w, heroHeightFor(w, 900));
        final a = heroAlignmentFor(box);
        expect(a.x, 0);
        final top = landsAt(box, ball.topLeft).dy, bottom = landsAt(box, ball.bottomRight).dy;
        expect(top, greaterThanOrEqualTo(0));
        expect(bottom, lessThanOrEqualTo(box.height));
        // Its middle above the dark-mode fade.
        expect((top + bottom) / 2, lessThan(box.height * kHeroFadeFrom));
        // In the middle, up and down, unless the picture ends first.
        if (a.y.abs() < 1) expect(landsAt(box, kHeroAction).dy, moreOrLessEquals(box.height / 2, epsilon: 1));
      });
    }

    test('a band wider than the ball can fit still keeps the ball in the middle', () {
      const box = Size(2560, kHeroMaxHeight);
      expect(landsAt(box, kHeroAction).dy, moreOrLessEquals(box.height / 2, epsilon: 1));
    });

    test('an empty band does not break', () {
      expect(heroAlignmentFor(Size.zero), Alignment.center);
    });
  });

  group('shades over the video', () {
    for (final light in [false, true]) {
      testWidgets('only behind the text${light ? ', light' : ''}: the video itself is clear', (tester) async {
        await home(tester, iPhone14, light: light);
        expect(tester.takeException(), isNull);
        // Two ovals (the logo and name, the greeting); in dark mode a short
        // fade at the bottom. Nothing over the whole band.
        expect(shades(tester), light ? {'hero_scrim'} : {'hero_scrim', 'hero_fade'});
        expect(find.byKey(const Key('hero_scrim')), findsNWidgets(2));
        if (!light) {
          final fade = tester.widget<DecoratedBox>(find.byKey(const Key('hero_fade')));
          expect(((fade.decoration as BoxDecoration).gradient as LinearGradient).stops?.first, kHeroFadeFrom);
          expect(kHeroFadeFrom, greaterThanOrEqualTo(0.8));
        }
      });
    }

    testWidgets('the ovals sit behind the greeting and the name', (tester) async {
      await home(tester, iPhone14, pad: notch14);
      final greeting = tester.getRect(find.text('ערב טוב, יוסי')), line = tester.getRect(find.text('יש לך משחק השבוע'));
      final name = tester.getRect(find.text('STADIUM'));
      final scrims = find.byKey(const Key('hero_scrim'));
      final logoScrim = tester.getRect(scrims.first), textScrim = tester.getRect(scrims.last);
      expect(textScrim.inflate(-1).contains(greeting.topLeft) && textScrim.contains(greeting.bottomRight), isTrue);
      expect(textScrim.contains(line.topLeft) && textScrim.contains(line.bottomRight), isTrue);
      expect(logoScrim.contains(name.topLeft) && logoScrim.contains(name.bottomRight), isTrue);
      // Only around the text: the greeting's shade ends well above the
      // band's bottom and leaves most of its width clear.
      final band = tester.getRect(find.byType(HeroVideoBand));
      expect(textScrim.bottom, lessThan(band.bottom - 60));
      // The text is white on the video, the line a little dimmer.
      expect(tester.widget<Text>(find.text('ערב טוב, יוסי')).style?.color, AppColors.dark.textPrimary);
      expect(tester.widget<Text>(find.text('יש לך משחק השבוע')).style?.color, kHeroSubtitle);
    });

    testWidgets('on desktop the greeting\'s shade stays clear of the ball', (tester) async {
      await home(tester, const Size(1280, 900));
      final band = tester.getRect(find.byType(HeroVideoBand));
      final textScrim = tester.getRect(find.byKey(const Key('hero_scrim')).last);
      // RTL: the text is on the right, the ball just right of the middle.
      expect(textScrim.left, greaterThan(landsAt(band.size, ball.bottomRight).dx));
    });

    testWidgets('a shade behind the status bar only where there is one', (tester) async {
      await home(tester, iPhone14, pad: notch14);
      expect(shades(tester), contains('hero_bar_shade'));
      expect(tester.getRect(find.byKey(const Key('hero_bar_shade'))).height, notch14.top + kHeroBarShadeExtra);
      await home(tester, const Size(1280, 900));
      expect(shades(tester), isNot(contains('hero_bar_shade')));
    });
  });

  group('the next-game card on the first screen', () {
    for (final (name, size, pad) in [('iPhone 14', iPhone14, notch14), ('iPhone 15', iPhone15, notch15)]) {
      for (final light in [false, true]) {
        testWidgets('$name${light ? ', light' : ''}: the card and its time show without scrolling', (tester) async {
          await home(tester, size, pad: pad, light: light);
          expect(tester.takeException(), isNull);
          final band = tester.getRect(find.byType(HeroVideoBand));
          expect(band.height, moreOrLessEquals(size.height * kHeroPhoneShare));
          final nav = tester.getRect(find.byType(AppBottomNav));
          final card = tester.getRect(find.byType(NextGameView));
          expect(card.top, greaterThanOrEqualTo(band.bottom));
          // Its label, the big time and the date are all above the bar.
          expect(tester.getRect(find.text('20:00')).bottom, lessThan(nav.top));
          expect(card.top, lessThan(nav.top - 200));
        });
      }
    }

    testWidgets('iPhone SE: the card still starts on the first screen', (tester) async {
      await home(tester, const Size(375, 667), pad: const EdgeInsets.only(top: 20));
      final nav = tester.getRect(find.byType(AppBottomNav));
      expect(tester.getRect(find.byType(HeroVideoBand)).height, kHeroPhoneMin);
      expect(tester.getRect(find.text('20:00')).bottom, lessThan(nav.top));
    });

    testWidgets('English on a phone: the same', (tester) async {
      await home(tester, iPhone14, pad: notch14, hebrew: false);
      expect(tester.takeException(), isNull);
      expect(tester.getRect(find.text('20:00')).bottom, lessThan(tester.getRect(find.byType(AppBottomNav)).top));
    });
  });
}
