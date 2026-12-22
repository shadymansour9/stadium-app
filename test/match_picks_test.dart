// Play with a friend in the match room: a player coming picks one friend
// ("רוצה לשחק עם..."), only they see it; the organizer sees how many pairs
// and can turn it off; with picking on the server draws, with it off the
// phone draws as before. Team sizes as the server's draw has them.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/home/match_picks.dart';
import 'package:stadium_app/home/match_room.dart';
import 'package:stadium_app/home/match_teams.dart';
import 'package:stadium_app/screens/match_preview_screen.dart';
import 'package:stadium_app/services/catalog.dart';
import 'package:stadium_app/services/lang.dart';
import 'package:stadium_app/widgets/design/design.dart';

class Calls {
  final picks = <String?>[];
  final pairsOff = <bool>[];
  final draws = <(int, bool)>[];
  /// The phone's own draws (picking off): teams, size, drawn.
  final teams = <(Map<String, String>, int, bool)>[];
}

/// The room with the friend picks wired. [draw] is the server's answer.
Future<Calls> pumpPicks(WidgetTester tester, Map<String, dynamic> b, {String uid = 'p3', String? myPick,
    Future<void> Function()? draw, bool light = false, bool hebrew = true, Size size = const Size(390, 2400)}) async {
  isHebrew = hebrew;
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() => isHebrew = true);
  final calls = Calls();
  await tester.pumpWidget(MaterialApp(
    theme: light ? AppTheme.light() : AppTheme.dark(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: true),
      child: Directionality(textDirection: hebrew ? TextDirection.rtl : TextDirection.ltr, child: child!)),
    home: MatchRoomView(bookingId: 'b1', b: b, uid: uid, votes: const {}, myPick: myPick,
      onAnswer: (v) async {},
      onTeams: (t, s, drawn) async => calls.teams.add((t, s, drawn)),
      onClearTeams: () async {},
      onVote: (id) async {},
      onPick: (friend) async => calls.picks.add(friend),
      onPairsOff: (off) async => calls.pairsOff.add(off),
      onDraw: (s, racket) async {
        calls.draws.add((s, racket));
        await (draw?.call() ?? Future<void>.value());
      }),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  return calls;
}

