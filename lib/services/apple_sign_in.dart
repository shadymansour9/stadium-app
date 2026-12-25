import 'dart:convert';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:http/http.dart' as http;

/// "המשך עם Apple" is on the iPhone and iPad (the App Store requires it next
/// to Google, guideline 4.8), and on the web and Android through Apple's own
/// web page, so an account made on an iPhone, Hide My Email included, signs
/// in everywhere. Not on desktop builds: Firebase can't sign in to Apple there.
bool appleSignInOffered({required bool web, required TargetPlatform platform}) =>
    web || platform == TargetPlatform.iOS || platform == TargetPlatform.android;

/// Deleting an account also disconnects it from the person's Apple ID. On the
/// iPhone the Firebase plugin does it with Apple's authorization code. On the
/// web and Android the plugin can't (it isn't built there), so
/// [revokeAppleAccessToken] does it with Apple's access token instead.
bool appleRevokesWithCode({required bool web, required TargetPlatform platform}) =>
    !web && platform == TargetPlatform.iOS;

/// The request Firebase's own web and Android SDKs send for
/// revokeAccessToken: Firebase revokes Apple's access token with the
/// project's Apple key (Firebase console > Authentication > Apple). [idToken]
/// is the signed-in person's Firebase token, so it must run before the
/// account is deleted.
Future<void> revokeAppleAccessToken({
  required String accessToken,
  required String idToken,
  required String apiKey,
  http.Client? client,
}) async {
  final c = client ?? http.Client();
  try {
    final res = await c.post(
      Uri.https('identitytoolkit.googleapis.com', '/v2/accounts:revokeToken', {'key': apiKey}),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'providerId': 'apple.com',
        'tokenType': 'ACCESS_TOKEN',
        'token': accessToken,
        'idToken': idToken,
      }),
    );
    if (res.statusCode != 200) {
      throw http.ClientException('Apple revoke failed (${res.statusCode}): ${res.body}');
    }
  } finally {
    if (client == null) c.close();
  }
}
