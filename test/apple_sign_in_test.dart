// Sign in with Apple on the web and Android too, so an account made on an
// iPhone (Hide My Email included) signs in everywhere, and deleting it
// disconnects it from Apple on every platform.
import 'dart:convert';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:stadium_app/services/apple_sign_in.dart';

void main() {
  group('where "המשך עם Apple" is offered', () {
    test('on the web, whatever the device', () {
      for (final p in TargetPlatform.values) {
        expect(appleSignInOffered(web: true, platform: p), isTrue, reason: p.name);
      }
    });

    test('in the iPhone and Android apps, not on desktop builds', () {
      expect(appleSignInOffered(web: false, platform: TargetPlatform.iOS), isTrue);
      expect(appleSignInOffered(web: false, platform: TargetPlatform.android), isTrue);
      for (final p in [TargetPlatform.windows, TargetPlatform.macOS, TargetPlatform.linux, TargetPlatform.fuchsia]) {
        expect(appleSignInOffered(web: false, platform: p), isFalse, reason: p.name);
      }
    });
  });

  group('how deleting an account disconnects it from Apple', () {
    test('the iPhone app uses the authorization code', () {
      expect(appleRevokesWithCode(web: false, platform: TargetPlatform.iOS), isTrue);
    });

    test('the web (also on an iPhone) and Android use the access token', () {
      expect(appleRevokesWithCode(web: true, platform: TargetPlatform.iOS), isFalse);
      expect(appleRevokesWithCode(web: true, platform: TargetPlatform.android), isFalse);
      expect(appleRevokesWithCode(web: false, platform: TargetPlatform.android), isFalse);
    });
  });

  group('revokeAppleAccessToken', () {
    test('sends the request Firebase\'s own SDKs send', () async {
      late http.Request sent;
      final client = MockClient((req) async {
        sent = req;
        return http.Response('{}', 200);
      });
      await revokeAppleAccessToken(accessToken: 'apple-token', idToken: 'firebase-id', apiKey: 'KEY', client: client);
      expect(sent.method, 'POST');
      expect(sent.url.toString(), 'https://identitytoolkit.googleapis.com/v2/accounts:revokeToken?key=KEY');
      expect(sent.headers['Content-Type'], startsWith('application/json'));
      expect(jsonDecode(sent.body), {
        'providerId': 'apple.com',
        'tokenType': 'ACCESS_TOKEN',
        'token': 'apple-token',
        'idToken': 'firebase-id',
      });
    });

    test('a refusal is an error, with Firebase\'s reason in it', () async {
      final client = MockClient((_) async => http.Response('{"error":{"message":"INVALID_ID_TOKEN"}}', 400));
      expect(
        revokeAppleAccessToken(accessToken: 'a', idToken: 'b', apiKey: 'KEY', client: client),
        throwsA(isA<http.ClientException>().having((e) => e.message, 'message', allOf(contains('400'), contains('INVALID_ID_TOKEN')))),
      );
    });
  });
}
