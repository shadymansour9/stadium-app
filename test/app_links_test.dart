import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stadium_app/games/game_create.dart' show gameLink;
import 'package:stadium_app/games/games_logic.dart' show kPlayerGamesOn;
import 'package:stadium_app/screens/join_invite_screen.dart';
import 'package:stadium_app/services/app_links.dart';
import 'package:stadium_app/services/booking_logic.dart' show bookingJoinLink;
import 'package:stadium_app/services/contact_share.dart' show schoolSignupLink;
import 'package:stadium_app/services/navigation.dart';
import 'package:stadium_app/theme/app_theme.dart';

// STADIUM links: what each one opens, that every link the app shares is
// one the app opens (and the site files say so to iPhone and Android), and
// what happens when one arrives while the app starts, is open, or nobody is
// signed in.

AppLink parse(String s, {bool anyHost = false}) => parseAppLink(Uri.parse(s), anyHost: anyHost);

class OpenGame extends InviteBackend {
  @override String? get uid => 'me';
  @override bool get member => true;
  // Tomorrow, so the invite is always for a game still ahead (a fixed date
  // turns into "the game is over" once it has passed).
  static final _day = DateTime.now().add(const Duration(days: 1));
  @override Future<Map<String, dynamic>?> load(String id) async => {
    'id': id, 'stadiumName': 'מגרש 2', 'date': '${_day.day}/${_day.month}', 'time': '20:00 - 21:30', 'userId': 'o', 'userName': 'יוסי',
    'players': ['יוסי'], 'playerIds': ['o'], 'maxPlayers': 15,
  };
}

void forgetLinks() {
  rememberLink(AppLink.home);
  linksReady = false;
}

