// The match room on screen: RSVP with "maybe", the pitch in both directions,
// the bench and the waiting list, the limit note, who may edit, MVP.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/home/match_pitch.dart';
import 'package:stadium_app/home/match_room.dart';
import 'package:stadium_app/home/match_share.dart';
import 'package:stadium_app/screens/match_preview_screen.dart';
import 'package:stadium_app/services/catalog.dart';
import 'package:stadium_app/services/contact_share.dart';
import 'package:stadium_app/services/lang.dart';
import 'package:stadium_app/widgets/design/design.dart';

class Saved {
  final answers = <String>[];
  /// teams, size, and whether it was a draw (the server pushes the lineup).
  final teams = <(Map<String, String>, int, bool)>[];
  final votes = <String>[];
}

Future<Saved> pumpRoom(WidgetTester tester, Map<String, dynamic> b, {String uid = 'p0', Map<String, String> votes = const {},
    bool light = false, bool hebrew = true, bool still = true, Size size = const Size(390, 2400), bool joined = false}) async {
  isHebrew = hebrew;
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() => isHebrew = true);
  final saved = Saved();
  await tester.pumpWidget(MaterialApp(
    theme: light ? AppTheme.light() : AppTheme.dark(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: still),
      child: Directionality(textDirection: hebrew ? TextDirection.rtl : TextDirection.ltr, child: child!)),
    home: MatchRoomView(bookingId: 'b1', b: b, uid: uid, votes: votes, joined: joined,
      onAnswer: (v) async => saved.answers.add(v),
      onTeams: (t, s, drawn) async => saved.teams.add((t, s, drawn)),
      onClearTeams: () async {},
      onVote: (id) async => saved.votes.add(id)),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  return saved;
}

