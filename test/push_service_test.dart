// iPhone push token: wait for Apple's token before asking for one, and try
// again when the app comes back if no token was saved. A notification opens
// its screen: tapped (the link in its data), or "Open" on the snack bar it
// shows while the app is open.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/screens/join_invite_screen.dart';
import 'package:stadium_app/services/app_links.dart';
import 'package:stadium_app/services/navigation.dart';
import 'package:stadium_app/services/push_service.dart';
import 'package:stadium_app/theme/app_theme.dart';

class NotInGame extends InviteBackend {
  @override String? get uid => 'me';
  @override bool get member => true;
  // Tomorrow, so the invite is always for a game still ahead.
  static final _day = DateTime.now().add(const Duration(days: 1));
  @override Future<Map<String, dynamic>?> load(String id) async => {
    'id': id, 'stadiumName': 'מגרש 2', 'date': '${_day.day}/${_day.month}', 'time': '20:00 - 21:30', 'userId': 'o', 'userName': 'יוסי',
    'players': ['יוסי'], 'playerIds': ['o'], 'maxPlayers': 15,
  };
}

void main() {
  group("waiting for Apple's token", () {
    test('there right away: no waiting', () async {
      var asked = 0;
      expect(await waitForApnsToken(() async { asked++; return 'apns'; }, every: const Duration(seconds: 9)), isTrue);
      expect(asked, 1);
    });

    test('arrives after a few tries (a failed try counts as not yet)', () async {
      var asked = 0;
      final got = await waitForApnsToken(() async {
        asked++;
        if (asked == 2) throw StateError('not registered yet');
        return asked < 4 ? null : 'apns';
      }, every: Duration.zero);
      expect(got, isTrue);
      expect(asked, 4);
    });

    testWidgets('never comes: gives up after the tries, about 30 seconds by default', (tester) async {
      var asked = 0;
      bool? got;
      waitForApnsToken(() async { asked++; return null; }).then((v) => got = v);
      await tester.pump(const Duration(seconds: 27));
      expect(got, isNull);
      await tester.pump(const Duration(seconds: 2));
      expect(got, isFalse);
      expect(asked, 15);
    });
  });

  group('trying again when the app comes back', () {
    testWidgets('only on coming back, until it worked', (tester) async {
      var tries = 0;
      var works = false;
      final retry = RetryOnResume(() async { tries++; return works; });
      addTearDown(retry.stop);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(tries, 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(tries, 1);
      expect(retry.stopped, isFalse);

      works = true;
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused,
          AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pump();
      expect(tries, 2);
      expect(retry.stopped, isTrue);

      // Saved: coming back again does nothing.
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused,
          AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pump();
      expect(tries, 2);
    });

    testWidgets('a retry that fails or is still running is not stacked', (tester) async {
      var tries = 0;
      final retry = RetryOnResume(() async {
        tries++;
        await Future<void>.delayed(const Duration(seconds: 5));
        throw StateError('offline');
      });
      addTearDown(retry.stop);
      void comeBack() {
        for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused,
            AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
          tester.binding.handleAppLifecycleStateChanged(s);
        }
      }
      comeBack();
      await tester.pump(const Duration(seconds: 1));
      comeBack();
      await tester.pump(const Duration(seconds: 5));
      expect(tries, 1);
      expect(retry.stopped, isFalse);
      comeBack();
      await tester.pump(const Duration(seconds: 6));
      expect(tries, 2);
    });
  });

  group('a notification opens its screen', () {
    const game = 'https://stadium-d5b5f.web.app/?join=b1';

    test('the link the server sends: the game, a court', () {
      expect(pushLink({'link': game}), Uri.parse(game));
      expect(parseAppLink(pushLink({'link': game})!), const AppLink(LinkKind.join, 'b1'));
      expect(parseAppLink(pushLink({'link': 'https://stadium-d5b5f.web.app/?court=c1'})!), const AppLink(LinkKind.court, 'c1'));
    });

    test('no link, or not one of ours: just the app', () {
      expect(pushLink({}), isNull);
      expect(pushLink({'link': ''}), isNull);
      expect(pushLink({'link': 42}), isNull);
      expect(pushLink({'link': 'https://example.com/?join=b1'}), isNull);
      expect(pushLink({'link': 'https://stadium-d5b5f.web.app/'}), isNull);
      expect(pushLink({'link': 'https://stadium-d5b5f.web.app/?join=a/b'}), isNull);
    });

    test('the snack bar has no emojis (DESIGN.md)', () {
      expect(pushSnackText('⚽ ההרכבים מוכנים', 'יום ה׳ 20:00 · מגרש 2 · אתה בקבוצה א׳'),
        'ההרכבים מוכנים\nיום ה׳ 20:00 · מגרש 2 · אתה בקבוצה א׳');
      expect(pushSnackText('⏰ מחר 20:00 · עוד לא אישרת הגעה', null), 'מחר 20:00 · עוד לא אישרת הגעה');
      expect(pushSnackText('🔔 התפנה! 24/12 20:00', 'מגרש 2'), 'התפנה! 24/12 20:00\nמגרש 2');
      expect(pushSnackText('❌ המשחק בוטל · 24/12', ''), 'המשחק בוטל · 24/12');
      expect(pushSnackText('סומן שלא הגעת להזמנה', 'מגרש 2'), 'סומן שלא הגעת להזמנה\nמגרש 2');
    });

    group('while the app is open', () {
      final realSignedIn = linkUserSignedIn;
      setUp(() {
        linkUserSignedIn = () => true;
        inviteBackend = NotInGame();
      });
      tearDown(() {
        linkUserSignedIn = realSignedIn;
        inviteBackend = const InviteBackend();
        rememberLink(AppLink.home);
        linksReady = false;
      });

      Future<void> show(WidgetTester tester, Map<String, dynamic> data) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(navigatorKey: appNavigatorKey, scaffoldMessengerKey: appMessengerKey,
          theme: AppTheme.dark(), home: const Scaffold(body: Text('HOME'))));
        linksReady = true;
        appMessengerKey.currentState!.showSnackBar(pushSnackBar('⚽ ההרכבים מוכנים', 'אתה בקבוצה א׳', data));
        await tester.pumpAndSettle();
      }

      testWidgets('"Open" opens the game', (tester) async {
        await show(tester, {'link': game});
        expect(find.text('ההרכבים מוכנים\nאתה בקבוצה א׳'), findsOneWidget);
        await tester.tap(find.text('פתח'));
        await tester.pumpAndSettle();
        expect(find.text('הוזמנת למשחק של יוסי'), findsOneWidget);
      });

      testWidgets('nothing to open: no "Open"', (tester) async {
        await show(tester, {});
        expect(find.text('ההרכבים מוכנים\nאתה בקבוצה א׳'), findsOneWidget);
        expect(find.text('פתח'), findsNothing);
      });
    });
  });
}
