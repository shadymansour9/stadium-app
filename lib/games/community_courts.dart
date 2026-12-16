import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'games_logic.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/auth_service.dart';
import '../services/catalog.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../services/roles.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/app_bars.dart';
import '../widgets/city_field.dart';
import '../widgets/court_info.dart';
import '../widgets/design_widgets.dart';
import '../screens/contact_screen.dart';
import '../screens/player_shell.dart';
import 'game_create.dart';
import 'game_page.dart';
import '../school/school_admin.dart';

// ==================== PLAYER GAMES: COURTS WITHOUT AN OWNER ====================
// community_venues: real courts that aren't registered in the app. The owner
// adds them ahead; players add more when organizing a game ("did you mean
// X?" first, so one court stays one court). Nothing here blocks bookings at
// registered courts. Names and addresses only: no logos or photos of the
// court, and every page says it isn't registered.

Stream<QuerySnapshot<Map<String, dynamic>>> _communityCourts() =>
    FirebaseFirestore.instance.collection('community_venues').snapshots();

List<Map<String, dynamic>> _liveCourts(QuerySnapshot<Map<String, dynamic>>? snap) => [
  for (final d in snap?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[])
    if (d.data()['mergedInto'] == null) {...d.data(), 'id': d.id},
]..sort((a, b) => ((a['name'] as String?) ?? '').compareTo((b['name'] as String?) ?? ''));

bool _courtMatches(Map<String, dynamic> c, String q) {
  final t = q.trim().toLowerCase();
  if (t.isEmpty) return true;
  return ((c['name'] as String?) ?? '').toLowerCase().contains(t)
      || ((c['city'] as String?) ?? '').toLowerCase().contains(t)
      || normalizeVenueName((c['name'] as String?) ?? '').contains(normalizeVenueName(t));
}

String courtSubtitle(Map<String, dynamic> c) =>
    [(c['city'] as String?) ?? '', (c['address'] as String?) ?? ''].where((s) => s.trim().isNotEmpty).join(' · ');

/// "Not registered in the app" tag every player-court page carries.
Widget notRegisteredTag() => schoolTag(tr('מגרש לא רשום באפליקציה', 'Not registered in the app'), textSecondary);

Widget _courtTile(BuildContext context, Map<String, dynamic> c, {required VoidCallback onTap, Widget? trailing}) => Semantics(
  identifier: 'community_court_${c['id']}',
  button: true,
  container: true,
  child: Material(
    color: cardColor,
    borderRadius: BorderRadius.circular(radiusLg),
    child: InkWell(
      borderRadius: BorderRadius.circular(radiusLg),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(spaceSm),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(radiusLg), border: Border.all(color: borderColor)),
        child: Row(children: [
          Icon(Icons.sports_soccer_rounded, color: accentGreen),
          const SizedBox(width: spaceSm),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text((c['name'] as String?) ?? '', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, fontSize: 15)),
            if (courtSubtitle(c).isNotEmpty) Text(courtSubtitle(c), style: TextStyle(color: textSecondary, fontSize: 12)),
          ])),
          if (trailing != null) trailing,
        ]),
      ),
    ),
  ),
);

/// A player picks the court for their game (or adds one). Pops the court
/// ({id, name, city, ...}).
class CommunityCourtPickerScreen extends StatefulWidget {
  const CommunityCourtPickerScreen({super.key});
  @override State<CommunityCourtPickerScreen> createState() => _CommunityCourtPickerScreenState();
}

class _CommunityCourtPickerScreenState extends State<CommunityCourtPickerScreen> {
  final _search = TextEditingController();
  final _courts = _communityCourts();

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool get _isOwner => isOwnerEmail(FirebaseAuth.instance.currentUser?.email);

