// Report and block: the reasons (the same as the rules and the server), the
// report form, report / block / unblock from the player sheet and from a
// request card (blocking there declines the request), blocked players'
// requests hidden, Profile's blocked list, and the owner's "דיווחים" tab.

import 'dart:async';
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/games/open_games.dart';
import 'package:stadium_app/games/owner_reports.dart';
import 'package:stadium_app/games/safety.dart';
import 'package:stadium_app/home/match_open.dart';
import 'package:stadium_app/home/match_room.dart';
import 'package:stadium_app/screens/match_preview_screen.dart';
import 'package:stadium_app/services/lang.dart';
import 'package:stadium_app/services/server_calls.dart' show Refusal;
import 'package:stadium_app/theme/app_theme.dart';

class FakeSafety extends SafetyBackend {
  final Map<String, String> list;
  final reports = <Map<String, dynamic>>[];
  final calls = <String>[];
  Object? fails;
  final _changes = StreamController<Map<String, String>>.broadcast();
  FakeSafety([Map<String, String>? blocked]) : list = {...?blocked};

  @override String get uid => 'p0';
  @override bool get member => true;
  @override String get myName => 'יוסי כהן';
  @override Future<void> report({required String targetUid, required String targetName, required String reason, required String text,
      required String where, String bookingId = ''}) async {
    if (fails != null) throw fails!;
    reports.add(reportFields(reporterId: uid, reporterName: myName, targetUid: targetUid, targetName: targetName,
      reason: reason, text: text, where: where, bookingId: bookingId));
  }
  @override Future<void> block(String other, String name) async {
    calls.add('block $other $name');
    list[other] = name;
    _changes.add({...list});
  }
  @override Future<void> unblock(String other) async {
    calls.add('unblock $other');
    list.remove(other);
    _changes.add({...list});
  }
  @override Stream<Map<String, String>> blocked() async* {
    yield {...list};
    yield* _changes.stream;
  }
}

/// The room as the organizer (p0) or a player sees it, with report and
/// block; the answers the organizer gave, in order.
class Room extends StatefulWidget {
  final Map<String, dynamic> b;
  final String uid;
  final FakeSafety? safety;
  final List<JoinRequest> requests;
  final List<String> answers;
  const Room({super.key, required this.b, this.uid = 'p0', this.safety, this.requests = const [], required this.answers});
  @override
  State<Room> createState() => _RoomState();
}

class _RoomState extends State<Room> {
  Set<String> _blocked = const {};
  StreamSubscription<Map<String, String>>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = widget.safety?.blocked().listen((b) => setState(() => _blocked = b.keys.toSet()));
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MatchRoomView(
    bookingId: 'b1', b: widget.b, uid: widget.uid, votes: const {},
    open: widget.uid == widget.b['userId'] ? OpenGameActions(
      setOpen: (on, {missing, note}) async {},
      answer: (uid, approve) async => widget.answers.add('${approve ? 'approve' : 'decline'} $uid'),
      remove: (uid) async {}, markMissed: (uid, missed) async {}, newLink: () async => '') : null,
    requests: widget.requests,
    safety: widget.safety, blocked: _blocked,
    onAnswer: (v) async {}, onTeams: (t, s, d) async {}, onClearTeams: () async {}, onVote: (id) async {},
  );
}

Future<void> pumpPage(WidgetTester tester, Widget page, {Size size = const Size(390, 2400), bool hebrew = true, bool light = false}) async {
  isHebrew = hebrew;
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() => isHebrew = true);
  await tester.pumpWidget(MaterialApp(
    theme: light ? AppTheme.light() : AppTheme.dark(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: true),
      child: Directionality(textDirection: hebrew ? TextDirection.rtl : TextDirection.ltr, child: child!)),
    home: page,
  ));
  await tester.pumpAndSettle();
}

Finder byId(String id) => find.bySemanticsIdentifier(id);

