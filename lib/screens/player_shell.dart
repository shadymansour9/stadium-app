import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../widgets/design/design.dart';
import '../services/auth_service.dart';
import '../services/catalog.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../services/push_service.dart';
import '../widgets/guest_gate.dart';
import 'booking_screen.dart';
import 'join_by_code_screen.dart';
import 'my_bookings_screen.dart';
import 'profile_screen.dart';
import 'schools_screen.dart';
import 'venue_selection_screen.dart';
import '../modules/venue_modules.dart';

/// The player's main screen: Home, My Bookings, School, Join a game, Profile tabs.
class PlayerShell extends StatefulWidget {
  final int initialTab;
  const PlayerShell({super.key, this.initialTab = 0});
  @override
  State<PlayerShell> createState() => _PlayerShellState();
}

class _PlayerShellState extends State<PlayerShell> {
  /// The shell on screen, so menus on pushed screens can switch its tab.
  static _PlayerShellState? current;

  late int _tab = widget.initialTab;
  // Bumped on every tab change so My Bookings / Profile reload fresh data.
  int _visit = 0;

  @override
  void initState() {
    super.initState();
    current = this;
    // The School tab shows only when a school has a group open.
    checkSchoolGroups().then((_) { if (mounted) setState(() {}); });
    // Apps ask once; the web asks only after a tap (banner / profile).
    syncPushToken(ask: !kIsWeb);
  }

  @override
  void dispose() {
    if (current == this) current = null;
    super.dispose();
  }

  void select(int tab) => setState(() { _tab = tab; _visit++; });

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Back on another tab returns to Home before leaving the app.
      canPop: _tab == 0,
      onPopInvokedWithResult: (didPop, _) { if (!didPop) select(0); },
      child: Scaffold(
        body: IndexedStack(index: _tab, children: [
          // Off Home, its hero video stops (TickerMode off).
          TickerMode(enabled: _tab == 0, child: const VenueSelectionScreen()),
          _tab != 1 ? const SizedBox.shrink()
            : isGuestUser ? GuestGate(title: tr('ההזמנות שלי', 'MY BOOKINGS'), message: tr('התחבר כדי לראות את ההזמנות שלך', 'Sign in to see your bookings'))
            : MyBookingsScreen(key: ValueKey('bookings$_visit')),
          _tab == 2 ? SchoolsScreen(key: ValueKey('school$_visit')) : const SizedBox.shrink(),
          _tab == 3 ? JoinByCodeScreen(key: ValueKey('join$_visit')) : const SizedBox.shrink(),
          _tab != 4 ? const SizedBox.shrink()
            : isGuestUser ? GuestGate(title: tr('פרופיל', 'PROFILE'), message: tr('התחבר כדי לראות ולערוך את הפרטים שלך', 'Sign in to see and edit your details'))
            : ProfileScreen(key: ValueKey('profile$_visit')),
        ]),
        bottomNavigationBar: AppBottomNav(
          current: _tab,
          onSelect: select,
          items: [
            AppNavItem(0, 'tab_home', Icons.home_outlined, tr('בית', 'Home')),
            AppNavItem(1, 'tab_bookings', Icons.calendar_month_outlined, tr('ההזמנות שלי', 'My bookings')),
            AppNavItem(3, 'tab_join', Icons.group_add_outlined, tr('הצטרף', 'Join')),
            if (anySchoolOpen()) AppNavItem(2, 'tab_school', Icons.school_outlined, tr('בית ספר', 'School')),
            AppNavItem(4, 'tab_profile', Icons.person_outline_rounded, tr('פרופיל', 'Profile')),
          ],
        ),
      ),
    );
  }
}

/// Opens a tab of the player's main screen from anywhere (a pushed screen
/// returns to it first); without one, as admins have, opens the page itself.
void openPlayerTab(BuildContext context, int tab) {
  final shell = _PlayerShellState.current;
  if (shell != null && shell.mounted) {
    Navigator.of(context).popUntil((r) => r.isFirst);
    shell.select(tab);
    return;
  }
  const pages = [VenueSelectionScreen(), MyBookingsScreen(), SchoolsScreen(), JoinByCodeScreen(), ProfileScreen()];
  navigateTo(context, pages[tab]);
}

/// Venue card -> straight to the times of its first court; the booking
/// screen switches between the venue's courts.
void openVenueBooking(BuildContext context, Map<String, dynamic> venue) {
  final ids = (venue['stadiumIds'] as List? ?? const []).cast<String>();
  final courts = [
    for (final id in ids) ...allStadiums.where((s) => s['id'] == id && courtIsReady(s)),
  ];
  if (courts.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr('אין כרגע מגרשים להזמנה במקום הזה', 'No courts to book here right now')),
    ));
    return;
  }
  navigateTo(context, BookingScreen(stadium: courts.first, courts: courts));
}
