import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'license.dart';
import '../games/games_logic.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../models/enums.dart';
import '../services/catalog.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/design_widgets.dart';
import '../screens/contact_screen.dart';
import '../screens/admin_stadium_tab.dart';
import '../screens/school_admin_view.dart';
import '../games/community_courts.dart';
import '../school/school_admin.dart';
import '../school/school_coach.dart';
import 'owner_licenses.dart';
import 'store_admin.dart';

// ==================== VENUE ADMIN: PAID MODULES ====================
// "More" tab (Store, Kids school, Reports), the locked card a venue sees for
// a module it didn't buy, and the read-only banner when its plan is
// suspended or the trial is over.

ModuleAccess venueModule(Map<String, dynamic>? venue, String module) => moduleAccess(venue, module, DateTime.now());

/// "Available in the Pro plan — contact us" (never an error).
class LockedModuleCard extends StatelessWidget {
  final String module;
  const LockedModuleCard({super.key, required this.module});

  @override
  Widget build(BuildContext context) {
    final what = switch (module) {
      kModCrm => tr('כרטיס לכל לקוח: ביקורים, חובות, הערות ותגיות, וקבוצות כמו "קבועים" ו"נעלמו" עם הודעת וואטסאפ בקליק.',
          'A card per customer: visits, debts, notes and tags, and groups like "regulars" and "gone quiet" with a one-tap WhatsApp message.'),
      kModStore => tr('חנות למקום: חולצות, גופיות ועוד. השחקנים מזמינים באפליקציה ואוספים במגרש.',
          'A store for your venue: shirts, tank tops and more. Players order in the app and pick up at the venue.'),
      _ => tr('בית ספר לכדורגל: מאמנים, קבוצות לפי שנתון, הרשמה, נוכחות ותשלומים.',
          'A football school: coaches, groups by birth year, sign-up, attendance and payments.'),
    };
    return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.all(spaceLg),
      children: [
        Semantics(identifier: 'locked_module_$module', container: true, child: Container(
          padding: const EdgeInsets.all(spaceLg),
          decoration: BoxDecoration(
            color: accentAmber.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(radiusXl),
            border: Border.all(color: accentAmber.withValues(alpha: 0.4)),
          ),
          child: Column(children: [
            Stack(alignment: Alignment.bottomRight, children: [
              Icon(moduleIcon(module), color: accentAmber, size: 56),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(color: cardColor, shape: BoxShape.circle),
                child: Icon(Icons.lock_rounded, color: accentAmber, size: 18),
              ),
            ]),
            const SizedBox(height: spaceSm),
            Text(moduleLabel(module), textAlign: TextAlign.center,
              style: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900)),
            const SizedBox(height: 4),
            Text(tr('זמין בחבילת Pro', 'Available in the Pro plan'), textAlign: TextAlign.center,
              style: TextStyle(color: accentAmber, fontSize: 14, fontWeight: FontWeight.w800)),
            const SizedBox(height: spaceSm),
            Text(what, textAlign: TextAlign.center, style: TextStyle(color: textSecondary, fontSize: 13, height: 1.5)),
            const SizedBox(height: spaceMd),
            appPrimaryButton(
              label: tr('צרו קשר', 'Contact us'),
              icon: Icons.chat_rounded,
              identifier: 'locked_module_contact',
              onPressed: () => navigateTo(context, const ContactScreen()),
            ),
          ]),
        )),
      ],
    )));
  }
}

/// Shown above a module's screen when the plan is suspended or the trial is over.
Widget readOnlyBanner() => Container(
  width: double.infinity,
  margin: const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceMd, 0),
  padding: const EdgeInsets.all(spaceSm),
  decoration: BoxDecoration(
    color: colorWarning.withValues(alpha: 0.10),
    borderRadius: BorderRadius.circular(radiusMd),
    border: Border.all(color: colorWarning.withValues(alpha: 0.4)),
  ),
  child: Row(children: [
    Icon(Icons.visibility_outlined, color: colorWarning, size: 20),
    const SizedBox(width: spaceXs),
    Expanded(child: Text(tr('צפייה בלבד כרגע. הנתונים שמורים. לפרטים, צרו קשר.',
        'View only for now. Your data is kept. Contact us for details.'),
      style: TextStyle(color: textPrimary, fontSize: 13, height: 1.4))),
  ]),
);

/// A paid module's screen inside its own page: locked card, or the screen
/// (with the read-only banner when needed).
class ModulePage extends StatelessWidget {
  final String module;
  final String title;
  final Map<String, dynamic>? venue;
  final Widget Function(BuildContext context, bool readOnly) builder;
  const ModulePage({super.key, required this.module, required this.title, required this.venue, required this.builder});

  @override
  Widget build(BuildContext context) {
    final access = venueModule(venue, module);
    return Scaffold(
      backgroundColor: bgColor,
      appBar: schoolAppBar(title, 'module_page_$module'),
      body: access == ModuleAccess.off
          ? LockedModuleCard(module: module)
          : Column(children: [
              if (access == ModuleAccess.readOnly) readOnlyBanner(),
              Expanded(child: builder(context, access == ModuleAccess.readOnly)),
            ]),
    );
  }
}

