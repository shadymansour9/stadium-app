import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stadium_app/games/open_games.dart' show openProblemText;
import 'package:stadium_app/screens/join_invite_screen.dart';
import 'package:stadium_app/services/lang.dart';
import 'package:stadium_app/services/navigation.dart';
import 'package:stadium_app/theme/app_theme.dart';

// What a ?join= link shows: whose game, when and who's on the list, then
// "put you on the list?" (no code to type). Yes / maybe join and open the
// room with the confirmation; "not this time" goes Home. Straight to the
// room when already in; full, cancelled, over, signed out.

final now = DateTime(2026, 12, 22, 12); // a Tuesday
/// The secret a link carries since links have one.
const kToken = 'secret-token-0123456789';
const kNames = ['יוסי', 'דני', 'רמי', 'עומר', 'טל', 'אבי', 'נועם', 'שי', 'גיל'];

/// The booking's public copy (booking_slots): Thursday 24.12, 3 of 15 in.
Map<String, dynamic> slot({List<String> ids = const ['o', 'p1', 'p2'], int? max = 15, String date = '24/12',
    String time = '20:00 - 21:30', String organizer = 'יוסי', int? listed, List<String>? waitIds}) => {
  'id': 'b1', 'stadiumId': 's1', 'stadiumName': 'מגרש 2', 'day': 'חמישי', 'date': date, 'time': time,
  'bookingCode': '4821', 'userId': 'o', 'userName': organizer,
  'players': [for (final (i, _) in ids.indexed) kNames[i % kNames.length]],
  'playerIds': ids,
  if (max != null) 'maxPlayers': max,
  if (listed != null) 'listed': listed,
  if (waitIds != null) 'waitIds': waitIds,
};

class FakeInvite extends InviteBackend {
  String? me;
  bool isMember;
  bool signsIn;
  Map<String, dynamic>? Function() booking;
  String? Function()? fails;
  final answers = <String>[];
  FakeInvite({this.me = 'me', this.isMember = true, this.signsIn = true, required this.booking, this.fails});
  @override String? get uid => me;
  @override bool get member => isMember;
  @override Future<Map<String, dynamic>?> load(String id) async => booking();
  /// How each join was sent: the link's secret or a code.
  final sent = <String>[];
  @override Future<String?> join(Map<String, dynamic> b, String answer, {String token = '', String code = '',
      void Function(String bookingId)? joined}) async {
    answers.add(answer);
    sent.add(code.isNotEmpty ? 'code $code' : 'token $token');
    final err = fails?.call();
    if (err == null && code == '7777') joined?.call('other');
    return err;
  }
  /// The waiting list of a full game: the place it puts them at, or the error.
  int place = 1;
  @override Future<String?> wait(Map<String, dynamic> b, {String token = '', String code = '',
      void Function(String bookingId)? joined, void Function(int place)? waiting}) async {
    answers.add('wait');
    sent.add(code.isNotEmpty ? 'code $code' : 'token $token');
    final err = fails?.call();
    if (err == null) waiting?.call(place);
    return err;
  }
  @override Future<bool> account(BuildContext context) async => signsIn;
  @override Widget room(String bookingId, {String? joinedAs, String focus = ''}) =>
      Scaffold(body: Text('${joinedAs == null ? 'ROOM $bookingId' : 'ROOM $bookingId joined $joinedAs'}${focus.isEmpty ? '' : ' at $focus'}'));
  @override Widget signIn() => const Scaffold(body: Text('SIGN IN'));
}

/// Home with the invite opened on top of it, as a link opens it ([over]:
/// with another screen between them).
Future<FakeInvite> openInvite(WidgetTester tester, FakeInvite api, {bool hebrew = true, bool over = false, bool light = false,
    String focus = '', String token = kToken}) async {
  isHebrew = hebrew;
  inviteBackend = api;
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() { isHebrew = true; inviteBackend = const InviteBackend(); pendingJoinBookingId = null; });
  final nav = GlobalKey<NavigatorState>();
  await tester.pumpWidget(MaterialApp(
    navigatorKey: nav,
    theme: light ? AppTheme.light() : AppTheme.dark(),
    builder: (context, child) => Directionality(textDirection: hebrew ? TextDirection.rtl : TextDirection.ltr, child: child!),
    home: const Scaffold(body: Text('HOME')),
  ));
  if (over) nav.currentState!.push(MaterialPageRoute(builder: (_) => const Scaffold(body: Text('SOMEWHERE'))));
  nav.currentState!.push(MaterialPageRoute(builder: (_) => JoinInviteScreen(bookingId: 'b1', now: now, focus: focus, token: token)));
  await tester.pumpAndSettle();
  return api;
}

