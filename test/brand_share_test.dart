// Brand buttons (Waze, Google Maps, PayBox, Apple) keep their identity, links open
// the share sheet on phones, and the top bar stays in the content column.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/screens/login_screen.dart';
import 'package:stadium_app/services/contact_share.dart';
import 'package:stadium_app/widgets/booking_share_panel.dart';
import 'package:stadium_app/widgets/court_info.dart';
import 'package:stadium_app/widgets/design/design.dart';

Widget app(Widget child, {bool light = false}) => MaterialApp(
  theme: light ? AppTheme.light() : AppTheme.dark(),
  home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: Center(child: child))),
);

void main() {
  for (final light in [false, true]) {
    testWidgets('navigate buttons show the Waze and Google Maps logos (${light ? 'light' : 'dark'})', (tester) async {
      await tester.pumpWidget(app(Builder(builder: (c) => navigateButtons(c, {'address': 'הרצל 1, חיפה'})), light: light));
      final files = [for (final i in tester.widgetList<Image>(find.byType(Image))) (i.image as AssetImage).assetName];
      expect(files, ['assets/brands/waze.png', 'assets/brands/google_maps.png']);
      // The logos keep their own colours in both themes.
      for (final i in tester.widgetList<Image>(find.byType(Image))) {
        expect(i.color, isNull);
      }
      expect(find.text('Waze'), findsOneWidget);
      expect(find.text('Google Maps'), findsOneWidget);
    });

    testWidgets('PayBox button is PayBox blue (${light ? 'light' : 'dark'})', (tester) async {
      var taps = 0;
      await tester.pumpWidget(app(PayboxButton(label: 'שלם ₪350 ב-PayBox', onPressed: () => taps++), light: light));
      final btn = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(btn.style!.backgroundColor!.resolve({}), BrandColors.paybox);
      expect(tester.widget<Text>(find.text('שלם ₪350 ב-PayBox')).style!.color, BrandColors.onPaybox);
      expect(tester.getSize(find.byType(FilledButton)).height, AppSize.button);
      await tester.tap(find.byType(FilledButton));
      expect(taps, 1);
    });
  }

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets('login offers Apple on iPhone and Android, not desktop (${platform.name})', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: const LoginScreen()));
      final google = find.text('המשך עם Google');
      final apple = find.text('המשך עם Apple');
      expect(google, findsOneWidget);
      if (platform != TargetPlatform.windows) {
        expect(tester.getTopLeft(apple).dy, greaterThan(tester.getTopLeft(google).dy));
        Size button(Finder f) => tester.getSize(find.ancestor(of: f, matching: find.byType(BrandButton)));
        expect(button(apple), button(google)); // Apple: no smaller than the others
      } else {
        expect(apple, findsNothing);
      }
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('the Apple logo is black on light and white on dark', (tester) async {
    for (final light in [false, true]) {
      await tester.pumpWidget(app(const BrandLogo(Brand.apple), light: light));
      await tester.pumpAndSettle();
      expect(tester.widget<Icon>(find.byIcon(Icons.apple)).color, light ? BrandColors.appleOnLight : BrandColors.appleOnDark);
    }
  });

  group('share or copy a link', () {
    late List<String> calls;
    late String? copied;

    Future<void> tapShare(WidgetTester tester, {bool sheetFails = false}) async {
      calls = [];
      copied = null;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/share'), (call) async {
        calls.add('${(call.arguments as Map)['text']}');
        if (sheetFails) throw PlatformException(code: 'no');
        return 'dev.fluttercommunity.plus/share/unavailable';
      });
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
        return null;
      });
      await tester.pumpWidget(app(Builder(builder: (c) => TextButton(
        onPressed: () => shareOrCopyLink(c, link: 'https://x/?court=1', title: 'ארנה', copied: 'הועתק'),
        child: const Text('go')))));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
    }

    for (final phone in [TargetPlatform.android, TargetPlatform.iOS]) {
      testWidgets('${phone.name}: the system share sheet', (tester) async {
        debugDefaultTargetPlatformOverride = phone;
        await tapShare(tester);
        debugDefaultTargetPlatformOverride = null;
        expect(calls, ['ארנה\nhttps://x/?court=1']);
        expect(copied, isNull);
        expect(find.text('הועתק'), findsNothing);
      });
    }

    testWidgets('elsewhere: copies the link and says so', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await tapShare(tester);
      debugDefaultTargetPlatformOverride = null;
      expect(calls, isEmpty);
      expect(copied, 'https://x/?court=1');
      expect(find.text('הועתק'), findsOneWidget);
    });

    testWidgets('a share sheet that fails falls back to copying', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tapShare(tester, sheetFails: true);
      debugDefaultTargetPlatformOverride = null;
      expect(copied, 'https://x/?court=1');
    });
  });

  group('an iPad gets the button to attach the share sheet to', () {
    testWidgets('sending a booking link passes the button', (tester) async {
      tester.view.physicalSize = const Size(820, 1180);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Map<Object?, Object?>? args;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/share'), (call) async {
        args = call.arguments as Map;
        return 'dev.fluttercommunity.plus/share/unavailable';
      });
      await tester.pumpWidget(app(const BookingSharePanel(bookingId: 'b1', code: '1234', summary: 'ארנה')));
      await tester.tap(find.text('שלח קישור'));
      await tester.pump();
      final button = tester.getRect(find.ancestor(of: find.text('שלח קישור'), matching: find.byType(SecondaryButton)));
      expect(Rect.fromLTWH(args!['originX'] as double, args!['originY'] as double,
        args!['originWidth'] as double, args!['originHeight'] as double), button);
    });

    testWidgets('it stays inside the screen', (tester) async {
      final half = GlobalKey();
      final gone = GlobalKey();
      await tester.pumpWidget(app(Stack(clipBehavior: Clip.none, children: [
        Positioned(left: -50, top: 10, child: SizedBox(key: half, width: 120, height: 40)),
        Positioned(left: 0, top: 5000, child: SizedBox(key: gone, width: 120, height: 40)),
      ])));
      expect(shareOrigin(half.currentContext!), const Rect.fromLTWH(0, 10, 70, 40));
      expect(shareOrigin(gone.currentContext!), isNull);
    });

    test('every share call in the app passes it', () {
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        final code = f.readAsStringSync();
        expect('sharePositionOrigin: shareOrigin('.allMatches(code).length, 'ShareParams('.allMatches(code).length, reason: f.path);
      }
    });
  });

  for (final dir in TextDirection.values) {
    testWidgets('desktop: top bar buttons sit in the content column (${dir.name})', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: Directionality(textDirection: dir, child: Scaffold(
        appBar: AppTopBar(title: 'הזמנת מגרש', showBack: true,
          actions: [CircleIconButton(icon: Icons.link_rounded, onPressed: () {})])))));
      // The 720 column with 20 padding: 380..1060.
      final circles = [for (final e in find.byType(InkWell).evaluate()) tester.getRect(find.byWidget(e.widget))]
        ..sort((a, b) => a.left.compareTo(b.left));
      expect(circles.first.left, closeTo(380, 1));
      expect(circles.last.right, closeTo(1060, 1));
      expect(tester.getCenter(find.text('הזמנת מגרש')).dx, closeTo(720, 1));
      final back = tester.getCenter(find.byIcon(Icons.arrow_back_ios_new_rounded)).dx;
      expect(back, dir == TextDirection.rtl ? greaterThan(720) : lessThan(720));
    });
  }
}
