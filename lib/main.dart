import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dev/emulators.dart';
import 'firebase_options.dart';
import 'theme/app_theme.dart';
import 'theme/colors.dart';
import 'screens/design_preview_screen.dart';
import 'services/app_links.dart';
import 'services/lang.dart';
import 'services/navigation.dart';
import 'services/push_service.dart';
import 'services/roles.dart';
import 'screens/splash_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Forces the semantics (accessibility) DOM tree to render on web at
  // startup instead of waiting for a screen reader to be detected. This
  // is what lets Playwright find elements by role/label/identifier
  // instead of only seeing a CanvasKit <canvas>. Gated behind ?e2e=1:
  // building that DOM tree on every frame has a real performance cost,
  // which real users do not need to pay — only E2E test runs opt in by
  // loading the app with that query param.
  if (kIsWeb && Uri.base.queryParameters['e2e'] == '1') {
    SemanticsBinding.instance.ensureSemantics();
  }
  // A shared link (?join= / ?court= / ?school= / ?game=): the website reads
  // its own address; the phone apps hear it from iOS / Android, from the
  // start so the link that opened the app isn't missed (app_links.dart).
  if (kIsWeb) {
    rememberLink(parseAppLink(Uri.base, anyHost: true));
  } else {
    listenForAppLinks();
  }
  try {
    final prefs = await SharedPreferences.getInstance();
    isLightMode = prefs.getBool('lightMode') ?? false;
    // Debug builds: a design preview ending in /en opens in English.
    if (kDebugMode && Uri.base.fragment.startsWith('/design-preview') && Uri.base.fragment.endsWith('/en')) isHebrew = false;
    seenWelcome = prefs.getBool('seenWelcome') ?? false;
  } catch (_) {/* keep the default look */}
  await Firebase.initializeApp(options: kUseEmulators
    ? emulatorOptions(DefaultFirebaseOptions.currentPlatform) : DefaultFirebaseOptions.currentPlatform);

  // Offline persistence — must be set before any Firestore call.
  // Reads are served from local cache when offline, and writes are queued
  // until connectivity is restored. CACHE_SIZE_UNLIMITED keeps everything
  // we've ever read on disk for instant subsequent loads.
  // Not on the web: IndexedDB on iPhone Safari made reads hang for a long
  // time (court photos are large docs); the web reads straight from the server.
  FirebaseFirestore.instance.settings = const Settings(
    persistenceEnabled: !kIsWeb,
    cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
  );

  if (kUseEmulators) await connectEmulators(ownerEmail: kOwnerEmail);

  // Push notifications: tokens are saved once someone signed in (see
  // syncPushToken); here only notifications arriving while the app is open.
  listenForegroundPush();
  runApp(const StadiumApp());
}

class StadiumApp extends StatefulWidget {
  const StadiumApp({super.key});
  static _StadiumAppState? of(BuildContext context) => context.findAncestorStateOfType<_StadiumAppState>();
  @override State<StadiumApp> createState() => _StadiumAppState();
}
class _StadiumAppState extends State<StadiumApp> {
  void toggleLanguage() => setState(() => isHebrew = !isHebrew);
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'STADIUM', debugShowCheckedModeBanner: false,
    scaffoldMessengerKey: appMessengerKey,
    navigatorKey: appNavigatorKey,
    theme: AppTheme.light(),
    darkTheme: AppTheme.dark(),
    themeMode: isLightMode ? ThemeMode.light : ThemeMode.dark,
    // Debug builds only: #/design-preview (and its screen fixtures, such as
    // #/design-preview/home-yes) opens straight away (the splash would
    // navigate away from it).
    // Every other route name (the app pushes widgets, not names) is the splash.
    onGenerateInitialRoutes: (name) => [
      MaterialPageRoute<void>(builder: (_) =>
        kDebugMode && name.startsWith('/design-preview') ? designPreviewFor(name) : const SplashScreen()),
    ],
    onGenerateRoute: (r) => MaterialPageRoute<void>(builder: (_) =>
      kDebugMode && (r.name ?? '').startsWith('/design-preview') ? designPreviewFor(r.name!) : const SplashScreen()),
    builder: (context, child) => Directionality(
      textDirection: isHebrew ? TextDirection.rtl : TextDirection.ltr,
      // Android's back / home / recents bar follows the theme everywhere.
      child: AppTheme.withNavBar(context,
        Theme(data: AppTheme.forWidth(Theme.of(context), MediaQuery.sizeOf(context).width), child: child!)),
    ),
  );
}
