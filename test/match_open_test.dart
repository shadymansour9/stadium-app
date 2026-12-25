// The organizer's open game in the match room: the switch and its form, the
// request cards, taking a player out, "didn't come" after the game, a new
// link, and a push's link scrolling to the switch or the requests.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/games/open_games.dart';
import 'package:stadium_app/home/match_open.dart';
import 'package:stadium_app/home/match_room.dart';
import 'package:stadium_app/screens/match_preview_screen.dart';
import 'package:stadium_app/services/catalog.dart' show kSportPadel;
import 'package:stadium_app/services/contact_share.dart';
import 'package:stadium_app/services/errors.dart';
import 'package:stadium_app/services/lang.dart';
import 'package:stadium_app/services/server_calls.dart';
import 'package:stadium_app/widgets/booking_share_panel.dart';
import 'package:stadium_app/widgets/design/design.dart';

/// What the organizer did, in order.
class Done {
  final calls = <String>[];
  Object? fail;
  OpenGameActions get actions => OpenGameActions(
    setOpen: (on, {missing, note}) async => _do('open $on${missing == null ? '' : ' $missing'}${note == null ? '' : ' "$note"'}'),
    answer: (uid, approve) async => _do('${approve ? 'approve' : 'decline'} $uid'),
    remove: (uid) async => _do('remove $uid'),
    markMissed: (uid, missed) async => _do('${missed ? 'missed' : 'not missed'} $uid'),
    newLink: () async {
      _do('new link');
      return 'fresh-token-ABCDEFGHIJKLMNOP';
    },
  );
  void _do(String what) {
    calls.add(what);
    final f = fail;
    if (f != null) throw f;
  }
}

Future<Done> pumpOpen(WidgetTester tester, Map<String, dynamic> b, {String uid = 'p0', List<JoinRequest>? requests = const [],
    DateTime? now, String focus = '', bool light = false, bool hebrew = true, Size size = const Size(390, 2400), bool withOpen = true}) async {
  isHebrew = hebrew;
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() => isHebrew = true);
  final done = Done();
  await tester.pumpWidget(MaterialApp(
    theme: light ? AppTheme.light() : AppTheme.dark(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: true),
      child: Directionality(textDirection: hebrew ? TextDirection.rtl : TextDirection.ltr, child: child!)),
    home: MatchRoomView(bookingId: 'b1', b: b, uid: uid, votes: const {}, now: now, focus: focus,
      open: withOpen ? done.actions : null, requests: requests,
      onAnswer: (v) async {}, onTeams: (t, s, d) async {}, onClearTeams: () async {}, onVote: (id) async {}),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  return done;
}

/// The link "העתק קישור" copies.
Future<String> copiedLink(WidgetTester tester) async {
  String? copied;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  await tapId(tester, 'share_copy_link');
  await tester.pump(const Duration(seconds: 3));
  return copied ?? '';
}

Future<void> tapId(WidgetTester tester, String id) async {
  await tester.ensureVisible(find.bySemanticsIdentifier(id));
  await tester.pumpAndSettle();
  await tester.tap(find.bySemanticsIdentifier(id));
  await tester.pumpAndSettle();
}

