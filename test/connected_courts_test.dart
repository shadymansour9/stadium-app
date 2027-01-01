// Courts that aren't connected, organizing your own game, and the legal
// pages (DESIGN.md 8).

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/games/organize_game_screen.dart';
import 'package:stadium_app/screens/place_screen.dart';
import 'package:stadium_app/services/catalog.dart';
import 'package:stadium_app/services/contact_share.dart';
import 'package:stadium_app/services/court_photos.dart';
import 'package:stadium_app/services/lang.dart';
import 'package:stadium_app/widgets/design/design.dart';
import 'package:stadium_app/widgets/legal_links.dart';

Widget app(Widget child) => MaterialApp(
  theme: AppTheme.dark(),
  home: Directionality(textDirection: TextDirection.rtl, child: child),
);

/// A phone tall enough for the whole page.
void phone(WidgetTester tester) {
  tester.view..physicalSize = const Size(390, 1200)..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  final on = <String, dynamic>{'id': 'on1', 'name': 'מגרש א', 'pricePerHour': 150, 'price': 300, 'thumbUrl': 'x'};
  final off = <String, dynamic>{'id': 'off1', 'name': 'מגרש ב', 'address': 'האלון 4, נצרת', 'pricePerHour': 150, 'price': 300, 'thumbUrl': 'x'};
  final old = <String, dynamic>{'id': 'old1', 'name': 'מגרש ג', 'type': 'Padel'};

  setUp(() {
    allStadiums..clear()..addAll([on, off, old]);
    venues..clear()..addAll([
      {'id': 'on', 'name': 'מחובר', 'connected': true, 'stadiumIds': ['on1']},
      {'id': 'off', 'name': 'לא מחובר', 'region': 'נצרת', 'connected': false, 'stadiumIds': ['off1']},
      {'id': 'old', 'name': 'ישן', 'stadiumIds': ['old1']}, // no field, as every live venue
    ]);
  });
  tearDown(() { allStadiums.clear(); venues.clear(); isHebrew = true; });

  final launched = <Uri>[];
  final realLaunch = launchOutside;
  setUp(() { launched.clear(); launchOutside = (uri) async { launched.add(uri); return true; }; });
  tearDown(() => launchOutside = realLaunch);

  group('connected', () {
    test('only when the venue says so; a missing field is not connected', () {
      expect([for (final c in [on, off, old]) courtConnected(c)], [true, false, false]);
      expect([for (final c in [on, off, old]) courtBookable(c)], [true, false, false]);
    });

    test('a court that is not connected stays listed without a price; a connected one needs it', () {
      expect(courtShown(old), isTrue);
      expect(courtShown({...on}..remove('price')..remove('pricePerHour')), isFalse);
      expect(venueIsReady(venues[2]), isTrue);
    });

    test('nothing connected: nothing on Home promises booking', () {
      expect(bookingOn, isTrue);
      venues.first['connected'] = false;
      expect(bookingOn, isFalse);
    });

    test('photos: only the ones marked as ours', () {
      expect(courtPhotosAllowed(on), isTrue);
      expect(courtPhotosAllowed(off), isFalse);
      expect(courtPhotosAllowed({...off, 'ownPhotos': true}), isTrue);
    });

    test('an older booking there is labelled and shows no price', () {
      expect(bookingNotWithCourt({'stadiumId': 'old1', 'price': '₪300'}), isTrue);
      expect(shownAmount({'stadiumId': 'old1', 'price': '₪300'}), 0);
      expect(bookingNotWithCourt({'stadiumId': 'on1', 'price': '₪300'}), isFalse);
      expect(shownAmount({'stadiumId': 'on1', 'price': '₪300'}), 300);
    });
  });

  group('organize a game', () {
    Map<String, dynamic> game(Map<String, dynamic> court) => ownGameData(uid: 'u', name: 'דנה לוי', court: court,
      start: DateTime(2027, 1, 5, 23, 0), minutes: 90, maxPlayers: 14, code: '1234', token: 't', now: DateTime(2027, 1, 1));

    test('only at courts that are not connected', () => expect(organizeCourts().map((c) => c['id']), ['off1', 'old1']));

    test('the game: no court id, no price, past midnight', () {
      final g = game(off);
      expect((g['ownGame'], g['stadiumId'], g['placeId'], g['time'], g['date']), (true, '', 'off1', '23:00 - 00:30', '5/1'));
      expect(g.keys.where((k) => k.contains('price') || k.contains('pay') || k == 'phone' || k == 'sport'), isEmpty);
      expect(game(old)['sport'], 'Padel');
      expect(bookingCourt(g)?['id'], 'off1');
      expect(bookingNotWithCourt(g), isTrue);
    });
  });

  group('the court page', () {
    testWidgets('where it is and the note; no price and no booking', (tester) async {
      phone(tester);
      await tester.pumpWidget(app(PlaceScreen(court: off)));
      expect(find.text('לא מחובר'), findsWidgets);
      expect(find.text('המגרש לא מחובר ל-STADIUM. את המגרש סוגרים מול המגרש עצמו.'), findsOneWidget);
      expect(find.textContaining('האלון 4'), findsOneWidget);
      expect(find.text('ארגן משחק'), findsOneWidget);
      expect(find.textContaining('₪'), findsNothing);
      expect(find.textContaining('הזמנה'), findsNothing);
    });

    testWidgets("the owner's button opens an email with the court's name", (tester) async {
      phone(tester);
      await tester.pumpWidget(app(PlaceScreen(court: off)));
      await tester.tap(find.text('בעל המגרש? צרו קשר'));
      await tester.pump();
      expect(launched.single.scheme, 'mailto');
      expect(launched.single.path, 'mansourshady69@gmail.com');
      expect(launched.single.queryParameters['subject'], 'בעל המגרש: לא מחובר · מגרש ב');
      expect('${launched.single}', isNot(contains('+')));
    });

    testWidgets('no mail app: the address is copied', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      launchOutside = (_) async => false;
      phone(tester);
      await tester.pumpWidget(app(PlaceScreen(court: off)));
      await tester.tap(find.text('בעל המגרש? צרו קשר'));
      await tester.pumpAndSettle();
      expect(copied, 'mansourshady69@gmail.com');
      expect(find.textContaining('הכתובת הועתקה'), findsOneWidget);
    });
  });

  group('legal pages', () {
    testWidgets('register: both pages linked in the sentence', (tester) async {
      await tester.pumpWidget(app(const Scaffold(body: LegalAgreement())));
      await tester.tap(find.text('לתנאי השימוש'));
      await tester.tap(find.text('ולמדיניות הפרטיות'));
      await tester.pump();
      expect([for (final u in launched) u.path], ['/terms.html', '/privacy.html']);
    });

    testWidgets('all three together', (tester) async {
      await tester.pumpWidget(app(const Scaffold(body: LegalLinks())));
      for (final p in LegalPage.values) { await tester.tap(find.text(p.label)); }
      await tester.pump();
      expect([for (final u in launched) u.path], ['/terms.html', '/privacy.html', '/accessibility.html']);
    });

    test('the pages are in web/, without the draft lines, and link each other', () {
      for (final p in LegalPage.values) {
        final html = File('web/${p.file}.html').readAsStringSync();
        for (final draft in ['טיוטה', '⚠', 'עורך', '@shady', '**']) { expect(html, isNot(contains(draft)), reason: p.file); }
        for (final other in LegalPage.values) { if (other != p) expect(html, contains('href="${other.file}.html"')); }
        expect(html, contains('English summary'));
      }
    });
  });
}