  Future<void> _add(List<Map<String, dynamic>> all) async {
    if (!await requireAccount(context) || !mounted) return;
    if (_isOwner) {
      final court = await navigateTo<Map<String, dynamic>>(context, CommunityCourtEditScreen(existing: all, initialName: _search.text.trim()));
      if (court != null && mounted) Navigator.pop(context, court);
      return;
    }
    navigateTo(context, CourtRequestScreen(initialName: _search.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      appBar: schoolAppBar(tr('באיזה מגרש?', 'Which court?'), 'community_court_picker'),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _courts,
        builder: (context, snap) {
          if (snap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
          if (!snap.hasData) return appLoading();
          final all = _liveCourts(snap.data);
          final shown = all.where((c) => _courtMatches(c, _search.text)).toList();
          return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: ListView(
            padding: const EdgeInsets.all(spaceMd),
            children: [
              appTextField(controller: _search, label: tr('חפש לפי שם או עיר', 'Search by name or city'),
                icon: Icons.search_rounded, identifier: 'community_court_search'),
              const SizedBox(height: spaceSm),
              for (final c in shown)
                Padding(padding: const EdgeInsets.only(bottom: spaceXs), child: _courtTile(context, c,
                  onTap: () => Navigator.pop(context, c),
                  trailing: ((c['linkedVenueId'] as String?) ?? '').isNotEmpty ? schoolTag(tr('רשום באפליקציה', 'In the app'), accentGreen) : null)),
              if (shown.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: spaceLg),
                  child: Text(tr('לא מצאנו מגרש כזה.', "We couldn't find that court."), textAlign: TextAlign.center,
                    style: TextStyle(color: textSecondary)),
                ),
              const SizedBox(height: spaceSm),
              Semantics(identifier: 'community_court_add', button: true, container: true, child: OutlinedButton.icon(
                onPressed: () => _add(all),
                icon: Icon(Icons.add_location_alt_outlined, color: accentGreen),
                label: Text(_isOwner ? tr('הוסף מגרש', 'Add a court') : tr('המגרש לא ברשימה? בקש להוסיף אותו', 'Court not listed? Ask to add it'),
                  style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  side: BorderSide(color: accentGreen.withValues(alpha: 0.5)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                ),
              )),
            ],
          )));
        },
      ),
    );
  }
}

/// Add (or, for the owner / its creator, edit) a court without an owner.
/// Before adding: "did you mean X?" for courts nearby or with the same name.
class CommunityCourtEditScreen extends StatefulWidget {
  final List<Map<String, dynamic>> existing;
  final Map<String, dynamic>? court;
  final String initialName;
  /// Approving a player's request: its details, and the request to close.
  final Map<String, dynamic>? request;
  const CommunityCourtEditScreen({super.key, this.existing = const [], this.court, this.initialName = '', this.request});
  @override State<CommunityCourtEditScreen> createState() => _CommunityCourtEditScreenState();
}

