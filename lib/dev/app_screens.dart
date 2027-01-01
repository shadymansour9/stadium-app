import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../modules/crm_screens.dart';
import '../modules/owner_licenses.dart';
import '../modules/store_admin.dart';
import '../modules/license.dart';
import '../modules/store_shop.dart';
import '../modules/venue_modules.dart';
import '../school/school_admin.dart';
import '../school/school_attendance.dart';
import '../school/school_coach.dart';
import '../school/school_parent.dart';
import '../school/school_registrations.dart';
import '../school/school_summary.dart';
import '../screens/access_code_screen.dart';
import '../screens/add_court_screen.dart';
import '../screens/admin_stadium_tab.dart';
import '../screens/app_contact_config_screen.dart';
import '../screens/booking_screen.dart';
import '../screens/booking_types_screen.dart';
import '../screens/contact_screen.dart';
import '../screens/court_admin_screen.dart';
import '../screens/court_admin_verify_screen.dart';
import '../screens/court_settings_screen.dart';
import '../screens/edit_profile_screen.dart';
import '../screens/login_screen.dart';
import '../screens/notifications_screen.dart';
import '../screens/place_screen.dart';
import '../screens/player_shell.dart';
import '../screens/register_screen.dart';
import '../screens/stadium_image_screen.dart';
import '../screens/super_admin_screen.dart';
import '../screens/venue_image_screen.dart';
import '../games/organize_game_screen.dart';
import '../home/match_room.dart';
import '../services/catalog.dart';
import '../services/lang.dart';

/// Debug builds only: opens any real screen straight away, for a look at it
/// with the emulator's data (see emulators.dart). #/design-preview/app/NAME
class AppScreenPreview extends StatelessWidget {
  final String name;
  const AppScreenPreview({super.key, required this.name});

  static Future<Map<String, dynamic>> _doc(String path) async =>
      (await FirebaseFirestore.instance.doc(path).get()).data() ?? {};

  Future<Widget> _screen() async {
    await loadCatalog();
    Map<String, dynamic> court() => stadiumById('arena_1')!;
    Map<String, dynamic> venue(String id) => venueById(id)!;
    return switch (name) {
      'home' => const PlayerShell(),
      'my-bookings' => const PlayerShell(initialTab: 1),
      'schools' => const PlayerShell(initialTab: 2),
      'join' => const PlayerShell(initialTab: 3),
      'profile' => const PlayerShell(initialTab: 4),
      'booking' => BookingScreen(stadium: court(), courts: [court(), stadiumById('arena_2')!]),
      'place' => PlaceScreen(court: stadiumById('carmel_1')!, courts: [stadiumById('carmel_1')!]),
      'organize' => const OrganizeGameScreen(),
      'room-own' => const MatchRoomScreen(bookingId: 'own1'),
      'room-own-past' => const MatchRoomScreen(bookingId: 'own0'),
      'room' => const MatchRoomScreen(bookingId: 'next'),
      'room-past' => const MatchRoomScreen(bookingId: 'past0'),
      'edit-profile' => EditProfileScreen(initial: await _doc('users/player')),
      'notifications' => const NotificationsScreen(),
      'contact' => const ContactScreen(),
      'login' => const LoginScreen(),
      'register' => const RegisterScreen(),
      'access-code' => const AccessCodeScreen(),
      'verify' => const CourtAdminVerifyScreen(),
      'store' => const StoreScreen(venueId: 'arena'),
      'my-orders' => const MyStoreOrdersScreen(),
      'school' => const SchoolVenueScreen(venueId: 'arena'),
      'school-group' => const SchoolGroupScreen(venueId: 'arena', groupId: 'g1', childId: 'k0'),
      'my-school' => const MySchoolScreen(),
      'child' => ChildEditScreen(id: 'k0', data: await _doc('children/k0')),
      'court-admin' => const CourtAdminScreen(stadiumIds: ['arena_1', 'arena_2']),
      'court-settings' => CourtSettingsScreen(court: court()),
      'court-edit' => CourtSettingsScreen(court: court(), canEditName: true),
      'court-tools' => Scaffold(body: SafeArea(child: AdminStadiumTab(stadiumName: '${court()['name']}', stadiumId: 'arena_1', price: 345))),
      'court-image' => StadiumImageScreen(stadiumId: 'arena_1', stadiumName: '${court()['name']}'),
      'venue-image' => VenueImageScreen(venueId: 'arena', venueName: '${venue('arena')['name']}'),
      'booking-types' => BookingTypesScreen(stadiumId: 'arena_1', stadiumName: '${court()['name']}'),
      'customer' => const CrmCustomerScreen(cardId: 'arena__player'),
      'store-admin' => ModulePage(module: kModStore, title: tr('חנות', 'Store'), venue: venue('arena'),
          builder: (_, readOnly) => StoreAdminHome(venueId: 'arena', readOnly: readOnly)),
      'product' => StoreProductEditScreen(venueId: 'arena', id: 's1', data: await _doc('store_products/s1')),
      'coaches' => const SchoolCoachesScreen(venueId: 'arena'),
      'coach-edit' => SchoolCoachEditScreen(venueId: 'arena', id: 'c1', data: await _doc('school_coaches/c1')),
      'plans' => const SchoolPlansScreen(venueId: 'arena'),
      'plan-edit' => SchoolPlanEditScreen(venueId: 'arena', id: 'p2', data: await _doc('school_plans/p2')),
      'groups' => const SchoolGroupsScreen(venueId: 'arena'),
      'group-edit' => SchoolGroupEditScreen(venueId: 'arena', id: 'g1', data: await _doc('school_groups/g1')),
      'registrations' => const SchoolRegistrationsScreen(venueId: 'arena'),
      'attendance-groups' => const SchoolAttendanceGroupsScreen(venueId: 'arena'),
      'attendance' => SchoolAttendanceScreen(venueId: 'arena', groupId: 'g1', group: await _doc('school_groups/g1')),
      'message' => const SchoolMessageScreen(venueId: 'arena'),
      'school-summary' => const SchoolSummaryScreen(venueId: 'arena'),
      'coach' => const CoachHomeScreen(),
      'owner' => const SuperAdminScreen(),
      'add-court' => const AddCourtScreen(adminsByCourt: {}),
      'license' => OwnerLicenseEditScreen(venue: venue('carmel'), paid: await _doc('venue_licenses/carmel')),
      'contact-config' => const AppContactConfigScreen(),
      _ => Scaffold(body: Center(child: Text('No screen "$name"'))),
    };
  }

  static final _loaded = <String, Future<Widget>>{};

  /// Main screens have no back button in the app, so none here either.
  static const _roots = {'home', 'my-bookings', 'schools', 'join', 'profile', 'court-admin', 'coach', 'owner'};
  static Widget _asRoot(Widget screen) =>
      Navigator(onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => screen));

  @override
  Widget build(BuildContext context) => FutureBuilder<Widget>(
    future: _loaded[name] ??= _screen(),
    builder: (ctx, snap) => snap.hasError
        ? Scaffold(body: Center(child: Text('${snap.error}')))
        : !snap.hasData ? const Scaffold(body: SizedBox.shrink())
        : _roots.contains(name) ? _asRoot(snap.data!) : snap.data!,
  );
}
