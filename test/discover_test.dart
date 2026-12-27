import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stadium_app/games/discover_screen.dart';
import 'package:stadium_app/games/open_games.dart';
import 'package:stadium_app/services/catalog.dart' show kSportPadel;
import 'package:stadium_app/services/join_game.dart';
import 'package:stadium_app/services/lang.dart';
import 'package:stadium_app/services/server_calls.dart' as server;
import 'package:stadium_app/theme/app_theme.dart';

// "משחקים שמחפשים שחקנים": the games taking requests in the next 7 days
// (not yours, not a blocked organizer's), by city, day and sport; a card
// with no phone on it; "הבקשות שלי"; the request (a few words required,
// the phone only if shared); and joining by link or code through the server.

final now = DateTime(2026, 12, 22, 12); // a Tuesday

OpenGameCard game(String id, {int days = 1, int hour = 20, String city = 'Nazareth', String sport = 'Football',
    int missing = 3, String organizerId = 'o1', String organizer = 'עומר', String note = '', DateTime? from}) {
  final today = from ?? now;
  final start = DateTime(today.year, today.month, today.day + days, hour);
  return OpenGameCard(id: id, stadiumName: 'מגרש $id', venueName: 'מתחם', city: city, sport: sport,
    date: '${start.day}/${start.month}', time: '$hour:00 - ${hour + 2}:00', note: note,
    organizerId: organizerId, organizerName: organizer, startAt: start, missing: missing, players: 9, maxPlayers: 12);
}

class FakeDiscover extends DiscoverBackend {
  List<OpenGameCard> list;
  List<MyJoinRequest> requests;
  Set<String> blockedIds;
  String phoneNo;
  String? city;
  bool signsIn;
  Object? askFails;
  final asked = <(String, String, bool)>[];
  final cancelled = <String>[];
  FakeDiscover({this.list = const [], this.requests = const [], this.blockedIds = const {}, this.phoneNo = '0521234567',
    this.city, this.signsIn = true, this.askFails});

  @override String get uid => 'me';
  @override bool get member => true;
  @override Stream<List<OpenGameCard>> games() => Stream.value(list);
  @override Stream<List<MyJoinRequest>> mine() => Stream.value(requests);
  @override Stream<Set<String>> blocked() => Stream.value(blockedIds);
  @override Future<String> phone() async => phoneNo;
  @override Future<String?> homeCity() async => city;
  @override Future<void> ask(String bookingId, String message, bool sharePhone) async {
    asked.add((bookingId, message, sharePhone));
    if (askFails != null) throw askFails!;
  }
  @override Future<void> cancel(String bookingId) async => cancelled.add(bookingId);
  @override Future<bool> account(BuildContext context) async => signsIn;
  @override Widget room(String bookingId) => Scaffold(body: Text('ROOM $bookingId'));
}

Future<FakeDiscover> openDiscover(WidgetTester tester, FakeDiscover api,
    {bool hebrew = true, bool light = false, Size size = const Size(390, 844), String? city}) async {
  isHebrew = hebrew;
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() => isHebrew = true);
  await tester.pumpWidget(MaterialApp(
    theme: light ? AppTheme.light() : AppTheme.dark(),
    builder: (context, child) => Directionality(textDirection: hebrew ? TextDirection.rtl : TextDirection.ltr, child: child!),
    home: DiscoverScreen(backend: api, now: now, city: city),
  ));
  await tester.pumpAndSettle();
  return api;
}

Finder byId(String id) => find.bySemanticsIdentifier(id);

