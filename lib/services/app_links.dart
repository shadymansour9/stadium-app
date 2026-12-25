import 'dart:async';
import 'package:app_links/app_links.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/widgets.dart';
import '../games/games_logic.dart' show kPlayerGamesOn;
import '../games/open_games.dart' show joinTokenLooksRight;
import 'navigation.dart';

// ==================== STADIUM LINKS ====================
// Every link the app shares is the website's front page with one question:
// ?join=<booking id>, ?court=<court id>, ?school=<venue id>, ?game=<code>.
// A join link to someone new carries the game's secret too (&k=<token>):
// the server lets nobody in with the booking id alone. &focus=open or
// &focus=requests (the organizer's pushes) scrolls the match room there.
// With the app installed, iPhone (Universal Links) and Android (App Links)
// open it here instead of the website (see web/.well-known). The website
// reads the same address when it loads (main.dart).

/// The site the links point at.
const kLinkHost = 'stadium-d5b5f.web.app';

/// What a link asks to open.
enum LinkKind { join, school, court, game, home }

class AppLink {
  final LinkKind kind;
  final String id;
  /// A join link's secret (empty: none, or not one the server would know).
  final String token;
  /// Where the match room opens: 'open' (the organizer's switch), 'requests', or ''.
  final String focus;
  const AppLink(this.kind, [this.id = '', this.token = '', this.focus = '']);
  static const home = AppLink(LinkKind.home);
  @override
  bool operator ==(Object other) =>
      other is AppLink && other.kind == kind && other.id == id && other.token == token && other.focus == focus;
  @override
  int get hashCode => Object.hash(kind, id, token, focus);
  @override
  String toString() => 'AppLink(${kind.name}, $id${token.isEmpty ? '' : ', k'}${focus.isEmpty ? '' : ', $focus'})';
}

/// The match room's places a link can open at.
const kLinkFocuses = {'open', 'requests'};

/// A document id or a code from a link: no slashes (it would point
/// somewhere else in Firestore), not too long.
bool _goodId(String id) => id.isNotEmpty && id.length <= 128 && !id.contains('/') && id != '.' && id != '..';

/// What [uri] opens. Anything else (another page, another site, a missing or
/// broken id) opens Home. [anyHost]: the website, which may run on another
/// address (localhost, firebaseapp.com).
AppLink parseAppLink(Uri uri, {bool anyHost = false}) {
  if (!anyHost && uri.host.isNotEmpty && uri.host != kLinkHost) return AppLink.home;
  if (!const {'', '/', '/index.html'}.contains(uri.path)) return AppLink.home;
  final q = uri.queryParameters;
  for (final (key, kind) in const [('join', LinkKind.join), ('school', LinkKind.school), ('court', LinkKind.court), ('game', LinkKind.game)]) {
    final id = (q[key] ?? '').trim();
    if (id.isEmpty) continue;
    if (kind == LinkKind.game && !kPlayerGamesOn) return AppLink.home;
    if (!_goodId(id)) return AppLink.home;
    if (kind != LinkKind.join) return AppLink(kind, id);
    final token = (q['k'] ?? '').trim();
    final focus = (q['focus'] ?? '').trim();
    return AppLink(kind, id, joinTokenLooksRight(token) ? token : '', kLinkFocuses.contains(focus) ? focus : '');
  }
  return AppLink.home;
}

/// Keeps [link] until someone is signed in and Home is up (openPendingJoin).
/// A new link replaces any older one.
void rememberLink(AppLink link) {
  pendingJoinBookingId = link.kind == LinkKind.join ? link.id : null;
  pendingJoinToken = link.kind == LinkKind.join ? link.token : '';
  pendingJoinFocus = link.kind == LinkKind.join ? link.focus : '';
  pendingSchoolVenueId = link.kind == LinkKind.school ? link.id : null;
  pendingCourtId = link.kind == LinkKind.court ? link.id : null;
  pendingGameCode = link.kind == LinkKind.game ? link.id : null;
}

/// The app's navigator, for links that arrive while it's open.
final appNavigatorKey = GlobalKey<NavigatorState>();

/// Set once the splash has moved on (to Home or to sign-in): from then on a
/// link is opened as it arrives. Before that the splash opens it.
bool linksReady = false;

/// Someone is signed in (a guest too). Tests replace it.
@visibleForTesting
bool Function() linkUserSignedIn = () => FirebaseAuth.instance.currentUser != null;

/// A link tapped somewhere else. Signed in: back to Home and the link's
/// screen on top of it. Not signed in: the sign-in screen is showing, and
/// signing in continues to the link (openPendingJoin). Still starting: the
/// splash does it.
void openAppLink(Uri uri) {
  final link = parseAppLink(uri);
  rememberLink(link);
  final nav = appNavigatorKey.currentState;
  if (!linksReady || nav == null || !linkUserSignedIn()) return;
  nav.popUntil((r) => r.isFirst);
  openPendingJoin(nav);
}

StreamSubscription<Uri>? _links;

/// Phones: listens for links from the start, so the one that opened the app
/// isn't missed. The website reads its own address instead.
void listenForAppLinks() {
  if (kIsWeb || _links != null) return;
  try {
    _links = AppLinks().uriLinkStream.listen(openAppLink, onError: (_) {});
  } catch (_) {/* no links on this platform */}
}