class _CommunityCourtEditScreenState extends State<CommunityCourtEditScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name, _city, _address, _maps;
  bool _busy = false;

  bool get _isNew => widget.court == null;

  /// A request this court answers is marked approved (with the court).
  Future<void> _closeRequest(String courtId) async {
    final id = widget.request?['id'] as String?;
    if (id == null) return;
    await FirebaseFirestore.instance.collection('court_requests').doc(id)
        .update({'status': 'approved', 'courtId': courtId}).catchError((_) {});
  }

  @override
  void initState() {
    super.initState();
    final c = widget.court ?? widget.request ?? const {};
    _name = TextEditingController(text: (c['name'] as String?) ?? widget.initialName);
    _city = TextEditingController(text: (c['city'] as String?) ?? '');
    _address = TextEditingController(text: (c['address'] as String?) ?? '');
    _maps = TextEditingController(text: (c['mapsLink'] as String?) ?? '');
  }

  @override
  void dispose() {
    for (final x in [_name, _city, _address, _maps]) { x.dispose(); }
    super.dispose();
  }

  Future<Map<String, dynamic>?> _askDidYouMean(List<Map<String, dynamic>> matches) => showDialog<Map<String, dynamic>>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: cardColor,
      title: Text(tr('התכוונת לאחד מאלה?', 'Did you mean one of these?'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
      content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final m in matches.take(5))
          Padding(padding: const EdgeInsets.only(bottom: spaceXs), child: _courtTile(ctx, m, onTap: () => Navigator.pop(ctx, m))),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, const <String, dynamic>{'new': true}),
          child: Text(tr('לא, זה מגרש אחר', "No, it's a different court"), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900))),
      ],
    ),
  );

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final link = _maps.text.trim();
    final pos = link.isEmpty ? null : latLngFromMapsLink(link);
    if (_isNew) {
      final matches = didYouMean(widget.existing, name: _name.text, lat: pos?.lat, lng: pos?.lng);
      if (matches.isNotEmpty) {
        final pick = await _askDidYouMean(matches);
        if (pick == null || !mounted) return;
        if (pick['new'] != true) {
          await _closeRequest(pick['id'] as String);
          if (mounted) Navigator.pop(context, pick);
          return;
        }
      }
    }
    setState(() => _busy = true);
    final data = <String, dynamic>{
      'name': _name.text.trim(),
      'city': _city.text.trim(),
      'address': _address.text.trim(),
      'mapsLink': link,
      if (pos != null) ...{'lat': pos.lat, 'lng': pos.lng},
    };
    try {
      final col = FirebaseFirestore.instance.collection('community_venues');
      if (_isNew) {
        final ref = await col.add({
          ...data,
          'createdBy': FirebaseAuth.instance.currentUser!.uid,
          'claimed': false,
          'createdAt': FieldValue.serverTimestamp(),
        }).timeout(const Duration(seconds: 15));
        await _closeRequest(ref.id);
        if (mounted) Navigator.pop(context, {...data, 'id': ref.id});
      } else {
        await col.doc(widget.court!['id'] as String).update(data).timeout(const Duration(seconds: 15));
        if (mounted) Navigator.pop(context, {...widget.court!, ...data});
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      appBar: schoolAppBar(_isNew ? tr('מגרש חדש', 'New court') : tr('עריכת מגרש', 'Edit court'), 'community_court_edit'),
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: Form(
        key: _formKey,
        child: ListView(padding: const EdgeInsets.all(spaceMd), children: [
          appTextField(controller: _name, label: tr('שם המגרש', 'Court name'), icon: Icons.sports_soccer_rounded, identifier: 'community_court_name',
            validator: (v) {
              final t = (v ?? '').trim();
              return t.length < 2 || t.length > 80 ? tr('כתוב את שם המגרש', 'Enter the court name') : null;
            }),
          const SizedBox(height: spaceSm),
          CityField(controller: _city, label: tr('עיר', 'City'), english: !isHebrew, identifier: 'community_court_city'),
          const SizedBox(height: spaceSm),
          appTextField(controller: _address, label: tr('כתובת (לא חובה)', 'Address (optional)'), icon: Icons.place_outlined, identifier: 'community_court_address'),
          const SizedBox(height: spaceSm),
          appTextField(controller: _maps, label: tr('קישור מ-Google Maps או Waze (לא חובה)', 'Google Maps or Waze link (optional)'),
            icon: Icons.link_rounded, keyboardType: TextInputType.url, identifier: 'community_court_maps'),
          const SizedBox(height: 4),
          Text(tr('עם קישור, השחקנים מקבלים כפתור "נווט", ואנחנו יודעים לזהות שזה אותו מגרש.',
              'With a link players get a "Navigate" button, and we can tell it\'s the same court.'),
            style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: spaceLg),
          adminHint(tr('רק שם וכתובת. בלי לוגו ובלי תמונות של המגרש. המגרש יופיע כ"לא רשום באפליקציה".',
              'Name and address only, no logo or photos of the court. It shows as "not registered in the app".')),
          const SizedBox(height: spaceLg),
          appPrimaryButton(
            label: _busy ? tr('שומר...', 'Saving...') : tr('שמור', 'Save'),
            icon: _busy ? null : Icons.check_rounded,
            identifier: 'community_court_save',
            onPressed: _busy ? null : _save,
          ),
        ]),
      ))),
    );
  }
}

