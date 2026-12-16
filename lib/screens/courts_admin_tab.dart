import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/errors.dart';
import '../services/export_service.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../services/roles.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/app_bars.dart';
import '../widgets/design_widgets.dart';
import 'add_court_screen.dart';
import 'admin_stadium_tab.dart';
import 'app_contact_config_screen.dart';

class CourtsAdminTab extends StatefulWidget {
  const CourtsAdminTab({super.key});
  @override State<CourtsAdminTab> createState() => _CourtsAdminTabState();
}

class _CourtsAdminTabState extends State<CourtsAdminTab> {
  final _adminsCol = FirebaseFirestore.instance.collection('court_admins');
  final _courtsCol = FirebaseFirestore.instance.collection('stadiums');
  /// Bookings this month by court name; null while loading.
  Map<String, int>? _monthCount;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    await loadCatalog();
    if (mounted) setState(() {});
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: error ? colorError : accentGreen),
    );
  }

  Future<bool> _confirm(String title, String body, String action) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: cardColor,
      title: Text(title, style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
      content: Text(body, style: TextStyle(color: textSecondary)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
        Semantics(
          identifier: 'courts_confirm_button',
          container: true,
          child: TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action, style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold))),
        ),
      ],
    ));
    return ok == true;
  }

  Future<void> _addAdmin(Map<String, dynamic> court) async {
    final ctrl = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final email = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: cardColor,
      title: Text('${tr('אדמין ל', 'Admin for ')}${court['name']}', style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
      content: Form(key: formKey, child: appTextField(
        controller: ctrl,
        label: tr('מייל האדמין', 'Admin email'),
        icon: Icons.alternate_email,
        keyboardType: TextInputType.emailAddress,
        validator: validateAdminEmail,
      )),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
        Semantics(
          identifier: 'court_admin_save_button',
          container: true,
          child: TextButton(
            onPressed: () { if (formKey.currentState!.validate()) Navigator.pop(ctx, ctrl.text.trim().toLowerCase()); },
            child: Text(tr('שמור', 'Save'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold)),
          ),
        ),
      ],
    ));
    if (email == null) return;
    try {
      await _adminsCol.doc(email).set({'stadiumIds': FieldValue.arrayUnion([court['id']])}, SetOptions(merge: true));
      _toast(tr('$email נוסף כאדמין', '$email added as admin'));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  Future<void> _removeAdmin(String email, Map<String, dynamic> court) async {
    final ok = await _confirm(
      tr('להסיר אדמין?', 'Remove admin?'),
      tr('$email לא ינהל יותר את ${court['name']}', '$email will no longer manage ${court['name']}'),
      tr('הסר', 'Remove'),
    );
    if (!ok) return;
    try {
      await _adminsCol.doc(email).update({'stadiumIds': FieldValue.arrayRemove([court['id']])});
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  Future<void> _removeCourt(Map<String, dynamic> court, List<String> admins) async {
    final id = court['id'] as String;
    final name = court['name'] as String;
    try {
      // Availability is keyed by name, and older bookings may lack stadiumId.
      final snap = await FirebaseFirestore.instance.collection('bookings').where('stadiumName', isEqualTo: name).get();
      final now = DateTime.now();
      final upcoming = snap.docs.where((d) => bookingDateIsUpcoming(d.data()['date'] as String?, now)).length;
      if (upcoming > 0) {
        _toast(
          tr('אי אפשר להסיר את $name: יש $upcoming הזמנות עתידיות', 'Cannot remove $name: it has $upcoming upcoming bookings'),
          error: true,
        );
        return;
      }
      final ok = await _confirm(
        tr('להסיר את $name?', 'Remove $name?'),
        tr('המגרש ייעלם מהאפליקציה וגם האדמינים שלו יוסרו. ההיסטוריה נשמרת ואפשר להחזיר אותו.',
           'The court disappears from the app and its admins are removed. History is kept and it can be restored.'),
        tr('הסר', 'Remove'),
      );
      if (!ok) return;
      final batch = FirebaseFirestore.instance.batch();
      batch.set(_courtsCol.doc(id), {'active': false}, SetOptions(merge: true));
      for (final email in admins) {
        batch.update(_adminsCol.doc(email), {'stadiumIds': FieldValue.arrayRemove([id])});
      }
      await batch.commit();
      await _reload();
      _toast(tr('$name הוסר', '$name removed'));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  Future<void> _restoreCourt(Map<String, dynamic> court) async {
    try {
      await _courtsCol.doc(court['id'] as String).set({'active': true}, SetOptions(merge: true));
      await _reload();
      _toast(tr('${court['name']} הוחזר. הוסף לו אדמין.', '${court['name']} restored. Add an admin for it.'));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  /// Fixes a court's sport (courts opened before the form had a sport
  /// choice were saved as football). Players per booking goes back to the
  /// new sport's default.
  Future<void> _changeSport(Map<String, dynamic> court) async {
    final current = sportOf(court);
    final picked = await showDialog<String>(context: context, builder: (dctx) => SimpleDialog(
      backgroundColor: cardColor,
      title: Text(tr('סוג הספורט של ${court['name']}', 'Sport of ${court['name']}'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
      children: [
        for (final sp in const [kSportFootball, kSportPadel, kSportTennis])
          Semantics(identifier: 'court_sport_pick_$sp', container: true, button: true, child: SimpleDialogOption(
            onPressed: () => Navigator.pop(dctx, sp),
            child: Row(children: [
              Icon(sportIcon(sp), color: sp == current ? accentGreen : textSecondary),
              const SizedBox(width: 10),
              Expanded(child: Text(sportLabel(sp), style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: sp == current ? FontWeight.w900 : FontWeight.w600))),
              if (sp == current) Icon(Icons.check, color: accentGreen),
            ]),
          )),
      ],
    ));
    if (picked == null || picked == current) return;
    try {
      await _courtsCol.doc(court['id'] as String).set({'type': picked, 'maxPlayers': FieldValue.delete()}, SetOptions(merge: true));
      await _reload();
      _toast(tr('${court['name']} עכשיו ${sportLabel(picked)}', '${court['name']} is now ${sportLabel(picked)}'));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  Future<void> _setOpenBooking(Map<String, dynamic> court, bool on) async {
    try {
      await _courtsCol.doc(court['id'] as String).set({'openBooking': on}, SetOptions(merge: true));
      await _reload();
      _toast(on
          ? tr('${court['name']}: הזמנות לא חוסמות שעות', '${court['name']}: bookings don\u2019t block times')
          : tr('${court['name']}: הזמנה תופסת את השעה', '${court['name']}: a booking takes the time'));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  void _openSchedule(Map<String, dynamic> court) {
    navigateTo(context, Scaffold(
      backgroundColor: bgColor,
      appBar: AdminAppBar(title: Text(court['name'] as String, style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900))),
      body: AdminStadiumTab(
        stadiumName: court['name'] as String,
        stadiumId: court['id'] as String,
        price: (court['price'] as int?) ?? 0,
      ),
    ));
  }

  static String monthBookingsLabel(int n) => switch (n) {
        0 => tr('אין הזמנות החודש', 'No bookings this month'),
        1 => tr('הזמנה אחת החודש', '1 booking this month'),
        _ => tr('$n הזמנות החודש', '$n bookings this month'),
      };

  Widget _statusChip(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(radiusSm)),
    child: Text(text, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w800)),
  );

  Widget _courtCard(Map<String, dynamic> court, List<String> admins) {
    final id = court['id'] as String;
    final sport = sportOf(court);
    final details = [
      sportLabel(sport),
      if (court['pricePerHour'] != null) '₪${court['pricePerHour']}/${tr('שעה', 'h')}',
      if (court['openTime'] != null) '${court['openTime']}-${court['closeTime']}',
      if (court['slotMinutes'] != null) '${court['slotMinutes']} ${tr('דק׳', 'min')}',
    ].join(' • ');
    return Semantics(
      identifier: 'court_card_$id',
      container: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: spaceSm),
        padding: const EdgeInsets.all(spaceMd),
        decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusLg), border: Border.all(color: borderColor)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(sportIcon(sport), color: accentGreen, size: 20),
            const SizedBox(width: 8),
            Expanded(child: Text(court['name'] as String, style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, fontSize: 15))),
            Semantics(
              identifier: 'court_sport_$id',
              container: true,
              button: true,
              child: TextButton.icon(
                onPressed: () => _changeSport(court),
                icon: Icon(Icons.edit_outlined, size: 15, color: accentGreen),
                label: Text(tr('שנה ספורט', 'Change sport'), style: TextStyle(color: accentGreen, fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            ),
          ]),
          const SizedBox(height: 4),
          Text(details, style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: 6),
          Semantics(
            identifier: 'court_status_$id',
            container: true,
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              _statusChip(
                courtIsReady(court) ? tr('מחיר נקבע ✓', 'Price set ✓') : tr('המנהל עוד לא קבע מחיר', 'No price yet'),
                courtIsReady(court) ? accentGreen : colorWarning,
              ),
              if (_monthCount != null)
                _statusChip(monthBookingsLabel(_monthCount![court['name']] ?? 0), colorInfo),
            ]),
          ),
          const SizedBox(height: spaceXs),
          Semantics(
            identifier: 'court_open_booking_$id',
            container: true,
            child: Row(children: [
              Icon(Icons.lock_open_rounded, size: 18, color: courtOpenBooking(court) ? accentAmber : textSecondary),
              const SizedBox(width: 8),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('תקופת ניסיון: הזמנה לא חוסמת', 'Trial period: bookings don\u2019t block'),
                  style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800, fontSize: 13)),
                Text(tr('השעה נשארת פנויה לאחרים, וכמה קבוצות יכולות להזמין אותה', 'The time stays free for others; several groups can book it'),
                  style: TextStyle(color: textSecondary, fontSize: 11)),
              ])),
              Switch(
                value: courtOpenBooking(court),
                activeColor: accentAmber,
                onChanged: (v) => _setOpenBooking(court, v),
              ),
            ]),
          ),
          const SizedBox(height: spaceSm),
          Text(tr('אדמינים', 'Admins'), style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            if (admins.isEmpty)
              Text(tr('אין אדמין', 'No admin'), style: TextStyle(color: colorWarning, fontSize: 12, fontWeight: FontWeight.w700)),
            for (final email in admins)
              InputChip(
                label: Text(email, style: TextStyle(color: textPrimary, fontSize: 12)),
                backgroundColor: bgSecondary,
                side: BorderSide(color: borderColor),
                deleteIconColor: textSecondary,
                onDeleted: () => _removeAdmin(email, court),
              ),
            Semantics(
              identifier: 'court_add_admin_$id',
              container: true,
              button: true,
              child: TextButton.icon(
                onPressed: () => _addAdmin(court),
                icon: Icon(Icons.person_add_alt_1, size: 16, color: accentGreen),
                label: Text(tr('הוסף אדמין', 'Add admin'), style: TextStyle(color: accentGreen, fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            ),
          ]),
          const SizedBox(height: 4),
          Row(children: [
            Expanded(child: Semantics(
              identifier: 'court_schedule_$id',
              container: true,
              button: true,
              child: TextButton.icon(
                onPressed: () => _openSchedule(court),
                icon: Icon(Icons.calendar_month_outlined, size: 16, color: textSecondary),
                label: Text(tr('לוח זמנים', 'Schedule'), style: TextStyle(color: textSecondary, fontSize: 12)),
              ),
            )),
            Expanded(child: Semantics(
              identifier: 'court_remove_$id',
              container: true,
              button: true,
              child: TextButton.icon(
                onPressed: () => _removeCourt(court, admins),
                icon: const Icon(Icons.delete_outline, size: 16, color: Colors.red),
                label: Text(tr('הסר מגרש', 'Remove court'), style: const TextStyle(color: Colors.red, fontSize: 12)),
              ),
            )),
          ]),
        ]),
      ),
    );
  }

  /// Venue admins: an appointment lists courts (stadiumIds); the kids school
  /// works per venue, so the appointment also keeps the venues of those courts
  /// (venueIds) for the security rules. Fixed here, where appointments are
  /// made, whenever they differ.
  void _syncAdminVenues(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) {
    for (final d in docs) {
      final courts = List<String>.from((d.data()['stadiumIds'] as List?) ?? const []);
      final want = <String>{
        for (final id in courts)
          if ((stadiumById(id)?['venueId'] as String? ?? '').isNotEmpty) stadiumById(id)!['venueId'] as String,
      };
      final have = Set<String>.from((d.data()['venueIds'] as List?) ?? const []);
      if (want.length == have.length && want.containsAll(have)) continue;
      d.reference.set({'venueIds': want.toList()..sort()}, SetOptions(merge: true)).catchError((_) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _adminsCol.snapshots(),
      builder: (ctx, snap) {
        if (snap.hasError) {
          return appEmptyState(
            icon: Icons.lock_outline,
            title: tr('אין הרשאה לטעון אדמינים', 'Could not load admins'),
            subtitle: tr('ודא שהמייל שלך מאומת', 'Make sure your email is verified'),
          );
        }
        if (!snap.hasData) return appLoading();
        _syncAdminVenues(snap.data!.docs);
        final adminsByCourt = <String, List<String>>{};
        for (final d in snap.data!.docs) {
          for (final id in List<String>.from((d.data()['stadiumIds'] as List?) ?? const [])) {
            adminsByCourt.putIfAbsent(id, () => []).add(d.id);
          }
        }
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance.collection('bookings').snapshots(),
          builder: (ctx, bookSnap) {
        // Bookings this month per court name ("d/m" dates carry no year).
        final month = DateTime.now().month;
        final monthCount = <String, int>{};
        final allBookings = <Map<String, dynamic>>[];
        for (final d in bookSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) {
          final b = d.data();
          allBookings.add(b);
          final parts = ((b['date'] as String?) ?? '').split('/');
          if (parts.length >= 2 && int.tryParse(parts[1]) == month) {
            final n = (b['stadiumName'] as String?) ?? '';
            monthCount[n] = (monthCount[n] ?? 0) + 1;
          }
        }
        _monthCount = bookSnap.hasData ? monthCount : null;
        return ListView(padding: const EdgeInsets.all(spaceMd), children: [
          appPrimaryButton(
            label: tr('הוסף מגרש', 'Add Court'),
            icon: Icons.add_circle_outline,
            identifier: 'courts_add_button',
            onPressed: () async {
              await navigateTo(context, AddCourtScreen(adminsByCourt: adminsByCourt));
              await _reload();
            },
          ),
          const SizedBox(height: spaceMd),
          for (final v in venues) ...[
            Padding(
              padding: const EdgeInsets.only(top: spaceSm),
              child: Row(children: [
                Icon(Icons.storefront_outlined, color: accentGreen, size: 22),
                const SizedBox(width: 8),
                Flexible(child: Text(v['name'] as String,
                  style: TextStyle(color: textPrimary, fontSize: 18, fontWeight: FontWeight.w900))),
                const SizedBox(width: 8),
                Icon(Icons.place_outlined, color: textSecondary, size: 15),
                const SizedBox(width: 2),
                Text('${isHebrew ? v['region'] : v['regionEn'] ?? v['region']}',
                  style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
              ]),
            ),
            Semantics(
              identifier: 'venue_school_switch_${v['id']}',
              container: true,
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: v['hasTraining'] == true,
                activeColor: colorInfo,
                secondary: Icon(Icons.school_outlined, color: colorInfo),
                title: Text(tr('יש בית ספר לילדים', 'Has a kids school'),
                  style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w700)),
                subtitle: Text(tr('המקום יופיע בלשונית "בית ספר" ומנהל המגרש יוכל לפתוח קבוצות',
                    'Shows in the School tab; the court admin can open groups'),
                  style: TextStyle(color: textSecondary, fontSize: 11)),
                onChanged: (val) async {
                  try {
                    await FirebaseFirestore.instance.collection('venues').doc(v['id'] as String)
                        .set({'hasTraining': val}, SetOptions(merge: true));
                    await _reload();
                  } catch (e) {
                    if (mounted) showAppError(context, e);
                  }
                },
              ),
            ),
            const SizedBox(height: spaceXs),
            AdaptiveGrid(children: [
              for (final id in (v['stadiumIds'] as List).cast<String>())
                if (stadiumById(id) != null) _courtCard(stadiumById(id)!, adminsByCourt[id] ?? const []),
            ]),
            const SizedBox(height: spaceSm),
          ],
          if (hiddenCourts.isNotEmpty) ...[
            secTitle(tr('מגרשים שהוסרו', 'REMOVED COURTS')),
            const SizedBox(height: spaceXs),
            for (final c in hiddenCourts)
              Semantics(
                identifier: 'court_hidden_${c['id']}',
                container: true,
                child: Container(
                  margin: const EdgeInsets.only(bottom: spaceXs),
                  padding: const EdgeInsets.symmetric(horizontal: spaceMd, vertical: spaceXs),
                  decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusLg), border: Border.all(color: borderColor)),
                  child: Row(children: [
                    Expanded(child: Text('${c['name']}${c['venueName'] != null ? ' • ${c['venueName']}' : ''}', style: TextStyle(color: textSecondary, fontSize: 13))),
                    Semantics(
                      identifier: 'court_restore_${c['id']}',
                      container: true,
                      button: true,
                      child: TextButton(onPressed: () => _restoreCourt(c), child: Text(tr('החזר', 'Restore'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w700))),
                    ),
                  ]),
                ),
              ),
          ],
          const SizedBox(height: spaceLg),
          Divider(color: borderColor),
          Row(children: [
            Expanded(child: Semantics(
              identifier: 'owner_export_all',
              container: true,
              button: true,
              child: TextButton.icon(
                onPressed: allBookings.isEmpty ? null : () => exportToCSV(context, allBookings, 'all_bookings'),
                icon: Icon(Icons.download_outlined, size: 18, color: textSecondary),
                label: Text(tr('כל ההזמנות לאקסל', 'All bookings to Excel'), style: TextStyle(color: textSecondary, fontSize: 12)),
              ),
            )),
            Expanded(child: Semantics(
              identifier: 'owner_contact_info',
              container: true,
              button: true,
              child: TextButton.icon(
                onPressed: () => navigateTo(context, const AppContactConfigScreen()),
                icon: Icon(Icons.contact_support_outlined, size: 18, color: textSecondary),
                label: Text(tr('פרטי קשר של האפליקציה', 'App contact info'), style: TextStyle(color: textSecondary, fontSize: 12)),
              ),
            )),
          ]),
        ]);
          },
        );
      },
    );
  }
}
