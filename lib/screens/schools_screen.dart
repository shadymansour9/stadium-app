import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../services/auth_service.dart';
import '../services/catalog.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/app_bars.dart';
import '../modules/venue_modules.dart';
import '../school/school_parent.dart';
import '../widgets/design/design.dart';

/// The School tab: every venue's kids' school with a sign-up button, plus
/// the player's own registrations.
class SchoolsScreen extends StatelessWidget {
  const SchoolsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: PlayerAppBar(title: tr('בית ספר לילדים', 'Kids school')),
      // A school shows once it is on and has at least one open group.
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('school_groups').where('active', isEqualTo: true).snapshots(),
        builder: (context, snap) {
        final open = {for (final g in snap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) g.data()['venueId']};
        final schools = venues.where((v) => schoolOpenAt(v) && open.contains(v['id'])).toList();
        if (!snap.hasData && !snap.hasError) return const SkeletonList();
        return PageList(top: AppSpace.s8, children: [
          SectionHeader(title: tr('בחר בית ספר', 'Pick a school'), subtitle: tr('והירשם לקבוצת אימון', 'and join a training group')),
          const SizedBox(height: AppSpace.item),
          if (schools.isEmpty)
            EmptyState(icon: Icons.school_outlined, title: tr('אין כרגע בתי ספר להרשמה', 'No schools open for sign-up right now')),
          for (final v in schools)
            Padding(padding: const EdgeInsetsDirectional.only(bottom: AppSpace.item), child: _SchoolSignupCard(venue: v)),
          const SizedBox(height: AppSpace.s16),
          ButtonWidth(child: SecondaryButton(
            semanticsId: 'school_my_registrations',
            label: tr('הילדים והרישומים שלי', 'My kids and sign-ups'),
            icon: Icons.assignment_turned_in_outlined,
            onPressed: () async {
              if (!await requireAccount(context) || !context.mounted) return;
              navigateTo(context, const MySchoolScreen());
            },
          )),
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
    final c = context.colors;
    final t = context.text;
    final id = venue['id'] as String;
    final name = isHebrew ? (venue['name'] as String? ?? '') : (venue['nameEn'] as String? ?? venue['name'] as String? ?? '');
    return StadiumCard(
      semanticsId: 'school_signup_$id',
      onTap: () => navigateTo(context, SchoolVenueScreen(venueId: id)),
      child: Row(children: [
        Icon(Icons.school_outlined, color: c.textSecondary, size: 28),
        const SizedBox(width: AppSpace.s12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.h2),
          Text(tr('בית ספר וקבוצות אימון לילדים', 'Kids school and training groups'), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.label),
        ])),
        const SizedBox(width: AppSpace.s8),
        Text(tr('הרשמה', 'Sign up'), style: t.bodyStrong.copyWith(color: c.accentText)),
        const SizedBox(width: AppSpace.s4),
        Icon(Icons.arrow_forward_ios_rounded, size: 14, color: c.accentText),
      ]),
    );
  }
}
