// Android's own bottom bar (back / home / recents) follows the app's theme
// (DESIGN.md 6): light buttons on dark, dark ones on light, never Android's
// grey veil, and the bar's colour where Android 14 and older paint it.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/main.dart';
import 'package:stadium_app/theme/app_colors.dart';
import 'package:stadium_app/theme/app_theme.dart';
import 'package:stadium_app/theme/colors.dart' show isLightMode;
import 'package:stadium_app/widgets/design/app_bottom_bar.dart';

/// The style the app hands to Android for the bottom bar, as the screen
/// shows it now.
SystemUiOverlayStyle? get sent => SystemChrome.latestStyle;

/// Forgets what an earlier screen sent, so each check sees this one's.
Future<void> forgetSent(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle());
  await tester.pump();
  expect(sent?.systemNavigationBarColor, isNull);
}

/// The app as it starts, straight on a debug design preview (no Firebase).
Future<void> pumpApp(WidgetTester tester, String route, {bool light = false}) async {
  await forgetSent(tester);
  isLightMode = light;
  tester.binding.platformDispatcher.defaultRouteNameTestValue = route;
  addTearDown(() {
    isLightMode = false;
    tester.binding.platformDispatcher.clearDefaultRouteNameTestValue();
  });
  await tester.pumpWidget(const StadiumApp());
  await tester.pump();
}

void main() {
  testWidgets('the whole app asks for the theme\'s bar: dark', (tester) async {
    await pumpApp(tester, '/design-preview');
    final outer = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
      find.byWidgetPredicate((w) => w is AnnotatedRegion<SystemUiOverlayStyle>).first);
    expect(outer.value.systemNavigationBarColor, AppColors.dark.bg);
    expect(outer.value.systemNavigationBarIconBrightness, Brightness.light);
    expect(outer.value.systemNavigationBarContrastEnforced, isFalse);
    // Only the bottom bar: the status bar stays with the top bars.
    expect(outer.value.statusBarIconBrightness, isNull);
    expect(outer.value.statusBarColor, isNull);
  });

  testWidgets('the whole app asks for the theme\'s bar: light', (tester) async {
    await pumpApp(tester, '/design-preview', light: true);
    final outer = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
      find.byWidgetPredicate((w) => w is AnnotatedRegion<SystemUiOverlayStyle>).first);
    expect(outer.value.systemNavigationBarColor, AppColors.light.bg);
    expect(outer.value.systemNavigationBarIconBrightness, Brightness.dark);
    expect(outer.value.systemNavigationBarContrastEnforced, isFalse);
  });

  testWidgets('booking: Android gets the booking bar\'s surface (dark)', (tester) async {
    await pumpApp(tester, '/design-preview/booking');
    expect(sent?.systemNavigationBarColor, AppColors.dark.surface);
    expect(sent?.systemNavigationBarIconBrightness, Brightness.light);
    expect(sent?.systemNavigationBarContrastEnforced, isFalse);
  });

  testWidgets('booking: Android gets the booking bar\'s surface (light)', (tester) async {
    await pumpApp(tester, '/design-preview/booking', light: true);
    expect(sent?.systemNavigationBarColor, AppColors.light.surface);
    expect(sent?.systemNavigationBarIconBrightness, Brightness.dark);
    expect(sent?.systemNavigationBarContrastEnforced, isFalse);
  });

  testWidgets('iPhone: nothing about a bottom bar, the top bars keep the status bar', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await pumpApp(tester, '/design-preview/booking');
    final regions = tester.widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(
      find.byWidgetPredicate((w) => w is AnnotatedRegion<SystemUiOverlayStyle>));
    expect(regions, isNotEmpty); // the top bar's
    for (final r in regions) {
      expect(r.value.systemNavigationBarColor, isNull);
      expect(r.value.systemNavigationBarContrastEnforced, isNull);
    }
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a page with an AppBottomBar hands Android its surface', (tester) async {
    for (final light in [false, true]) {
      final c = light ? AppColors.light : AppColors.dark;
      await forgetSent(tester);
      await tester.pumpWidget(MaterialApp(
        theme: light ? AppTheme.light() : AppTheme.dark(),
        home: Scaffold(
          appBar: AppBar(title: const Text('x')),
          body: const SizedBox.expand(),
          bottomNavigationBar: const AppBottomBar(child: Text('y')),
        ),
      ));
      await tester.pump();
      expect(sent?.systemNavigationBarColor, c.surface);
      expect(sent?.systemNavigationBarIconBrightness, light ? Brightness.dark : Brightness.light);
      // The status bar still comes from the top bar.
      expect(sent?.statusBarIconBrightness, light ? Brightness.dark : Brightness.light);
    }
  });
}
