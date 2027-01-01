// Home (DESIGN.md 8): picking the next game, the words around it, the
// RSVP states of the next-game card, the guest card and the venue tile.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/home/attendance.dart';
import 'package:stadium_app/home/hero_video_band.dart';
import 'package:stadium_app/games/organize_game_screen.dart' show OrganizeGameCard;
import 'package:stadium_app/home/home_widgets.dart';
import 'package:stadium_app/home/next_game.dart';
import 'package:stadium_app/services/lang.dart';
import 'package:stadium_app/widgets/design/design.dart';

/// A booking doc starting at [t] (the app's 'd/m' + 'HH:MM - HH:MM').
Map<String, dynamic> bookingAt(DateTime t, [Map<String, dynamic> more = const {}]) => {
  'date': '${t.day}/${t.month}',
  'time': '${hhmm(t)} - ${hhmm(t.add(const Duration(hours: 1)))}',
  'stadiumName': 'ארנה צפון',
  ...more,
};

Widget app(Widget child, {bool light = false}) => MaterialApp(
  theme: light ? AppTheme.light() : AppTheme.dark(),
  home: MediaQuery(
    // No video in tests: the poster, as on reduced motion.
    data: const MediaQueryData(size: Size(390, 844), disableAnimations: true),
    child: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: child)),
  ),
);

