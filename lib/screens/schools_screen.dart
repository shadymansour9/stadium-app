import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/auth_service.dart';
import '../services/catalog.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/app_bars.dart';
import '../widgets/design_widgets.dart';
import '../modules/venue_modules.dart';
import '../school/school_parent.dart';

/// The School tab: every venue's kids' school with a sign-up button, plus
/// the player's own registrations.
class SchoolsScreen extends StatelessWidget {
  const SchoolsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      appBar: PlayerAppBar(title: tr('בית ספר לילדים', 'KIDS SCHOOL')),
      // A school shows once it is on and has at least one open group.
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('school_groups').where('active', isEqualTo: true).snapshots(),
        builder: (context, snap) {
        final open = {for (final g in snap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) g.data()['venueId']};
        final schools = venues.where((v) => schoolOpenAt(v) && open.contains(v['id'])).toList();
        if (!snap.hasData && !snap.hasError) return appLoading();
        return ListView(padding: const EdgeInsets.all(spaceMd), children: [
        Text(tr('בחר בית ספר והירשם לקבוצת אימון', 'Pick a school and join a training group'),
          style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: spaceMd),
        if (schools.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: spaceXl),
            child: Column(children: [
              Icon(Icons.school_outlined, color: textSecondary, size: 56),
              const SizedBox(height: 12),
              Text(tr('אין כרגע בתי ספר להרשמה', 'No schools open for sign-up right now'),
                textAlign: TextAlign.center, style: TextStyle(color: textSecondary, fontSize: 15)),
            ]),
          ),
        for (final v in schools)
          Padding(padding: const EdgeInsets.only(bottom: spaceSm), child: _SchoolSignupCard(venue: v)),
        const SizedBox(height: spaceMd),
        Semantics(
          identifier: 'school_my_registrations',
          button: true,
          container: true,
          child: OutlinedButton.icon(
            onPressed: () async {
              if (!await requireAccount(context) || !context.mounted) return;
              navigateTo(context, const MySchoolScreen());
            },
            icon: Icon(Icons.assignment_turned_in_outlined, color: colorInfo, size: 18),
            label: Text(tr('הילדים והרישומים שלי', 'My kids & sign-ups'),
              style: TextStyle(color: colorInfo, fontWeight: FontWeight.w800, fontSize: 14)),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
              side: BorderSide(color: colorInfo.withValues(alpha: 0.5)),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
            ),
          ),
        ),
      ]);
        },
      ),
    );
  }
}

/// School-tab card that opens a venue's kids' school groups for sign-up.
/// Semantics identifier `school_signup_{venueId}` for E2E.
class _SchoolSignupCard extends StatelessWidget {
  final Map<String, dynamic> venue;
  const _SchoolSignupCard({required this.venue});

  @override
  Widget build(BuildContext context) {
    final id = venue['id'] as String;
    final name = isHebrew ? (venue['name'] as String? ?? '') : (venue['nameEn'] as String? ?? venue['name'] as String? ?? '');
    void open() => navigateTo(context, SchoolVenueScreen(venueId: id));
    return Semantics(
      identifier: 'school_signup_$id',
      container: true,
      child: Material(
        color: colorInfo.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(radiusXl),
        child: InkWell(
          onTap: open,
          borderRadius: BorderRadius.circular(radiusXl),
          child: Container(
            padding: const EdgeInsets.all(spaceSm),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radiusXl),
              border: Border.all(color: colorInfo.withValues(alpha: 0.35)),
            ),
            child: Row(children: [
              Container(
                width: 48, height: 48,
                decoration: BoxDecoration(color: colorInfo.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(radiusLg)),
                child: Icon(Icons.school_rounded, color: colorInfo, size: 26),
              ),
              const SizedBox(width: spaceSm),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: textPrimary, fontSize: 15, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 2),
                  Text(tr('בית ספר וקבוצות אימון לילדים', 'Kids school & training groups'), maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w600)),
                ]),
              ),
              const SizedBox(width: spaceXs),
              ElevatedButton(
                onPressed: open,
                style: ElevatedButton.styleFrom(
                  backgroundColor: colorInfo,
                  foregroundColor: Colors.white, iconColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                ),
                child: Text(tr('הרשמה', 'Sign up'), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
