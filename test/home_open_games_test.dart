// Open games from Home: "מצא משחק פתוח" next to "מצא מגרש" on the no-game
// card, and the small row for none, under the cards across the whole column
// (in the two-column grid it would leave an empty half).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stadium_app/games/discover_screen.dart' show OpenGamesHomeCard;
import 'package:stadium_app/home/home_widgets.dart';
import 'package:stadium_app/services/lang.dart';
import 'package:stadium_app/widgets/design/design.dart';

Finder byId(String id) => find.bySemanticsIdentifier(id);
double top(WidgetTester tester, String id) => tester.getTopLeft(byId(id)).dy;

void main() {
  tearDown(() => isHebrew = true);

  group('the no-game card', () {
    Future<List<String>> card(WidgetTester tester, {required double width, double textScale = 1, bool hebrew = true}) async {
      isHebrew = hebrew;
      final taps = <String>[];
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: Directionality(textDirection: hebrew ? TextDirection.rtl : TextDirection.ltr, child: child!),
        ),
        home: Scaffold(body: ListView(children: [
          NoGameCard(onFind: () => taps.add('court'), onFindGame: () => taps.add('game')),
        ])),
      ));
      return taps;
    }

    testWidgets('two ways out: book a court, or find an open game', (tester) async {
      final taps = await card(tester, width: 800);
      expect(find.text('מצא מגרש'), findsOneWidget);
      expect(find.text('מצא משחק פתוח'), findsOneWidget);
      await tester.tap(byId('home_find_court'));
      await tester.tap(byId('home_find_game'));
      expect(taps, ['court', 'game']);
    });

    testWidgets('side by side when the words fit, the main one first', (tester) async {
      await card(tester, width: 800);
      expect(top(tester, 'home_find_game'), top(tester, 'home_find_court'));
      // RTL: the main button on the right.
      expect(tester.getCenter(byId('home_find_court')).dx, greaterThan(tester.getCenter(byId('home_find_game')).dx));
      expect(tester.getSize(byId('home_find_court')), tester.getSize(byId('home_find_game')));
      expect(tester.getSize(byId('home_find_court')).width, lessThanOrEqualTo(ButtonWidth.pair / 2));
    });

    for (final (why, width, scale) in [('a narrow phone', 320.0, 1.0), ('very large text', 800.0, 3.5)]) {
      testWidgets('one under the other on $why, never cut words', (tester) async {
        await card(tester, width: width, textScale: scale);
        expect(top(tester, 'home_find_game'), greaterThan(top(tester, 'home_find_court')));
        expect(tester.getSize(byId('home_find_court')).width, tester.getSize(byId('home_find_game')).width);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('English: the main one on the left', (tester) async {
      await card(tester, width: 800, hebrew: false);
      expect(find.text('Find a court'), findsOneWidget);
      expect(find.text('Find a game'), findsOneWidget);
      expect(top(tester, 'home_find_game'), top(tester, 'home_find_court'));
      expect(tester.getCenter(byId('home_find_court')).dx, lessThan(tester.getCenter(byId('home_find_game')).dx));
    });
  });

  group('two abreast on a wide screen, equally tall', () {
    Future<void> wide(WidgetTester tester, Widget card) async {
      const size = Size(1280, 1400);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.dark(),
        home: MediaQuery(
          data: const MediaQueryData(size: size, disableAnimations: true),
          child: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: HomeLayout(
            header: const HomeHeader(),
            greeting: 'ערב טוב',
            line: 'בוא נמצא לך מגרש',
            // A taller card beside it, like the next game with the RSVP.
            cards: [StadiumCard(semanticsId: 'tall', child: const SizedBox(height: 320)), card],
            venuesTitle: 'מגרשים קרובים',
          ))),
        ),
      ));
      await tester.pump();
    }

    testWidgets('the no-game card fits beside another card, its buttons at the bottom', (tester) async {
      await wide(tester, NoGameCard(onFind: () {}, onFindGame: () {}));
      expect(tester.takeException(), isNull);
      final card = tester.getRect(byId('no_game_card')), tall = tester.getRect(byId('tall'));
      expect(card.height, moreOrLessEquals(tall.height, epsilon: 0.5));
      expect(top(tester, 'home_find_game'), top(tester, 'home_find_court'), reason: 'room for both, side by side');
      expect(tester.getBottomLeft(byId('home_find_court')).dy, moreOrLessEquals(card.bottom - AppSpace.card - 1, epsilon: 1));
    });

    testWidgets('so does the open games card', (tester) async {
      await wide(tester, const OpenGamesHomeCard(count: 3, city: 'Haifa'));
      expect(tester.takeException(), isNull);
      final card = tester.getRect(byId('open_games_home'));
      expect(tester.getBottomLeft(byId('open_games_home_open')).dy, moreOrLessEquals(card.bottom - AppSpace.card - 1, epsilon: 1));
    });
  });

  group('the row under the cards', () {
    Future<void> home(WidgetTester tester, {required double width, required List<Widget> cards}) async {
      final size = Size(width, 1600);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.dark(),
        home: MediaQuery(
          data: MediaQueryData(size: size, disableAnimations: true),
          child: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: HomeLayout(
            header: const HomeHeader(),
            greeting: 'ערב טוב',
            line: 'בוא נמצא לך מגרש',
            cards: cards,
            belowCards: RowGroup(children: [AppRow(title: 'משחקים שמחפשים שחקנים', onTap: () {})]),
            venuesTitle: 'מגרשים קרובים',
          ))),
        ),
      ));
      await tester.pump();
    }

    Widget box(String id) => StadiumCard(semanticsId: id, child: const SizedBox(height: 120));
    Rect rowRect(WidgetTester tester) => tester.getRect(find.byType(RowGroup));

    testWidgets('on a wide screen: as wide as the two cards together, under them', (tester) async {
      await home(tester, width: 1280, cards: [box('a'), box('b')]);
      final a = tester.getRect(byId('a')), b = tester.getRect(byId('b'));
      expect(a.top, b.top, reason: 'the cards sit two abreast');
      final row = rowRect(tester);
      expect(row.left, moreOrLessEquals(b.left, epsilon: 0.5));
      expect(row.right, moreOrLessEquals(a.right, epsilon: 0.5));
      expect(row.top, moreOrLessEquals(a.bottom + AppSpace.item, epsilon: 0.5));
    });

    testWidgets('on a wide screen with one card: still no empty half', (tester) async {
      await home(tester, width: 1280, cards: [box('a')]);
      expect(rowRect(tester).width, moreOrLessEquals(tester.getRect(byId('a')).width, epsilon: 0.5));
    });

    testWidgets('on a phone: under the cards, the same width', (tester) async {
      await home(tester, width: 390, cards: [box('a'), box('b')]);
      final b = tester.getRect(byId('b')), row = rowRect(tester);
      expect(row.top, moreOrLessEquals(b.bottom + AppSpace.item, epsilon: 0.5));
      expect(row.width, moreOrLessEquals(b.width, epsilon: 0.5));
    });
  });
}
