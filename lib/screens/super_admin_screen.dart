import 'package:flutter/material.dart';
import '../games/games_logic.dart';
import '../services/booking_logic.dart';
import '../services/lang.dart';
import '../widgets/app_bars.dart';
import 'courts_admin_tab.dart';
import '../games/community_courts.dart';
import '../modules/owner_licenses.dart';
import '../games/owner_reports.dart';
import '../widgets/design/design.dart';

// ==================== SUPER ADMIN ====================
class SuperAdminScreen extends StatefulWidget {
  const SuperAdminScreen({super.key});
  @override State<SuperAdminScreen> createState() => _SuperAdminScreenState();
}

/// The owner's screen: open clubs and courts, pick their admins, turn the
/// kids school on, and players' reports on players. Bookings and booking
/// reports belong to each court's admin.
class _SuperAdminScreenState extends State<SuperAdminScreen> {
  /// 'courts' (courts and admins), 'plans' (paid modules per venue) or
  /// 'reports' (players' reports on players).
  String _tab = 'courts';

  @override
  void initState() {
    super.initState();
    fillBookingSlots();
  }

  Widget _tabChip(String id, IconData icon, String label) => AppChip(
    label: label,
    icon: icon,
    selected: _tab == id,
    onTap: () => setState(() => _tab = id),
    semanticsId: 'owner_tab_$id',
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AdminAppBar(title: Semantics(
      identifier: 'owner_courts_tab',
      container: true,
      child: Text(tr('ניהול האפליקציה', 'App owner')),
    )),
    body: Column(children: [
      PageColumn(
        child: SizedBox(height: AppSize.touch, child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.screen),
          children: [
            _tabChip('courts', Icons.stadium_outlined, tr('מגרשים ומנהלים', 'Courts and admins')),
            const SizedBox(width: AppSpace.s8),
            _tabChip('plans', Icons.workspace_premium_outlined, tr('חבילות ומודולים', 'Plans and modules')),
            const SizedBox(width: AppSpace.s8),
            _tabChip('reports', Icons.flag_outlined, tr('דיווחים', 'Reports')),
            if (kPlayerGamesOn) ...[
              const SizedBox(width: AppSpace.s8),
              _tabChip('community', Icons.groups_2_outlined, tr('מגרשים של שחקנים', "Players' courts")),
            ],
          ],
        )),
      ),
      Expanded(child: switch (_tab) {
        'plans' => const OwnerLicensesView(),
        'reports' => const OwnerReportsView(),
        'community' => const OwnerCommunityCourtsView(),
        _ => const CourtsAdminTab(),
      }),
    ]),
  );
}