/// The owner's actions on a court: its page, edit, merge into another
/// court (games, counts and players move over on the server), link to a
/// registered venue (the court then shows as registered) or unlink.
Future<void> _ownerCourtActions(BuildContext context, Map<String, dynamic> c, List<Map<String, dynamic>> all) async {
  final ref = FirebaseFirestore.instance.collection('community_venues').doc(c['id'] as String);
  final linked = ((c['linkedVenueId'] as String?) ?? '').isNotEmpty;
  final action = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: cardColor,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
      ListTile(title: Text((c['name'] as String?) ?? '', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
        subtitle: Text(courtSubtitle(c), style: TextStyle(color: textSecondary))),
      ListTile(leading: Icon(Icons.visibility_outlined, color: accentGreen), title: Text(tr('דף המגרש', 'Court page'), style: TextStyle(color: textPrimary)),
        onTap: () => Navigator.pop(ctx, 'view')),
      ListTile(leading: Icon(Icons.edit_outlined, color: accentGreen), title: Text(tr('עריכה', 'Edit'), style: TextStyle(color: textPrimary)),
        onTap: () => Navigator.pop(ctx, 'edit')),
      ListTile(leading: Icon(Icons.merge_type_rounded, color: colorInfo),
        title: Text(tr('לאחד עם מגרש אחר (כפול)', 'Merge into another court (duplicate)'), style: TextStyle(color: textPrimary)),
        onTap: () => Navigator.pop(ctx, 'merge')),
      if (!linked)
        ListTile(leading: Icon(Icons.link_rounded, color: accentAmber),
          title: Text(tr('לקשר למקום רשום (בעל המגרש הצטרף)', 'Link to a registered venue (the owner joined)'), style: TextStyle(color: textPrimary)),
          onTap: () => Navigator.pop(ctx, 'link'))
      else
        ListTile(leading: Icon(Icons.link_off_rounded, color: colorError),
          title: Text(tr('לבטל קישור ל${c['linkedVenueName'] ?? ''}', 'Unlink from ${c['linkedVenueName'] ?? ''}'), style: TextStyle(color: textPrimary)),
          onTap: () => Navigator.pop(ctx, 'unlink')),
      const SizedBox(height: spaceSm),
    ])),
  );
  if (action == null || !context.mounted) return;
  try {
    switch (action) {
      case 'view':
        navigateTo(context, CommunityVenueScreen(venueId: c['id'] as String));
      case 'edit':
        navigateTo(context, CommunityCourtEditScreen(court: c, existing: all));
      case 'merge':
        final others = all.where((o) => o['id'] != c['id']).toList();
        final target = await _pickCourt(context, others, tr('לאחד את "${c['name']}" לתוך...', 'Merge "${c['name']}" into...'));
        if (target == null || !context.mounted) return;
        if (!await schoolConfirm(context, tr('לאחד?', 'Merge?'),
            tr('"${c['name']}" יאוחד לתוך "${target['name']}": המשחקים, המספרים והשחקנים יעברו אליו. אי אפשר לבטל.',
               '"${c['name']}" merges into "${target['name']}": games, counts and players move there. This cannot be undone.'),
            tr('אחד', 'Merge'))) {
          return;
        }
        await ref.update({'mergedInto': target['id']});
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('אוחד. המשחקים עוברים עכשיו.', 'Merged. Games are moving now.')), backgroundColor: accentGreen));
        }
      case 'link':
        final registered = venues.where((v) => (v['name'] as String?)?.isNotEmpty == true).toList();
        final v = await _pickCourt(context, registered, tr('לקשר את "${c['name']}" ל...', 'Link "${c['name']}" to...'));
        if (v == null) return;
        await ref.update({'claimed': true, 'linkedVenueId': v['id'], 'linkedVenueName': v['name'] ?? ''});
      case 'unlink':
        await ref.update({'claimed': false, 'linkedVenueId': FieldValue.delete(), 'linkedVenueName': FieldValue.delete()});
    }
  } catch (e) {
    if (context.mounted) showAppError(context, e);
  }
}