void main() {
  final now = DateTime.now();
  /// 12 coming in fives (p0-p11), not drawn; p12 maybe, p13 not coming, p14 no answer. p0 organizes.
  Map<String, dynamic> game([Map<String, dynamic> more = const {}]) => {...sampleMatch('match-pick', now), ...more};
  Finder row() => find.bySemanticsIdentifier('room_pick');

  group('the rules in the app', () {
    test('picking is on unless the organizer turned it off; the count is never negative', () {
      expect(picksOn(game()), isTrue);
      expect(picksOn(game({'pairsOff': true})), isFalse);
      expect(picksOn(game({'pairsOff': false})), isTrue);
      expect(pairCountOf(game()), 0);
      expect(pairCountOf(game({'pairCount': 3})), 3);
      expect(pairCountOf(game({'pairCount': -1})), 0);
    });

    test('who can pick: coming, before the draw, picking on, the game not over, someone else coming', () {
      final b = game();
      final l = lineupOf(b);
      expect(canPick(b, l, 'p3', over: false), isTrue);
      expect(canPick(b, l, 'p12', over: false), isFalse, reason: 'maybe');
      expect(canPick(b, l, 'p13', over: false), isFalse, reason: 'not coming');
      expect(canPick(b, l, 'p14', over: false), isFalse, reason: 'no answer');
      expect(canPick(b, l, 'x', over: false), isFalse, reason: 'not in the game');
      expect(canPick(b, l, 'p3', over: true), isFalse);
      final off = game({'pairsOff': true});
      expect(canPick(off, lineupOf(off), 'p3', over: false), isFalse);
      final drawn = game({'teams': {'p0': 'A', 'p1': 'B'}});
      expect(canPick(drawn, lineupOf(drawn), 'p3', over: false), isFalse);
      final alone = game({'attending': {'p3': 'yes'}});
      expect(canPick(alone, lineupOf(alone), 'p3', over: false), isFalse);
      expect(pickable(l, 'p3'), [for (var i = 0; i < 12; i++) if (i != 3) 'p$i']);
    });

    test('a pick counts while both are coming; anything else is ignored', () {
      final l = lineupOf(game({'attending': {...game()['attending'] as Map, 'p5': 'maybe'}}));
      expect(livePick(l, 'p3', 'p1'), 'p1');
      expect(livePick(l, 'p3', 'p5'), isNull, reason: 'the friend said maybe');
      expect(livePick(l, 'p3', 'p13'), isNull);
      expect(livePick(l, 'p3', 'gone'), isNull);
      expect(livePick(l, 'p3', 'p3'), isNull);
      expect(livePick(l, 'p12', 'p1'), isNull, reason: 'you said maybe');
      expect(livePick(l, 'p3', null), isNull);
    });

    test("the organizer's line: pairs, never names", () {
      expect(pairsLine(game({'pairCount': 2})), '2 זוגות ביקשו לשחק יחד · ההגרלה תשאיר אותם יחד');
      expect(pairsLine(game({'pairCount': 1})), 'זוג אחד ביקש לשחק יחד · ההגרלה תשאיר אותם יחד');
      expect(pairsLine(game()), 'מי שמגיע יכול לבחור עם מי לשחק. רק הוא רואה את הבחירה.');
      expect(pairsLine(game({'pairsOff': true, 'pairCount': 2})), 'ההגרלה אקראית לגמרי');
      isHebrew = false;
      addTearDown(() => isHebrew = true);
      expect(pairsLine(game({'pairCount': 2})), '2 pairs asked to play together · the draw keeps them together');
    });

    test("team sizes: the same table as the server's draw (test/fixtures/team_targets.json)", () {
      final cases = jsonDecode(File('test/fixtures/team_targets.json').readAsStringSync()) as List;
      expect(cases.length, greaterThanOrEqualTo(10));
      for (final c in cases.cast<Map<String, dynamic>>()) {
        final t = teamTargets(c['players'] as int, c['size'] as int);
        expect((t.a, t.b, t.bench), (c['a'], c['b'], c['bench']), reason: '$c');
      }
    });
  });

  group('waiting for the server', () {
    const t1 = 'drawn-1', t2 = 'drawn-2';
    final teams = {'p0': 'A', 'p1': 'B'};
    /// The booking as the server sends it, one value after another.
    Stream<Map<String, dynamic>?> Function() server(List<Map<String, dynamic>?> states, {bool hang = false}) => () async* {
      for (final s in states) {
        yield s;
      }
      if (hang) await Completer<void>().future;
    };

    test('drawn: the request gone, teams and a new drawnAt', () async {
      var asked = 0, takenBack = 0;
      await drawAndWait(id: 'r1', ask: () async => asked++, takeBack: () async => takenBack++,
        updates: server([{'drawRequest': {'id': 'r1'}}, {'teams': teams, 'drawnAt': t1}]));
      expect((asked, takenBack), (1, 0));
    });

    test('a redraw: drawnAt has to change', () async {
      await drawAndWait(id: 'r2', drawnBefore: t1, ask: () async {}, takeBack: () async {},
        updates: server([{'teams': teams, 'drawnAt': t1, 'drawRequest': {'id': 'r2'}}, {'teams': teams, 'drawnAt': t2}]));
      await expectLater(
        drawAndWait(id: 'r3', drawnBefore: t1, ask: () async {}, takeBack: () async {},
          updates: server([{'teams': teams, 'drawnAt': t1}])),
        throwsA(isA<DrawFailed>()));
    });

    test('taken off without teams (fewer than two coming), or the game deleted: not drawn', () async {
      var takenBack = 0;
      await expectLater(drawAndWait(id: 'r1', ask: () async {}, takeBack: () async => takenBack++,
        updates: server([{'drawRequest': {'id': 'r1'}}, {'attending': {'p0': 'yes'}}])), throwsA(isA<DrawFailed>()));
      await expectLater(drawAndWait(id: 'r1', ask: () async {}, takeBack: () async => takenBack++,
        updates: server([null])), throwsA(isA<DrawFailed>()));
      expect(takenBack, 0);
    });

    test('no answer in time: the request is taken back, then "not finished"', () async {
      var takenBack = 0;
      final watch = Stopwatch()..start();
      await expectLater(drawAndWait(id: 'r1', wait: const Duration(milliseconds: 100), ask: () async {},
        takeBack: () async => takenBack++, updates: server([{'drawRequest': {'id': 'r1'}}], hang: true)), throwsA(isA<DrawFailed>()));
      expect(takenBack, 1);
      expect(watch.elapsedMilliseconds, lessThan(2000));
      // Taking it back failed too (offline): still "not finished", no other error.
      await expectLater(drawAndWait(id: 'r1', wait: const Duration(milliseconds: 50), ask: () async {},
        takeBack: () async => throw StateError('offline'), updates: server(const [], hang: true)), throwsA(isA<DrawFailed>()));
    });

    test("a request someone else replaced counts as ours handled: drawn if there are new teams", () async {
      await drawAndWait(id: 'r1', ask: () async {}, takeBack: () async {},
        updates: server([{'drawRequest': {'id': 'r2'}}, {'teams': teams, 'drawnAt': t1}]));
    });

    test('the request itself refused (rules): that error, not "not finished"', () async {
      await expectLater(drawAndWait(id: 'r1', ask: () async => throw StateError('permission-denied'), takeBack: () async {},
        updates: server(const [])), throwsA(isA<StateError>()));
    });

    test('the default wait is 20 seconds; the message', () {
      expect(kDrawWait, const Duration(seconds: 20));
      expect(const DrawFailed().toString(), 'ההגרלה לא הושלמה, נסה שוב');
    });
  });

  group('a player picks a friend', () {
    testWidgets('"רוצה לשחק עם...": the others coming, in sign-up order; the pick is saved', (tester) async {
      final calls = await pumpPicks(tester, game());
      expect(find.text('רוצה לשחק עם...'), findsOneWidget);
      expect(find.text('בחר חבר מהמגיעים. רק אתה רואה את הבחירה.'), findsOneWidget);
      await tester.tap(row());
      await tester.pumpAndSettle();
      for (var i = 0; i < 12; i++) {
        expect(find.bySemanticsIdentifier('room_pick_p$i'), i == 3 ? findsNothing : findsOneWidget, reason: 'p$i');
      }
      for (final id in ['p12', 'p13', 'p14']) {
        expect(find.bySemanticsIdentifier('room_pick_$id'), findsNothing, reason: '$id is not coming');
      }
      expect(find.bySemanticsIdentifier('room_pick_none'), findsNothing, reason: 'nothing to clear yet');
      await tester.tap(find.bySemanticsIdentifier('room_pick_p1'));
      await tester.pumpAndSettle();
      expect(calls.picks, ['p1']);
    });

    testWidgets('with a pick: the name, the check in the list, change it or clear it', (tester) async {
      final calls = await pumpPicks(tester, game(), myPick: 'p1');
      expect(find.text('רוצה לשחק עם מוחמד עלי'), findsOneWidget);
      expect(find.text('רק אתה רואה. אם גם הוא יבחר בך, תהיו באותה קבוצה.'), findsOneWidget);
      await tester.tap(row());
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.bySemanticsIdentifier('room_pick_p1'), matching: find.byIcon(Icons.check_rounded)), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      await tester.tap(find.bySemanticsIdentifier('room_pick_p2'));
      await tester.pumpAndSettle();
      expect(calls.picks, ['p2']);
      await tester.tap(row());
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsIdentifier('room_pick_none'));
      await tester.pumpAndSettle();
      expect(calls.picks, ['p2', null]);
      // The same friend again: nothing to save.
      await tester.tap(row());
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsIdentifier('room_pick_p1'));
      await tester.pumpAndSettle();
      expect(calls.picks, ['p2', null]);
    });

    testWidgets('a pick of someone who stopped coming shows as no pick', (tester) async {
      await pumpPicks(tester, game({'attending': {...game()['attending'] as Map, 'p1': 'no'}}), myPick: 'p1');
      expect(find.text('רוצה לשחק עם...'), findsOneWidget);
      expect(find.descendant(of: row(), matching: find.textContaining('מוחמד')), findsNothing);
    });

    testWidgets('not offered: maybe, no answer, after the draw, picking off, the game over, nobody else coming', (tester) async {
      for (final uid in ['p12', 'p13', 'p14']) {
        await pumpPicks(tester, game(), uid: uid);
        expect(row(), findsNothing, reason: uid);
      }
      await pumpPicks(tester, game({'teamSize': 5, 'teams': {for (var i = 0; i < 12; i++) 'p$i': i < 5 ? 'A' : i < 10 ? 'B' : 'C'}}));
      expect(row(), findsNothing, reason: 'drawn');
      await pumpPicks(tester, game({'pairsOff': true}));
      expect(row(), findsNothing, reason: 'off');
      final over = sampleMatch('match-vote', now)..remove('teams');
      await pumpPicks(tester, over);
      expect(row(), findsNothing, reason: 'over');
      await pumpPicks(tester, game({'attending': {'p3': 'yes'}}));
      expect(row(), findsNothing, reason: 'alone');
    });

    testWidgets('padel: picking works there too (two sides)', (tester) async {
      final b = game({'sport': kSportPadel, 'maxPlayers': 4, 'playerIds': ['p0', 'p1', 'p2', 'p3'],
        'attending': {'p0': 'yes', 'p1': 'yes', 'p2': 'yes', 'p3': 'yes'}});
      await pumpPicks(tester, b);
      expect(row(), findsOneWidget);
    });
  });

  group('the organizer', () {
    testWidgets('the switch before the draw, with the number of pairs and no names', (tester) async {
      final calls = await pumpPicks(tester, game({'pairCount': 2}), uid: 'p0');
      final sw = find.bySemanticsIdentifier('room_pairs');
      expect(sw, findsOneWidget);
      expect(find.text('שחקנים יכולים לבחור חבר'), findsOneWidget);
      expect(find.text('2 זוגות ביקשו לשחק יחד · ההגרלה תשאיר אותם יחד'), findsOneWidget);
      expect(tester.widget<Switch>(find.descendant(of: sw, matching: find.byType(Switch))).value, isTrue);
      await tester.tap(find.descendant(of: sw, matching: find.byType(Switch)));
      await tester.pump(const Duration(milliseconds: 300));
      expect(calls.pairsOff, [true]);
    });

    testWidgets('turned off: fully random, and it turns back on', (tester) async {
      final calls = await pumpPicks(tester, game({'pairsOff': true}), uid: 'p0');
      expect(find.text('ההגרלה אקראית לגמרי'), findsOneWidget);
      await tester.tap(find.descendant(of: find.bySemanticsIdentifier('room_pairs'), matching: find.byType(Switch)));
      await tester.pump(const Duration(milliseconds: 300));
      expect(calls.pairsOff, [false]);
    });

    testWidgets('players never see the switch or the count; nobody sees it after the draw', (tester) async {
      await pumpPicks(tester, game({'pairCount': 2}));
      expect(find.bySemanticsIdentifier('room_pairs'), findsNothing);
      expect(find.textContaining('זוגות'), findsNothing);
      await pumpPicks(tester, game({'pairCount': 2, 'teamSize': 5, 'teams': {'p0': 'A', 'p1': 'B'}}), uid: 'p0');
      expect(find.bySemanticsIdentifier('room_pairs'), findsNothing);
    });
  });

  group('the draw', () {
    testWidgets('picking on: the server draws (not the phone), "drawing..." while it does', (tester) async {
      final answer = Completer<void>();
      final calls = await pumpPicks(tester, game(), uid: 'p0', draw: () => answer.future);
      await tester.tap(find.text('הגרל קבוצות'));
      await tester.pump();
      expect(calls.draws, [(5, false)]);
      expect(calls.teams, isEmpty);
      expect(find.text('מגרילים...'), findsOneWidget);
      // Waiting: a second tap does nothing.
      await tester.tap(find.bySemanticsIdentifier('room_draw'));
      await tester.pump();
      expect(calls.draws, hasLength(1));
      answer.complete();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('מגרילים...'), findsNothing);
      expect(find.text('הגרל קבוצות'), findsOneWidget);
    });

    testWidgets('the size picked before the draw goes with the request', (tester) async {
      final calls = await pumpPicks(tester, game(), uid: 'p0');
      await tester.tap(find.text('שביעיות'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('הגרל קבוצות'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(calls.draws, [(7, false)]);
    });

    testWidgets('no answer from the server: "ההגרלה לא הושלמה, נסה שוב", and try again', (tester) async {
      final calls = await pumpPicks(tester, game(), uid: 'p0', draw: () async => throw const DrawFailed());
      await tester.tap(find.text('הגרל קבוצות'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('ההגרלה לא הושלמה, נסה שוב'), findsOneWidget);
      expect(find.text('הגרל קבוצות'), findsOneWidget);
      await tester.tap(find.text('הגרל קבוצות'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(calls.draws, hasLength(2));
    });

    testWidgets('picking off: the phone draws as before, with the lineup push', (tester) async {
      final calls = await pumpPicks(tester, game({'pairsOff': true}), uid: 'p0');
      await tester.tap(find.text('הגרל קבוצות'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(calls.draws, isEmpty);
      expect(calls.teams.single.$3, isTrue);
      expect(calls.teams.single.$1.keys.toSet(), {for (var i = 0; i < 12; i++) 'p$i'});
    });

    testWidgets('a redraw with picking on goes to the server too', (tester) async {
      final calls = await pumpPicks(tester, game({'teamSize': 5, 'teams': {for (var i = 0; i < 12; i++) 'p$i': i < 5 ? 'A' : i < 10 ? 'B' : 'C'}}), uid: 'p0');
      await tester.tap(find.text('הגרלה מחדש'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(calls.draws, [(5, false)]);
      expect(calls.teams, isEmpty);
    });

    testWidgets('padel: two sides, as a racket draw', (tester) async {
      final b = game({'sport': kSportPadel, 'maxPlayers': 4, 'playerIds': ['p0', 'p1', 'p2', 'p3'],
        'attending': {'p0': 'yes', 'p1': 'yes', 'p2': 'yes', 'p3': 'yes'}});
      final calls = await pumpPicks(tester, b, uid: 'p0');
      await tester.tap(find.text('הגרל קבוצות'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(calls.draws.single.$2, isTrue);
    });
  });

  testWidgets('no emoji in anything picking shows (DESIGN.md)', (tester) async {
    final emoji = RegExp(r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]', unicode: true);
    for (final (b, uid, pick) in [(game(), 'p3', 'p1'), (game({'pairCount': 2}), 'p0', null), (game({'pairsOff': true}), 'p0', null)]) {
      await pumpPicks(tester, b, uid: uid, myPick: pick);
      if (uid == 'p3') {
        await tester.tap(row());
        await tester.pumpAndSettle();
      }
      for (final t in tester.widgetList<Text>(find.byType(Text))) {
        expect(emoji.hasMatch(t.data ?? ''), isFalse, reason: t.data);
      }
    }
  });

  for (final v in kPickVariants) {
    for (final (light, hebrew, width) in [(false, true, 320.0), (true, false, 390.0), (true, true, 1440.0)]) {
      testWidgets('$v fits (${light ? 'light' : 'dark'}, ${hebrew ? 'he' : 'en'}, $width)', (tester) async {
        await pumpPicks(tester, sampleMatch(v, now), uid: v.startsWith('match-pick') ? 'p3' : 'p0',
          myPick: v == 'match-pick-set' ? 'p1' : null, light: light, hebrew: hebrew, size: Size(width, 2400));
        expect(tester.takeException(), isNull);
        if (v.startsWith('match-pick')) {
          await tester.tap(row());
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      });
    }
  }
}
