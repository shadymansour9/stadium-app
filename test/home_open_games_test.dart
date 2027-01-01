// Home's "ארגן משחק" card, the open games card, and the small row for none, under the cards across the whole column
// (in the two-column grid it would leave an empty half).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stadium_app/games/discover_screen.dart' show OpenGamesHomeCard;
import 'package:stadium_app/games/organize_game_screen.dart' show OrganizeGameCard;
import 'package:stadium_app/home/home_widgets.dart';
import 'package:stadium_app/services/lang.dart';
import 'package:stadium_app/widgets/design/design.dart';

Finder byId(String id) => find.bySemanticsIdentifier(id);

void main() {
  tearDown(() => isHebrew = true);

  group('organize a game', () {
    Future<int> card(WidgetTester tester, {bool main = true}) async {
      var taps = 0;
      await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: Directionality(textDirection: TextDirection.rtl,
        child: Scaffold(body: ListView(children: [OrganizeGameCard(onOrganize: () => taps++, main: main)])))));
      await tester.tap(byId('home_organize'));
      return taps;
    }

    testWidgets('the lime button; quieter under a game coming up', (tester) async {
      expect(await card(tester), 1);
      expect(find.byType(PrimaryButton), findsOneWidget);
      expect(await card(tester, main: false), 1);
      expect(find.byType(PrimaryButton), findsNothing);
      expect(find.byType(SecondaryButton), findsOneWidget);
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
            line: 'מארגנים משחק עם החברים',
            // A taller card beside it, like the next game with the RSVP.
            cards: [StadiumCard(semanticsId: 'tall', child: const SizedBox(height: 320)), card],
            venuesTitle: 'מגרשים קרובים',
          ))),
        ),
      ));
      await tester.pump();
    }

    testWidgets('the organize card fits beside another card, its button at the bottom', (tester) async {
      await wide(tester, OrganizeGameCard(onOrganize: () {}));
      expect(tester.takeException(), isNull);
      final card = tester.getRect(byId('organize_game_card')), tall = tester.getRect(byId('tall'));
      expect(card.height, moreOrLessEquals(tall.height, epsilon: 0.5));
      expect(tester.getBottomLeft(byId('home_organize')).dy, moreOrLessEquals(card.bottom - AppSpace.card - 1, epsilon: 1));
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
            line: 'מארגנים משחק עם החברים',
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