/// A searchable list to pick a court or a venue from.
Future<Map<String, dynamic>?> _pickCourt(BuildContext context, List<Map<String, dynamic>> items, String title) {
  final search = TextEditingController();
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    backgroundColor: cardColor,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
      final shown = items.where((i) => _courtMatches(i, search.text)).toList();
      return SafeArea(child: SizedBox(height: MediaQuery.of(ctx).size.height * 0.75, child: Padding(
        padding: const EdgeInsets.all(spaceMd),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: TextStyle(color: textPrimary, fontSize: 17, fontWeight: FontWeight.w900)),
          const SizedBox(height: spaceSm),
          TextField(
            controller: search,
            onChanged: (_) => setS(() {}),
            style: TextStyle(color: textPrimary),
            decoration: InputDecoration(prefixIcon: Icon(Icons.search_rounded, color: textSecondary), hintText: tr('חיפוש', 'Search'),
              hintStyle: TextStyle(color: textSecondary)),
          ),
          const SizedBox(height: spaceSm),
          Expanded(child: ListView(children: [
            for (final i in shown)
              ListTile(
                title: Text((i['name'] as String?) ?? '', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
                subtitle: courtSubtitle(i).isEmpty ? null : Text(courtSubtitle(i), style: TextStyle(color: textSecondary)),
                onTap: () => Navigator.pop(ctx, i),
              ),
          ])),
        ]),
      )));
    }),
  ).whenComplete(search.dispose);
}

/// The owner's "Players' courts" tab: add courts ahead, edit, merge
/// duplicates, link a court to a registered venue.
class OwnerCommunityCourtsView extends StatefulWidget {
  const OwnerCommunityCourtsView({super.key});
  @override State<OwnerCommunityCourtsView> createState() => _OwnerCommunityCourtsViewState();
}

class _OwnerCommunityCourtsViewState extends State<OwnerCommunityCourtsView> {
  final _search = TextEditingController();
  final _courts = _communityCourts();

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _courts,
      builder: (context, snap) {
        if (snap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
        if (!snap.hasData) return appLoading();
        final all = _liveCourts(snap.data);
        final shown = all.where((c) => _courtMatches(c, _search.text)).toList();
        return ListView(padding: const EdgeInsets.all(spaceMd), children: [
          adminHint(tr('מגרשים שלא רשומים באפליקציה, לשחקנים שמארגנים משחקים לבד. הוסף מראש את המגרשים שאתה מכיר; שחקנים יכולים להוסיף עוד. לחיצה על מגרש: דף, עריכה, איחוד כפולים, וקישור למקום רשום.',
              "Courts not registered in the app, for players who organize games themselves. Add the courts you know; players can add more. Tap a court: page, edit, merge duplicates, link to a registered venue.")),
          const SizedBox(height: spaceSm),
          Row(children: [
            Expanded(child: appTextField(controller: _search, label: tr('חיפוש', 'Search'), icon: Icons.search_rounded, identifier: 'owner_community_search')),
            const SizedBox(width: spaceSm),
            Semantics(identifier: 'owner_community_add', button: true, container: true, child: ElevatedButton.icon(
              onPressed: () => navigateTo(context, CommunityCourtEditScreen(existing: all)),
              icon: const Icon(Icons.add_rounded),
              label: Text(tr('מגרש', 'Court'), style: const TextStyle(fontWeight: FontWeight.w900)),
              style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: onAccent,
                padding: const EdgeInsets.symmetric(horizontal: spaceMd, vertical: 14)),
            )),
          ]),
          _CourtRequestsBox(all: all),
          const SizedBox(height: spaceSm),
          Text(tr('${all.length} מגרשים', '${all.length} courts'), style: TextStyle(color: textSecondary, fontWeight: FontWeight.w700)),
          const SizedBox(height: spaceXs),
          AdaptiveGrid(children: [
            for (final c in shown)
              _courtTile(context, c,
                onTap: () => _ownerCourtActions(context, c, all),
                trailing: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text('${(c['gamesCount'] as num?) ?? 0} ${tr('משחקים', 'games')}', style: TextStyle(color: textSecondary, fontSize: 12)),
                  if (((c['linkedVenueId'] as String?) ?? '').isNotEmpty)
                    schoolTag(tr('מקושר ל${c['linkedVenueName'] ?? ''}', 'Linked: ${c['linkedVenueName'] ?? ''}'), accentAmber),
                ])),
          ]),
          const SizedBox(height: spaceXl),
        ]);
      },
    );
  }
}

