import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../home/match_open.dart' show confirmAction;
import '../theme/colors.dart';
import '../services/booking_logic.dart';
import '../services/court_photos.dart';
import '../services/catalog.dart';
import '../services/errors.dart';
import '../services/export_service.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../services/roles.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/app_bars.dart';
import 'add_court_screen.dart';
import 'admin_stadium_tab.dart';
import 'app_contact_config_screen.dart';
import 'court_settings_screen.dart';
import '../widgets/design/design.dart';

/// What is still booked at a venue about to be hidden; empty when nothing is.
String hiddenVenueWarning(int games, int weekly) {
  if (games == 0 && weekly == 0) return '';
  final what = [
    if (games > 0) games == 1 ? tr('משחק עתידי אחד', '1 upcoming game') : tr('$games משחקים עתידיים', '$games upcoming games'),
    if (weekly > 0) weekly == 1 ? tr('שעה קבועה אחת', '1 weekly slot') : tr('$weekly שעות קבועות', '$weekly weekly slots'),
  ].join(tr(' ועוד ', ' and '));
  return tr('שים לב: יש כאן $what. הם יישארו, ומי שרשום אליהם ימשיך לראות אותם.',
      'Note: there is $what here. They stay, and the people in them still see them.');
}

class CourtsAdminTab extends StatefulWidget {
  const CourtsAdminTab({super.key});
  @override State<CourtsAdminTab> createState() => _CourtsAdminTabState();
}