void main() {
  group('inviteState', () {
    test('who sees what', () {
      expect(inviteState(slot(), uid: null, now: now), InviteState.signedOut);
      expect(inviteState(null, uid: 'me', now: now), InviteState.cancelled);
      expect(inviteState(slot(), uid: 'me', now: now), InviteState.open);
      expect(inviteState(slot(), uid: 'p2', now: now), InviteState.inGame);
      expect(inviteState(slot(), uid: 'o', now: now), InviteState.inGame, reason: 'the organizer');
      expect(inviteState(slot(ids: List.generate(15, (i) => 'x$i')), uid: 'me', now: now), InviteState.full);
      expect(inviteState(slot(ids: ['o', 'p1'], max: 2), uid: 'me', now: now), InviteState.full);
    });

    test('older bookings without a limit take 15, as a code does', () {
      expect(inviteLimit(slot(max: null)), 15);
      expect(inviteState(slot(max: null, ids: List.generate(14, (i) => 'x$i')), uid: 'me', now: now), InviteState.open);
      expect(inviteState(slot(max: null, ids: List.generate(15, (i) => 'x$i')), uid: 'me', now: now), InviteState.full);
    });

    test('over: a day gone by, or today after the end', () {
      expect(inviteState(slot(date: '21/12'), uid: 'me', now: now), InviteState.past);
      final evening = DateTime(2026, 12, 24, 21, 0);
      expect(inviteState(slot(), uid: 'me', now: evening), InviteState.open, reason: 'still playing');
      expect(inviteState(slot(), uid: 'me', now: DateTime(2026, 12, 24, 21, 31)), InviteState.past);
      // Past midnight: 23:00 - 00:30 is still on at 23:45.
      expect(invitePast(slot(time: '23:00 - 00:30'), DateTime(2026, 12, 24, 23, 45)), isFalse);
      // No end time: two hours.
      expect(invitePast(slot(time: '20:00'), DateTime(2026, 12, 24, 21, 59)), isFalse);
      expect(invitePast(slot(time: '20:00'), DateTime(2026, 12, 24, 22, 1)), isTrue);
    });

    test('a player of a past game still goes to the room (the MVP vote)', () {
      expect(inviteState(slot(date: '21/12'), uid: 'p1', now: now), InviteState.inGame);
    });
  });

  group('who is on the list', () {
    test('the first six names, then how many more', () {
      expect(inviteNames(const [], 0), '');
      expect(inviteNames(const ['יוסי', 'דני', 'רמי'], 3), 'יוסי, דני, רמי');
      expect(inviteNames(kNames.take(6).toList(), 6), 'יוסי, דני, רמי, עומר, טל, אבי');
      expect(inviteNames(kNames, 9), 'יוסי, דני, רמי, עומר, טל, אבי ועוד 3');
      // Players without a name still count.
      expect(inviteNames(const ['יוסי', 'דני'], 5), 'יוסי, דני ועוד 3');
    });

    test('in English', () {
      isHebrew = false;
      addTearDown(() => isHebrew = true);
      expect(inviteNames(kNames, 9), 'יוסי, דני, רמי, עומר, טל, אבי and 3 more');
    });
  });

  group('the invite', () {
    testWidgets('not in the game: whose game, when, who is on the list, one question, no code', (tester) async {
      await openInvite(tester, FakeInvite(booking: slot));
      expect(find.text('הוזמנת למשחק של יוסי'), findsOneWidget);
      expect(find.text('20:00'), findsOneWidget);
      expect(find.text("יום ה' · 24.12 · מגרש 2"), findsOneWidget);
      expect(find.text('3/15', findRichText: true), findsOneWidget);
      expect(find.text('ברשימה'), findsOneWidget);
      expect(find.text('יוסי, דני, רמי'), findsOneWidget);
      expect(find.text('חסרים עוד 12 שחקנים'), findsOneWidget);
      expect(find.text('י'), findsOneWidget, reason: "the organizer's avatar");
      expect(find.text('להכניס אותך לרשימה?'), findsOneWidget);
      for (final b in ['כן, אני מגיע', 'אולי', 'לא הפעם']) {
        expect(find.text(b), findsOneWidget);
      }
      expect(find.byType(TextField), findsNothing);
      expect(find.textContaining('הכנס את הקוד'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the question and the answers come in this order, the main one first', (tester) async {
      await openInvite(tester, FakeInvite(booking: slot));
      double y(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(y('יוסי, דני, רמי'), lessThan(y('להכניס אותך לרשימה?')));
      expect(y('להכניס אותך לרשימה?'), lessThan(y('כן, אני מגיע')));
      expect(y('כן, אני מגיע'), lessThan(y('אולי')));
      expect(y('אולי'), lessThan(y('לא הפעם')));
    });

    testWidgets('many players: six names and how many more', (tester) async {
      await openInvite(tester, FakeInvite(booking: () => slot(ids: List.generate(9, (i) => i == 0 ? 'o' : 'x$i'))));
      expect(find.text('יוסי, דני, רמי, עומר, טל, אבי ועוד 3'), findsOneWidget);
      expect(find.text('9/15', findRichText: true), findsOneWidget);
      // Four circles, no "+N" of their own: the names say how many more.
      expect(find.textContaining('+'), findsNothing);
    });

    testWidgets('no organizer name: just "invited to a game"', (tester) async {
      await openInvite(tester, FakeInvite(booking: () => slot(organizer: '')));
      expect(find.text('הוזמנת למשחק'), findsOneWidget);
    });

    testWidgets('"yes" joins as coming and opens the room with the confirmation', (tester) async {
      final api = await openInvite(tester, FakeInvite(booking: slot));
      await tester.tap(find.text('כן, אני מגיע'));
      await tester.pumpAndSettle();
      expect(api.answers, ['yes']);
      expect(find.text('ROOM b1 joined yes'), findsOneWidget);
      expect(pendingJoinBookingId, isNull);
      // Back from the room goes Home, not to the invite.
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);
    });

    testWidgets('"maybe" joins as maybe, with the confirmation', (tester) async {
      final api = await openInvite(tester, FakeInvite(booking: slot));
      await tester.tap(find.text('אולי'));
      await tester.pumpAndSettle();
      expect(api.answers, ['maybe']);
      expect(find.text('ROOM b1 joined maybe'), findsOneWidget);
    });

    testWidgets('"not this time" does not join and goes Home', (tester) async {
      final api = await openInvite(tester, FakeInvite(booking: slot), over: true);
      await tester.tap(find.text('לא הפעם'));
      await tester.pumpAndSettle();
      expect(api.answers, isEmpty);
      expect(find.text('HOME'), findsOneWidget);
      expect(find.text('SOMEWHERE'), findsNothing);
    });

    testWidgets('already in the game: straight to the room, no confirmation', (tester) async {
      await openInvite(tester, FakeInvite(me: 'p1', booking: slot));
      expect(find.text('ROOM b1'), findsOneWidget);
      expect(find.textContaining('הוזמנת למשחק'), findsNothing);
    });

    testWidgets("the organizer's push: the room at the requests", (tester) async {
      await openInvite(tester, FakeInvite(me: 'o', booking: slot), focus: 'requests');
      expect(find.text('ROOM b1 at requests'), findsOneWidget);
    });

    testWidgets('a link waiting for sign-in keeps its secret and where it opens, once', (tester) async {
      inviteBackend = FakeInvite(me: 'o', booking: slot);
      addTearDown(() => inviteBackend = const InviteBackend());
      pendingJoinBookingId = 'b1';
      pendingJoinToken = 'secret-token-0123456789';
      pendingJoinFocus = 'open';
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(navigatorKey: nav, theme: AppTheme.dark(), home: const Scaffold(body: Text('HOME'))));
      openPendingJoin(nav.currentState!);
      await tester.pump();
      final screen = tester.widget<JoinInviteScreen>(find.byType(JoinInviteScreen, skipOffstage: false));
      expect((screen.bookingId, screen.token, screen.focus), ('b1', 'secret-token-0123456789', 'open'));
      expect((pendingJoinBookingId, pendingJoinToken, pendingJoinFocus), (null, '', ''));
      await tester.pumpAndSettle();
      expect(find.text('ROOM b1 at open'), findsOneWidget);
    });

    testWidgets('full: the waiting list instead of the question', (tester) async {
      final api = await openInvite(tester, FakeInvite(booking: () => slot(ids: List.generate(15, (i) => 'x$i'))));
      expect(find.text('המשחק מלא · להיכנס לרשימת ההמתנה?'), findsOneWidget);
      expect(find.text('להכניס אותך לרשימה?'), findsNothing);
      expect(find.text('כן, אני מגיע'), findsNothing);
      expect(find.text('אולי'), findsNothing);
      await tester.tap(find.text('היכנס לרשימת ההמתנה'));
      await tester.pumpAndSettle();
      expect(api.answers, ['wait']);
      expect(api.sent, ['token $kToken']);
      expect(find.text('ROOM b1 joined wait'), findsOneWidget);
    });

    testWidgets('full, and five wait already: says so, the way Home', (tester) async {
      final api = await openInvite(tester, FakeInvite(booking: () => slot(ids: List.generate(15, (i) => 'x$i'),
        waitIds: List.generate(5, (i) => 'w$i'))));
      expect(find.text('המשחק מלא (15/15), וגם רשימת ההמתנה מלאה.'), findsOneWidget);
      expect(find.text('היכנס לרשימת ההמתנה'), findsNothing);
      await tester.tap(find.text('לדף הבית'));
      await tester.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);
      expect(api.answers, isEmpty);
    });

    testWidgets('"not coming" frees a spot: the count is who holds one (listed), and whoever waits comes first', (tester) async {
      // 15 on the list, two said no: 13 hold a spot, one waits: one spot is still free.
      await openInvite(tester, FakeInvite(booking: () => slot(ids: List.generate(15, (i) => 'x$i'), listed: 13, waitIds: ['w0'])));
      expect(find.text('כן, אני מגיע'), findsOneWidget);
      expect(find.descendant(of: find.bySemanticsIdentifier('invite_count'), matching: find.text('13/15', findRichText: true)), findsOneWidget);
      expect(inviteState(slot(ids: List.generate(15, (i) => 'x$i'), listed: 13, waitIds: ['w0', 'w1']), uid: 'me', now: now),
        InviteState.full);
      // On the waiting list already: straight to the room (it shows the place).
      expect(inviteState(slot(waitIds: ['me']), uid: 'me', now: now), InviteState.inGame);
    });

    testWidgets('cancelled: a message and the way Home', (tester) async {
      await openInvite(tester, FakeInvite(booking: () => null));
      expect(find.text('המשחק בוטל'), findsOneWidget);
      expect(find.text('כן, אני מגיע'), findsNothing);
      await tester.tap(find.text('לדף הבית'));
      await tester.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);
    });

    testWidgets('over: a message and the way Home', (tester) async {
      await openInvite(tester, FakeInvite(booking: () => slot(date: '20/12')));
      expect(find.text('המשחק כבר הסתיים'), findsOneWidget);
      expect(find.text('לדף הבית'), findsOneWidget);
      expect(find.text('כן, אני מגיע'), findsNothing);
    });

    testWidgets('not signed in: sign in, and the invite waits for it', (tester) async {
      await openInvite(tester, FakeInvite(me: null, booking: slot));
      expect(find.text('כדי לראות את המשחק ולהצטרף צריך להתחבר'), findsOneWidget);
      await tester.tap(find.text('כניסה'));
      await tester.pumpAndSettle();
      expect(find.text('SIGN IN'), findsOneWidget);
      expect(pendingJoinBookingId, 'b1', reason: 'signing in opens the invite again (openPendingJoin)');
    });

    testWidgets('a guest who answers is asked to sign in first, then comes back here', (tester) async {
      final api = await openInvite(tester, FakeInvite(me: 'guest', isMember: false, signsIn: false, booking: slot));
      await tester.tap(find.text('כן, אני מגיע'));
      await tester.pumpAndSettle();
      expect(api.answers, isEmpty);
      expect(pendingJoinBookingId, 'b1');
    });

    testWidgets('someone took the last spot meanwhile: the game as it is now, with its waiting list', (tester) async {
      var ids = ['o', 'p1', 'p2'];
      final api = await openInvite(tester, FakeInvite(booking: () => slot(ids: ids), fails: () {
        ids = List.generate(15, (i) => 'x$i');
        return openProblemText('full');
      }));
      await tester.tap(find.text('כן, אני מגיע'));
      await tester.pumpAndSettle();
      expect(api.answers, ['yes']);
      expect(find.textContaining('ROOM'), findsNothing);
      expect(find.text(openProblemText('full')), findsOneWidget, reason: 'only the card says it: no error on top');
      expect(find.text('המשחק מלא · להיכנס לרשימת ההמתנה?'), findsOneWidget);
    });

    group("the link's secret", () {
      testWidgets('a link with its secret joins by it: no code to type', (tester) async {
        final api = await openInvite(tester, FakeInvite(booking: slot));
        expect(find.bySemanticsIdentifier('invite_code'), findsNothing);
        expect(find.bySemanticsIdentifier('invite_old_link'), findsNothing);
        await tester.tap(find.text('כן, אני מגיע'));
        await tester.pumpAndSettle();
        expect(api.sent, ['token $kToken']);
      });

      testWidgets('a link from before (no secret): the code, and the answers wait for 4 digits', (tester) async {
        final api = await openInvite(tester, FakeInvite(booking: slot), token: '');
        expect(find.text('הקישור הזה כבר לא מכניס למשחק. הקלד את קוד ההצטרפות (4 ספרות) שקיבלת מהמארגן.'), findsOneWidget);
        Future<void> yes() async {
          await tester.tap(find.text('כן, אני מגיע'));
          await tester.pumpAndSettle();
        }
        await yes();
        expect(api.sent, isEmpty, reason: 'no code yet');
        await tester.enterText(find.byType(TextField), '48');
        await tester.pump();
        await yes();
        expect(api.sent, isEmpty, reason: 'two digits');
        await tester.enterText(find.byType(TextField), '4821');
        await tester.pump();
        await yes();
        expect(api.sent, ['code 4821']);
        expect(find.text('ROOM b1 joined yes'), findsOneWidget);
      });

      testWidgets('the organizer made a new link: the code instead, without a second error', (tester) async {
        var refusals = 0;
        final api = await openInvite(tester, FakeInvite(booking: slot, fails: () => refusals++ == 0 ? openProblemText('bad_link') : null));
        await tester.tap(find.text('כן, אני מגיע'));
        await tester.pumpAndSettle();
        expect(api.sent, ['token $kToken']);
        expect(find.bySemanticsIdentifier('invite_old_link'), findsOneWidget);
        expect(find.text(openProblemText('bad_link')), findsNothing, reason: 'the notice says it');
        await tester.enterText(find.byType(TextField), '4821');
        await tester.pump();
        await tester.tap(find.text('אולי'));
        await tester.pumpAndSettle();
        expect(api.sent, ['token $kToken', 'code 4821']);
        expect(find.text('ROOM b1 joined maybe'), findsOneWidget);
      });

      testWidgets("a code for another game: that game's room", (tester) async {
        await openInvite(tester, FakeInvite(booking: slot), token: '');
        await tester.enterText(find.byType(TextField), '7777');
        await tester.pump();
        await tester.tap(find.text('כן, אני מגיע'));
        await tester.pumpAndSettle();
        expect(find.text('ROOM other joined yes'), findsOneWidget);
      });

      testWidgets('a wrong code: says so and stays', (tester) async {
        final api = await openInvite(tester, FakeInvite(booking: slot, fails: () => openProblemText('bad_code')), token: '');
        await tester.enterText(find.byType(TextField), '1111');
        await tester.pump();
        await tester.tap(find.text('כן, אני מגיע'));
        await tester.pumpAndSettle();
        expect(api.sent, ['code 1111']);
        expect(find.text('קוד לא תקין'), findsOneWidget);
        expect(find.textContaining('ROOM'), findsNothing);
      });

      testWidgets('the code field fits a small phone', (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        await openInvite(tester, FakeInvite(booking: slot), token: '');
        tester.view.physicalSize = const Size(320, 640);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('in English', (tester) async {
      await openInvite(tester, FakeInvite(booking: slot), hebrew: false);
      expect(find.text("You're invited to יוסי's game"), findsOneWidget);
      expect(find.text('Thu · 24.12 · מגרש 2'), findsOneWidget);
      expect(find.text('On the list'), findsOneWidget);
      expect(find.text('Put you on the list?'), findsOneWidget);
      for (final b in ["Yes, I'm in", 'Maybe', 'Not this time']) {
        expect(find.text(b), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });

    for (final (light, hebrew, width) in [(false, true, 320.0), (true, false, 390.0), (true, true, 1440.0)]) {
      testWidgets('fits (${light ? 'light' : 'dark'}, ${hebrew ? 'he' : 'en'}, $width)', (tester) async {
        await openInvite(tester, FakeInvite(booking: () => slot(ids: List.generate(14, (i) => i == 0 ? 'o' : 'x$i'))), hebrew: hebrew, light: light);
        tester.view.physicalSize = Size(width, 844);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });
}
