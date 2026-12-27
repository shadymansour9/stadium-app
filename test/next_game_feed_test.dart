// Home's next game from the live bookings lists: games the player booked (the
// organizer) and games they joined both count, and a list that failed is
// opened again instead of reading as "no game this week".

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/home/home_widgets.dart';
import 'package:stadium_app/services/lang.dart';
import 'package:stadium_app/widgets/design/design.dart';
import 'package:stadium_app/widgets/next_game_card.dart';

/// The bookings collection: answers the two queries like the server does.
class _Server {
  final Map<String, Map<String, dynamic>> bookings = {};
  bool refuse = false;
  bool silent = false;
  int opened = 0;

  List<Stream<BookingDocs?>> lists(String uid) => [
    _list((b) => b['userId'] == uid),
    _list((b) => (b['playerIds'] as List? ?? const []).contains(uid)),
  ];

  Stream<BookingDocs?> _list(bool Function(Map<String, dynamic>) match) {
    late final StreamController<BookingDocs?> c;
    c = StreamController(onListen: () {
      opened++;
      if (refuse) {
        c.addError(Exception('permission-denied'));
      } else if (silent) {
        c.add(null); // an empty local copy, nothing from the server
      } else {
        c.add({for (final e in bookings.entries) if (match(e.value)) e.key: e.value});
      }
    });
    return c.stream;
  }
}

/// A game in [days] days at 14:00, booked by [by], joined by [players].
Map<String, dynamic> game(int days, {required String by, List<String>? players, int hour = 14}) {
  final now = DateTime.now();
  final d = DateTime(now.year, now.month, now.day + days);
  return {
    'userId': by, if (players != null) 'playerIds': players,
    'date': '${d.day}/${d.month}', 'time': '$hour:00 - ${hour + 1}:30',
    'stadiumName': 'ארנה צפון', 'createdAt': now.toIso8601String(),
  };
}

void main() {
  tearDown(() => isHebrew = true);

  late _Server server;
  setUp(() => server = _Server());

  Future<void> home(WidgetTester tester, {bool covered = false}) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark(),
      home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: TickerMode(
        enabled: !covered,
        child: SingleChildScrollView(child: NextGameFeed(uid: 'me', lists: server.lists, builder: (context, next, retry) =>
          nextGameCard(context, uid: 'me', next: next, onFind: () {}, onFindGame: () {}, onRetry: retry))),
      ))),
    ));
    await tester.pump();
  }

  Matcher showsGame(String id) => isA<NextGameView>().having((v) => v.game.id, 'game', id);
  NextGameView card(WidgetTester tester) => tester.widget<NextGameView>(find.byType(NextGameView));

  testWidgets('a game I booked shows, also when I am not on its players list', (tester) async {
    server.bookings['mine'] = game(1, by: 'me');
    await home(tester);
    expect(card(tester), showsGame('mine'));
    expect(find.text('14:00'), findsOneWidget);
    expect(find.byType(NoGameCard), findsNothing);
  });

  testWidgets('a game I joined shows', (tester) async {
    server.bookings['theirs'] = game(2, by: 'friend', players: ['friend', 'me']);
    await home(tester);
    expect(card(tester), showsGame('theirs'));
  });

  testWidgets('booked and joined: the soonest of both', (tester) async {
    server.bookings['theirs'] = game(3, by: 'friend', players: ['friend', 'me']);
    server.bookings['mine'] = game(1, by: 'me', players: ['me']);
    server.bookings['not mine'] = game(0, by: 'friend', players: ['friend'], hour: 23);
    await home(tester);
    expect(card(tester), showsGame('mine'));
  });

  testWidgets('no game in the next 7 days: find a court', (tester) async {
    server.bookings['far'] = game(9, by: 'me');
    await home(tester);
    expect(find.byType(NoGameCard), findsOneWidget);
  });

  testWidgets('a refused list is not "no game": it opens again and the game shows', (tester) async {
    server.bookings['mine'] = game(1, by: 'me');
    server.refuse = true;
    await home(tester);
    expect(find.byType(NoGameCard), findsNothing);
    expect(find.byType(Skeleton), findsOneWidget);
    server.refuse = false;
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(card(tester), showsGame('mine'));
  });

  testWidgets('it keeps failing: says so, and "try again" brings the game', (tester) async {
    server.bookings['mine'] = game(1, by: 'me');
    server.refuse = true;
    await home(tester);
    for (var i = 0; i < 180; i++) { await tester.pump(const Duration(seconds: 1)); }
    expect(find.byType(NoGameCard), findsNothing);
    expect(find.text('לא הצלחנו לטעון את המשחקים שלך'), findsOneWidget);
    expect(server.opened, 12); // 2 lists, 6 tries, then it waits
    server.refuse = false;
    await tester.tap(find.text('נסה שוב'));
    await tester.pump();
    await tester.pump();
    expect(card(tester), showsGame('mine'));
  });

  testWidgets('back on Home after another tab: a failed list opens again', (tester) async {
    server.bookings['mine'] = game(1, by: 'me');
    server.refuse = true;
    await home(tester);
    for (var i = 0; i < 180; i++) { await tester.pump(const Duration(seconds: 1)); }
    await home(tester, covered: true);
    server.refuse = false;
    await home(tester);
    await tester.pump();
    expect(card(tester), showsGame('mine'));
  });

  testWidgets('nothing from the server yet: loading, then "not loaded", never "no game"', (tester) async {
    server.silent = true;
    await home(tester);
    expect(find.byType(Skeleton), findsOneWidget);
    await tester.pump(const Duration(seconds: 20));
    expect(find.byType(GamesFailedCard), findsOneWidget);
    expect(find.byType(NoGameCard), findsNothing);
  });

  testWidgets('one list down: the game from the other one still shows', (tester) async {
    final ok = game(1, by: 'me');
    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: Scaffold(body: SingleChildScrollView(child: NextGameFeed(
      uid: 'me',
      lists: (_) => [Stream.value({'mine': ok}), Stream.error(Exception('unavailable'))],
      builder: (context, next, retry) => nextGameCard(context, uid: 'me', next: next, onFind: () {}, onFindGame: () {}, onRetry: retry))))));
    await tester.pump();
    expect(card(tester), showsGame('mine'));
  });
}
