part of '../main.dart';

// ==================== CRM: "My customers" (venue admin) ====================
// Filled in by the CRM steps.

class CrmHome extends StatelessWidget {
  final String venueId;
  final bool readOnly;
  const CrmHome({super.key, required this.venueId, this.readOnly = false});

  @override
  Widget build(BuildContext context) => appEmptyState(
    icon: Icons.people_alt_rounded,
    title: tr('הלקוחות שלי', 'My customers'),
    subtitle: tr('בקרוב', 'Coming soon'),
  );
}
