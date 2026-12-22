// iPhone push token: wait for Apple's token before asking for one, and try
// again when the app comes back if no token was saved.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/services/push_service.dart';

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
}
