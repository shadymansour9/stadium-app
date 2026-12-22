import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stadium_app/screens/join_invite_screen.dart';
import 'package:stadium_app/services/lang.dart';
import 'package:stadium_app/services/navigation.dart';
import 'package:stadium_app/theme/app_theme.dart';

// What a ?join= link shows: the game and three answers (no code to type),
// straight to the room when already in, full, cancelled, over, signed out.

final now = DateTime(2026, 12, 22, 12); // a Tuesday

/// The booking's public copy (booking_slots): Thursday 24.12, 3 of 15 in.
Map<String, dynamic> slot({List<String> ids = const ['o', 'p1', 'p2'], int? max = 15, String date = '24/12',
    String time = '20:00 - 21:30'}) => {
  'id': 'b1', 'stadiumId': 's1', 'stadiumName': 'מגרש 2', 'day': 'חמישי', 'date': date, 'time': time,
  'bookingCode': '4821', 'userId': 'o', 'userName': 'יוסי',
  'players': [for (final (i, _) in ids.indexed) ['יוסי', 'דני', 'רמי', 'עומר', 'טל'][i % 5]],
  'playerIds': ids,
  if (max != null) 'maxPlayers': max,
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
  @override Future<String?> join(Map<String, dynamic> b, String answer) async {
    answers.add(answer);
    return fails?.call();
  }
  @override Future<bool> account(BuildContext context) async => signsIn;
  @override Widget room(String bookingId) => Scaffold(body: Text('ROOM $bookingId'));
  @override Widget signIn() => const Scaffold(body: Text('SIGN IN'));
}

/// Home with the invite opened on top of it, as a link opens it.
Future<FakeInvite> openInvite(WidgetTester tester, FakeInvite api, {bool hebrew = true}) async {
  isHebrew = hebrew;
  inviteBackend = api;
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() { isHebrew = true; inviteBackend = const InviteBackend(); pendingJoinBookingId = null; });
  final nav = GlobalKey<NavigatorState>();
  await tester.pumpWidget(MaterialApp(
    navigatorKey: nav,
    theme: AppTheme.dark(),
    builder: (context, child) => Directionality(textDirection: hebrew ? TextDirection.rtl : TextDirection.ltr, child: child!),
    home: const Scaffold(body: Text('HOME')),
  ));
  nav.currentState!.push(MaterialPageRoute(builder: (_) => JoinInviteScreen(bookingId: 'b1', now: now)));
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

  group('the invite', () {
    testWidgets('not in the game: the game, who is in and three answers, no code', (tester) async {
      await openInvite(tester, FakeInvite(booking: slot));
      expect(find.text('הוזמנת למשחק'), findsOneWidget);
      expect(find.text('מארגן: יוסי'), findsOneWidget);
      expect(find.text('20:00'), findsOneWidget);
      expect(find.text("יום ה' · 24.12 · מגרש 2"), findsOneWidget);
      expect(find.text('3/15', findRichText: true), findsOneWidget);
      expect(find.text('חסרים עוד 12 שחקנים'), findsOneWidget);
      expect(find.text('י'), findsOneWidget, reason: "the organizer's avatar");
      expect(find.text('ד'), findsOneWidget);
      expect(find.text('ר'), findsOneWidget);
      for (final b in ['מגיע', 'אולי', 'לא עכשיו']) {
        expect(find.text(b), findsOneWidget);
      }
      expect(find.byType(TextField), findsNothing);
      expect(find.textContaining('הכנס את הקוד'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('"coming" joins as coming and opens the room', (tester) async {
      final api = await openInvite(tester, FakeInvite(booking: slot));
      await tester.tap(find.text('מגיע'));
      await tester.pumpAndSettle();
      expect(api.answers, ['yes']);
      expect(find.text('ROOM b1'), findsOneWidget);
      expect(pendingJoinBookingId, isNull);
      // Back from the room goes Home, not to the invite.
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);
    });

    testWidgets('"maybe" joins as maybe', (tester) async {
      final api = await openInvite(tester, FakeInvite(booking: slot));
      await tester.tap(find.text('אולי'));
      await tester.pumpAndSettle();
      expect(api.answers, ['maybe']);
      expect(find.text('ROOM b1'), findsOneWidget);
    });

    testWidgets('"not now" goes back Home', (tester) async {
      final api = await openInvite(tester, FakeInvite(booking: slot));
      await tester.tap(find.text('לא עכשיו'));
      await tester.pumpAndSettle();
      expect(api.answers, isEmpty);
      expect(find.text('HOME'), findsOneWidget);
    });

    testWidgets('already in the game: straight to the room', (tester) async {
      await openInvite(tester, FakeInvite(me: 'p1', booking: slot));
      expect(find.text('ROOM b1'), findsOneWidget);
      expect(find.text('הוזמנת למשחק'), findsNothing);
    });

    testWidgets('full: says so instead of the answers', (tester) async {
      final api = await openInvite(tester, FakeInvite(booking: () => slot(ids: List.generate(15, (i) => 'x$i'))));
      expect(find.text('המשחק מלא (15/15). אין מקום פנוי כרגע.'), findsOneWidget);
      expect(find.text('מגיע'), findsNothing);
      expect(find.text('אולי'), findsNothing);
      await tester.tap(find.text('לדף הבית'));
      await tester.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);
      expect(api.answers, isEmpty);
    });

    testWidgets('cancelled: a message and the way Home', (tester) async {
      await openInvite(tester, FakeInvite(booking: () => null));
      expect(find.text('המשחק בוטל'), findsOneWidget);
      expect(find.text('מגיע'), findsNothing);
      await tester.tap(find.text('לדף הבית'));
      await tester.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);
    });

    testWidgets('over: a message and the way Home', (tester) async {
      await openInvite(tester, FakeInvite(booking: () => slot(date: '20/12')));
      expect(find.text('המשחק כבר הסתיים'), findsOneWidget);
      expect(find.text('לדף הבית'), findsOneWidget);
      expect(find.text('מגיע'), findsNothing);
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
      await tester.tap(find.text('מגיע'));
      await tester.pumpAndSettle();
      expect(api.answers, isEmpty);
      expect(pendingJoinBookingId, 'b1');
    });

    testWidgets('someone took the last spot meanwhile: the error, then full', (tester) async {
      var ids = ['o', 'p1', 'p2'];
      final api = await openInvite(tester, FakeInvite(booking: () => slot(ids: ids), fails: () {
        ids = List.generate(15, (i) => 'x$i');
        return 'ההזמנה מלאה (15/15)';
      }));
      await tester.tap(find.text('מגיע'));
      await tester.pumpAndSettle();
      expect(api.answers, ['yes']);
      expect(find.text('ROOM b1'), findsNothing);
      expect(find.text('המשחק מלא (15/15). אין מקום פנוי כרגע.'), findsOneWidget);
    });

    testWidgets('in English', (tester) async {
      await openInvite(tester, FakeInvite(booking: slot), hebrew: false);
      expect(find.text("You're invited to a game"), findsOneWidget);
      expect(find.text('Organizer: יוסי'), findsOneWidget);
      expect(find.text('Thu · 24.12 · מגרש 2'), findsOneWidget);
      for (final b in ["I'm in", 'Maybe', 'Not now']) {
        expect(find.text(b), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  });
}
