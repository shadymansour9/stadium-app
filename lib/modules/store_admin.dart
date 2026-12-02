part of '../main.dart';

// ==================== STORE: venue admin ====================
// Filled in by the store steps.

class StoreAdminHome extends StatelessWidget {
  final String venueId;
  final bool readOnly;
  const StoreAdminHome({super.key, required this.venueId, this.readOnly = false});

  @override
  Widget build(BuildContext context) => appEmptyState(
    icon: Icons.storefront_rounded,
    title: tr('חנות', 'Store'),
    subtitle: tr('בקרוב', 'Coming soon'),
  );
}
