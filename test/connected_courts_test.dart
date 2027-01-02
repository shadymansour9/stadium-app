// Courts that aren't connected, organizing your own game, and the legal
// pages (DESIGN.md 8).

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'package:stadium_app/games/organize_game.dart';
import 'package:stadium_app/screens/place_screen.dart';
import 'package:stadium_app/services/catalog.dart';
import 'package:stadium_app/services/contact_share.dart';
import 'package:stadium_app/services/court_photos.dart';
import 'package:stadium_app/services/lang.dart';
import 'package:stadium_app/widgets/booking_done_dialog.dart';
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

    test('the game: no court id, no price, past midnight', () {
      final g = game(off);
      expect((g['ownGame'], g['stadiumId'], g['placeId'], g['time'], g['date']), (true, '', 'off1', '23:00 - 00:30', '5/1'));
      expect(g.keys.where((k) => k.contains('price') || k.contains('pay') || k == 'phone' || k == 'sport'), isEmpty);
      expect(game(old)['sport'], 'Padel');
      expect(bookingCourt(g)?['id'], 'off1');
      expect(bookingNotWithCourt(g), isTrue);
    });

    test('the times: the court hours still ahead', () {
      final court = {'id': 'p', 'type': 'Football', 'openTime': '06:00', 'closeTime': '00:00', 'slotMinutes': 120};
      List<String?> at(DateTime now) => [for (final s in organizeTimes(court, DateTime(2027, 1, 5), now)) s['start']];
      expect(at(DateTime(2027, 1, 4)), ['06:00', '08:00', '10:00', '12:00', '14:00', '16:00', '18:00', '20:00', '22:00']);
      expect(at(DateTime(2027, 1, 5, 18, 0)), ['20:00', '22:00']);
      expect(at(DateTime(2027, 1, 5, 22, 1)), isEmpty);
      // From the court's own opening time.
      final eight = {...court, 'openTime': '08:00'};
      expect([for (final s in organizeTimes(eight, DateTime(2027, 1, 5), DateTime(2027, 1, 4))) s['start']],
        ['08:00', '10:00', '12:00', '14:00', '16:00', '18:00', '20:00', '22:00']);
    });
  });

  group('the public court', () {
    final public = <String, dynamic>{'id': 'p1', 'name': 'מגרש ציבורי', 'openTime': '06:00', 'closeTime': '00:00', 'slotMinutes': 120};
    setUp(() {
      allStadiums.add(public);
      venues.add({'id': 'p', 'name': 'מגרש ציבורי', 'nameEn': 'Public court', 'region': 'כל הערים', 'regionEn': kEveryCity, 'stadiumIds': ['p1']});
    });

    test('first in the list, then the city on Home', () {
      expect(organizeVenues(city: 'נצרת').map((v) => v['id']), ['p', 'off', 'old', 'on']);
      expect(cityLabel(kEveryCity), 'כל הערים');
    });

    testWidgets('its page: no address, no owner to write to, and no price', (tester) async {
      phone(tester);
      await tester.pumpWidget(app(PlaceScreen(court: public, now: DateTime(2027, 1, 5, 9))));
      expect(find.text('כל הערים · כדורגל'), findsOneWidget);
      expect(find.text('Waze'), findsNothing);
      expect(find.text('בעל המגרש? צרו קשר'), findsNothing);
      expect(find.textContaining('₪'), findsNothing);
    });

    Widget home(List<String> opened) => app(Scaffold(body: Builder(builder: (context) => TextButton(
      onPressed: () => pickCourtToOrganize(context, open: (v) => opened.add('${v['id']}')), child: const Text('go')))));

    testWidgets('Home: the list, and the picked one opens', (tester) async {
      phone(tester);
      final opened = <String>[];
      await tester.pumpWidget(home(opened));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.text('איפה משחקים?'), findsOneWidget);
      expect(find.byType(AppRow), findsNWidgets(4));
      await tester.tap(find.text('מגרש ציבורי'));
      await tester.pumpAndSettle();
      expect(opened, ['p']);
    });

    testWidgets('Home: a single place opens at once', (tester) async {
      venues.removeWhere((v) => v['id'] != 'p');
      final opened = <String>[];
      await tester.pumpWidget(home(opened));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(opened, ['p']);
      expect(find.text('איפה משחקים?'), findsNothing);
    });
  });

  group('organizing on the court page', () {
    final now = DateTime(2027, 1, 5, 9);
    final made = <(Object?, DateTime, int, int)>[];
    setUp(made.clear);
    Widget page({Object? fails, bool account = true}) => app(PlaceScreen(court: off, now: now, account: (_) async => account,
      room: (id) => Scaffold(body: Text('room $id')), live: (_) => const Stream.empty(),
      create: ({required court, required start, required minutes, required maxPlayers}) async {
        if (fails != null) throw fails;
        made.add((court['id'], start, minutes, maxPlayers));
        return (id: 'g1', code: '4821', token: 'tok');
      }));
    final button = find.widgetWithText(PrimaryButton, 'ארגן משחק');

    testWidgets('a day, an hour, the players, the button: the window with the code and links, then the match room', (tester) async {
      phone(tester);
      await tester.pumpWidget(page());
      await tester.tap(button); // no hour yet
      await tester.pumpAndSettle();
      expect(made, isEmpty);
      await tester.tap(find.text('7')); // Thursday
      await tester.pumpAndSettle();
      await tester.tap(find.text('20:00'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.remove_rounded));
      await tester.pumpAndSettle();
      expect(find.text('14 שחקנים'), findsOneWidget);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(made, [('off1', DateTime(2027, 1, 7, 20), 120, 14)]);
      for (final s in ['המשחק נוצר', 'לא הוזמן מול המגרש', '4821', 'שלח לחברים בוואטסאפ', 'שלח קישור', 'העתק קישור', 'הבנתי']) {
        expect(find.text(s), findsOneWidget, reason: s);
      }
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.textContaining('₪'), findsNothing);
      expect(find.textContaining('ההזמנה אושרה'), findsNothing);
      await tester.tap(find.text('הבנתי'));
      await tester.pumpAndSettle();
      expect(find.text('room g1'), findsOneWidget);
      expect(find.byType(PlaceScreen), findsNothing);
    });

    testWidgets('a game at these hours already: says which, and stays', (tester) async {
      phone(tester);
      await tester.pumpWidget(page(fails: const GameClash({'stadiumName': 'מגרש א', 'date': '5/1', 'time': '19:00 - 21:00'})));
      await tester.tap(find.text('20:00'));
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('כבר יש לך משחק בשעות האלה'), findsOneWidget);
      expect(find.textContaining('מגרש א'), findsOneWidget);
      await tester.tap(find.text('הבנתי'));
      await tester.pumpAndSettle();
      expect(find.byType(PlaceScreen), findsOneWidget);
    });

    testWidgets('a small phone: every word of the window fits', (tester) async {
      tester.view..physicalSize = const Size(320, 568)..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(app(Scaffold(body: BookingDoneDialog(title: 'המשחק נוצר', court: 'מגרש ציבורי', when: '20:00', bookingId: 'b',
        code: '4821', token: 't', summary: 's', live: const Stream.empty(), prompt: false))));
      await tester.pump();
      for (final s in ['שלח לחברים בוואטסאפ', 'שלח קישור', 'העתק קישור']) {
        final text = tester.renderObject<RenderParagraph>(find.text(s));
        expect(text.didExceedMaxLines, isFalse, reason: s);
        expect(text.size.width, greaterThanOrEqualTo(text.getMaxIntrinsicWidth(double.infinity) - 0.5), reason: s);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('a guest is asked to sign in first', (tester) async {
      phone(tester);
      await tester.pumpWidget(page(account: false));
      await tester.tap(find.text('20:00'));
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(made, isEmpty);
      expect(find.byType(PlaceScreen), findsOneWidget);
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
      expect(find.text('באיזו שעה?'), findsOneWidget);
      for (final s in ['שעות פנויות', 'פנוי', 'תפוס', 'המשחק שלך']) { expect(find.text(s), findsNothing); }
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