/// A court's public page: where it is, how busy it is (games this month,
/// players, games in all) and its open games. "Not registered in the app",
/// with "Court owner? Contact us" for the owner of the court.
class CommunityVenueScreen extends StatelessWidget {
  final String venueId;
  const CommunityVenueScreen({super.key, required this.venueId});

  @override
  Widget build(BuildContext context) {
    final db = FirebaseFirestore.instance;
    final now = DateTime.now();
    final monthStart = DateTime(now.year, now.month, 1);
    return Scaffold(
      backgroundColor: bgColor,
      appBar: PlayerAppBar(title: tr('מגרש', 'COURT')),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: db.collection('community_venues').doc(venueId).snapshots(),
        builder: (context, vSnap) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: db.collection('games').where('communityVenueId', isEqualTo: venueId)
              .where('startAt', isGreaterThanOrEqualTo: Timestamp.fromDate(monthStart)).snapshots(),
          builder: (context, gSnap) {
            final v = vSnap.data?.data();
            if (vSnap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
            if (v == null) return appLoading();
            final games = [for (final d in gSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) {...d.data(), 'id': d.id}];
            final thisMonth = games.where((g) => g['status'] != kGameCancelled && (ts(g['startAt']) ?? now).isBefore(now)).length;
            final open = games.where((g) => g['status'] == kGameOpen && (ts(g['startAt']) ?? now).isAfter(now)).toList()
              ..sort((a, b) => (ts(a['startAt']) ?? now).compareTo(ts(b['startAt']) ?? now));
            return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: ListView(
              padding: const EdgeInsets.all(spaceMd),
              children: [
                Row(children: [
                  Expanded(child: Text((v['name'] as String?) ?? '', style: TextStyle(color: textPrimary, fontSize: 22, fontWeight: FontWeight.w900))),
                  if (venueById((v['linkedVenueId'] as String?) ?? '') == null) notRegisteredTag(),
                ]),
                if (venueById((v['linkedVenueId'] as String?) ?? '') != null) ...[
                  const SizedBox(height: spaceSm),
                  appPrimaryButton(
                    label: tr('המגרש רשום באפליקציה: הזמן מגרש', 'This court is in the app: book it'),
                    icon: Icons.event_available_rounded,
                    identifier: 'community_court_book',
                    onPressed: () => openVenueBooking(context, venueById(v['linkedVenueId'] as String)!),
                  ),
                ],
                if (courtSubtitle(v).isNotEmpty) Text(courtSubtitle(v), style: TextStyle(color: textSecondary)),
                const SizedBox(height: spaceSm),
                navigateButtons(context, v),
                const SizedBox(height: spaceMd),
                AdaptiveGrid(children: [
                  adminStatTile('$thisMonth', tr('משחקים החודש', 'Games this month'), Icons.calendar_month_rounded, accentGreen),
                  adminStatTile('${(v['uniquePlayersCount'] as num?) ?? 0}', tr('שחקנים שונים', 'Different players'), Icons.groups_rounded, colorInfo),
                  adminStatTile('${(v['gamesCount'] as num?) ?? 0}', tr('משחקים בסך הכול', 'Games in all'), Icons.sports_soccer_rounded, accentTeal),
                ]),
                const SizedBox(height: spaceLg),
                choiceLabel(tr('משחקים פתוחים', 'Open games')),
                if (open.isEmpty)
                  Text(tr('אין כרגע משחקים פתוחים לכולם כאן.', 'No games open to everyone here right now.'), style: TextStyle(color: textSecondary))
                else
                  for (final g in open)
                    Padding(
                      padding: const EdgeInsets.only(bottom: spaceXs),
                      child: Material(
                        color: cardColor,
                        borderRadius: BorderRadius.circular(radiusLg),
                        child: ListTile(
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusLg), side: BorderSide(color: borderColor)),
                          leading: Icon(Icons.sports_soccer_rounded, color: accentGreen),
                          title: Text(gameWhenLabel(ts(g['startAt']) ?? now), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
                          subtitle: Text(tr('${g['confirmedCount'] ?? 0}/${g['maxPlayers'] ?? 0} בפנים · מארגן: ${g['organizerName'] ?? ''}',
                              '${g['confirmedCount'] ?? 0}/${g['maxPlayers'] ?? 0} in · organizer: ${g['organizerName'] ?? ''}'),
                            style: TextStyle(color: textSecondary, fontSize: 12)),
                          trailing: g['public'] == true
                              ? Icon(isHebrew ? Icons.chevron_left : Icons.chevron_right, color: textSecondary)
                              : schoolTag(tr('בקישור בלבד', 'Link only'), textSecondary),
                          onTap: g['public'] == true ? () => navigateTo(context, GameScreen(gameId: g['id'] as String)) : null,
                        ),
                      ),
                    ),
                const SizedBox(height: spaceLg),
                if (venueById((v['linkedVenueId'] as String?) ?? '') == null) ...[
                adminHint(tr('המגרש לא רשום באפליקציה. את המשחקים כאן מארגנים השחקנים עצמם.',
                    'This court is not registered in the app. Players organize the games here themselves.')),
                const SizedBox(height: spaceSm),
                Center(child: TextButton.icon(
                  onPressed: () => navigateTo(context, const ContactScreen()),
                  icon: Icon(Icons.storefront_outlined, color: accentGreen),
                  label: Text(tr('בעל המגרש? צרו קשר ונחבר אותו לאפליקציה', 'Own this court? Contact us to bring it into the app'),
                    style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
                )),
                ],
              ],
            )));
          },
        ),
      ),
    );
  }
}