void main() {
  final now = DateTime.now();

  testWidgets('RSVP: three answers, "maybe" is saved', (tester) async {
    final saved = await pumpRoom(tester, sampleMatch('match', now));
    await tester.tap(find.text('אולי'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(saved.answers, ['maybe']);
  });

  testWidgets('maybe players have their own row, off the pitch and the bench', (tester) async {
    await pumpRoom(tester, sampleMatch('match-waiting', now)); // p17 maybe, p18 no, p19 no answer
    expect(find.text('אולי · 1'), findsOneWidget);
    final row = find.bySemanticsIdentifier('answers_maybe');
    expect(find.descendant(of: row, matching: find.text('ניר אלון')), findsOneWidget);
    expect(find.descendant(of: find.byType(MatchPitch), matching: find.text('ניר')), findsNothing);
    expect(find.descendant(of: find.bySemanticsIdentifier('match_bench'), matching: find.text('ניר')), findsNothing);
  });

  testWidgets('17 in fives: five on the bench, two marked as waiting', (tester) async {
    await pumpRoom(tester, sampleMatch('match-waiting', now));
    expect(find.text('17 שחקנים · 3 קבוצות'), findsOneWidget);
    final bench = find.bySemanticsIdentifier('match_bench');
    expect(find.descendant(of: bench, matching: find.byType(AppAvatar)), findsNWidgets(7));
    expect(find.descendant(of: bench, matching: find.text('בהמתנה')), findsOneWidget);
  });

  testWidgets('14 in fives: 5 against 5, four on the bench, nobody waiting', (tester) async {
    await pumpRoom(tester, sampleMatch('match-fives', now));
    expect(find.descendant(of: find.byType(MatchPitch), matching: find.byType(AppAvatar)), findsNWidgets(10));
    final bench = find.bySemanticsIdentifier('match_bench');
    expect(find.descendant(of: bench, matching: find.byType(AppAvatar)), findsNWidgets(4));
    expect(find.text('בהמתנה'), findsNothing);
    expect(find.textContaining('מוגבל'), findsNothing); // three fives fit in 15
  });

  testWidgets('18 in fives: the last three to sign up wait', (tester) async {
    await pumpRoom(tester, sampleMatch('match-full', now));
    expect(find.descendant(of: find.byType(MatchPitch), matching: find.byType(AppAvatar)), findsNWidgets(10));
    final bench = find.bySemanticsIdentifier('match_bench');
    expect(find.descendant(of: bench, matching: find.byType(AppAvatar)), findsNWidgets(8));
    expect(find.descendant(of: bench, matching: find.text('בהמתנה')), findsOneWidget);
  });

  testWidgets('8 in fives: 4 against 4 and no bench', (tester) async {
    await pumpRoom(tester, sampleMatch('match-few', now));
    expect(find.descendant(of: find.byType(MatchPitch), matching: find.byType(AppAvatar)), findsNWidgets(8));
    expect(find.bySemanticsIdentifier('match_bench'), findsNothing);
    expect(find.text('8 שחקנים · 2 קבוצות'), findsOneWidget);
  });

  testWidgets('the limit note shows only when three teams do not fit', (tester) async {
    await pumpRoom(tester, sampleMatch('match-limit', now));
    expect(find.textContaining('המגרש מוגבל ל-15 שחקנים'), findsOneWidget);
    await pumpRoom(tester, sampleMatch('match-few', now)); // fives, limit 15
    expect(find.textContaining('מוגבל'), findsNothing);
  });

  testWidgets('picking sizes: saved with the teams once drawn', (tester) async {
    final saved = await pumpRoom(tester, sampleMatch('match', now)); // 18 in sixes
    await tester.tap(find.text('חמישיות'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(saved.teams.single.$2, 5);
    expect(saved.teams.single.$3, isFalse, reason: 'a new size is not a draw');
    final t = saved.teams.single.$1;
    expect([for (final k in ['A', 'B', 'C']) t.values.where((v) => v == k).length], [5, 5, 8]);
  });

  testWidgets('before the draw: a size and a draw, only coming players', (tester) async {
    final saved = await pumpRoom(tester, sampleMatch('match-empty', now)); // 6 coming, 6 not
    expect(find.textContaining('עוד לא הוגרלו קבוצות'), findsOneWidget);
    await tester.tap(find.text('שביעיות'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(saved.teams, isEmpty);
    await tester.tap(find.text('הגרל קבוצות'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(saved.teams.single.$2, 7);
    expect(saved.teams.single.$3, isTrue);
    expect(saved.teams.single.$1.keys.toSet(), {for (var i = 0; i < 6; i++) 'p$i'});
  });

  testWidgets('drawing again is a draw too', (tester) async {
    final saved = await pumpRoom(tester, sampleMatch('match', now));
    await tester.tap(find.text('הגרלה מחדש'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(saved.teams.single.$3, isTrue);
  });

  testWidgets('a player who is not the booker: no draw, no sizes to pick, no moving', (tester) async {
    await pumpRoom(tester, sampleMatch('match', now), uid: 'p3');
    expect(find.text('הגרלה מחדש'), findsNothing);
    expect(find.text('שישיות'), findsOneWidget);
    expect(find.text('חמישיות'), findsNothing);
    await tester.tap(find.text('מוחמד').first);
    await tester.pumpAndSettle();
    expect(find.text('מוחמד עלי'), findsOneWidget);
    expect(find.text('להעביר ל...'), findsNothing);
  });

  testWidgets('the booker moves a player into a full team by swapping', (tester) async {
    final saved = await pumpRoom(tester, sampleMatch('match', now), size: const Size(390, 1400));
    await tester.tap(find.descendant(of: find.bySemanticsIdentifier('match_bench'), matching: find.text('גיא')));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsIdentifier('move_to_A'));
    await tester.pumpAndSettle();
    expect(find.textContaining('מי מתחלף עם גיא רון?'), findsOneWidget);
    await tester.tap(find.text('יוסי כהן').last);
    await tester.pumpAndSettle();
    final t = saved.teams.single.$1;
    expect((t['p12'], t['p0']), ('A', 'C'));
    expect(saved.teams.single.$3, isFalse, reason: 'a move is not a draw');
  });

  for (final hebrew in [true, false]) {
    testWidgets('pitch: team A on the start side, B mirrored (${hebrew ? 'Hebrew' : 'English'})', (tester) async {
      await pumpRoom(tester, sampleMatch('match', now), hebrew: hebrew);
      final pitch = tester.getRect(find.byType(MatchPitch));
      double x(String name) => tester.getCenter(find.descendant(of: find.byType(MatchPitch), matching: find.text(name))).dx;
      // The booker (p0, "you") keeps goal for A.
      final keeperA = x(hebrew ? 'אתה' : 'You'), keeperB = x('אלון');
      if (hebrew) {
        expect(keeperA, greaterThan(pitch.center.dx));
        expect(keeperB, lessThan(pitch.center.dx));
      } else {
        expect(keeperA, lessThan(pitch.center.dx));
        expect(keeperB, greaterThan(pitch.center.dx));
      }
      expect((keeperA - pitch.center.dx).abs(), closeTo((keeperB - pitch.center.dx).abs(), 1));
    });
  }

  testWidgets('nothing on the pitch overlaps or leaves it, 5 to 7 a side on a phone', (tester) async {
    for (final n in [5, 6, 7]) {
      final b = sampleMatch('match', now)..['maxPlayers'] = 21;
      b['teamSize'] = n;
      b['teams'] = {for (var i = 0; i < 18; i++) 'p$i': i < n ? 'A' : i < n * 2 ? 'B' : 'C'};
      await pumpRoom(tester, b, size: const Size(360, 2400));
      expect(tester.takeException(), isNull);
      final pitch = tester.getRect(find.byType(MatchPitch));
      final circles = [for (final e in find.descendant(of: find.byType(MatchPitch), matching: find.byType(AppAvatar)).evaluate())
        tester.getRect(find.byWidget(e.widget))];
      expect(circles.length, n * 2);
      for (var i = 0; i < circles.length; i++) {
        expect(pitch.contains(circles[i].topLeft) && pitch.contains(circles[i].bottomRight), isTrue);
        for (var j = i + 1; j < circles.length; j++) {
          expect(circles[i].overlaps(circles[j]), isFalse, reason: '$n a side: $i and $j');
        }
      }
    }
  });

  testWidgets('MVP: vote for someone else, then the name on the pitch', (tester) async {
    final saved = await pumpRoom(tester, sampleMatch('match-vote', now));
    expect(find.descendant(of: find.bySemanticsIdentifier('mvp_vote'), matching: find.text('יוסי כהן')), findsNothing);
    expect(find.textContaining('MVP ·'), findsNothing); // hidden until you vote
    await tester.tap(find.descendant(of: find.bySemanticsIdentifier('mvp_vote'), matching: find.text('דניאל לוי')));
    expect(saved.votes, ['p2']);
    await pumpRoom(tester, sampleMatch('match-over', now), votes: {'p0': 'p1', 'p2': 'p1', 'p3': 'p8'});
    expect(find.text('MVP · מוחמד'), findsOneWidget);
    expect(find.text('MVP: מוחמד עלי'), findsOneWidget);
    expect(find.text('הזמן חברים'), findsNothing); // the game is over
  });

  testWidgets('the bench "plays the winners" only until the game is over', (tester) async {
    await pumpRoom(tester, sampleMatch('match', now));
    expect(find.text('עולה נגד המנצחת'), findsOneWidget);
    await pumpRoom(tester, sampleMatch('match-over', now), votes: {'p0': 'p1'});
    expect(find.bySemanticsIdentifier('match_bench'), findsOneWidget);
    expect(find.text('עולה נגד המנצחת'), findsNothing);
  });

  testWidgets('padel: two sides, no pitch, no sizes, no limit note', (tester) async {
    final b = sampleMatch('match', now)
      ..['sport'] = kSportPadel
      ..['maxPlayers'] = 4
      ..['playerIds'] = ['p0', 'p1', 'p2', 'p3']
      ..['teams'] = {'p0': 'A', 'p1': 'B', 'p2': 'A', 'p3': 'B'};
    await pumpRoom(tester, b);
    expect(find.byType(MatchPitch), findsNothing);
    expect(find.text('חמישיות'), findsNothing);
    expect(find.textContaining('מוגבל'), findsNothing);
    expect(find.text('קבוצה א׳'), findsOneWidget);
  });

  testWidgets('the ball rolls, and rests with reduced motion', (tester) async {
    await pumpRoom(tester, sampleMatch('match', now), still: false);
    expect(tester.hasRunningAnimations, isTrue);
    await pumpRoom(tester, sampleMatch('match', now));
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
  });

  group('just joined from a link', () {
    Finder card() => find.bySemanticsIdentifier('room_joined');
    Future<void> joined(WidgetTester tester, String variant, {Map<String, dynamic>? b}) =>
        pumpRoom(tester, b ?? sampleJoined(variant, now), uid: kJoinedId, joined: true);

    testWidgets('coming: on the list, your spot of the limit, on top of the room', (tester) async {
      await joined(tester, 'match-joined'); // 11 in the game, limit 15
      expect(find.descendant(of: card(), matching: find.text('נכנסת לרשימה · מקום 12 מתוך 15')), findsOneWidget);
      expect(find.descendant(of: card(), matching: find.text('אישרת הגעה. אפשר לשנות את התשובה כאן בחדר.')), findsOneWidget);
      expect(tester.getRect(card()).bottom, lessThanOrEqualTo(tester.getRect(find.bySemanticsIdentifier('match_header')).top));
      expect(find.textContaining('✅'), findsNothing, reason: 'no emojis (DESIGN.md)');
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    });

    testWidgets('maybe: says so', (tester) async {
      await joined(tester, 'match-joined-maybe');
      expect(find.descendant(of: card(), matching: find.text('סומנת כאולי')), findsOneWidget);
      expect(find.descendant(of: card(), matching: find.text('אתה ברשימה, אבל לא בקבוצות עד שתסמן מגיע.')), findsOneWidget);
    });

    testWidgets('past three full teams: waiting, and your number', (tester) async {
      await joined(tester, 'match-joined-waiting'); // 17 coming in fives: two waiting before you
      expect(find.descendant(of: card(), matching: find.text('נכנסת לרשימה · בהמתנה, מקום 3')), findsOneWidget);
      final waiting = find.bySemanticsIdentifier('match_bench');
      expect(find.descendant(of: waiting, matching: find.text('אתה')), findsOneWidget);
    });

    testWidgets('once drawn, the team you are in', (tester) async {
      final b = sampleJoined('match-joined', now)
        ..['teamSize'] = 5
        ..['teams'] = {'p0': 'A', 'p1': 'B', 'p2': 'A', 'p3': 'B', 'p4': 'A', 'p5': 'A'};
      await joined(tester, '', b: b); // A has 4, B 2: you join B, as the pitch shows
      expect(find.descendant(of: card(), matching: find.text('אתה בקבוצה ב׳')), findsOneWidget);
      expect(find.descendant(of: find.byType(MatchPitch), matching: find.text('אתה')), findsOneWidget);
    });

    testWidgets('follows the answer: "not coming" takes it away', (tester) async {
      final b = sampleJoined('match-joined', now);
      (b['attending'] as Map)[kJoinedId] = 'no';
      await joined(tester, '', b: b);
      expect(card(), findsNothing);
    });

    testWidgets('closes; and opening the room any other way shows none', (tester) async {
      await joined(tester, 'match-joined');
      await tester.tap(find.descendant(of: card(), matching: find.byTooltip('סגור')));
      await tester.pump();
      expect(card(), findsNothing);
      await pumpRoom(tester, sampleJoined('match-joined', now), uid: kJoinedId);
      expect(card(), findsNothing);
    });

    testWidgets('in English', (tester) async {
      await pumpRoom(tester, sampleJoined('match-joined', now), uid: kJoinedId, joined: true, hebrew: false);
      expect(find.text("You're on the list · spot 12 of 15"), findsOneWidget);
    });
  });

  group('"you" in the room', () {
    testWidgets('not drawn yet: your row says "אתה" on the accent tint', (tester) async {
      await pumpRoom(tester, sampleJoined('match-joined', now), uid: kJoinedId);
      final row = find.bySemanticsIdentifier('answers_yes');
      expect(find.descendant(of: row, matching: find.text('אתה')), findsOneWidget);
      expect(find.descendant(of: row, matching: find.text('שחר לוי')), findsNothing);
      expect(find.textContaining('(אתה)'), findsNothing);
      final tint = tester.widget<DecoratedBox>(find.ancestor(of: find.text('אתה'), matching: find.byType(DecoratedBox)).first);
      expect((tint.decoration as BoxDecoration).color, AppColors.dark.accentSoft);
    });

    testWidgets('on the pitch: "אתה" instead of your name', (tester) async {
      await pumpRoom(tester, sampleMatch('match', now), uid: 'p1'); // מוחמד, team B
      final pitch = find.byType(MatchPitch);
      expect(find.descendant(of: pitch, matching: find.text('אתה')), findsOneWidget);
      expect(find.descendant(of: pitch, matching: find.text('מוחמד')), findsNothing);
      expect(find.descendant(of: pitch, matching: find.text('דניאל')), findsOneWidget);
      expect(find.bySemanticsLabel('מוחמד, אתה'), findsOneWidget);
    });

    testWidgets('on the bench and in a maybe row', (tester) async {
      await pumpRoom(tester, sampleMatch('match', now), uid: 'p12');
      expect(find.descendant(of: find.bySemanticsIdentifier('match_bench'), matching: find.text('אתה')), findsOneWidget);
      await pumpRoom(tester, sampleMatch('match-waiting', now), uid: 'p17'); // ניר, maybe
      expect(find.descendant(of: find.bySemanticsIdentifier('answers_maybe'), matching: find.text('אתה')), findsOneWidget);
    });
  });

  group('send to WhatsApp', () {
    final opened = <Uri>[];
    var opens = true;
    final realLaunch = launchOutside;
    setUp(() {
      opened.clear();
      opens = true;
      launchOutside = (uri) async {
        opened.add(uri);
        return opens;
      };
    });
    tearDown(() => launchOutside = realLaunch);
    String sent() => opened.single.queryParameters['text']!;

    testWidgets('any player sends who is coming straight away while the teams are not full', (tester) async {
      final b = sampleMatch('match-few', now); // 4 against 4
      await pumpRoom(tester, b, uid: 'p3');
      await tester.ensureVisible(find.text('שלח לווטסאפ'));
      await tester.tap(find.text('שלח לווטסאפ'));
      await tester.pumpAndSettle();
      expect(find.text('הרכבים'), findsNothing);
      expect(opened.single.host, 'wa.me');
      expect(opened.single.path, '/');
      expect(sent(), attendanceText(b, link: 'https://stadium-d5b5f.web.app/?join=b1'));
    });

    testWidgets('two full teams: pick the list or the lineup, the lineup as drawn', (tester) async {
      final b = sampleMatch('match-full', now);
      await pumpRoom(tester, b, uid: 'p7');
      await tester.ensureVisible(find.text('שלח לווטסאפ'));
      await tester.tap(find.text('שלח לווטסאפ'));
      await tester.pumpAndSettle();
      expect(find.text('רשימת הגעה'), findsOneWidget);
      await tester.tap(find.text('הרכבים'));
      await tester.pumpAndSettle();
      expect(sent(), lineupText(b));
      expect(find.text('רשימת הגעה'), findsNothing);
    });

    testWidgets('not in the game: no button', (tester) async {
      await pumpRoom(tester, sampleMatch('match', now), uid: 'stranger');
      expect(find.text('שלח לווטסאפ'), findsNothing);
    });

    testWidgets('no WhatsApp: the share sheet, next to the button on an iPad', (tester) async {
      opens = false;
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      Map<Object?, Object?>? args;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/share'), (call) async {
        args = call.arguments as Map;
        return 'dev.fluttercommunity.plus/share/unavailable';
      });
      final b = sampleMatch('match-few', now);
      await pumpRoom(tester, b, size: const Size(820, 1800));
      await tester.ensureVisible(find.text('שלח לווטסאפ'));
      await tester.pumpAndSettle();
      final button = tester.getRect(find.ancestor(of: find.text('שלח לווטסאפ'), matching: find.byType(BrandButton)));
      await tester.tap(find.text('שלח לווטסאפ'));
      await tester.pumpAndSettle();
      debugDefaultTargetPlatformOverride = null;
      expect(opened, hasLength(1));
      expect(args!['text'], attendanceText(b, link: 'https://stadium-d5b5f.web.app/?join=b1'));
      expect(Rect.fromLTWH(args!['originX'] as double, args!['originY'] as double,
        args!['originWidth'] as double, args!['originHeight'] as double), button);
    });
  });

  for (final v in ['match', 'match-fives', 'match-full', 'match-maybe', 'match-waiting', 'match-few', 'match-empty', 'match-limit', 'match-vote', 'match-over']) {
    for (final (light, hebrew, width) in [(false, true, 360.0), (true, false, 390.0), (true, true, 1440.0)]) {
      testWidgets('$v fits (${light ? 'light' : 'dark'}, ${hebrew ? 'he' : 'en'}, $width)', (tester) async {
        await pumpRoom(tester, sampleMatch(v, now), light: light, hebrew: hebrew, size: Size(width, 2400));
        expect(tester.takeException(), isNull);
      });
    }
  }
  for (final v in ['match-joined', 'match-joined-maybe', 'match-joined-waiting']) {
    for (final (light, hebrew, width) in [(false, true, 320.0), (true, false, 390.0), (true, true, 1440.0)]) {
      testWidgets('$v fits (${light ? 'light' : 'dark'}, ${hebrew ? 'he' : 'en'}, $width)', (tester) async {
        await pumpRoom(tester, sampleJoined(v, now), uid: kJoinedId, joined: true, light: light, hebrew: hebrew, size: Size(width, 2400));
        expect(tester.takeException(), isNull);
      });
    }
  }
}