void main() {
  tearDown(forgetLinks);

  group('parseAppLink', () {
    test('each kind of link', () {
      expect(parse('https://stadium-d5b5f.web.app/?join=abc123'), const AppLink(LinkKind.join, 'abc123'));
      expect(parse('https://stadium-d5b5f.web.app/?court=court-7'), const AppLink(LinkKind.court, 'court-7'));
      expect(parse('https://stadium-d5b5f.web.app/?school=venue1'), const AppLink(LinkKind.school, 'venue1'));
      expect(parse('https://stadium-d5b5f.web.app/?game=123456'),
        kPlayerGamesOn ? const AppLink(LinkKind.game, '123456') : AppLink.home, reason: 'player games are paused');
    });

    test('the same link in the shapes it arrives in', () {
      for (final s in ['https://stadium-d5b5f.web.app?join=b1', 'https://stadium-d5b5f.web.app/index.html?join=b1',
          '/?join=b1', 'https://stadium-d5b5f.web.app/?join=b1&utm_source=whatsapp', 'https://stadium-d5b5f.web.app/?join=b1#/',
          'https://stadium-d5b5f.web.app/?join=%20b1%20']) {
        expect(parse(s), const AppLink(LinkKind.join, 'b1'), reason: s);
      }
    });

    test('anything else opens Home', () {
      for (final s in ['https://stadium-d5b5f.web.app/', 'https://stadium-d5b5f.web.app/privacy.html?join=b1',
          'https://stadium-d5b5f.web.app/?join=', 'https://stadium-d5b5f.web.app/?join=a%2Fb', 'https://stadium-d5b5f.web.app/?join=..',
          'https://stadium-d5b5f.web.app/?join=${'x' * 200}', 'https://stadium-d5b5f.web.app/?foo=1', 'https://evil.example/?join=b1']) {
        expect(parse(s), AppLink.home, reason: s);
      }
    });

    test('the website reads its own address, wherever it runs', () {
      expect(parse('http://localhost:8085/?join=b1', anyHost: true), const AppLink(LinkKind.join, 'b1'));
      expect(parse('https://stadium-d5b5f.firebaseapp.com/?court=c1', anyHost: true), const AppLink(LinkKind.court, 'c1'));
    });

    test('a join link wins over the others in the same address', () {
      expect(parse('https://stadium-d5b5f.web.app/?court=c1&join=b1'), const AppLink(LinkKind.join, 'b1'));
    });
  });

  test('every link the app shares opens the right screen', () {
    expect(parse(bookingJoinLink('AbC123xyz')), const AppLink(LinkKind.join, 'AbC123xyz'));
    expect(parse(bookingJoinLink('AbC123xyz', token: 'Abcdefghijklmnopqrstuv', focus: 'requests')),
      const AppLink(LinkKind.join, 'AbC123xyz', 'Abcdefghijklmnopqrstuv', 'requests'));
    expect(parse(courtBookingLink('court-7')), const AppLink(LinkKind.court, 'court-7'));
    expect(parse(schoolSignupLink('venue 1')), const AppLink(LinkKind.school, 'venue 1'));
    expect(parse(gameLink('123456')), kPlayerGamesOn ? const AppLink(LinkKind.game, '123456') : AppLink.home);
  });

  group('the site files and the apps agree', () {
    final kinds = ['join', 'court', 'school', 'game'];

    test('iPhone: apple-app-site-association names this app and only these links', () {
      final aasa = jsonDecode(File('web/.well-known/apple-app-site-association').readAsStringSync()) as Map;
      final details = (aasa['applinks']['details'] as List).single as Map;
      expect(details['appIDs'], ['SNMSJQM88L.com.regstadium.app']);
      final components = (details['components'] as List).cast<Map>();
      expect([for (final c in components) c['/']], everyElement('/'));
      expect([for (final c in components) (c['?'] as Map).keys.single], kinds);
      expect([for (final c in components) (c['?'] as Map).values.single], everyElement('?*'), reason: 'a value is required');
      final entitlements = File('ios/Runner/Runner.entitlements').readAsStringSync();
      expect(entitlements, contains('<string>applinks:$kLinkHost</string>'));
      expect(File('ios/Runner/Info.plist').readAsStringSync(), matches(RegExp(r'<key>FlutterDeepLinkingEnabled</key>\s*<false/>')),
        reason: 'links go through app_links, not a pushed route');
    });

    test('Android: assetlinks.json names this app, the manifest asks to verify the site', () {
      final links = jsonDecode(File('web/.well-known/assetlinks.json').readAsStringSync()) as List;
      final target = (links.single as Map)['target'] as Map;
      expect((links.single as Map)['relation'], ['delegate_permission/common.handle_all_urls']);
      expect(target['package_name'], 'com.regstadium.app');
      final keys = (target['sha256_cert_fingerprints'] as List).cast<String>();
      expect(keys.first, matches(RegExp(r'^([0-9A-F]{2}:){31}[0-9A-F]{2}$')), reason: 'the upload key');
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest, contains('android:autoVerify="true"'));
      expect(manifest, contains('android:scheme="https" android:host="$kLinkHost" android:path="/"'));
      expect(manifest, contains('android:name="flutter_deeplinking_enabled" android:value="false"'));
    });

    test('hosting sends the Apple file as JSON and keeps .well-known', () {
      final hosting = (jsonDecode(File('firebase.json').readAsStringSync()) as Map)['hosting'] as Map;
      final headers = (hosting['headers'] as List).cast<Map>();
      final aasa = headers.singleWhere((h) => h['source'] == '/.well-known/apple-app-site-association');
      expect(aasa['headers'], [{'key': 'Content-Type', 'value': 'application/json'}]);
      // The deploy leaves out dotfiles by name only: **/.* doesn't match the
      // files inside .well-known (checked with firebase-tools' own listing).
      expect(hosting['ignore'], isNot(contains('**/.well-known/**')));
    });
  });

  group('a link arrives', () {
    late bool signedIn;
    final realSignedIn = linkUserSignedIn;
    setUp(() {
      signedIn = true;
      linkUserSignedIn = () => signedIn;
      inviteBackend = OpenGame();
    });
    tearDown(() {
      linkUserSignedIn = realSignedIn;
      inviteBackend = const InviteBackend();
    });

    Future<void> app(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(navigatorKey: appNavigatorKey, theme: AppTheme.dark(),
        home: const Scaffold(body: Text('HOME'))));
      appNavigatorKey.currentState!.push(MaterialPageRoute(builder: (_) => const Scaffold(body: Text('SOMEWHERE'))));
      await tester.pumpAndSettle();
    }

    testWidgets('while the app starts: kept for the splash', (tester) async {
      await app(tester);
      openAppLink(Uri.parse('https://stadium-d5b5f.web.app/?join=b1'));
      await tester.pumpAndSettle();
      expect(pendingJoinBookingId, 'b1');
      expect(find.text('SOMEWHERE'), findsOneWidget);
    });

    testWidgets('nobody signed in: kept until they sign in', (tester) async {
      await app(tester);
      linksReady = true;
      signedIn = false;
      openAppLink(Uri.parse('https://stadium-d5b5f.web.app/?court=c1'));
      await tester.pumpAndSettle();
      expect(pendingCourtId, 'c1');
      expect(find.text('SOMEWHERE'), findsOneWidget);
    });

    testWidgets('signed in: back to Home and the invite on top', (tester) async {
      await app(tester);
      linksReady = true;
      openAppLink(Uri.parse('https://stadium-d5b5f.web.app/?join=b1'));
      await tester.pumpAndSettle();
      expect(find.text('הוזמנת למשחק של יוסי'), findsOneWidget);
      expect(pendingJoinBookingId, isNull);
      appNavigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);
    });

    testWidgets('signed in, a link the app does not know: Home', (tester) async {
      await app(tester);
      linksReady = true;
      openAppLink(Uri.parse('https://stadium-d5b5f.web.app/somewhere-else'));
      await tester.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);
      expect(find.text('SOMEWHERE'), findsNothing);
    });

    testWidgets('a newer link replaces one still waiting', (tester) async {
      await app(tester);
      openAppLink(Uri.parse('https://stadium-d5b5f.web.app/?court=c1'));
      openAppLink(Uri.parse('https://stadium-d5b5f.web.app/?join=b2'));
      expect(pendingCourtId, isNull);
      expect(pendingJoinBookingId, 'b2');
      // Signing in then opens it (login, register, Google, Apple and guest
      // all end with openPendingJoin).
      openPendingJoin(appNavigatorKey.currentState!);
      await tester.pumpAndSettle();
      expect(find.text('הוזמנת למשחק של יוסי'), findsOneWidget);
    });
  });
}