/// A player asks the owner to add a court (name, city, maps link).
class CourtRequestScreen extends StatefulWidget {
  final String initialName;
  const CourtRequestScreen({super.key, this.initialName = ''});
  @override State<CourtRequestScreen> createState() => _CourtRequestScreenState();
}

class _CourtRequestScreenState extends State<CourtRequestScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name = TextEditingController(text: widget.initialName);
  final _city = TextEditingController();
  final _maps = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _city, _maps]) { c.dispose(); }
    super.dispose();
  }

  Future<void> _send() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      final user = FirebaseAuth.instance.currentUser!;
      final profile = (await FirebaseFirestore.instance.collection('users').doc(user.uid).get()).data() ?? const {};
      await FirebaseFirestore.instance.collection('court_requests').add({
        'name': _name.text.trim(),
        'city': _city.text.trim(),
        'address': '',
        'mapsLink': _maps.text.trim(),
        'requestedBy': user.uid,
        'requestedByName': (profile['name'] as String?) ?? user.displayName ?? '',
        'status': 'pending',
        'createdAt': FieldValue.serverTimestamp(),
      }).timeout(const Duration(seconds: 15));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('הבקשה נשלחה. נודיע לך כשהמגרש יתווסף.', "Request sent. We'll let you know when the court is added.")),
        backgroundColor: accentGreen));
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      appBar: schoolAppBar(tr('בקשה להוסיף מגרש', 'Ask to add a court'), 'court_request_screen'),
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: Form(
        key: _formKey,
        child: ListView(padding: const EdgeInsets.all(spaceMd), children: [
          adminHint(tr('את המגרשים מוסיפים אצלנו, כדי שהרשימה תישאר מסודרת. שלח את הפרטים ונוסיף אותו בהקדם.',
              'We add the courts ourselves so the list stays tidy. Send the details and we will add it soon.')),
          const SizedBox(height: spaceMd),
          appTextField(controller: _name, label: tr('שם המגרש', 'Court name'), icon: Icons.sports_soccer_rounded, identifier: 'court_request_name',
            validator: (v) {
              final t = (v ?? '').trim();
              return t.length < 2 || t.length > 80 ? tr('כתוב את שם המגרש', 'Enter the court name') : null;
            }),
          const SizedBox(height: spaceSm),
          CityField(controller: _city, label: tr('עיר', 'City'), english: !isHebrew, identifier: 'court_request_city'),
          const SizedBox(height: spaceSm),
          appTextField(controller: _maps, label: tr('קישור מ-Google Maps או Waze (עוזר לנו)', 'Google Maps or Waze link (helps us)'),
            icon: Icons.link_rounded, keyboardType: TextInputType.url, identifier: 'court_request_maps'),
          const SizedBox(height: spaceLg),
          appPrimaryButton(
            label: _busy ? tr('שולח...', 'Sending...') : tr('שלח בקשה', 'Send request'),
            icon: _busy ? null : Icons.send_rounded,
            identifier: 'court_request_send',
            onPressed: _busy ? null : _send,
          ),
        ]),
      ))),
    );
  }
}