void main() {
  group('the list', () {
    testWidgets('taking requests in the next 7 days, soonest first; not yours, not blocked, not closing', (tester) async {
      await openDiscover(tester, FakeDiscover(list: [
        game('later', days: 3),
        game('soon', days: 1, note: 'חסר שוער, רמה בינונית'),
        game('far', days: 8),
        game('mine', organizerId: 'me'),
        game('blocked', organizerId: 'bad'),
        game('closing', days: 0, hour: 13), // an hour from now: closed to requests
        game('full', missing: 0),
      ], blockedIds: {'bad'}));
      for (final id in ['soon', 'later']) {
        expect(byId('open_game_$id'), findsOneWidget);
      }
      for (final id in ['far', 'mine', 'blocked', 'closing', 'full']) {
        expect(byId('open_game_$id'), findsNothing, reason: id);
      }
      expect(tester.getTopLeft(byId('open_game_soon')).dy, lessThan(tester.getTopLeft(byId('open_game_later')).dy));
    });

    testWidgets('a card: the time, the court, how many are missing, the first name, the note; no phone', (tester) async {
      await openDiscover(tester, FakeDiscover(list: [game('g1', note: 'חסר שוער, רמה בינונית')]));
      expect(find.text('20:00'), findsOneWidget);
      expect(find.textContaining('מגרש g1'), findsOneWidget);
      expect(find.text('חסרים 3'), findsOneWidget);
      expect(find.text('המארגן: עומר'), findsOneWidget);
      expect(find.textContaining('חסר שוער, רמה בינונית'), findsOneWidget);
      expect(find.text('9/12'), findsOneWidget);
      expect(find.textContaining('052'), findsNothing);
      expect(find.text('בקש להצטרף'), findsOneWidget);
    });

    testWidgets('one missing reads as one player', (tester) async {
      await openDiscover(tester, FakeDiscover(list: [game('g1', missing: 1)]));
      expect(find.text('חסר שחקן אחד'), findsOneWidget);
    });

    testWidgets('starts on the city picked on Home; "all cities" shows the rest', (tester) async {
      await openDiscover(tester, FakeDiscover(city: 'Haifa', list: [game('n'), game('h', city: 'Haifa')]));
      expect(byId('open_game_h'), findsOneWidget);
      expect(byId('open_game_n'), findsNothing);
      await tester.tap(byId('discover_city'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('כל הערים').last);
      await tester.pumpAndSettle();
      expect(byId('open_game_n'), findsOneWidget);
      expect(byId('open_game_h'), findsOneWidget);
    });

    testWidgets("Home's city wins over the one saved", (tester) async {
      await openDiscover(tester, FakeDiscover(city: 'Haifa', list: [game('n'), game('h', city: 'Haifa')]), city: 'Nazareth');
      expect(byId('open_game_n'), findsOneWidget);
      expect(byId('open_game_h'), findsNothing);
    });

    testWidgets('a day of the week', (tester) async {
      await openDiscover(tester, FakeDiscover(list: [game('tomorrow', days: 1), game('thursday', days: 2)]));
      await tester.tap(byId('discover_day'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('מחר').last);
      await tester.pumpAndSettle();
      expect(byId('open_game_tomorrow'), findsOneWidget);
      expect(byId('open_game_thursday'), findsNothing);
    });

    testWidgets('one sport: no sport chips', (tester) async {
      await openDiscover(tester, FakeDiscover(list: [game('f')]));
      expect(byId('discover_sport_Football'), findsNothing);
    });

    testWidgets('more than one: a chip for each', (tester) async {
      await openDiscover(tester, FakeDiscover(list: [game('f'), game('p', sport: kSportPadel)]));
      expect(byId('discover_sport_Football'), findsOneWidget);
      await tester.tap(byId('discover_sport_Padel'));
      await tester.pumpAndSettle();
      expect(byId('open_game_p'), findsOneWidget);
      expect(byId('open_game_f'), findsNothing);
    });

    testWidgets('nothing open: says so', (tester) async {
      await openDiscover(tester, FakeDiscover());
      expect(find.text('אין כרגע משחקים שמחפשים שחקנים'), findsOneWidget);
      expect(byId('discover_city'), findsNothing, reason: 'nothing to filter');
    });

    testWidgets('nothing in the filter: says to try another', (tester) async {
      await openDiscover(tester, FakeDiscover(list: [game('n')]), city: 'Haifa');
      expect(find.text('אין משחקים שמתאימים לסינון'), findsOneWidget);
    });
  });

  group('my requests', () {
    final requests = [
      MyJoinRequest(bookingId: 'ok', status: kReqApproved, stadiumName: 'מגרש ok', organizerName: 'רמי',
        startAt: DateTime(2026, 12, 25, 20)),
      MyJoinRequest(bookingId: 'g1', status: kReqPending, stadiumName: 'מגרש g1', organizerName: 'עומר',
        startAt: DateTime(2026, 12, 26, 20)),
      MyJoinRequest(bookingId: 'gone', status: kReqCancelled, stadiumName: 'בוטל', startAt: DateTime(2026, 12, 26, 20)),
      MyJoinRequest(bookingId: 'old', status: kReqApproved, stadiumName: 'עבר', startAt: DateTime(2026, 12, 20, 20)),
    ];

    testWidgets('waiting first, then approved; not the cancelled or past ones', (tester) async {
      await openDiscover(tester, FakeDiscover(requests: requests, list: [game('g1', days: 4)]));
      expect(find.text('הבקשות שלי'), findsOneWidget);
      expect(byId('my_request_gone'), findsNothing);
      expect(byId('my_request_old'), findsNothing);
      expect(tester.getTopLeft(byId('my_request_g1')).dy, lessThan(tester.getTopLeft(byId('my_request_ok')).dy));
      // The card shows where the request stands instead of the button.
      expect(byId('open_game_ask_g1'), findsNothing);
      expect(find.text('ממתין לאישור'), findsNWidgets(2));
    });

    testWidgets('a waiting one: asks, then takes it back', (tester) async {
      final api = await openDiscover(tester, FakeDiscover(requests: requests));
      await tester.tap(byId('my_request_g1'));
      await tester.pumpAndSettle();
      expect(find.text('לבטל את הבקשה?'), findsOneWidget);
      await tester.tap(byId('request_cancel_confirm'));
      await tester.pumpAndSettle();
      expect(api.cancelled, ['g1']);
    });

    testWidgets('keeping it: nothing sent', (tester) async {
      final api = await openDiscover(tester, FakeDiscover(requests: requests));
      await tester.tap(byId('my_request_g1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('השאר'));
      await tester.pumpAndSettle();
      expect(api.cancelled, isEmpty);
    });

    testWidgets('an approved one opens the room', (tester) async {
      await openDiscover(tester, FakeDiscover(requests: requests));
      await tester.tap(byId('my_request_ok'));
      await tester.pumpAndSettle();
      expect(find.text('ROOM ok'), findsOneWidget);
    });
  });

  group('asking to join', () {
    Future<void> openSheet(WidgetTester tester) async {
      await tester.tap(byId('open_game_ask_g1'));
      await tester.pumpAndSettle();
    }
    bool sendOn(WidgetTester tester) =>
        tester.widget<ButtonStyleButton>(find.descendant(of: byId('request_send'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton))).enabled;

    testWidgets('a guest signs in first', (tester) async {
      await openDiscover(tester, FakeDiscover(list: [game('g1')], signsIn: false));
      await openSheet(tester);
      expect(byId('request_send'), findsNothing);
    });

    testWidgets('a few words are required; the phone only if shared; then it says what happens', (tester) async {
      final api = await openDiscover(tester, FakeDiscover(list: [game('g1')]));
      await openSheet(tester);
      expect(find.text('בקשה להצטרף'), findsOneWidget);
      expect(sendOn(tester), isFalse);
      await tester.enterText(find.byType(TextField), 'היי');
      await tester.pump();
      expect(sendOn(tester), isFalse, reason: 'under 5 characters');
      await tester.enterText(find.byType(TextField), '  אני שוער,\n משחק כל שבוע  ');
      await tester.pump();
      expect(sendOn(tester), isTrue);
      await tester.tap(byId('request_share_phone'));
      await tester.pump();
      await tester.tap(byId('request_send'));
      await tester.pumpAndSettle();
      expect(api.asked, [('g1', 'אני שוער, משחק כל שבוע', true)]);
      expect(byId('request_send'), findsNothing, reason: 'the sheet closed');
      expect(find.text('הבקשה נשלחה. נודיע לך כשהמארגן יענה.'), findsOneWidget);
    });

    testWidgets('not shared by default', (tester) async {
      final api = await openDiscover(tester, FakeDiscover(list: [game('g1')]));
      await openSheet(tester);
      await tester.enterText(find.byType(TextField), 'משחק כל שבוע בהגנה');
      await tester.pump();
      await tester.tap(byId('request_send'));
      await tester.pumpAndSettle();
      expect(api.asked.single.$3, isFalse);
    });

    testWidgets("no phone on the profile: the switch says so and can't be turned on", (tester) async {
      final api = await openDiscover(tester, FakeDiscover(list: [game('g1')], phoneNo: ''));
      await openSheet(tester);
      expect(find.text('אין מספר טלפון בפרופיל שלך'), findsOneWidget);
      await tester.tap(byId('request_share_phone'));
      await tester.enterText(find.byType(TextField), 'משחק כל שבוע בהגנה');
      await tester.pump();
      await tester.tap(byId('request_send'));
      await tester.pumpAndSettle();
      expect(api.asked.single.$3, isFalse);
    });

    for (final (reason, text) in [
      ('too_many', 'יש לך כבר 3 בקשות פתוחות. חכה לתשובה או בטל אחת'),
      ('overlap', null),
      ('declined', null),
    ]) {
      testWidgets('the server says no ($reason): why, and the sheet stays', (tester) async {
        await openDiscover(tester, FakeDiscover(list: [game('g1')], askFails: server.Refusal(reason)));
        await openSheet(tester);
        await tester.enterText(find.byType(TextField), 'משחק כל שבוע בהגנה');
        await tester.pump();
        await tester.tap(byId('request_send'));
        await tester.pumpAndSettle();
        expect(find.text(openProblemText(reason)), findsOneWidget);
        if (text != null) expect(openProblemText(reason), text);
        expect(byId('request_send'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('the Home card', () {
    test('says how many and where, in both languages', () {
      expect(openGamesHomeTitle(3, 'נצרת'), '3 משחקים מחפשים שחקנים בנצרת');
      expect(openGamesHomeTitle(1, 'נצרת'), 'משחק אחד מחפש שחקנים בנצרת');
      expect(openGamesHomeTitle(4, null), '4 משחקים מחפשים שחקנים');
      isHebrew = false;
      addTearDown(() => isHebrew = true);
      expect(openGamesHomeTitle(3, 'Nazareth'), '3 games looking for players in Nazareth');
      expect(openGamesHomeTitle(1, 'Nazareth'), 'One game looking for players in Nazareth');
      expect(openGamesHomeTitle(2, ''), '2 games looking for players');
    });

    Future<FakeDiscover> home(WidgetTester tester, Widget Function(FakeDiscover api) child) async {
      // The list opens on today's clock.
      final today = DateTime.now();
      final api = FakeDiscover(list: [game('n', from: today), game('h', city: 'Haifa', from: today)]);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: Scaffold(body: Column(children: [child(api)]))));
      return api;
    }

    testWidgets('the button opens the list on the city', (tester) async {
      await home(tester, (api) => OpenGamesHomeCard(count: 1, city: 'Haifa', backend: api));
      expect(find.text('משחק אחד מחפש שחקנים בHaifa'), findsOneWidget);
      await tester.tap(find.text('לרשימת המשחקים'));
      await tester.pumpAndSettle();
      expect(byId('open_game_h'), findsOneWidget);
      expect(byId('open_game_n'), findsNothing);
    });

    testWidgets('so does the rest of the card', (tester) async {
      await home(tester, (api) => OpenGamesHomeCard(count: 2, backend: api));
      expect(find.text('2 משחקים מחפשים שחקנים'), findsOneWidget);
      await tester.tap(find.text('2 משחקים מחפשים שחקנים'));
      await tester.pumpAndSettle();
      expect(find.byType(DiscoverScreen), findsOneWidget);
    });

    testWidgets('with none here, one row that still opens the list', (tester) async {
      await home(tester, (api) => OpenGamesHomeRow(city: 'Haifa', backend: api));
      expect(find.text('משחקים שמחפשים שחקנים'), findsOneWidget);
      expect(find.text('כרגע אין משחקים פתוחים בHaifa'), findsOneWidget);
      await tester.tap(byId('open_games_home_row'));
      await tester.pumpAndSettle();
      expect(byId('open_game_h'), findsOneWidget, reason: 'opens on the city');
    });

    testWidgets('the row claims none only once the list loaded', (tester) async {
      await home(tester, (api) => const Column(children: [
        OpenGamesHomeRow(),
        OpenGamesHomeRow(city: 'Haifa', none: false),
      ]));
      expect(find.text('כרגע אין משחקים פתוחים'), findsOneWidget);
      expect(find.textContaining('בHaifa'), findsNothing);
      expect(find.text('משחקים שמחפשים שחקנים'), findsNWidgets(2));
    });
  });

  group('fits', () {
    final api = FakeDiscover(list: [
      game('g1', note: 'חסר שוער ושני שחקני הגנה. רמה בינונית, משחקים כבר שנתיים באותו מגרש כל יום חמישי בערב'),
      game('g2', days: 2, city: 'Haifa', missing: 1, organizer: 'Christopher-Alexander'),
      game('g3', days: 3, sport: kSportPadel),
    ], requests: [
      MyJoinRequest(bookingId: 'g2', status: kReqPending, stadiumName: 'מגרש עם שם ארוך מאוד בצפון הארץ', organizerName: 'דניאל',
        startAt: DateTime(2026, 12, 24, 20)),
    ]);
    for (final (light, hebrew, size) in [(false, true, const Size(320, 640)), (true, false, const Size(390, 844)), (true, true, const Size(1440, 900))]) {
      testWidgets('${light ? 'light' : 'dark'}, ${hebrew ? 'he' : 'en'}, ${size.width}', (tester) async {
        await openDiscover(tester, api, hebrew: hebrew, light: light, size: size);
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(byId('open_game_ask_g1'));
        await tester.pumpAndSettle();
        await tester.tap(byId('open_game_ask_g1'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('joining goes through the server', () {
    late List<(String, Map<String, Object?>)> calls;
    Object? fails;
    // Lists compare what's inside them.
    List<List<Object>> sent() => [for (final (name, data) in calls) [name, data]];
    setUp(() {
      calls = [];
      fails = null;
      server.callServer = (name, data) async {
        calls.add((name, data));
        if (fails != null) throw fails!;
        return {'status': 'joined', 'bookingId': 'b9'};
      };
    });
    final real = server.callServer;
    tearDown(() => server.callServer = real);

    test('by a link: the id and its secret', () async {
      String? joined;
      final err = await joinBooking(bookingId: 'b1', token: 'secret-token-0123456789', answer: 'yes', joined: (id) => joined = id);
      expect(err, isNull);
      expect(sent(), [['joinGame', {'bookingId': 'b1', 'token': 'secret-token-0123456789', 'answer': 'yes'}]]);
      expect(joined, 'b9');
    });

    test('by a code: only the code (the server finds the game)', () async {
      await joinBooking(code: '4821');
      expect(sent(), [['joinGame', {'code': '4821'}]]);
    });

    test('a refusal reads as its reason', () async {
      fails = const server.Refusal('full');
      expect(await joinBooking(code: '4821'), openProblemText('full'));
      fails = const server.Refusal('tries', wait: 12);
      expect(await joinBooking(code: '4821'), openProblemText('tries', wait: 12));
      expect(openProblemText('tries', wait: 12), contains('12'));
    });

    test('anything else: try again', () async {
      fails = StateError('offline');
      expect(await joinBooking(code: '4821'), 'שגיאה בהצטרפות, נסה שוב');
    });

    test('the request and taking it back', () async {
      await server.requestToJoin('b1', message: 'אני שוער', sharePhone: true);
      await server.cancelRequest('b1');
      await server.previewByCode('4821');
      expect(sent(), [
        ['requestToJoin', {'bookingId': 'b1', 'message': 'אני שוער', 'sharePhone': true}],
        ['cancelRequest', {'bookingId': 'b1'}],
        ['previewByCode', {'code': '4821'}],
      ]);
    });
  });
}