void main() {
  final now = DateTime.now();

  group('the switch', () {
    testWidgets('off: how many are missing; on opens the form at that number, with the note', (tester) async {
      final done = await pumpOpen(tester, sampleMatch('match-open-off', now));
      expect(find.text('פתוח לשחקנים נוספים'), findsOneWidget);
      expect(find.textContaining('חסרים 3 לשתי קבוצות מלאות'), findsOneWidget);
      await tapId(tester, 'room_open');
      expect(find.text('פתח את המשחק'), findsOneWidget);
      expect(find.text('3 שחקנים'), findsOneWidget, reason: 'starts at the players missing');
      expect(find.textContaining('בלי מספרי טלפון'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '  מחפשים   שוער ');
      await tester.tap(find.byIcon(Icons.add_rounded));
      await tester.pump();
      await tester.tap(find.text('פתח את המשחק'));
      await tester.pumpAndSettle();
      expect(done.calls, ['open true 4 "מחפשים שוער"']);
      expect(find.text('פתח את המשחק'), findsNothing, reason: 'the form closed');
    });

    testWidgets('a refusal stays in the form, in words', (tester) async {
      final done = await pumpOpen(tester, sampleMatch('match-open-off', now));
      done.fail = const Refusal('too_late');
      await tapId(tester, 'room_open');
      await tester.tap(find.text('פתח את המשחק'));
      await tester.pumpAndSettle();
      expect(find.text('אפשר לפתוח עד שעתיים לפני המשחק'), findsOneWidget);
      expect(find.text('פתח את המשחק'), findsOneWidget);
    });

    testWidgets('on: how many and the note; changing them; closing asks while requests wait', (tester) async {
      final done = await pumpOpen(tester, sampleMatch('match-open', now), requests: sampleRequests(now));
      expect(find.text('חסרים 3 שחקנים'), findsOneWidget);
      expect(find.textContaining('מחפשים שוער ושני שחקני הגנה'), findsWidgets);
      expect(find.textContaining('נסגר לבד כשהרשימה מלאה'), findsOneWidget);
      await tapId(tester, 'room_open_edit');
      expect(find.text('שמור'), findsOneWidget);
      await tester.tap(find.text('ביטול'));
      await tester.pumpAndSettle();
      await tapId(tester, 'room_open');
      expect(find.textContaining('הן יבוטלו'), findsOneWidget);
      await tester.tap(find.text('השאר פתוח'));
      await tester.pumpAndSettle();
      expect(done.calls, isEmpty);
      await tapId(tester, 'room_open');
      await tester.tap(find.bySemanticsIdentifier('open_close_confirm'));
      await tester.pumpAndSettle();
      expect(done.calls, ['open false']);
    });

    testWidgets('closed with no requests waiting: no question', (tester) async {
      final done = await pumpOpen(tester, sampleMatch('match-open', now));
      await tapId(tester, 'room_open');
      expect(done.calls, ['open false']);
    });

    testWidgets('only the organizer, and only while it can open or was opened', (tester) async {
      await pumpOpen(tester, sampleMatch('match-open-off', now), uid: 'p3');
      expect(find.text('פתוח לשחקנים נוספים'), findsNothing, reason: 'a player');
      await pumpOpen(tester, sampleMatch('match-open-off', now), withOpen: false);
      expect(find.text('פתוח לשחקנים נוספים'), findsNothing, reason: 'no server');
      // An hour before: too late to open, nothing to show.
      final b = sampleMatch('match-open-off', now);
      final soon = DateTime(now.year, now.month, now.day + 2, 19);
      await pumpOpen(tester, b, now: soon);
      expect(find.text('פתוח לשחקנים נוספים'), findsNothing);
      // Opened, then closed by the clock: says so, and can't be turned on.
      await pumpOpen(tester, {...b, 'openGame': {'on': false, 'missing': 3, 'closedBy': 'time'}}, now: soon);
      expect(find.text('נסגר שעתיים לפני המשחק'), findsOneWidget);
      final row = tester.widget<SwitchRow>(find.byType(SwitchRow));
      expect(row.onChanged, isNull);
      // A full list closed it.
      await pumpOpen(tester, {...b, 'maxPlayers': 7, 'openGame': {'on': false, 'missing': 0, 'closedBy': 'full'}});
      expect(find.text('נסגר: הרשימה מלאה'), findsOneWidget);
    });

    testWidgets('padel: missing for a full game, not two teams', (tester) async {
      final b = {...sampleMatch('match-open-off', now), 'sport': kSportPadel, 'maxPlayers': 4,
        'playerIds': ['p0', 'p1'], 'players': ['א', 'ב'], 'roster': {'p0': 'א', 'p1': 'ב'}, 'attending': {'p0': 'yes'}};
      await pumpOpen(tester, b);
      expect(find.textContaining('חסרים 2 למשחק מלא'), findsOneWidget);
    });
  });

  group('the requests', () {
    final opened = <Uri>[];
    final realLaunch = launchOutside;
    setUp(() {
      opened.clear();
      launchOutside = (uri) async {
        opened.add(uri);
        return true;
      };
    });
    tearDown(() => launchOutside = realLaunch);

    testWidgets('a card: who, their numbers, who they played with, the message', (tester) async {
      await pumpOpen(tester, sampleMatch('match-open', now), requests: sampleRequests(now));
      expect(find.text('בקשות להצטרף'), findsOneWidget);
      expect(find.text('2 בקשות מחכות לתשובה שלך'), findsOneWidget);
      final card = find.bySemanticsIdentifier('request_r1');
      Finder inCard(Finder f) => find.descendant(of: card, matching: f);
      expect(inCard(find.text('סאמי ח׳ורי')), findsOneWidget);
      expect(inCard(find.textContaining('נצרת')), findsOneWidget);
      expect(inCard(find.text('23')), findsOneWidget);
      expect(inCard(find.text('95%')), findsOneWidget, reason: '20 of 21');
      expect(inCard(find.text('1')), findsOneWidget, reason: 'one no-show');
      expect(inCard(find.text('שיחק עם 2 מהמגיעים: יוסי כהן, רמי חדד')), findsOneWidget);
      expect(inCard(find.textContaining('אני שוער')), findsOneWidget);
      // The new player: no attendance yet, no phone, no WhatsApp.
      final other = find.bySemanticsIdentifier('request_r2');
      expect(find.descendant(of: other, matching: find.text('—')), findsOneWidget);
      expect(find.descendant(of: other, matching: find.textContaining('חדש באפליקציה')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.bySemanticsIdentifier('request_whatsapp')), findsOneWidget);
      expect(find.descendant(of: other, matching: find.bySemanticsIdentifier('request_whatsapp')), findsNothing);
    });

    testWidgets('approve; decline asks first; WhatsApp opens their number', (tester) async {
      final done = await pumpOpen(tester, sampleMatch('match-open', now), requests: sampleRequests(now));
      final first = find.bySemanticsIdentifier('request_r1');
      await tester.ensureVisible(first);
      await tester.tap(find.descendant(of: first, matching: find.text('אשר')));
      await tester.pumpAndSettle();
      expect(done.calls, ['approve r1']);
      expect(find.textContaining('נוסף לרשימה'), findsOneWidget);
      await tester.tap(find.descendant(of: find.bySemanticsIdentifier('request_r2'), matching: find.text('דחה')));
      await tester.pumpAndSettle();
      expect(find.textContaining('לא יוכל לבקש שוב'), findsOneWidget);
      await tester.tap(find.bySemanticsIdentifier('request_decline_confirm'));
      await tester.pumpAndSettle();
      expect(done.calls, ['approve r1', 'decline r2']);
      await tester.tap(find.descendant(of: first, matching: find.text('וואטסאפ')));
      await tester.pumpAndSettle();
      expect(opened.single.path, '/972521234567');
      expect(opened.single.queryParameters['text'], contains('סאמי'));
    });

    testWidgets('an answer the server refuses shows why', (tester) async {
      final done = await pumpOpen(tester, sampleMatch('match-open', now), requests: sampleRequests(now));
      done.fail = const Refusal('answered');
      await tester.ensureVisible(find.bySemanticsIdentifier('request_r1'));
      await tester.tap(find.descendant(of: find.bySemanticsIdentifier('request_r1'), matching: find.text('אשר')));
      await tester.pumpAndSettle();
      expect(find.text('כבר ענו על הבקשה הזו'), findsOneWidget);
    });

    testWidgets('only the organizer sees them', (tester) async {
      await pumpOpen(tester, sampleMatch('match-open', now), uid: 'p3', requests: sampleRequests(now));
      expect(find.text('בקשות להצטרף'), findsNothing);
      expect(find.text('פתוח לשחקנים נוספים'), findsNothing);
    });
  });

  group('a player, for the organizer', () {
    testWidgets('take someone out (asked first); never yourself', (tester) async {
      final done = await pumpOpen(tester, sampleMatch('match-open-off', now));
      await tester.tap(find.text('מוחמד עלי').first);
      await tester.pumpAndSettle();
      expect(find.bySemanticsIdentifier('sheet_missed'), findsNothing, reason: 'before the game');
      await tester.tap(find.bySemanticsIdentifier('sheet_remove'));
      await tester.pumpAndSettle();
      expect(find.text('להוציא את מוחמד עלי מהמשחק?'), findsOneWidget);
      await tester.tap(find.bySemanticsIdentifier('remove_confirm'));
      await tester.pumpAndSettle();
      expect(done.calls, ['remove p1']);
      await tester.tap(find.descendant(of: find.bySemanticsIdentifier('answers_yes'), matching: find.text('אתה')));
      await tester.pumpAndSettle();
      expect(find.text('יוסי כהן (אתה)'), findsOneWidget);
      expect(find.bySemanticsIdentifier('sheet_remove'), findsNothing, reason: 'that is you');
    });

    testWidgets('a player sees no such buttons', (tester) async {
      await pumpOpen(tester, sampleMatch('match-open-off', now), uid: 'p3');
      await tester.tap(find.text('מוחמד עלי').first);
      await tester.pumpAndSettle();
      expect(find.bySemanticsIdentifier('sheet_remove'), findsNothing);
    });

    testWidgets('after the game: "didn\'t come" (asked first, the ban explained), undo, and the row', (tester) async {
      final b = sampleMatch('match-after', now);
      final done = await pumpOpen(tester, b);
      expect(find.bySemanticsIdentifier('answers_missed'), findsOneWidget);
      expect(find.descendant(of: find.bySemanticsIdentifier('answers_missed'), matching: find.text('אלון גל')), findsOneWidget);
      // Marked: undo straight away.
      await tester.tap(find.descendant(of: find.bySemanticsIdentifier('answers_missed'), matching: find.text('אלון גל')));
      await tester.pumpAndSettle();
      expect(find.text('לא הגיע'), findsWidgets, reason: 'the badge');
      expect(find.bySemanticsIdentifier('sheet_remove'), findsNothing, reason: 'over');
      await tester.tap(find.bySemanticsIdentifier('sheet_not_missed'));
      await tester.pumpAndSettle();
      expect(done.calls, ['not missed p6']);
      // Not marked: asks, and says what it does to them.
      await tester.tap(find.text('עומר').first);
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsIdentifier('sheet_missed'));
      await tester.pumpAndSettle();
      expect(find.textContaining('יוריד את אחוז ההגעה'), findsOneWidget);
      expect(find.textContaining('14 יום'), findsNothing, reason: 'came in through the link, not the open game');
      await tester.tap(find.bySemanticsIdentifier('missed_confirm'));
      await tester.pumpAndSettle();
      expect(done.calls, ['not missed p6', 'missed p4']);
    });

    testWidgets('one who came through the open game: the ban is explained', (tester) async {
      final b = {...sampleMatch('match-after', now), 'missed': <String, dynamic>{}};
      await pumpOpen(tester, b);
      await tester.tap(find.text('אלון').first);
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsIdentifier('sheet_missed'));
      await tester.pumpAndSettle();
      expect(find.textContaining('14 יום'), findsOneWidget);
    });

    testWidgets('more than a week after: no more marking', (tester) async {
      final b = sampleMatch('match-after', now);
      await pumpOpen(tester, b, now: now.add(const Duration(days: 8)));
      await tester.tap(find.text('עומר').first);
      await tester.pumpAndSettle();
      expect(find.bySemanticsIdentifier('sheet_missed'), findsNothing);
    });
  });

  group('a player the organizer approved', () {
    Map<String, dynamic> approved({String? answer}) {
      final b = sampleMatch('match-open', now);
      return {...b, 'openJoined': {'p6': true},
        'attending': {...b['attending'] as Map, if (answer != null) 'p6': answer}};
    }

    testWidgets('until they answer: asked to say "מגיע"', (tester) async {
      await pumpOpen(tester, approved(), uid: 'p6');
      expect(find.text('אושרת למשחק. ענה "מגיע" כדי שהמארגן יספור עליך.'), findsOneWidget);
    });

    testWidgets('once they answered, or anyone else: no notice', (tester) async {
      await pumpOpen(tester, approved(answer: 'yes'), uid: 'p6');
      expect(find.bySemanticsIdentifier('room_approved_note'), findsNothing);
    });

    testWidgets('a player who came by the link: no notice', (tester) async {
      await pumpOpen(tester, approved(), uid: 'p5');
      expect(find.bySemanticsIdentifier('room_approved_note'), findsNothing);
    });
  });

  group('links', () {
    testWidgets("the invite carries the game's secret; the organizer makes a new one", (tester) async {
      await pumpOpen(tester, sampleMatch('match-open', now));
      await tester.tap(find.text('הזמן חברים'));
      await tester.pumpAndSettle();
      expect(await copiedLink(tester), contains('k=preview-token-0123456789'));
      await tapId(tester, 'share_new_link');
      expect(find.textContaining('יפסיקו להכניס שחקנים'), findsOneWidget);
      await tester.tap(find.bySemanticsIdentifier('share_new_link_confirm'));
      await tester.pumpAndSettle();
      expect(await copiedLink(tester), contains('k=fresh-token-ABCDEFGHIJKLMNOP'));
    });

    testWidgets('a player shares the same secret, and can\'t make a new one', (tester) async {
      await pumpOpen(tester, sampleMatch('match-open', now), uid: 'p3');
      await tester.tap(find.text('הזמן חברים'));
      await tester.pumpAndSettle();
      expect(await copiedLink(tester), contains('k=preview-token'));
      expect(find.bySemanticsIdentifier('share_new_link'), findsNothing);
    });

    testWidgets('without a secret the link is the plain one', (tester) async {
      await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: const Scaffold(body: SingleChildScrollView(
        child: BookingSharePanel(bookingId: 'b1', code: '1234', summary: 'ארנה')))));
      expect(await copiedLink(tester), endsWith('?join=b1'));
    });

    for (final (focus, id) in [('requests', 'room_requests'), ('open', 'room_open')]) {
      testWidgets('a push opens the room at $focus', (tester) async {
        await pumpOpen(tester, sampleMatch('match-open', now), requests: sampleRequests(now), focus: focus,
          size: const Size(390, 640));
        await tester.pumpAndSettle();
        final r = tester.getRect(find.bySemanticsIdentifier(id));
        expect(r.top, greaterThanOrEqualTo(0));
        expect(r.top, lessThan(640 / 2), reason: 'scrolled up into view');
      });
    }

    testWidgets('requests already answered: the switch instead', (tester) async {
      await pumpOpen(tester, sampleMatch('match-open', now), focus: 'requests', size: const Size(390, 640));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.bySemanticsIdentifier('room_open')).top, lessThan(640 / 2));
    });
  });

  test('a refusal reads as words, wherever it shows', () {
    expect(errorMessageFor(const Refusal('tries', wait: 12)), contains('12'));
    expect(errorMessageFor(const Refusal('full')), 'המשחק מלא');
  });

  for (final v in ['match-open-off', 'match-open', 'match-after']) {
    for (final (light, hebrew, width) in [(false, true, 320.0), (true, false, 390.0), (true, true, 1440.0)]) {
      testWidgets('$v fits (${light ? 'light' : 'dark'}, ${hebrew ? 'he' : 'en'}, $width)', (tester) async {
        await pumpOpen(tester, sampleMatch(v, now), requests: v == 'match-open' ? sampleRequests(now) : const [],
          light: light, hebrew: hebrew, size: Size(width, 2600));
        expect(tester.takeException(), isNull);
      });
    }
  }
}