/// The owner's pending court requests: approve (opens the court form with
/// the details, "did you mean X?" included) or decline.
class _CourtRequestsBox extends StatelessWidget {
  final List<Map<String, dynamic>> all;
  const _CourtRequestsBox({required this.all});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('court_requests').where('status', isEqualTo: 'pending').snapshots(),
      builder: (context, snap) {
        final reqs = snap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[];
        if (reqs.isEmpty) return const SizedBox.shrink();
        return Container(
          margin: const EdgeInsets.only(top: spaceSm),
          padding: const EdgeInsets.all(spaceSm),
          decoration: BoxDecoration(
            color: accentAmber.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(radiusMd),
            border: Border.all(color: accentAmber.withValues(alpha: 0.4)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(tr('בקשות להוספת מגרש (${reqs.length})', 'Court requests (${reqs.length})'),
              style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
            for (final r in reqs)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${r.data()['name'] ?? ''}', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
                subtitle: Text([
                  (r.data()['city'] as String?) ?? '',
                  if (((r.data()['requestedByName'] as String?) ?? '').isNotEmpty) tr('מ${r.data()['requestedByName']}', 'from ${r.data()['requestedByName']}'),
                  if (((r.data()['mapsLink'] as String?) ?? '').isNotEmpty) tr('יש קישור', 'has a link'),
                ].where((x) => x.isNotEmpty).join(' · '), style: TextStyle(color: textSecondary, fontSize: 12)),
                trailing: Wrap(spacing: 4, children: [
                  Semantics(identifier: 'court_request_approve_${r.id}', button: true, container: true, child: IconButton(
                    tooltip: tr('אשר', 'Approve'),
                    onPressed: () => navigateTo(context, CommunityCourtEditScreen(existing: all, request: {...r.data(), 'id': r.id})),
                    icon: Icon(Icons.check_circle_rounded, color: accentGreen),
                  )),
                  Semantics(identifier: 'court_request_decline_${r.id}', button: true, container: true, child: IconButton(
                    tooltip: tr('דחה', 'Decline'),
                    onPressed: () => r.reference.update({'status': 'declined'}).catchError((_) {}),
                    icon: Icon(Icons.cancel_rounded, color: colorError),
                  )),
                ]),
              ),
          ]),
        );
      },
    );
  }
}
