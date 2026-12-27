// The waiting list of a full game: who holds a spot ("not coming" frees
// it), the line and its numbers, the WhatsApp texts, the match room (the
// organizer's rows, a waiting player's card, "not coming" asking back in,
// a player who moved up), a request approved onto the list, and the calls.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/games/open_games.dart';
import 'package:stadium_app/home/attendance.dart';
import 'package:stadium_app/home/match_open.dart';
import 'package:stadium_app/home/match_room.dart';
import 'package:stadium_app/home/match_share.dart';
import 'package:stadium_app/home/match_teams.dart';
import 'package:stadium_app/screens/match_preview_screen.dart';
import 'package:stadium_app/services/booking_logic.dart';
import 'package:stadium_app/services/join_game.dart';
import 'package:stadium_app/services/lang.dart';
import 'package:stadium_app/services/server_calls.dart' as server;
import 'package:stadium_app/widgets/design/design.dart';

/// What the room asked for, in order.
class Asked {
  final calls = <String>[];
  /// What joining the waiting list answers.
  ({String status, int place}) joins = (status: 'waiting', place: 4);
  /// approveToWaitlist's place; answer() refuses with 'full' when [full].
  int place = 4;
  bool full = false;

  OpenGameActions get actions => OpenGameActions(
    setOpen: (on, {missing, note}) async => calls.add('open $on'),
    answer: (uid, approve) async {
      calls.add('${approve ? 'approve' : 'decline'} $uid');
      if (full && approve) throw const server.Refusal('full');
    },
    remove: (uid) async => calls.add('remove $uid'),
    markMissed: (uid, missed) async => calls.add('missed $uid'),
    newLink: () async => 'fresh-token-ABCDEFGHIJKLMNOP',
    approveToWaitlist: (uid) async {
      calls.add('waitlist $uid');
      return place;
    },
  );
}

Future<Asked> pumpWait(WidgetTester tester, Map<String, dynamic> b, {String uid = 'p0', List<JoinRequest> requests = const [],
    bool hebrew = true, Asked? asked}) async {
  isHebrew = hebrew;
  tester.view.physicalSize = const Size(390, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() => isHebrew = true);
  final a = asked ?? Asked();
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.dark(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: true),
      child: Directionality(textDirection: hebrew ? TextDirection.rtl : TextDirection.ltr, child: child!)),
    home: MatchRoomView(bookingId: 'b1', b: b, uid: uid, votes: const {}, open: a.actions, requests: requests,
      onAnswer: (v) async => a.calls.add('answer $v'),
      onTeams: (t, s, d) async {}, onClearTeams: () async {}, onVote: (id) async {},
      onJoinWaitlist: () async {
        a.calls.add('join waitlist');
        return a.joins;
      },
      onLeaveWaitlist: () async => a.calls.add('leave waitlist')),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  return a;
}