void main() {
  tearDown(() => isHebrew = true);

  group('pickNextGame', () {
    final now = DateTime.now();
    DateTime inDays(int d, int hour) => DateTime(now.year, now.month, now.day + d, hour);

    test('the soonest game that has not started, this week', () {
      final g = pickNextGame({
        'later': bookingAt(inDays(3, 20)),
        'sooner': bookingAt(inDays(2, 20)),
        'past': bookingAt(now.subtract(const Duration(hours: 1))),
        'far': bookingAt(inDays(9, 20)),
        'broken': {'date': 'x', 'time': ''},
      }, now);
      expect(g?.id, 'sooner');
      expect(g?.start, inDays(2, 20));
    });

    test('nothing this week: null', () {
      expect(pickNextGame({'far': bookingAt(inDays(9, 20))}, now), isNull);
      expect(pickNextGame({}, now), isNull);
    });

    test('the last day of the week still counts', () {
      expect(pickNextGame({'d7': bookingAt(inDays(7, 20))}, now)?.id, 'd7');
    });
  });

  test('daysUntil counts calendar days', () {
    final monday = DateTime(2026, 12, 14, 23, 30);
    expect(daysUntil(DateTime(2026, 12, 17, 20), monday), 3);
    expect(daysUntil(DateTime(2026, 12, 14, 23, 45), monday), 0);
    expect(daysUntil(DateTime(2026, 12, 15, 0, 30), monday), 1);
  });

  test('when, greeting and missing, in Hebrew and English', () {
    expect(whenLabel(0), 'היום');
    expect(whenLabel(1), 'מחר');
    expect(whenLabel(2), 'בעוד 2 ימים');
    expect(homeGreeting(7, 'יוסי'), 'בוקר טוב, יוסי');
    expect(homeGreeting(13, 'יוסי'), 'צהריים טובים, יוסי');
    expect(homeGreeting(19, 'יוסי'), 'ערב טוב, יוסי');
    expect(homeGreeting(23, ''), 'לילה טוב');
    expect(homeGreeting(3, ' '), 'לילה טוב');
    expect(missingLabel(0), 'המשחק מלא');
    expect(missingLabel(1), 'חסר עוד שחקן אחד');
    expect(missingLabel(2), 'חסרים עוד 2 שחקנים');
    expect(gameDayLabel(DateTime(2026, 12, 17)), "יום ה' · 17.12");
    isHebrew = false;
    expect(whenLabel(3), 'in 3 days');
    expect(homeGreeting(19, 'Dana'), 'Good evening, Dana');
    expect(missingLabel(2), '2 more players needed');
  });

  group('attendanceOf', () {
    final b = {
      'playerIds': ['me', 'a', 'b', 'c'],
      'roster': {'me': 'Yossi', 'a': 'Avi', 'b': 'Ben', 'c': 'Chen'},
      'attending': {'a': 'yes', 'b': 'no', 'c': 'yes'},
      'maxPlayers': 14,
    };

    test('who is coming, the most players and my answer', () {
      final a = attendanceOf(b, 'me');
      expect(a.coming, ['Avi', 'Chen']);
      expect(a.max, 14);
      expect(a.missing, 12);
      expect(a.mine, isNull);
      expect(attendanceOf(b, 'a').mine, kAttendYes);
      expect(attendanceOf(b, 'b').mine, kAttendNo);
    });

    test('an unknown answer counts as not answered', () {
      expect(attendanceOf({...b, 'attending': {'me': 'perhaps'}}, 'me').mine, isNull);
    });

    test('"maybe" is an answer, but not a coming player', () {
      final a = attendanceOf({...b, 'attending': {'me': 'maybe'}}, 'me');
      expect(a.mine, kAttendMaybe);
      expect(a.coming, isEmpty);
    });

    test('no number on the booking: the sport default', () {
      expect(attendanceOf({'playerIds': ['me']}, 'me').max, 15);
    });
  });

  group('NextGameView', () {
    final start = DateTime(2026, 12, 18, 20);
    final game = NextGame('g1', bookingAt(start), start);

    Future<List<String>> pump(WidgetTester tester, String? mine, {bool light = false}) async {
      final answers = <String>[];
      await tester.pumpWidget(app(SingleChildScrollView(child: NextGameView(
        game: game,
        attendance: GameAttendance(coming: List.generate(12, (i) => 'P$i'), max: 14, mine: mine),
        now: DateTime(2026, 12, 16, 19),
        onAnswer: (v) async { answers.add(v); return true; },
        onOpenRoom: () => answers.add('room'),
      )), light: light));
      return answers;
    }

    testWidgets('not answered: waiting badge and the two answers', (tester) async {
      final answers = await pump(tester, null);
      expect(find.text('ממתין לאישור שלך'), findsOneWidget);
      expect(find.text('המשחק הבא · בעוד 2 ימים'), findsOneWidget);
      expect(find.text('20:00'), findsOneWidget);
      expect(find.text("יום ו' · 18.12 · ארנה צפון"), findsOneWidget);
      expect(find.text('חסרים עוד 2 שחקנים'), findsOneWidget);
      expect(find.text('אתה מגיע למשחק?'), findsOneWidget);
      await tester.tap(find.text('מגיע'));
      await tester.pump();
      expect(answers, [kAttendYes]);
    });

    testWidgets('coming: accent badge, match room and change', (tester) async {
      final answers = await pump(tester, kAttendYes);
      expect(find.text('אישרת הגעה'), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      expect(find.text('אתה מגיע למשחק?'), findsNothing);
      await tester.tap(find.text('לחדר המשחק'));
      expect(answers, ['room']);
      await tester.tap(find.text('שינוי'));
      await tester.pump();
      expect(find.text('אתה מגיע למשחק?'), findsOneWidget);
      await tester.tap(find.text('לא מגיע').last);
      await tester.pump();
      expect(answers, ['room', kAttendNo]);
      // Saved: back to the room button.
      expect(find.text('לחדר המשחק'), findsOneWidget);
    });

    testWidgets('maybe: a warning badge, and Home keeps asking', (tester) async {
      final answers = await pump(tester, kAttendMaybe);
      expect(find.text('ענית אולי'), findsOneWidget);
      expect(find.text('אתה מגיע למשחק?'), findsOneWidget);
      await tester.tap(find.text('מגיע'));
      await tester.pump();
      expect(answers, [kAttendYes]);
    });

    testWidgets('not coming: danger badge', (tester) async {
      await pump(tester, kAttendNo, light: true);
      expect(find.text('לא מגיע'), findsOneWidget);
      final badge = tester.widget<Text>(find.descendant(of: find.byType(StatusBadge), matching: find.byType(Text)));
      expect(badge.style?.color, AppColors.light.danger);
      expect(find.text('לחדר המשחק'), findsOneWidget);
    });

    testWidgets('a failed save keeps the answers on screen', (tester) async {
      await tester.pumpWidget(app(SingleChildScrollView(child: NextGameView(
        game: game,
        attendance: const GameAttendance(coming: [], max: 14, mine: null),
        now: DateTime(2026, 12, 16, 19),
        onAnswer: (v) async => false,
        onOpenRoom: () {},
      ))));
      await tester.tap(find.text('מגיע'));
      await tester.pump();
      expect(find.text('אתה מגיע למשחק?'), findsOneWidget);
    });
  });

  testWidgets('guest card: one way in, no RSVP', (tester) async {
    var taps = 0;
    await tester.pumpWidget(app(GuestCard(onSignIn: () => taps++)));
    expect(find.text('אתה גולש כאורח'), findsOneWidget);
    expect(find.text('מגיע'), findsNothing);
    await tester.tap(find.text('כניסה / הרשמה'));
    expect(taps, 1);
  });

  testWidgets('venue tile: price, share and the drawn pitch without a photo', (tester) async {
    var taps = 0;
    await tester.pumpWidget(app(Padding(padding: const EdgeInsets.all(20), child: VenueTile(
      id: 'v1', name: 'ארנה צפון', place: 'חיפה · 2 מגרשים', price: 350, share: 24, onTap: () => taps++))));
    expect(find.text('₪350'), findsOneWidget);
    expect(find.text('כ-₪24 לשחקן'), findsOneWidget);
    expect(find.byType(MiniPitch), findsOneWidget);
    // RTL: the picture at the start (right), the price at the end (left).
    expect(tester.getCenter(find.byType(MiniPitch)).dx, greaterThan(tester.getCenter(find.text('₪350')).dx));
    await tester.tap(find.text('ארנה צפון'));
    expect(taps, 1);
  });

  testWidgets('header: logo at the start, the buttons at the very end, also wide', (tester) async {
    await tester.pumpWidget(app(SizedBox(width: 1000, child: HomeHeader(actions: [
      HeaderButton(icon: Icons.menu_rounded, tooltip: 'menu', onTap: () {}),
    ]))));
    final width = tester.getSize(find.byType(HomeHeader)).width;
    expect(width, greaterThan(700));
    // RTL: the end is the left edge; the wordmark sits next to the logo.
    expect(tester.getTopLeft(find.byType(HeaderButton)).dx, 0);
    expect(tester.getTopRight(find.text('STADIUM')).dx, greaterThan(width - 60));
  });

  test('hero height: 40% of an upright phone, never above 260 wider', () {
    expect(heroHeightFor(390, 844), moreOrLessEquals(337.6));
    expect(heroHeightFor(1440, 900), kHeroMaxHeight);
  });

  for (final wide in [false, true]) {
    testWidgets('the hero stays dark in light mode${wide ? ', wide' : ''}', (tester) async {
      final size = wide ? const Size(1280, 900) : const Size(390, 844);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light(),
        home: MediaQuery(
          data: MediaQueryData(size: size, disableAnimations: true),
          child: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: HomeLayout(
            header: const HomeHeader(),
            greeting: 'ערב טוב, יוסי',
            line: 'מארגנים משחק עם החברים',
            cards: [OrganizeGameCard(onOrganize: () {})],
            venuesTitle: 'מגרשים קרובים',
          ))),
        ),
      ));
      await tester.pump();
      // White text on the dark video, also in light mode.
      expect(tester.widget<Text>(find.text('ערב טוב, יוסי')).style?.color, AppColors.dark.textPrimary);
      expect(tester.widget<Text>(find.text('STADIUM')).style?.color, AppColors.dark.textPrimary);
      // A dark band with rounded bottom corners that ends above the card.
      final clip = tester.widget<ClipRRect>(find.descendant(of: find.byType(HeroVideoBand), matching: find.byType(ClipRRect)).first);
      expect(clip.borderRadius, const BorderRadius.vertical(bottom: Radius.circular(AppRadius.lg)));
      final band = tester.getRect(find.byType(HeroVideoBand));
      expect(band.height, heroHeightFor(size.width, size.height));
      expect(tester.getTopLeft(find.byType(OrganizeGameCard)).dy, greaterThan(band.bottom));
      // The hero text lines up with the content column (RTL: right edges).
      expect(tester.getTopRight(find.text('ערב טוב, יוסי')).dx,
        moreOrLessEquals(tester.getTopRight(find.byType(OrganizeGameCard)).dx, epsilon: 0.5));
      // One short line, clear of the middle of the video.
      expect(tester.getSize(find.text('מארגנים משחק עם החברים')).height, lessThan(30));
    });
  }

  for (final light in [false, true]) {
    testWidgets('home layout on a phone, ${light ? 'light' : 'dark'}: poster, cards, venues', (tester) async {
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(app(HomeLayout(
        header: const HomeHeader(),
        greeting: homeGreeting(19, 'יוסי'),
        line: 'יש לך משחק השבוע',
        cards: [GuestCard(onSignIn: () {})],
        filters: const Wrap(children: [AppChip(label: 'כדורגל', selected: true), AppChip(label: 'פאדל')]),
        venuesTitle: 'מגרשים קרובים',
        onSeeAll: () {},
        venues: [
          for (var i = 0; i < 3; i++) VenueTile(id: 'v$i', name: 'מגרש $i', place: 'חיפה', price: 300, onTap: () {}),
        ],
      ), light: light));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(HeroVideoBand), findsOneWidget);
      expect(find.byType(Image), findsWidgets); // the poster (no video on reduced motion)
      expect(find.text('ערב טוב, יוסי'), findsOneWidget);
      expect(find.text('הכל'), findsOneWidget);
      // The guest card starts below the band, on solid bg.
      expect(tester.getTopLeft(find.byType(GuestCard)).dy, greaterThanOrEqualTo(tester.getRect(find.byType(HeroVideoBand)).bottom));
    });
  }
}
