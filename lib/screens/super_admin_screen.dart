import 'package:flutter/material.dart';
import '../games/games_logic.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/booking_logic.dart';
import '../services/lang.dart';
import '../widgets/app_bars.dart';
import 'courts_admin_tab.dart';
import '../games/community_courts.dart';
import '../modules/owner_licenses.dart';

// ==================== SUPER ADMIN ====================
class SuperAdminScreen extends StatefulWidget {
  const SuperAdminScreen({super.key});
  @override State<SuperAdminScreen> createState() => _SuperAdminScreenState();
}

/// The owner's screen: open clubs and courts, pick their admins, turn the
/// kids school on. Bookings and reports belong to each court's admin.
class _SuperAdminScreenState extends State<SuperAdminScreen> {
  /// 'courts' (courts and admins) or 'plans' (paid modules per venue).
  String _tab = 'courts';

  @override
  void initState() {
    super.initState();
    fillBookingSlots();
  }

  Widget _tabChip(String id, IconData icon, String label) => Semantics(
    identifier: 'owner_tab_$id',
    button: true,
    selected: _tab == id,
    container: true,
    child: ChoiceChip(
      selected: _tab == id,
      onSelected: (_) => setState(() => _tab = id),
      avatar: Icon(icon, size: 18, color: _tab == id ? onAccent : accentGreen),
      label: Text(label),
      showCheckmark: false,
      selectedColor: accentGreen,
      backgroundColor: cardColor,
      labelStyle: TextStyle(color: _tab == id ? onAccent : textPrimary, fontWeight: FontWeight.w800),
      side: BorderSide(color: _tab == id ? accentGreen : borderColor),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: bgColor,
    appBar: AdminAppBar(
      title: Semantics(
        identifier: 'owner_courts_tab',
        container: true,
        child: Row(children: [
          Icon(Icons.shield_outlined, color: accentAmber, size: 20),
          const SizedBox(width: 8),
          Text(switch (_tab) {
            'plans' => tr('חבילות ומודולים', 'Plans & modules'),
            'community' => tr('מגרשים של שחקנים', "Players' courts"),
            _ => tr('מגרשים ומנהלים', 'Courts & admins'),
          },
            style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
        ]),
      ),
    ),
    body: Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: kAdminMaxWidth),
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceMd, 0),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            _tabChip('courts', Icons.stadium_outlined, tr('מגרשים ומנהלים', 'Courts & admins')),
            _tabChip('plans', Icons.workspace_premium_outlined, tr('חבילות ומודולים', 'Plans & modules')),
            if (kPlayerGamesOn) _tabChip('community', Icons.groups_2_outlined, tr('מגרשים של שחקנים', "Players' courts")),
          ]),
        ),
        Expanded(child: switch (_tab) {
          'plans' => const OwnerLicensesView(),
          'community' => const OwnerCommunityCourtsView(),
          _ => CourtsAdminTab(),
        }),
      ]),
    )),
  );
}
