// The player card: what counts as a game, an MVP and coming, and that the
// card fits in both languages, themes and sizes.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/home/match_room.dart';
import 'package:stadium_app/home/player_card.dart';
import 'package:stadium_app/home/player_stats.dart';
import 'package:stadium_app/screens/match_preview_screen.dart';
import 'package:stadium_app/services/catalog.dart';
import 'package:stadium_app/services/lang.dart';
import 'package:stadium_app/widgets/design/design.dart';

const _names = {'me': 'יוסי', 'ali': 'עלי', 'dan': 'דן', 'rami': 'רמי', 'omer': 'עומר'};

PlayedGame game(int day, List<String> players, {Map<String, String> answers = const {}, String booker = 'me', bool noShow = false,
    String venue = 'מגרש מרכזי', String sport = kSportFootball, List<String>? mvps = const [], Map<String, String> names = _names}) =>
  PlayedGame({
    'date': '$day/11', 'time': '20:00 - 21:30', 'createdAt': '2026-11-01T10:00:00', 'durationMinutes': 90,
    'userId': booker, 'playerIds': players, 'players': [for (final p in players) names[p]!],
    'roster': {for (final p in players) p: names[p]!}, 'attending': answers, 'stadiumName': venue, 'sport': sport,
    if (noShow) 'noShow': true,
  }, mvps: mvps);

Future<void> pump(WidgetTester tester, Widget child, {bool light = false, bool hebrew = true, double width = 390}) async {
  isHebrew = hebrew;
  tester.view.physicalSize = Size(width, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() => isHebrew = true);
  await tester.pumpWidget(MaterialApp(
    theme: light ? AppTheme.light() : AppTheme.dark(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: true),
      child: Directionality(textDirection: hebrew ? TextDirection.rtl : TextDirection.ltr, child: child!)),
    home: Scaffold(body: PageList(children: [child])),
  ));
  await tester.pump();
}