Future<void> tapId(WidgetTester tester, String id) async {
  await tester.ensureVisible(byId(id).first);
  await tester.pumpAndSettle();
  await tester.tap(byId(id).first);
  await tester.pumpAndSettle();
}

Future<void> openPlayer(WidgetTester tester, String name) async {
  await tester.tap(find.text(name).first);
  await tester.pumpAndSettle();
}

void main() {
  final now = DateTime.now();

  group('the reasons and the report', () {
    test('the same reasons as the rules and the server', () {
      final rules = File('firestore.rules').readAsStringSync();
      final inRules = RegExp(r"data\.reason in \[([^\]]+)\]").firstMatch(rules)!.group(1)!;
      expect(RegExp(r"'(\w+)'").allMatches(inRules).map((m) => m.group(1)).toList(), kReportReasons);
      final js = File('functions/open_logic.js').readAsStringSync();
      final inJs = RegExp(r'const REASONS = \{([^}]+)\}').firstMatch(js)!.group(1)!;
      expect(RegExp(r'(\w+):').allMatches(inJs).map((m) => m.group(1)).toList(), kReportReasons);
      for (final r in kReportReasons) {
        expect(reportReasonLabel(r), isNotEmpty);
      }
    });

    test('a reason; "other" needs a few words; at most 500 characters', () {
      expect(reportOk(null, 'x'), isFalse);
      expect(reportOk('ugly', 'xxxx'), isFalse);
      expect(reportOk('abuse', ''), isTrue);
      expect(reportOk('other', ' ab '), isFalse);
      expect(reportOk('other', 'abc'), isTrue);
      expect(reportOk('spam', 'x' * 501), isFalse);
    });

    test('what is saved: only the fields the rules allow, names cut to 40', () {
      final r = reportFields(reporterId: 'me', reporterName: 'יוסי  כהן', targetUid: 'u7', targetName: 'א' * 60,
        reason: 'abuse', text: '  צעק  ', where: 'request', bookingId: 'b1');
      expect(r.keys.toSet(), {'reporterId', 'reporterName', 'targetUid', 'targetName', 'reason', 'text', 'where', 'bookingId', 'status'});
      expect((r['reporterName'], (r['targetName'] as String).length, r['text'], r['status']), ('יוסי כהן', 40, 'צעק', 'open'));
      final bare = reportFields(reporterId: 'me', targetUid: 'u7', reason: 'spam', where: 'player');
      expect(bare.keys.toSet(), {'reporterId', 'targetUid', 'reason', 'text', 'where', 'status'});
    });
  });

  group('the report form', () {
    Future<FakeSafety> openForm(WidgetTester tester, {Object? fails}) async {
      final api = FakeSafety()..fails = fails;
      await pumpPage(tester, Builder(builder: (context) => Scaffold(body: Center(child: TextButton(
        onPressed: () => reportPlayer(context, api, uid: 'u7', name: 'אבי לוי', where: 'player', bookingId: 'b1'),
        child: const Text('OPEN'))))));
      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();
      return api;
    }
    bool sendOn(WidgetTester tester) => tester.widget<ButtonStyleButton>(find.descendant(
      of: byId('report_send'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton))).enabled;

    testWidgets('a reason first; "other" waits for words; then it thanks', (tester) async {
      final api = await openForm(tester);
      expect(find.text('דיווח על אבי'), findsOneWidget);
      expect(find.textContaining('לא יידע מי דיווח'), findsOneWidget);
      expect(sendOn(tester), isFalse);
      await tester.tap(byId('report_reason_other'));
      await tester.pump();
      expect(sendOn(tester), isFalse, reason: '"other" needs a few words');
      await tester.enterText(find.byType(TextField), 'לא שילם');
      await tester.pump();
      expect(sendOn(tester), isTrue);
      await tester.tap(byId('report_send'));
      await tester.pumpAndSettle();
      expect(api.reports.single, containsPair('reason', 'other'));
      expect(api.reports.single, containsPair('text', 'לא שילם'));
      expect(api.reports.single, containsPair('where', 'player'));
      expect(api.reports.single, containsPair('bookingId', 'b1'));
      expect(api.reports.single, containsPair('targetUid', 'u7'));
      expect(byId('report_send'), findsNothing);
      expect(find.textContaining('הדיווח נשלח'), findsOneWidget);
    });

    testWidgets('any other reason goes without words', (tester) async {
      final api = await openForm(tester);
      await tester.tap(byId('report_reason_no_show'));
      await tester.pump();
      await tester.tap(byId('report_send'));
      await tester.pumpAndSettle();
      expect(api.reports.single, containsPair('reason', 'no_show'));
    });

    testWidgets('it fails: the error in the form, which stays', (tester) async {
      await openForm(tester, fails: const Refusal('settings'));
      await tester.tap(byId('report_reason_abuse'));
      await tester.pump();
      await tester.tap(byId('report_send'));
      await tester.pumpAndSettle();
      expect(byId('report_send'), findsOneWidget);
      expect(find.text(openProblemText('settings')), findsOneWidget);
    });
  });

  group('the player sheet', () {
    testWidgets('report and block another player; unblock', (tester) async {
      final api = FakeSafety();
      await pumpPage(tester, Room(b: sampleMatch('match-open-off', now), safety: api, answers: []));
      await openPlayer(tester, 'מוחמד עלי');
      expect(byId('sheet_report'), findsOneWidget);
      await tapId(tester, 'sheet_block');
      expect(find.text('לחסום את מוחמד?'), findsOneWidget);
      expect(find.textContaining('הוא נשאר במשחק הזה'), findsOneWidget, reason: 'the organizer is told how to take them out');
      await tapId(tester, 'block_confirm');
      expect(api.calls, ['block p1 מוחמד עלי']);
      expect(find.text('מוחמד נחסם'), findsOneWidget);
      await openPlayer(tester, 'מוחמד עלי');
      expect(byId('sheet_block'), findsNothing);
      await tapId(tester, 'sheet_unblock');
      expect(api.calls.last, 'unblock p1');
    });

    testWidgets('report from the sheet: from the match room, this game', (tester) async {
      final api = FakeSafety();
      await pumpPage(tester, Room(b: sampleMatch('match-open-off', now), uid: 'p3', safety: api, answers: []));
      await openPlayer(tester, 'מוחמד עלי');
      await tapId(tester, 'sheet_report');
      await tapId(tester, 'report_reason_abuse');
      await tapId(tester, 'report_send');
      expect(api.reports.single, containsPair('where', 'player'));
      expect(api.reports.single, containsPair('bookingId', 'b1'));
    });

    testWidgets('a player blocking is not told about taking them out', (tester) async {
      await pumpPage(tester, Room(b: sampleMatch('match-open-off', now), uid: 'p3', safety: FakeSafety(), answers: []));
      await openPlayer(tester, 'מוחמד עלי');
      await tapId(tester, 'sheet_block');
      expect(find.textContaining('הוא נשאר במשחק הזה'), findsNothing);
    });

    testWidgets('not on yourself, and not for a guest', (tester) async {
      await pumpPage(tester, Room(b: sampleMatch('match-open-off', now), safety: FakeSafety(), answers: []));
      await tester.tap(find.descendant(of: byId('answers_yes'), matching: find.text('אתה')));
      await tester.pumpAndSettle();
      expect(byId('sheet_report'), findsNothing);
      await pumpPage(tester, Room(b: sampleMatch('match-open-off', now), uid: 'p3', answers: []));
      await openPlayer(tester, 'מוחמד עלי');
      expect(byId('sheet_report'), findsNothing);
      expect(byId('sheet_block'), findsNothing);
    });
  });

  group('a request card', () {
    testWidgets('block: asked (the request is declined too), then it goes', (tester) async {
      final api = FakeSafety();
      final answers = <String>[];
      await pumpPage(tester, Room(b: sampleMatch('match-open', now), safety: api, requests: sampleRequests(now), answers: answers));
      expect(byId('request_r1'), findsOneWidget);
      await tapId(tester, 'request_menu');
      await tapId(tester, 'request_menu_block');
      expect(find.text('לחסום את סאמי?'), findsOneWidget);
      expect(find.textContaining('הבקשה שלו למשחק הזה תידחה'), findsOneWidget);
      await tapId(tester, 'block_confirm');
      expect(api.calls, ['block r1 סאמי ח׳ורי']);
      expect(answers, ['decline r1']);
      expect(byId('request_r1'), findsNothing);
      expect(byId('request_r2'), findsOneWidget);
    });

    testWidgets('changing your mind: nothing happens', (tester) async {
      final api = FakeSafety();
      final answers = <String>[];
      await pumpPage(tester, Room(b: sampleMatch('match-open', now), safety: api, requests: sampleRequests(now), answers: answers));
      await tapId(tester, 'request_menu');
      await tapId(tester, 'request_menu_block');
      await tester.tap(find.text('ביטול'));
      await tester.pumpAndSettle();
      expect(api.calls, isEmpty);
      expect(answers, isEmpty);
      expect(byId('request_r1'), findsOneWidget);
    });

    testWidgets('report: from a request', (tester) async {
      final api = FakeSafety();
      await pumpPage(tester, Room(b: sampleMatch('match-open', now), safety: api, requests: sampleRequests(now), answers: []));
      await tapId(tester, 'request_menu');
      await tapId(tester, 'request_menu_report');
      await tapId(tester, 'report_reason_spam');
      await tapId(tester, 'report_send');
      expect(api.reports.single, containsPair('where', 'request'));
      expect(api.reports.single, containsPair('targetUid', 'r1'));
    });

    testWidgets("someone you blocked before: their request doesn't show", (tester) async {
      await pumpPage(tester, Room(b: sampleMatch('match-open', now), safety: FakeSafety({'r2': 'Daniel Rosen'}),
        requests: sampleRequests(now), answers: []));
      expect(byId('request_r1'), findsOneWidget);
      expect(byId('request_r2'), findsNothing);
      expect(find.text('בקשה אחת מחכה לתשובה שלך'), findsOneWidget);
    });
  });

  group("Profile: players you blocked", () {
    testWidgets('by name, and unblock', (tester) async {
      final api = FakeSafety({'u9': 'רמי', 'u7': 'אבי לוי'});
      await pumpPage(tester, BlockedPlayersScreen(api: api), size: const Size(390, 844));
      expect(tester.getTopLeft(byId('blocked_u7')).dy, lessThan(tester.getTopLeft(byId('blocked_u9')).dy), reason: 'by name');
      await tapId(tester, 'unblock_u7');
      expect(api.calls, ['unblock u7']);
      expect(byId('blocked_u7'), findsNothing);
      expect(find.text('החסימה של אבי בוטלה'), findsOneWidget);
    });

    testWidgets('nobody: says so', (tester) async {
      await pumpPage(tester, BlockedPlayersScreen(api: FakeSafety()), size: const Size(390, 844));
      expect(find.text('לא חסמת אף אחד'), findsOneWidget);
    });
  });

  group('the owner\'s reports', () {
    final at = DateTime(2026, 12, 20, 18);
    List<PlayerReport> sample() => [
      PlayerReport(id: 'old', targetUid: 'u3', targetName: 'רמי', reason: 'other', text: 'לא שילם', status: 'handled',
        createdAt: at.subtract(const Duration(days: 3))),
      PlayerReport(id: 'a1', targetUid: 'u7', targetName: 'אבי לוי', reason: 'abuse', text: 'דחף את השוער', reporterName: 'עומר',
        where: 'player', createdAt: at.subtract(const Duration(days: 1))),
      PlayerReport(id: 'a2', targetUid: 'u7', targetName: 'אבי לוי', reason: 'no_show', where: 'request', createdAt: at),
      PlayerReport(id: 'gone', targetUid: 'u9', targetName: 'spam', reason: 'spam', status: 'handled', action: 'suspend',
        suspendedUntil: DateTime(2027, 1, 19), createdAt: at.subtract(const Duration(days: 5))),
    ];

    test('open first, then the newest; how many about each player', () {
      expect([for (final r in reportsShown(sample())) r.id], ['a2', 'a1', 'old', 'gone']);
      expect(reportsPerPlayer(sample()), {'u3': 1, 'u7': 2, 'u9': 1});
    });

    test('from Firestore', () {
      final r = PlayerReport.fromMap('x', {'targetUid': 'u7', 'targetName': 'אבי', 'reason': 'spam', 'status': 'handled',
        'action': 'suspend', 'createdAt': Timestamp.fromDate(at), 'suspendedUntil': Timestamp.fromDate(DateTime(2027, 1, 19))});
      expect((r.open, r.suspended, r.createdAt, r.suspendedUntil), (false, true, at, DateTime(2027, 1, 19)));
      expect(PlayerReport.fromMap('y', {'targetUid': 'u7'}).open, isTrue);
    });

    testWidgets('the cards: why, from where, by whom, a pattern; handled; suspended (asked first)', (tester) async {
      final api = FakeReports(sample());
      await pumpPage(tester, Scaffold(body: OwnerReportsView(backend: api)), size: const Size(390, 2000));
      expect(find.text('פתוחים (2)'), findsOneWidget);
      expect(find.text('התנהגות פוגענית · מחדר המשחק · 19.12.2026'), findsOneWidget);
      expect(find.textContaining('דחף את השוער'), findsOneWidget);
      expect(find.text('דיווח: עומר · 2 דיווחים על השחקן הזה'), findsOneWidget);
      expect(find.text('הושעה עד 19.1.2027'), findsOneWidget);
      expect(find.text('טופל'), findsWidgets);
      await tester.tap(find.descendant(of: byId('report_a1'), matching: byId('report_done')));
      await tester.pumpAndSettle();
      expect(api.calls, ['a1 handled']);
      await tester.tap(find.descendant(of: byId('report_a2'), matching: byId('report_suspend')));
      await tester.pumpAndSettle();
      expect(find.text('להשעות את אבי לוי ממשחקים פתוחים?'), findsOneWidget);
      await tester.tap(byId('report_suspend_confirm'));
      await tester.pumpAndSettle();
      expect(api.calls, ['a1 handled', 'a2 suspend']);
    });

    testWidgets('none: says so', (tester) async {
      await pumpPage(tester, Scaffold(body: OwnerReportsView(backend: FakeReports(const []))), size: const Size(390, 844));
      expect(find.text('אין דיווחים'), findsOneWidget);
    });

    for (final (light, hebrew, size) in [(false, true, const Size(320, 900)), (true, false, const Size(1440, 1200))]) {
      testWidgets('fits (${light ? 'light' : 'dark'}, ${hebrew ? 'he' : 'en'}, ${size.width})', (tester) async {
        await pumpPage(tester, Scaffold(body: OwnerReportsView(backend: FakeReports(sample()))), size: size, hebrew: hebrew, light: light);
        expect(tester.takeException(), isNull);
      });
    }
  });
}

class FakeReports extends ReportsBackend {
  final List<PlayerReport> list;
  final calls = <String>[];
  FakeReports(this.list);
  @override Stream<List<PlayerReport>> reports() => Stream.value(list);
  @override Future<void> handle(String reportId, {required bool suspend}) async =>
      calls.add('$reportId ${suspend ? 'suspend' : 'handled'}');
}
