import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:image/image.dart' as img;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'firebase_options.dart';
import 'school/school_logic.dart';
import 'modules/license.dart';
import 'modules/crm_logic.dart';
import 'games/games_logic.dart';
import 'theme/colors.dart';
import 'theme/dimens.dart';
import 'theme/text_styles.dart';
import 'models/enums.dart';
import 'services/auth_service.dart';
import 'services/booking_logic.dart';
import 'services/catalog.dart';
import 'services/contact_share.dart';
import 'services/court_photos.dart';
import 'services/errors.dart';
import 'services/lang.dart';
import 'services/navigation.dart';
import 'services/push_service.dart';
import 'services/roles.dart';
import 'widgets/adaptive_grid.dart';
import 'widgets/admin_widgets.dart';
import 'widgets/app_bars.dart';
import 'widgets/booking_share_panel.dart';
import 'widgets/city_field.dart';
import 'widgets/court_info.dart';
import 'widgets/design_widgets.dart';
import 'widgets/next_game_card.dart';
import 'screens/contact_screen.dart';
import 'screens/player_shell.dart';
import 'screens/splash_screen.dart';
import 'screens/admin_stadium_tab.dart';
import 'screens/school_admin_view.dart';

part 'school/school_admin.dart';
part 'school/school_parent.dart';
part 'school/school_registrations.dart';
part 'school/school_attendance.dart';
part 'school/school_payments.dart';
part 'school/school_coach.dart';
part 'school/school_summary.dart';
part 'modules/owner_licenses.dart';
part 'modules/venue_modules.dart';
part 'modules/crm_screens.dart';
part 'modules/store_admin.dart';
part 'modules/store_shop.dart';
part 'games/community_courts.dart';
part 'games/game_create.dart';
part 'games/game_page.dart';
part 'home/home_hero.dart';
part 'home/price_split.dart';
part 'home/match_room.dart';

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
  if (kIsWeb) {
    pendingJoinBookingId = Uri.base.queryParameters['join'];
    pendingSchoolVenueId = Uri.base.queryParameters['school'];
    pendingCourtId = Uri.base.queryParameters['court'];
    pendingGameCode = kPlayerGamesOn ? Uri.base.queryParameters['game'] : null;
  }
  try {
    final prefs = await SharedPreferences.getInstance();
    isLightMode = prefs.getBool('lightMode') ?? false;
    seenWelcome = prefs.getBool('seenWelcome') ?? false;
  } catch (_) {/* keep the default look */}
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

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
    theme: appThemeData(),
    builder: (context, child) => Directionality(
      textDirection: isHebrew ? TextDirection.rtl : TextDirection.ltr,
      child: child!,
    ),
    home: const SplashScreen(),
  );
}