Future<void> tapId(WidgetTester tester, String id, {Finder? inside}) async {
  final f = inside == null ? find.bySemanticsIdentifier(id) : find.descendant(of: inside, matching: find.bySemanticsIdentifier(id));
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

/// The text without the direction marks the WhatsApp lines start with.
String plain(String s) => s.replaceAll(RegExp('[\u200E\u200F]'), '');

void main() {
  final now = DateTime.now();

  group('who holds a spot', () {
    test('"not coming" frees it; the waiting list is in sign-up order, without anyone on the list', () {
      final b = sampleWaitlist(now);
      expect(bookingOnList(b), hasLength(18), reason: '19 in the game, p15 said no');
      expect(bookingOnList(b), isNot(contains('p15')));
      expect(bookingWaitIds({...b, 'waitIds': ['w1', 'p3', 'w2', 'w1', '']}), ['w1', 'w2']);
      expect(bookingWaitNames(b), {'w1': 'שחר לוי', 'w2': 'Daniel Rosen', 'w3': 'וליד מנסור'});
      expect(bookingWaitNames({...b, 'waitIds': ['w9']}), {'w9': 'שחקן'}, reason: 'no name kept: still a player');
    });

    test('no room: the list and the waiting list fill the limit', () {
      final b = sampleWaitlist(now);
      expect(bookingNoRoom(b), isTrue);
      // p18 leaves: 17 of 18 hold a spot, but w1 waits for it.
      final ids = [for (var i = 0; i < 18; i++) 'p$i'];
      final left = {...b, 'playerIds': ids, 'roster': {for (final id in ids) id: id}};
      expect(bookingNoRoom(left), isTrue);
      expect(bookingNoRoom({...left, 'waitIds': <String>[]}), isFalse);
    });

    test('moved up and no answer yet: until they answer', () {
      final b = sampleWaitlist(now);
      expect(movedUpWaiting(b), ['p17', 'p18']);
      expect(movedUpWaiting({...b, 'attending': {...b['attending'] as Map, 'p17': kAttendYes}}), ['p18']);
    });

    test('the booking slot counts who holds a spot, and keeps the waiting list', () {
      final s = bookingSlotOf(sampleWaitlist(now));
      expect(s['listed'], 18);
      expect(s['waitIds'], ['w1', 'w2', 'w3']);
      expect(bookingSlotOf({'playerIds': ['a', 'b']})['waitIds'], isEmpty);
    });
  });

  group('the line', () {
    test('past three teams first, then the waiting list', () {
      final b = sampleWaitlist(now);
      expect(pastTeams(b), isEmpty, reason: '15 coming in sixes: three teams have room');
      expect(waitingLine(b), ['w1', 'w2', 'w3']);
      expect(waitPlace(b, 'w2'), 2);
      expect(waitPlace(b, 'p0'), 0);
      // 17 drawn in fives: two past three teams, then the waiting list.
      final m = {...sampleMatch('match-waiting', now), 'waitIds': ['w1'], 'waitNames': {'w1': 'שחר לוי'}};
      final past = pastTeams(m);
      expect(past, hasLength(2));
      expect(waitingLine(m), [...past, 'w1']);
      expect(waitPlace(m, 'w1'), 3);
      expect(waitPlace(m, past.first), 1);
      expect(pastTeams(m, racket: true), isEmpty);
      expect(waitPlace(m, 'w1', racket: true), 1);
    });

    test('WhatsApp: the waiting block numbers the line in order', () {
      final m = {...sampleMatch('match-waiting', now), 'waitIds': ['w1'], 'waitNames': {'w1': 'שחר לוי'}};
      final names = [for (final id in pastTeams(m)) (m['roster'] as Map)[id]];
      final want = 'בהמתנה\n1. ${names[0]}\n2. ${names[1]}\n3. שחר לוי';
      expect(plain(attendanceText(m, link: 'https://x')), contains(want));
      expect(plain(lineupText(m)!), contains(want));
    });

    test('WhatsApp, a full game: who moved up has no answer yet, and the waiting list in order', () {
      final text = plain(attendanceText(sampleWaitlist(now), link: 'https://x'));
      expect(text, contains('בהמתנה\n1. שחר לוי\n2. Daniel Rosen\n3. וליד מנסור'));
      expect(text, contains('עוד לא ענו\nניר אלון\nאמיר זועבי'));
      expect(text, contains('לא מגיעים\nעידו מור'));
    });
  });

  group('the match room', () {
    testWidgets('the organizer: who moved up, then the waiting list, numbered; a name is taken off', (tester) async {
      final asked = await pumpWait(tester, sampleWaitlist(now));
      final moved = find.bySemanticsIdentifier('answers_moved_up');
      expect(find.descendant(of: moved, matching: find.text('עלה מההמתנה · עוד לא ענה · 2')), findsOneWidget);
      expect(find.descendant(of: moved, matching: find.text('ניר אלון')), findsOneWidget);
      expect(find.descendant(of: moved, matching: find.text('אמיר זועבי')), findsOneWidget);
      expect(find.bySemanticsIdentifier('answers_none'), findsNothing, reason: 'they are in their own row');
      // Every spot is held: the bar says who waits, not who's missing.
      final fill = find.bySemanticsIdentifier('players_fill');
      expect(find.descendant(of: fill, matching: find.textContaining('15/18 שחקנים · 3 בהמתנה', findRichText: true)), findsOneWidget);
      expect(find.descendant(of: fill, matching: find.textContaining('חסרים', findRichText: true)), findsNothing);
      final waiting = find.bySemanticsIdentifier('answers_waiting');
      expect(find.descendant(of: waiting, matching: find.text('בהמתנה · לפי סדר ההרשמה')), findsOneWidget);
      for (final (i, name) in ['שחר לוי', 'Daniel Rosen', 'וליד מנסור'].indexed) {
        final chip = find.bySemanticsIdentifier('waiting_w${i + 1}');
        expect(find.descendant(of: chip, matching: find.text('${i + 1}.')), findsOneWidget);
        expect(find.descendant(of: chip, matching: find.text(name)), findsOneWidget);
      }
      await tapId(tester, 'waiting_w2');
      expect(find.text('להוציא את Daniel Rosen מרשימת ההמתנה?'), findsOneWidget);
      await tapId(tester, 'remove_waiting_confirm');
      expect(asked.calls, ['remove w2']);
    });

    testWidgets('the organizer takes out who moved up and never answered: the next one moves up', (tester) async {
      final asked = await pumpWait(tester, sampleWaitlist(now));
      await tapId(tester, 'player_p17', inside: find.bySemanticsIdentifier('answers_moved_up'));
      expect(find.text('עלה מההמתנה · עוד לא ענה'), findsWidgets);
      expect(find.descendant(of: find.byType(StatusBadge), matching: find.text('עלה מההמתנה · עוד לא ענה')), findsOneWidget);
      await tapId(tester, 'sheet_remove');
      await tapId(tester, 'remove_confirm');
      expect(asked.calls, ['remove p17']);
    });

    testWidgets('a player sees the waiting list, but can\'t take anyone off', (tester) async {
      final asked = await pumpWait(tester, sampleWaitlist(now), uid: 'p3');
      expect(find.bySemanticsIdentifier('answers_waiting'), findsOneWidget);
      await tester.ensureVisible(find.bySemanticsIdentifier('waiting_w2'));
      await tester.tap(find.bySemanticsIdentifier('waiting_w2'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(asked.calls, isEmpty);
    });

    testWidgets('waiting: their place in line instead of the answers, and leaving it', (tester) async {
      final asked = await pumpWait(tester, sampleWaitlist(now), uid: 'w2');
      final card = find.bySemanticsIdentifier('room_waiting');
      expect(find.descendant(of: card, matching: find.text('בהמתנה, מקום 2')), findsOneWidget);
      expect(find.bySemanticsIdentifier('room_coming'), findsNothing, reason: 'not in the game yet: nothing to answer');
      expect(find.bySemanticsIdentifier('room_invite'), findsNothing);
      await tapId(tester, 'room_leave_waitlist');
      expect(find.text('לצאת מרשימת ההמתנה?'), findsOneWidget);
      await tapId(tester, 'room_leave_waitlist_confirm');
      expect(asked.calls, ['leave waitlist']);
    });

    testWidgets('waiting, in English', (tester) async {
      await pumpWait(tester, sampleWaitlist(now), uid: 'w2', hebrew: false);
      expect(find.text('Waiting, number 2'), findsOneWidget);
      expect(find.text('Leave the waiting list'), findsOneWidget);
    });

    testWidgets('"not coming" in a full game: "I\'m in" asks to join the waiting list', (tester) async {
      final asked = await pumpWait(tester, sampleWaitlist(now), uid: 'p15');
      await tapId(tester, 'room_coming');
      expect(find.text('המשחק מלא · להיכנס לרשימת ההמתנה?'), findsOneWidget);
      await tapId(tester, 'room_waitlist_confirm');
      expect(asked.calls, ['join waitlist'], reason: 'the answer stays "not coming"');
      expect(find.text('נכנסת לרשימת ההמתנה · מקום 4'), findsOneWidget);
    });

    testWidgets('"not coming", asking back in: "cancel" keeps everything', (tester) async {
      final asked = await pumpWait(tester, sampleWaitlist(now), uid: 'p15');
      await tapId(tester, 'room_maybe');
      await tester.tap(find.text('ביטול'));
      await tester.pumpAndSettle();
      expect(asked.calls, isEmpty);
    });

    testWidgets('"not coming", asking back in, and a spot freed up meanwhile: the answer is saved', (tester) async {
      final asked = Asked()..joins = (status: 'room', place: 0);
      await pumpWait(tester, sampleWaitlist(now), uid: 'p15', asked: asked);
      await tapId(tester, 'room_coming');
      await tapId(tester, 'room_waitlist_confirm');
      expect(asked.calls, ['join waitlist', 'answer yes']);
    });

    testWidgets('"not coming" and on the waiting list already: their place, no second ask', (tester) async {
      final b = sampleWaitlist(now);
      final asked = await pumpWait(tester, {...b, 'waitIds': [...b['waitIds'] as List, 'p15']}, uid: 'p15');
      expect(find.descendant(of: find.bySemanticsIdentifier('room_waiting'), matching: find.text('בהמתנה, מקום 4')), findsOneWidget);
      await tapId(tester, 'room_coming');
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('אתה בהמתנה, מקום 4'), findsOneWidget);
      expect(asked.calls, isEmpty);
    });

    testWidgets('"not coming" with a spot free: the answer, as always', (tester) async {
      final b = sampleWaitlist(now);
      final asked = await pumpWait(tester, {...b, 'waitIds': <String>[], 'full': false,
        'playerIds': [for (var i = 0; i < 18; i++) 'p$i']}, uid: 'p15');
      await tapId(tester, 'room_coming');
      expect(find.byType(AlertDialog), findsNothing);
      expect(asked.calls, ['answer yes']);
    });

    testWidgets('moved up: the room says so and asks for "I\'m in"', (tester) async {
      final asked = await pumpWait(tester, sampleWaitlist(now), uid: 'p17');
      expect(find.bySemanticsIdentifier('room_moved_up_note'), findsOneWidget);
      expect(find.bySemanticsIdentifier('room_approved_note'), findsNothing);
      expect(find.bySemanticsIdentifier('room_waiting'), findsNothing);
      await tapId(tester, 'room_coming');
      expect(asked.calls, ['answer yes'], reason: 'their spot: no waiting list');
    });

    testWidgets('moved up through the open game: the same note, not the approved one', (tester) async {
      final b = sampleWaitlist(now);
      await pumpWait(tester, {...b, 'openJoined': {'p17': true}}, uid: 'p17');
      expect(find.bySemanticsIdentifier('room_moved_up_note'), findsOneWidget);
      expect(find.bySemanticsIdentifier('room_approved_note'), findsNothing);
    });
  });

  group('a request when the game is full', () {
    testWidgets('yes: the game is full, so the waiting list is offered; its place is shown', (tester) async {
      final asked = Asked()..full = true..place = 4;
      await pumpWait(tester, {...sampleMatch('match-open', now)}, requests: sampleRequests(now), asked: asked);
      final card = find.bySemanticsIdentifier('request_r1');
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: card, matching: find.text('אשר')));
      await tester.pumpAndSettle();
      expect(find.text('המשחק מלא · להכניס את סאמי לרשימת ההמתנה?'), findsOneWidget);
      await tapId(tester, 'request_waitlist_confirm');
      expect(asked.calls, ['approve r1', 'waitlist r1']);
      expect(find.text('סאמי ברשימת ההמתנה, מקום 4'), findsOneWidget);
    });

    testWidgets('yes, then "cancel": nothing more is sent', (tester) async {
      final asked = Asked()..full = true;
      await pumpWait(tester, {...sampleMatch('match-open', now)}, requests: sampleRequests(now), asked: asked);
      final card = find.bySemanticsIdentifier('request_r1');
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: card, matching: find.text('אשר')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ביטול'));
      await tester.pumpAndSettle();
      expect(asked.calls, ['approve r1']);
    });
  });

  group('the calls', () {
    late List<(String, Map<String, Object?>)> calls;
    Map<String, dynamic> reply = {};
    final real = server.callServer;
    setUp(() {
      calls = [];
      reply = {};
      server.callServer = (name, data) async {
        calls.add((name, data));
        return reply;
      };
    });
    tearDown(() => server.callServer = real);

    test('joining a full game by its link: the waiting list, and the place in line', () async {
      reply = {'status': 'waiting', 'bookingId': 'b1', 'place': 3};
      int? place;
      String? joined;
      final err = await joinBooking(bookingId: 'b1', token: 'secret-token-0123456789', waitlist: true,
        joined: (id) => joined = id, waiting: (p) => place = p);
      expect(err, isNull);
      expect(calls.single.$1, 'joinGame');
      expect(calls.single.$2, {'bookingId': 'b1', 'token': 'secret-token-0123456789', 'waitlist': true});
      expect(joined, 'b1');
      expect(place, 3);
    });

    test('an ordinary join sends no waiting-list flag (old servers ignore it anyway), and has no place', () async {
      reply = {'status': 'joined', 'bookingId': 'b1'};
      int? place;
      await joinBooking(code: '4821', answer: 'yes', waiting: (p) => place = p);
      expect(calls.single.$2, {'code': '4821', 'answer': 'yes'});
      expect(place, isNull);
    });

    test('the waiting list is full: what to show', () async {
      server.callServer = (name, data) async => throw const server.Refusal('wait_full');
      expect(await joinBooking(bookingId: 'b1', token: 't', waitlist: true), 'המשחק מלא וגם רשימת ההמתנה מלאה');
    });

    test('approve onto the waiting list, join it back after "not coming", leave it', () async {
      reply = {'status': 'waiting', 'place': 2};
      expect(await server.approveToWaitlist('b1', 'r1'), 2);
      expect(await server.joinWaitlist('b1'), (status: 'waiting', place: 2));
      await server.leaveWaitlist('b1');
      expect([for (final (name, data) in calls) [name, data]], [
        ['answerRequest', {'bookingId': 'b1', 'uid': 'r1', 'approve': true, 'waitlist': true}],
        ['joinWaitlist', {'bookingId': 'b1'}],
        ['leaveWaitlist', {'bookingId': 'b1'}],
      ]);
    });

    test('the server\'s new reasons, in words', () {
      expect(openProblemText('wait_full'), 'המשחק מלא וגם רשימת ההמתנה מלאה');
      expect(openProblemText('waiting'), 'אתה כבר ברשימת ההמתנה');
      expect(openProblemText('started'), 'המשחק כבר התחיל');
      expect(openProblemText('room'), 'התפנה מקום, אפשר להצטרף');
    });
  });
}