class _CourtsAdminTabState extends State<CourtsAdminTab> {
  final _adminsCol = FirebaseFirestore.instance.collection('court_admins');
  final _courtsCol = FirebaseFirestore.instance.collection('stadiums');
  /// Bookings this month by court id; null while loading.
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
      SnackBar(content: Text(msg), backgroundColor: error ? colorError : null),
    );
  }

  Future<bool> _confirm(String title, String body, String action) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
        Semantics(
          identifier: 'courts_confirm_button',
          container: true,
          child: TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action, style: TextStyle(color: colorError))),
        ),
      ],
    ));
    return ok == true;
  }

  Future<void> _addAdmin(Map<String, dynamic> court) async {
    final ctrl = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final email = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: Text('${tr('אדמין ל', 'Admin for ')}${court['name']}'),
      content: Form(key: formKey, child: AppTextField(
        controller: ctrl,
        label: tr('מייל האדמין', 'Admin email'),
        prefixIcon: Icons.alternate_email_rounded,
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
            child: Text(tr('שמור', 'Save')),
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
      // By id, so a renamed court still finds its bookings. Very old
      // bookings have no stadiumId and only the name.
      final col = FirebaseFirestore.instance.collection('bookings');
      final snaps = await Future.wait([
        col.where('stadiumId', isEqualTo: id).get(),
        col.where('stadiumName', isEqualTo: name).get(),
      ]);
      Map<String, Map<String, dynamic>> byDoc(QuerySnapshot<Map<String, dynamic>> s) => {for (final d in s.docs) d.id: d.data()};
      final bookings = courtBookings(byDoc(snaps[0]), byDoc(snaps[1]));
      final now = DateTime.now();
      final upcoming = bookings.where((b) => bookingDateIsUpcoming(b['date'] as String?, now)).length;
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
    final picked = await showAppSheet<String>(context,
      title: tr('סוג הספורט של ${court['name']}', 'Sport of ${court['name']}'),
      builder: (sheet) => RowGroup(children: [
        for (final sp in const [kSportFootball, kSportPadel, kSportTennis])
          AppRow(
            semanticsId: 'court_sport_pick_$sp',
            icon: sportIcon(sp),
            title: sportLabel(sp),
            trailing: sp == current ? Icon(Icons.check_rounded, color: accentGreen) : const SizedBox.shrink(),
            onTap: () => Navigator.pop(sheet, sp),
          ),
      ]));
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

  /// Only the app's owner turns a venue on, once its owner agreed. Asked
  /// first: it opens (or closes) booking for everyone.
  Future<void> _setConnected(Map<String, dynamic> venue, bool on) async {
    final name = '${venue['name'] ?? ''}';
    final ok = await confirmAction(context, semanticsId: 'venue_connected_confirm', danger: !on,
      title: on ? tr('לחבר את $name?', 'Connect $name?') : tr('לנתק את $name?', 'Disconnect $name?'),
      text: on
          ? tr('רק אחרי שבעל המקום הסכים. השחקנים יראו מחירים ושעות פנויות ויוכלו להזמין.',
              'Only after the venue\'s owner agreed. Players will see prices and free times, and can book.')
          : tr('השחקנים לא יראו מחירים ולא יוכלו להזמין. הזמנות קיימות יישארו, עם הסימון "לא הוזמן מול המגרש".',
              'Players won\'t see prices or book. Existing bookings stay, marked "Not booked with the court".'),
      yes: on ? tr('חבר', 'Connect') : tr('נתק', 'Disconnect'));
    if (!ok || !mounted) return;
    try {
      await FirebaseFirestore.instance.collection('venues').doc(venue['id'] as String)
          .set({'connected': on}, SetOptions(merge: true));
      await _reload();
      _toast(on ? tr('$name מחובר', '$name is connected') : tr('$name לא מחובר', '$name is not connected'));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  /// Hides a venue from every player, or shows it again (venues/{id}.active).
  /// Nothing is deleted: courts, admins and bookings stay. Before hiding, says
  /// what is still booked there.
  Future<void> _setHidden(Map<String, dynamic> venue, bool hide, List<Map<String, dynamic>>? bookings) async {
    final name = '${venue['name'] ?? ''}';
    final ids = (venue['stadiumIds'] as List).cast<String>();
    try {
      var text = tr('השחקנים יראו את המקום שוב באפליקציה ובאתר.', 'Players will see the place again, in the app and on the website.');
      if (hide) {
        // Without the bookings we can't say what's there, so don't guess.
        if (bookings == null) {
          _toast(tr('ההזמנות עוד נטענות. נסה שוב בעוד רגע.', 'Bookings are still loading. Try again in a moment.'), error: true);
          return;
        }
        final now = DateTime.now();
        final idByName = courtIdsByName();
        final games = bookings.where((b) => ids.contains(isOwnGame(b) ? b['placeId'] : bookingCourtId(b, idByName))
            && bookingDateIsUpcoming(b['date'] as String?, now)).length;
        var weekly = 0;
        for (final id in ids) {
          final snap = await FirebaseFirestore.instance.collection('recurring_blocks').where('stadiumId', isEqualTo: id).get()
              .timeout(const Duration(seconds: 15));
          weekly += snap.docs.where((d) => (d.data()['active'] ?? true) == true && nextFixedDates(d.data(), count: 1).isNotEmpty).length;
        }
        text = [
          hiddenVenueWarning(games, weekly),
          tr('המקום ייעלם לכל השחקנים, באפליקציה ובאתר. שום דבר לא נמחק.',
              'The place disappears for every player, in the app and on the website. Nothing is deleted.'),
        ].where((s) => s.isNotEmpty).join('\n\n');
      }
      if (!mounted) return;
      final ok = await confirmAction(context, semanticsId: 'venue_hidden_confirm', danger: hide,
        title: hide ? tr('להסתיר את $name?', 'Hide $name?') : tr('להציג את $name?', 'Show $name?'),
        text: text, yes: hide ? tr('הסתר', 'Hide') : tr('הצג', 'Show'));
      if (!ok || !mounted) return;
      await FirebaseFirestore.instance.collection('venues').doc(venue['id'] as String)
          .set({'active': !hide}, SetOptions(merge: true));
      await _reload();
      _toast(hide ? tr('$name מוסתר', '$name is hidden') : tr('$name מוצג', '$name is shown'));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  Future<void> _setOwnPhotos(Map<String, dynamic> court, bool on) async {
    try {
      await _courtsCol.doc(court['id'] as String).set({'ownPhotos': on}, SetOptions(merge: true));
      await _reload();
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  void _openSchedule(Map<String, dynamic> court) {
    navigateTo(context, Scaffold(
      appBar: AdminAppBar(title: Text(court['name'] as String)),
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

  Widget _courtCard(Map<String, dynamic> court, List<String> admins) {
    final c = context.colors;
    final t = context.text;
    final id = court['id'] as String;
    final sport = sportOf(court);
    final ready = courtIsReady(court);
    final connected = courtConnected(court);
    final details = [
      sportLabel(sport),
      if (court['pricePerHour'] != null) tr('₪${court['pricePerHour']} לשעה', '₪${court['pricePerHour']} an hour'),
      if (court['openTime'] != null) '\u2066${court['openTime']}–${court['closeTime']}\u2069',
      if (court['slotMinutes'] != null) tr('${court['slotMinutes']}\u00A0דק׳', '${court['slotMinutes']}\u00A0min'),
    ].join(' · ');
    return StadiumCard(
      semanticsId: 'court_card_$id',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(court['name'] as String, style: t.h2),
            Text(details, style: t.label.tabular),
          ])),
          IconButton(
            tooltip: tr('פעולות', 'Actions'),
            icon: const Icon(Icons.more_vert_rounded, size: AppSize.icon),
            onPressed: () => _courtMenu(court, admins),
          ),
        ]),
        const SizedBox(height: AppSpace.s8),
        Semantics(
          identifier: 'court_status_$id',
          container: true,
          child: Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
            if (!connected) ...[
              StatusBadge(label: notConnectedTag, tone: StatusTone.neutral),
              // The place page is about finding the court.
              if (!courtHasLocation(court)) StatusBadge(label: tr('חסרה כתובת', 'No address'), tone: StatusTone.warning),
            ] else StatusBadge(
              label: ready ? tr('מחיר נקבע', 'Price set') : tr('המנהל עוד לא קבע מחיר', 'No price yet'),
              tone: ready ? StatusTone.accent : StatusTone.warning,
              icon: ready ? Icons.check_rounded : null,
            ),
            if (_monthCount != null)
              StatusBadge(label: monthBookingsLabel(_monthCount![id] ?? 0), tone: StatusTone.neutral),
          ]),
        ),
        const SizedBox(height: AppSpace.s12),
        const Divider(height: 1),
        const SizedBox(height: AppSpace.s12),
        if (!connected) Semantics(
          identifier: 'court_own_photos_$id',
          container: true,
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('התמונה שלי', 'My own photo'), style: t.bodyStrong),
              Text(courtThumb(court) == null ? tr('אין תמונה למגרש. השחקנים רואים ציור של מגרש', 'The court has no photo. Players see a drawn pitch')
                  : court['ownPhotos'] == true ? tr('השחקנים רואים את התמונה', 'Players see the photo')
                  : tr('כבוי: השחקנים רואים ציור של מגרש', 'Off: players see a drawn pitch'), style: t.label),
            ])),
            const SizedBox(width: AppSpace.s8),
            Switch(value: court['ownPhotos'] == true, onChanged: (v) => _setOwnPhotos(court, v)),
          ]),
        ) else Semantics(
          identifier: 'court_open_booking_$id',
          container: true,
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('תקופת ניסיון: הזמנה לא חוסמת', 'Trial period: bookings don\u2019t block'), style: t.bodyStrong),
              Text(tr('השעה נשארת פנויה לאחרים, וכמה קבוצות יכולות להזמין אותה', 'The time stays free for others; several groups can book it'),
                style: t.label),
            ])),
            const SizedBox(width: AppSpace.s8),
            Switch(value: courtOpenBooking(court), onChanged: (v) => _setOpenBooking(court, v)),
          ]),
        ),
        const SizedBox(height: AppSpace.s12),
        Text(tr('מנהלי המגרש', 'Court admins'), style: t.label),
        if (admins.isEmpty) Text(tr('עוד אין מנהל', 'No admin yet'),
          style: t.body.copyWith(color: connected ? c.warning : c.textSecondary)),
        for (final email in admins)
          Row(children: [
            Expanded(child: Text(email, style: t.body, textDirection: TextDirection.ltr, textAlign: isHebrew ? TextAlign.right : TextAlign.left,
              maxLines: 1, overflow: TextOverflow.ellipsis)),
            IconButton(
              tooltip: tr('הסר מנהל', 'Remove the admin'),
              icon: Icon(Icons.close_rounded, size: 18, color: c.textSecondary),
              onPressed: () => _removeAdmin(email, court),
            ),
          ]),
        const SizedBox(height: AppSpace.s8),
        Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
          CompactButton(semanticsId: 'court_schedule_$id', icon: Icons.calendar_month_outlined, label: tr('לוח זמנים', 'Schedule'),
            onPressed: () => _openSchedule(court)),
          CompactButton(semanticsId: 'court_add_admin_$id', icon: Icons.person_add_alt_1_outlined, label: tr('הוסף מנהל', 'Add an admin'),
            onPressed: () => _addAdmin(court)),
        ]),
      ]),
    );
  }

  /// The court's details screen, the same one its admin uses, plus the name.
  Future<void> _editCourt(Map<String, dynamic> court) async {
    await navigateTo(context, CourtSettingsScreen(court: court, canEditName: true));
    // Photos save on their own, so reload whether or not "Save" was pressed.
    await _reload();
  }

  /// The court's details, and what's done rarely: fix the sport, take the
  /// court off the app.
  Future<void> _courtMenu(Map<String, dynamic> court, List<String> admins) async {
    final id = court['id'] as String;
    final pick = await showAppSheet<String>(context, title: court['name'] as String, builder: (sheet) => RowGroup(children: [
      AppRow(semanticsId: 'court_edit_$id', icon: Icons.edit_outlined, title: tr('ערוך פרטי מגרש', 'Edit court details'),
        subtitle: tr('שם, מחיר, שעות, תמונות', 'Name, price, hours, photos'), onTap: () => Navigator.pop(sheet, 'edit')),
      AppRow(semanticsId: 'court_sport_$id', icon: sportIcon(sportOf(court)), title: tr('שנה ספורט', 'Change the sport'),
        subtitle: sportLabel(sportOf(court)), onTap: () => Navigator.pop(sheet, 'sport')),
      AppRow(semanticsId: 'court_remove_$id', icon: Icons.delete_outline_rounded, title: tr('הסר מגרש', 'Remove the court'),
        danger: true, onTap: () => Navigator.pop(sheet, 'remove')),
    ]));
    if (!mounted) return;
    if (pick == 'edit') await _editCourt(court);
    if (pick == 'sport') await _changeSport(court);
    if (pick == 'remove') await _removeCourt(court, admins);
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
          return EmptyState(
            icon: Icons.lock_outline_rounded,
            title: tr('אין הרשאה לטעון אדמינים', 'Could not load admins'),
            subtitle: tr('ודא שהמייל שלך מאומת', 'Make sure your email is verified'),
          );
        }
        if (!snap.hasData) return const SkeletonList();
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
        // Bookings this month per court id ("d/m" dates carry no year).
        final month = DateTime.now().month;
        final monthCount = <String, int>{};
        final allBookings = <Map<String, dynamic>>[];
        final everyGame = [for (final d in bookSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) d.data()];
        final idByName = courtIdsByName();
        for (final d in bookSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) {
          final b = d.data();
          // Players' own games aren't the venues' bookings: not counted, not exported.
          if (isOwnGame(b)) continue;
          allBookings.add(b);
          final parts = ((b['date'] as String?) ?? '').split('/');
          if (parts.length >= 2 && int.tryParse(parts[1]) == month) {
            final id = bookingCourtId(b, idByName);
            if (id != null) monthCount[id] = (monthCount[id] ?? 0) + 1;
          }
        }
        _monthCount = bookSnap.hasData ? monthCount : null;
        return PageList(maxWidth: AppSize.wide, top: AppSpace.s12, children: [
          ButtonWidth(child: PrimaryButton(
            label: tr('הוסף מגרש', 'Add a court'),
            icon: Icons.add_rounded,
            semanticsId: 'courts_add_button',
            onPressed: () async {
              await navigateTo(context, AddCourtScreen(adminsByCourt: adminsByCourt));
              await _reload();
            },
          )),
          // Hidden places stay here, at the end, so they can be shown again.
          for (final (v, isHidden) in [for (final v in venues) (v, false), for (final v in hiddenVenues) (v, true)]) ...[
            const SizedBox(height: AppSpace.section),
            SectionHeader(title: v['name'] as String, subtitle: '${isHebrew ? v['region'] : v['regionEn'] ?? v['region']}'),
            const SizedBox(height: AppSpace.item),
            RowGroup(children: [SwitchRow(
              semanticsId: 'venue_hidden_switch_${v['id']}',
              icon: Icons.visibility_off_outlined,
              value: isHidden,
              title: tr('מוסתר', 'Hidden'),
              subtitle: isHidden
                  ? tr('השחקנים לא רואים את המקום', "Players don't see the place")
                  : tr('כבוי: השחקנים רואים את המקום', 'Off: players see the place'),
              onChanged: (val) => _setHidden(v, val, bookSnap.hasData ? everyGame : null),
            // The public court has no owner who could agree, and no school.
            ), if (!everyCityVenue(v)) ...[SwitchRow(
              semanticsId: 'venue_connected_switch_${v['id']}',
              icon: Icons.handshake_outlined,
              value: venueConnected(v),
              title: tr('מחובר ל-STADIUM', 'Connected to STADIUM'),
              subtitle: venueConnected(v)
                  ? tr('השחקנים רואים מחירים ושעות ומזמינים באפליקציה', 'Players see prices and times, and book in the app')
                  : tr('השחקנים מארגנים שם משחק משלהם. אין מחירים ואין הזמנות', 'Players organize their own games there. No prices, no booking'),
              onChanged: (val) => _setConnected(v, val),
            ), SwitchRow(
              semanticsId: 'venue_school_switch_${v['id']}',
              icon: Icons.school_outlined,
              value: v['hasTraining'] == true,
              title: tr('יש בית ספר לילדים', 'Has a kids school'),
              subtitle: venueConnected(v)
                  ? tr('המקום יופיע בלשונית "בית ספר" ומנהל המגרש יוכל לפתוח קבוצות',
                      'Shows in the School tab; the court admin can open groups')
                  : tr('יופיע להורים רק כשהמקום מחובר', 'Parents see it only once the place is connected'),
              onChanged: (val) async {
                try {
                  await FirebaseFirestore.instance.collection('venues').doc(v['id'] as String)
                      .set({'hasTraining': val}, SetOptions(merge: true));
                  await _reload();
                } catch (e) {
                  if (mounted) showAppError(context, e);
                }
              },
            )]]),
            const SizedBox(height: AppSpace.item),
            AdaptiveGrid(children: [
              for (final id in (v['stadiumIds'] as List).cast<String>())
                if (stadiumById(id) != null) _courtCard(stadiumById(id)!, adminsByCourt[id] ?? const []),
            ]),
          ],
          if (hiddenCourts.isNotEmpty) ...[
            const SizedBox(height: AppSpace.section),
            SectionHeader(title: tr('מגרשים שהוסרו', 'Removed courts')),
            const SizedBox(height: AppSpace.item),
            RowGroup(children: [
              for (final c in hiddenCourts) AppRow(
                semanticsId: 'court_hidden_${c['id']}',
                title: c['name'] as String,
                subtitle: c['venueName'] as String?,
                trailing: GhostButton(semanticsId: 'court_restore_${c['id']}', label: tr('החזר', 'Restore'), onPressed: () => _restoreCourt(c)),
              ),
            ]),
          ],
          const SizedBox(height: AppSpace.section),
          RowGroup(children: [
            AppRow(
              semanticsId: 'owner_export_all',
              icon: Icons.download_outlined,
              title: tr('כל ההזמנות לאקסל', 'All bookings to Excel'),
              onTap: allBookings.isEmpty ? null : () => exportToCSV(context, allBookings, 'all_bookings'),
            ),
            AppRow(
              semanticsId: 'owner_contact_info',
              icon: Icons.contact_support_outlined,
              title: tr('פרטי קשר של האפליקציה', 'App contact info'),
              onTap: () => navigateTo(context, const AppContactConfigScreen()),
            ),
          ]),
        ]);
          },
        );
      },
    );
  }
}