void main() {
  group('counting', () {
    test('no games yet', () {
      final s = playerStats('me', const []);
      expect((s.games, s.mvp, s.attendance, s.venue, s.teammates.length), (0, 0, null, null, 0));
    });

    test('a game counts unless they said no or the court marked a no-show', () {
      final s = playerStats('me', [
        game(1, ['me', 'ali'], answers: {'me': 'yes'}),
        game(2, ['me', 'ali']), // never answered: older games have no answers
        game(3, ['me', 'ali'], answers: {'me': 'maybe'}),
        game(4, ['me', 'ali'], answers: {'me': 'no'}),
        game(5, ['me', 'ali'], answers: {'me': 'yes'}, noShow: true),
        game(6, ['ali', 'dan']), // not in it
      ]);
      expect(s.games, 3);
      expect(s.teammates.first, ('עלי', 3));
    });

    test('attendance: came out of the games they said yes to, no-shows included', () {
      final yes = [for (var d = 1; d <= 3; d++) game(d, ['me', 'ali'], answers: {'me': 'yes'})];
      expect(playerStats('me', yes).attendance, 100);
      expect(playerStats('me', yes.take(2)).attendance, isNull, reason: 'too few games to say');
      final missed = game(4, ['me', 'ali'], answers: {'me': 'yes'}, noShow: true);
      expect(playerStats('me', [...yes, missed]).attendance, 75);
      // Saying no in time isn't a miss.
      expect(playerStats('me', [...yes, game(5, ['me', 'ali'], answers: {'me': 'no'})]).attendance, 100);
    });

    test('a no-show is the booker\'s, not everyone\'s', () {
      final games = [for (var d = 1; d <= 3; d++) game(d, ['me', 'ali'], booker: 'ali', noShow: true, answers: {'me': 'yes', 'ali': 'yes'})];
      expect(playerStats('me', games).attendance, 100);
      expect(playerStats('ali', games).attendance, 0);
      expect(playerStats('ali', games).games, 0);
    });

    test('MVP: ties count, and unread votes give no number', () {
      final games = [game(1, ['me', 'ali'], mvps: ['me']), game(2, ['me', 'ali'], mvps: ['me', 'ali']), game(3, ['me', 'ali'], mvps: ['ali'])];
      expect(playerStats('me', games).mvp, 2);
      expect(playerStats('me', [...games, game(4, ['me', 'ali'], mvps: null)]).mvp, isNull);
    });

    test('another player: only the games you were both in, without the two of you as teammates', () {
      final s = playerStats('ali', [
        game(1, ['me', 'ali', 'dan'], mvps: ['ali']),
        game(2, ['me', 'ali', 'dan', 'rami']),
        game(3, ['ali', 'dan'], mvps: ['ali']),
        game(4, ['me', 'dan']),
      ], withUid: 'me');
      expect((s.games, s.mvp), (2, 1));
      expect(s.teammates, [('דן', 2), ('רמי', 1)]);
    });

    test('together means both were there', () {
      final games = [
        game(1, ['me', 'ali', 'dan']),
        game(2, ['me', 'ali', 'dan'], noShow: true), // I was marked as a no-show
        game(3, ['me', 'ali', 'dan'], answers: {'me': 'no'}),
      ];
      expect(playerStats('ali', games, withUid: 'me').games, 1);
      // And someone who didn't come isn't a teammate of that game.
      expect(playerStats('ali', games).teammates, [('דן', 3), ('יוסי', 1)]);
    });

    test('favorite court, sports in order, three teammates and their newest name', () {
      final s = playerStats('me', [
        game(9, ['me', 'ali', 'dan', 'rami', 'omer'], names: {..._names, 'ali': 'עלי כהן'}),
        game(1, ['me', 'ali', 'dan', 'rami']),
        game(2, ['me', 'ali'], venue: 'פאדל 1', sport: kSportPadel),
      ]);
      expect(s.venue, 'מגרש מרכזי');
      expect(s.sports, [kSportFootball, kSportPadel]);
      expect(s.teammates, [('עלי כהן', 3), ('דן', 2), ('רמי', 2)]);
    });
  });

  group('card', () {
    for (final light in [false, true]) {
      for (final hebrew in [true, false]) {
        for (final width in [320.0, 390.0, 1440.0]) {
          testWidgets('fits (${light ? 'light' : 'dark'}, ${hebrew ? 'he' : 'en'}, $width)', (tester) async {
            await pump(tester, const PlayerCard(name: 'אלכסנדר בן-דוד מנסור', city: 'חיפה', stats: samplePlayerStats),
              light: light, hebrew: hebrew, width: width);
            expect(tester.takeException(), isNull);
            expect(find.text('24'), findsOneWidget);
            expect(find.text('92%'), findsOneWidget);
            expect(find.text(hebrew ? 'חיפה · כדורגל · פאדל' : 'חיפה · Football · Padel'), findsOneWidget);
          });
        }
      }
    }

    testWidgets('loading, failed, new player and never played together', (tester) async {
      await pump(tester, const PlayerCard(name: 'יוסי'));
      expect(find.byType(Skeleton), findsOneWidget);
      await pump(tester, const PlayerCard(name: 'יוסי', failed: true));
      expect(find.textContaining('לא נטענו'), findsOneWidget);
      await pump(tester, const PlayerCard(name: 'יוסי', stats: PlayerStats()));
      expect(find.text('—'), findsOneWidget); // attendance only
      expect(find.textContaining('אחרי המשחק הראשון'), findsOneWidget);
      await pump(tester, const PlayerStatsView(stats: PlayerStats(), together: true));
      expect(find.textContaining('עוד לא סיימתם'), findsOneWidget);
    });
  });

  testWidgets('match room: tapping a player shows the games you played together', (tester) async {
    isHebrew = true;
    tester.view.physicalSize = const Size(390, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final asked = <String>[];
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark(),
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: Directionality(textDirection: TextDirection.rtl, child: child!)),
      home: MatchRoomView(bookingId: 'b1', b: sampleMatch('match-player', DateTime.now()), uid: 'p3', votes: const {},
        onAnswer: (_) async {}, onTeams: (_, __, ___) async {}, onClearTeams: () async {}, onVote: (_) async {},
        stats: (id) async { asked.add(id); return samplePlayerStats; }),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('מוחמד').first);
    await tester.pumpAndSettle();
    expect(asked, ['p1']);
    expect(find.text('משחקים ששיחקתם ביחד'), findsOneWidget);
    expect(find.text('24'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