/// The venue admin's "More" tab.
class VenueMoreView extends StatelessWidget {
  final Map<String, dynamic> court;
  final Map<String, dynamic>? venue;
  final VoidCallback onChanged;
  const VenueMoreView({super.key, required this.court, required this.venue, required this.onChanged});

  Widget _tile(BuildContext context, String id, String module, IconData icon, String title, String subtitle, VoidCallback onTap) {
    final access = module.isEmpty ? ModuleAccess.full : venueModule(venue, module);
    return Stack(children: [
      schoolMenuTile(context, id: id, icon: icon, title: title, subtitle: subtitle, onTap: onTap),
      if (access != ModuleAccess.full)
        PositionedDirectional(top: 10, end: 44, child: schoolTag(
          access == ModuleAccess.off ? tr('Pro', 'Pro') : tr('צפייה בלבד', 'View only'),
          access == ModuleAccess.off ? accentAmber : colorWarning)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final id = court['id'] as String;
    final name = (court['name'] as String?) ?? '';
    final price = (court['price'] as num?)?.round() ?? 0;
    return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: kAdminMaxWidth), child: ListView(
      padding: const EdgeInsets.all(spaceMd),
      children: [
        AdaptiveGrid(children: [
          // The store is the owner's to turn on; a venue without it doesn't see it.
          if (venueModule(venue, kModStore) != ModuleAccess.off)
            _tile(context, 'more_store', kModStore, Icons.storefront_rounded, tr('חנות', 'Store'),
              tr('חולצות, גופיות ועוד, השחקנים מזמינים ואוספים', 'Shirts, tank tops and more; players order and pick up'),
              () => navigateTo(context, ModulePage(module: kModStore, title: tr('חנות', 'Store'), venue: venue,
                builder: (ctx, readOnly) => StoreAdminHome(venueId: venue?['id'] as String? ?? '', readOnly: readOnly)))),
          if (venue != null)
            _tile(context, 'more_school', '', Icons.school_rounded, tr('בית ספר לילדים', 'Kids school'),
              tr('מאמנים, קבוצות, הרשמות ונוכחות', 'Coaches, groups, sign-ups and attendance'),
              () => navigateTo(context, StatefulBuilder(builder: (ctx, setPage) => Scaffold(
                backgroundColor: bgColor,
                appBar: schoolAppBar(tr('בית ספר', 'School'), 'more_school_screen'),
                body: venueById(venue!['id'] as String)?['hasTraining'] == true
                    ? SchoolAdminView(court: court, venue: venueById(venue!['id'] as String)!, onChanged: () { onChanged(); setPage(() {}); })
                    : SchoolOffView(venue: venueById(venue!['id'] as String)!, onChanged: () { onChanged(); setPage(() {}); }),
              )))),
          // A players' court the owner linked to this venue: its history.
          if (venue != null && kPlayerGamesOn)
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance.collection('community_venues')
                  .where('linkedVenueId', isEqualTo: venue!['id']).limit(1).snapshots(),
              builder: (ctx, snap) {
                final d = (snap.data?.docs.isNotEmpty ?? false) ? snap.data!.docs.first : null;
                if (d == null) return const SizedBox.shrink();
                return _tile(context, 'more_player_games', '', Icons.groups_2_outlined, tr('משחקים של שחקנים', "Players' games"),
                  tr('${d.data()['gamesCount'] ?? 0} משחקים ו-${d.data()['uniquePlayersCount'] ?? 0} שחקנים שונים במגרש שלך',
                      "${d.data()['gamesCount'] ?? 0} games and ${d.data()['uniquePlayersCount'] ?? 0} different players at your court"),
                  () => navigateTo(context, CommunityVenueScreen(venueId: d.id)));
              },
            ),
          _tile(context, 'more_reports', '', Icons.bar_chart_rounded, tr('דוחות', 'Reports'),
            tr('הכנסות והזמנות שעברו', 'Income and past bookings'),
            () => navigateTo(context, Scaffold(
              backgroundColor: bgColor,
              appBar: schoolAppBar(tr('דוחות', 'Reports'), 'more_reports_screen'),
              body: AdminStadiumTab(key: ValueKey('rep_$id'), stadiumName: name, stadiumId: id, price: price, limitedTools: true, mode: AdminTabMode.reports),
            ))),
        ]),
      ],
    )));
  }
}

/// The venue runs its kids school for parents (its admin turned it on; free).
bool schoolOpenAt(Map<String, dynamic> venue) => venue['hasTraining'] == true;

/// Some school has a group open for sign-up (checked by checkSchoolGroups):
/// without one there's nothing for parents yet, so no School tab.
bool schoolGroupsOpen = false;

Future<void> checkSchoolGroups() async {
  try {
    final snap = await FirebaseFirestore.instance.collection('school_groups').where('active', isEqualTo: true).limit(20).get();
    final open = {for (final g in snap.docs) g.data()['venueId']};
    schoolGroupsOpen = venues.any((v) => schoolOpenAt(v) && open.contains(v['id']));
  } catch (_) {/* keep the last answer */}
}

bool anySchoolOpen() => schoolGroupsOpen && venues.any(schoolOpenAt);

/// A coach has an active card at a venue (the school is free).
Future<bool> coachSchoolOpen(String email) async => (await myCoachCards(email)).isNotEmpty;
