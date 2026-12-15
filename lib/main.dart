import 'dart:async';
import 'dart:convert' show base64Decode, base64Encode;
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:image/image.dart' as img;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'firebase_options.dart';
import 'israel_cities.dart';
import 'excel_report.dart';
import 'school/school_logic.dart';
import 'modules/license.dart';
import 'modules/crm_logic.dart';
import 'games/games_logic.dart';
import 'theme/colors.dart';
import 'theme/dimens.dart';
import 'theme/text_styles.dart';
import 'models/enums.dart';
import 'services/auth_service.dart';
import 'services/booking_logic.dart';
import 'services/catalog.dart';
import 'services/contact_share.dart';
import 'services/court_photos.dart';
import 'services/errors.dart';
import 'services/export_service.dart';
import 'services/lang.dart';
import 'services/navigation.dart';
import 'services/push_service.dart';
import 'services/roles.dart';
import 'widgets/adaptive_grid.dart';
import 'widgets/admin_widgets.dart';
import 'widgets/app_bars.dart';
import 'widgets/booking_details_dialog.dart';
import 'widgets/booking_share_panel.dart';
import 'widgets/city_field.dart';
import 'widgets/court_info.dart';
import 'widgets/design_widgets.dart';
import 'widgets/manual_booking_dialog.dart';
import 'widgets/my_fixed_slots_card.dart';
import 'widgets/next_game_card.dart';
import 'widgets/no_show_button.dart';
import 'screens/contact_screen.dart';
import 'screens/login_screen.dart';
import 'screens/player_shell.dart';
import 'screens/splash_screen.dart';

part 'school/school_admin.dart';
part 'school/school_parent.dart';
part 'school/school_registrations.dart';
part 'school/school_attendance.dart';
part 'school/school_payments.dart';
part 'school/school_coach.dart';
part 'school/school_summary.dart';
part 'modules/owner_licenses.dart';
part 'modules/venue_modules.dart';
part 'modules/crm_screens.dart';
part 'modules/store_admin.dart';
part 'modules/store_shop.dart';
part 'games/community_courts.dart';
part 'games/game_create.dart';
part 'games/game_page.dart';
part 'home/home_hero.dart';
part 'home/price_split.dart';
part 'home/match_room.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Forces the semantics (accessibility) DOM tree to render on web at
  // startup instead of waiting for a screen reader to be detected. This
  // is what lets Playwright find elements by role/label/identifier
  // instead of only seeing a CanvasKit <canvas>. Gated behind ?e2e=1:
  // building that DOM tree on every frame has a real performance cost,
  // which real users do not need to pay — only E2E test runs opt in by
  // loading the app with that query param.
  if (kIsWeb && Uri.base.queryParameters['e2e'] == '1') {
    SemanticsBinding.instance.ensureSemantics();
  }
  if (kIsWeb) {
    pendingJoinBookingId = Uri.base.queryParameters['join'];
    pendingSchoolVenueId = Uri.base.queryParameters['school'];
    pendingCourtId = Uri.base.queryParameters['court'];
    pendingGameCode = kPlayerGamesOn ? Uri.base.queryParameters['game'] : null;
  }
  try {
    final prefs = await SharedPreferences.getInstance();
    isLightMode = prefs.getBool('lightMode') ?? false;
    seenWelcome = prefs.getBool('seenWelcome') ?? false;
  } catch (_) {/* keep the default look */}
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  // Offline persistence — must be set before any Firestore call.
  // Reads are served from local cache when offline, and writes are queued
  // until connectivity is restored. CACHE_SIZE_UNLIMITED keeps everything
  // we've ever read on disk for instant subsequent loads.
  // Not on the web: IndexedDB on iPhone Safari made reads hang for a long
  // time (court photos are large docs); the web reads straight from the server.
  FirebaseFirestore.instance.settings = const Settings(
    persistenceEnabled: !kIsWeb,
    cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
  );

  // Push notifications: tokens are saved once someone signed in (see
  // syncPushToken); here only notifications arriving while the app is open.
  listenForegroundPush();
  runApp(const StadiumApp());
}

class StadiumApp extends StatefulWidget {
  const StadiumApp({super.key});
  static _StadiumAppState? of(BuildContext context) => context.findAncestorStateOfType<_StadiumAppState>();
  @override State<StadiumApp> createState() => _StadiumAppState();
}
class _StadiumAppState extends State<StadiumApp> {
  void toggleLanguage() => setState(() => isHebrew = !isHebrew);
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'STADIUM', debugShowCheckedModeBanner: false,
    scaffoldMessengerKey: appMessengerKey,
    theme: appThemeData(),
    builder: (context, child) => Directionality(
      textDirection: isHebrew ? TextDirection.rtl : TextDirection.ltr,
      child: child!,
    ),
    home: const SplashScreen(),
  );
}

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

// ==================== ADMIN BOOK CARD (with cancel + phone) ====================
Widget _adminBookCard(Map<String,dynamic> b, {required String docId, required BuildContext context}) {
  final players = (b['players'] as List?)??[];
  final phone = b['phone'] as String? ?? '';
  final isManual = b['isManual'] == true;
  return GestureDetector(
    onTap: () => showBookingDetails(context, b, isAdmin: true, docId: docId),
    child: Container(margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(12), border: Border.all(color: isManual ? Colors.purple.withValues(alpha: 0.4) : borderColor)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(iconForType(b['bookingTypeIcon'] as String?), color: colorForType(b['bookingTypeColor'] as String?), size: 16),
          const SizedBox(width: 6),
          Expanded(child: Text(b['stadiumName']??'', style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900, fontSize: 14), overflow: TextOverflow.ellipsis)),
          if (isManual) Container(margin: const EdgeInsets.only(right: 6), padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2), decoration: BoxDecoration(color: Colors.purple.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(4)), child: const Text('MANUAL', style: TextStyle(color: Colors.purple, fontSize: 9, fontWeight: FontWeight.bold))),
          Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), decoration: BoxDecoration(color: accentAmber.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(6), border: Border.all(color: accentAmber.withValues(alpha: 0.3))), child: Text(b['bookingCode']??'', style: TextStyle(color: accentAmber, fontWeight: FontWeight.w900, letterSpacing: 2, fontSize: 12))),
          const SizedBox(width: 6),
          const Icon(Icons.info_outline, color: Colors.blue, size: 16),
        ]),
        const SizedBox(height: 6),
        Text('${b['userName']??''} • ${b['day']} ${b['date']} • ${b['time']}', style: TextStyle(color: textSecondary, fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
        if (phone.isNotEmpty) Row(children: [
          Icon(Icons.phone_outlined, color: accentGreen, size: 12),
          const SizedBox(width: 4),
          Expanded(child: Text(phone, style: TextStyle(color: accentGreen, fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis)),
        ]),
        const SizedBox(height: 4),
        Text('${players.length}/${b['maxPlayers'] ?? 15} ${tr('שחקנים','players')}', style: TextStyle(color: textSecondary, fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
        NoShowButton(docId: docId, booking: b),
      ])),
  );
}

class AdminStadiumTab extends StatefulWidget {
  final String stadiumName, stadiumId;
  final int price;
  /// Court admins manage bookings and the schedule only. Their rules don't
  /// cover booking types, images or training groups, so those tools are hidden.
  final bool limitedTools;
  final AdminTabMode mode;
  const AdminStadiumTab({super.key, required this.stadiumName, required this.stadiumId, required this.price, this.limitedTools = false, this.mode = AdminTabMode.full});
  @override State<AdminStadiumTab> createState() => _AdminStadiumTabState();
}
class _AdminStadiumTabState extends State<AdminStadiumTab> with SingleTickerProviderStateMixin {
  int _selDay = 0;
  // Court definition (for sport defaults). Football courts → unchanged paths.
  Map<String, dynamic>? get _court {
    for (final s in allStadiums) { if (s['id'] == widget.stadiumId) return s; }
    return null;
  }
  String get _sport => sportOf(_court);
  String _search = '';
  late List<Map<String, String>> _days;
  DateTime _reportFrom = DateTime.now().subtract(const Duration(days: 30));
  DateTime _reportTo = DateTime.now();
  late Stream<QuerySnapshot<Map<String, dynamic>>> _bookingsStream;
  late TabController _tabController;
  int _tabIndex = 0;

  @override void initState() {
    super.initState();
    _buildDays();
    _bookingsStream = FirebaseFirestore.instance.collection('bookings').where('stadiumId', isEqualTo: widget.stadiumId).snapshots();
    _tabController = TabController(length: 4, vsync: this);
    _tabController.addListener(() { if (!_tabController.indexIsChanging) setState(() => _tabIndex = _tabController.index); });
  }

  @override void dispose() { _tabController.dispose(); super.dispose(); }

  void _buildDays() {
    final now = DateTime.now();
    _days = List.generate(14, (i) {
      final d = now.add(Duration(days: i));
      return {'name': hebrewWeekday(d.weekday, isHebrew), 'date': '${d.day}/${d.month}', 'full': '${d.year}-${d.month.toString().padLeft(2,'0')}-${d.day.toString().padLeft(2,'0')}' };
    });
  }

  String get _docId => '${widget.stadiumId}_${_days[_selDay]['full']}';

  List<Map<String, String>> _getDaySlots(Map<String, dynamic>? schedData) {
    if (schedData != null && schedData['slots'] != null) {
      final raw = schedData['slots'] as List;
      return raw.map((s) => {'start': s['start'] as String, 'end': s['end'] as String}).toList();
    }
    if (schedData != null && schedData['slotDurationMinutes'] != null) {
      if (courtHasOwnHours(_court)) return _racketSlots(schedData['slotDurationMinutes'] as int);
      return buildDefaultSlots(schedData['slotDurationMinutes'] as int);
    }
    if (courtHasOwnHours(_court)) return defaultSlotsForStadium(_court);
    return List.from(defaultSlots);
  }

  List<Map<String, String>> _racketSlots(int mins) => buildSlotsBetween(
        (_court?['openTime'] as String?) ?? '08:00',
        (_court?['closeTime'] as String?) ?? '00:00',
        mins,
      );

  Future<void> _setDayDuration(int durationMinutes, bool hasBookedSlots) async {
    if (hasBookedSlots) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('לא ניתן לשנות אורך משבצות כשיש הזמנות', 'Cannot change slot length while bookings exist')),
          backgroundColor: colorError,
        ));
      }
      return;
    }
    try {
      final newSlots = courtHasOwnHours(_court) ? _racketSlots(durationMinutes) : buildDefaultSlots(durationMinutes);
      await FirebaseFirestore.instance.collection('admin_schedule').doc(_docId).set({
        'slots': newSlots.map((s) => {'start': s['start'], 'end': s['end']}).toList(),
        'slotDurationMinutes': durationMinutes,
      }, SetOptions(merge: true));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('אורך המשבצות עודכן ל-$durationMinutes דקות ✓', 'Slot length set to $durationMinutes min ✓')),
          backgroundColor: accentGreen,
        ));
      }
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  // Converts "HH:mm" to minutes since midnight for comparison
  int _toMinutes(String t) {
    if (t == '00:00') return 24 * 60;
    final p = t.split(':');
    return int.parse(p[0]) * 60 + int.parse(p[1]);
  }

  Future<void> _editSlot(Map<String, String> slot, int index, Set<String> bookedLabels, List<Map<String,String>> currentSlots) async {
    final label = slotRangeLabel(slot);
    if (bookedLabels.contains(label)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('לא ניתן לערוך שעה תפוסה', 'Cannot edit a booked slot')),
        backgroundColor: Colors.red));
      return;
    }

    String selStart = slot['start']!;
    String selEnd   = slot['end']!;

    // Boundaries from adjacent slots
    final prevEnd  = index > 0 ? currentSlots[index - 1]['end']! : '00:00';
    final nextStart = index < currentSlots.length - 1 ? currentSlots[index + 1]['start']! : '00:00';
    final prevMins  = index > 0 ? _toMinutes(prevEnd) : 0;
    final nextMins  = index < currentSlots.length - 1 ? _toMinutes(nextStart) : 24 * 60;

    await showDialog(context: context, builder: (_) => StatefulBuilder(
      builder: (ctx, setS) {
        final startMins = _toMinutes(selStart);
        final endMins   = _toMinutes(selEnd);
        final overlap   = startMins >= endMins || startMins < prevMins || endMins > nextMins;
        final errorMsg  = overlap
            ? (startMins >= endMins
                ? tr('שעת סיום חייבת להיות אחרי ההתחלה', 'End must be after start')
                : startMins < prevMins
                    ? tr('חפיפה עם המשבצת הקודמת', 'Overlaps with previous slot')
                    : tr('חפיפה עם המשבצת הבאה', 'Overlaps with next slot'))
            : '';

        return AlertDialog(
          backgroundColor: cardColor,
          title: Text(tr('עריכת משבצת', 'Edit Slot'),
              style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            // Previous slot boundary hint
            if (index > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  tr('המשבצת הקודמת מסתיימת ב-$prevEnd', 'Previous slot ends at $prevEnd'),
                  style: TextStyle(color: textSecondary, fontSize: 11)),
              ),

            // Start time
            Text(tr('שעת התחלה', 'Start time'),
                style: TextStyle(color: textSecondary, fontSize: 12, letterSpacing: isHebrew ? 0 : 1)),
            const SizedBox(height: 6),
            DropdownButton<String>(
              value: selStart, dropdownColor: cardColor, isExpanded: true,
              items: allStartTimes.map((t) => DropdownMenuItem(
                value: t,
                child: Text(t, style: TextStyle(color: textPrimary)))).toList(),
              onChanged: (v) => setS(() {
                selStart = v!;
                selEnd = addTwoHours(selStart);
              }),
            ),
            const SizedBox(height: 12),

            // End time
            Text(tr('שעת סיום', 'End time'),
                style: TextStyle(color: textSecondary, fontSize: 12, letterSpacing: isHebrew ? 0 : 1)),
            const SizedBox(height: 6),
            DropdownButton<String>(
              value: allStartTimes.contains(selEnd) ? selEnd : allStartTimes.last,
              dropdownColor: cardColor, isExpanded: true,
              items: allStartTimes.map((t) => DropdownMenuItem(
                value: t,
                child: Text(t, style: TextStyle(color: textPrimary)))).toList(),
              onChanged: (v) => setS(() => selEnd = v!),
            ),

            // Next slot boundary hint
            if (index < currentSlots.length - 1)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  tr('המשבצת הבאה מתחילה ב-$nextStart', 'Next slot starts at $nextStart'),
                  style: TextStyle(color: textSecondary, fontSize: 11)),
              ),

            // Overlap error
            if (errorMsg.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.red.withValues(alpha: 0.4)),
                  ),
                  child: Row(children: [
                    const Icon(Icons.warning_amber_rounded, color: Colors.red, size: 14),
                    const SizedBox(width: 6),
                    Expanded(child: Text(errorMsg,
                        style: const TextStyle(color: Colors.red, fontSize: 12))),
                  ]),
                ),
              ),
          ]),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('ביטול', 'Cancel'),
                  style: TextStyle(color: textSecondary))),
            ElevatedButton(
              onPressed: overlap ? null : () async {
                final newSlots = List<Map<String,String>>.from(currentSlots);
                newSlots[index] = {'start': selStart, 'end': selEnd};
                await FirebaseFirestore.instance.collection('admin_schedule').doc(_docId).set(
                  {'slots': newSlots.map((s) => {'start': s['start'], 'end': s['end']}).toList()},
                  SetOptions(merge: true));
                if (ctx.mounted) Navigator.pop(ctx);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: overlap ? Colors.grey[800] : accentGreen,
                foregroundColor: bgColor),
              child: Text(tr('שמור', 'SAVE'),
                  style: const TextStyle(fontWeight: FontWeight.w900))),
          ],
        );
      },
    ));
  }

  Future<void> _toggleBlock(Map<String,String> slot, bool isBlocked, Set<String> bookedLabels) async {
    final label = slotRangeLabel(slot);
    if (bookedLabels.contains(label)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('לא ניתן לחסום שעה תפוסה', 'Cannot block a booked slot')), backgroundColor: Colors.red));
      return;
    }
    final ref = FirebaseFirestore.instance.collection('admin_schedule').doc(_docId);
    if (isBlocked) {
      await ref.set({'blocked': FieldValue.arrayRemove([label])}, SetOptions(merge: true));
    } else {
      await ref.set({'blocked': FieldValue.arrayUnion([label])}, SetOptions(merge: true));
    }
  }

  Future<void> _resetDay() async => FirebaseFirestore.instance.collection('admin_schedule').doc(_docId).delete();

  /// "Closed hours every week": a group or school keeps a from-to range on
  /// one or more days, until a date or with no end.
  Future<void> _showRecurringBlockDialog() async {
    final slots = defaultSlotsForStadium(_court);
    if (slots.isEmpty) return;
    final starts = [for (final s in slots) s['start']!];
    final ends = [for (final s in slots) s['end']!];
    String kind = 'group';
    final days = <int>{};
    String from = starts.first;
    String to = ends.first;
    DateTime? until;
    final nameCtrl = TextEditingController();
    bool saving = false;
    String? error;
    final dayNames = isHebrew ? trainingDayNames : trainingDayNamesEn;

    List<String> endsAfter(String f) => [for (final e in ends) if (endMinutes(e) > minutesOfTime(f)) e];

    Widget label(String t) => Padding(
      padding: const EdgeInsets.only(bottom: 6, top: spaceMd),
      child: Text(t, style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w700)),
    );
    Widget chip(String id, String text, bool sel, VoidCallback onTap, {Color? color}) {
      final c = color ?? accentGreen;
      return Semantics(identifier: id, container: true, button: true, selected: sel, child: ChoiceChip(
        label: Text(text),
        selected: sel,
        showCheckmark: false,
        onSelected: (_) => onTap(),
        backgroundColor: bgSecondary,
        selectedColor: c.withValues(alpha: 0.2),
        labelStyle: TextStyle(color: sel ? c : textSecondary, fontWeight: sel ? FontWeight.w800 : FontWeight.w500),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusSm), side: BorderSide(color: sel ? c : borderColor)),
      ));
    }
    InputDecoration box() => InputDecoration(
      filled: true,
      fillColor: bgSecondary,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: accentGreen, width: 2)),
    );

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final kindColor = fixedKindColor(kind);
          return Dialog(
            backgroundColor: cardColor,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusXl)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(spaceLg),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Icon(Icons.event_repeat_outlined, color: kindColor),
                    const SizedBox(width: 8),
                    Expanded(child: Text(tr('שעות סגורות קבועות', 'Closed hours every week'),
                      style: TextStyle(color: textPrimary, fontSize: 18, fontWeight: FontWeight.w900))),
                  ]),
                  const SizedBox(height: 6),
                  Text(tr('השעות ייסגרו להזמנה בכל שבוע. קבוצות אימון שפתחת בלשונית "בית ספר" כבר סוגרות את השעות שלהן לבד.',
                      'These hours are closed to bookings every week. Training groups from the School tab already close their own hours.'),
                    style: TextStyle(color: textSecondary, fontSize: 12, height: 1.4)),
                  label(tr('בשביל מי?', 'Who is it for?')),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final k in const ['group', 'school', 'other'])
                      chip('closed_kind_$k', fixedKindLabel(k), kind == k, () => setS(() => kind = k), color: fixedKindColor(k)),
                  ]),
                  label(tr('שם', 'Name')),
                  Semantics(identifier: 'closed_name', container: true, child: TextField(
                    controller: nameCtrl,
                    style: TextStyle(color: textPrimary, fontSize: 14),
                    decoration: box().copyWith(
                      hintText: kind == 'school' ? tr('לדוגמה: בית ספר לכדורגל', 'e.g. Football school') : tr('לדוגמה: הקבוצה של אבי', "e.g. Avi's group"),
                      hintStyle: TextStyle(color: textTertiary, fontSize: 13)),
                  )),
                  label(tr('באילו ימים?', 'Which days?')),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (var i = 0; i < 7; i++)
                      chip('closed_day_$i', dayNames[i], days.contains(i), () => setS(() => days.contains(i) ? days.remove(i) : days.add(i)), color: kindColor),
                  ]),
                  label(tr('באילו שעות?', 'Which hours?')),
                  Row(children: [
                    Expanded(child: Semantics(identifier: 'closed_from', container: true, child: DropdownButtonFormField<String>(
                      value: from,
                      isExpanded: true,
                      dropdownColor: cardColor,
                      style: TextStyle(color: textPrimary, fontSize: 14),
                      decoration: box().copyWith(labelText: tr('משעה', 'From'), labelStyle: TextStyle(color: textSecondary)),
                      items: [for (final st in starts) DropdownMenuItem(value: st, child: Text(st, textDirection: TextDirection.ltr))],
                      onChanged: (v) => setS(() {
                        from = v ?? from;
                        final ok = endsAfter(from);
                        if (!ok.contains(to)) to = ok.isNotEmpty ? ok.first : to;
                      }),
                    ))),
                    const SizedBox(width: spaceSm),
                    Expanded(child: Semantics(identifier: 'closed_to', container: true, child: DropdownButtonFormField<String>(
                      key: ValueKey('to_$from'),
                      value: endsAfter(from).contains(to) ? to : null,
                      isExpanded: true,
                      dropdownColor: cardColor,
                      style: TextStyle(color: textPrimary, fontSize: 14),
                      decoration: box().copyWith(labelText: tr('עד שעה', 'To'), labelStyle: TextStyle(color: textSecondary)),
                      items: [for (final e in endsAfter(from)) DropdownMenuItem(value: e, child: Text(e, textDirection: TextDirection.ltr))],
                      onChanged: (v) => setS(() => to = v ?? to),
                    ))),
                  ]),
                  label(tr('עד מתי?', 'Until when?')),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    chip('closed_until_none', tr('ללא הגבלה', 'No end'), until == null, () => setS(() => until = null), color: kindColor),
                    chip('closed_until_date',
                      until == null ? tr('עד תאריך…', 'Until a date…') : tr('עד ${until!.day}/${until!.month}/${until!.year}', 'Until ${until!.day}/${until!.month}/${until!.year}'),
                      until != null, () async {
                        final now = DateTime.now();
                        final picked = await showDatePicker(
                          context: ctx,
                          initialDate: until ?? now.add(const Duration(days: 90)),
                          firstDate: now,
                          lastDate: now.add(const Duration(days: 730)),
                        );
                        if (picked != null) setS(() => until = picked);
                      }, color: kindColor),
                  ]),
                  if (error != null) ...[
                    const SizedBox(height: spaceSm),
                    Text(error!, style: TextStyle(color: colorError, fontSize: 13, fontWeight: FontWeight.w700)),
                  ],
                  const SizedBox(height: spaceLg),
                  Row(children: [
                    Expanded(child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: borderColor),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                      ),
                      child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary, fontWeight: FontWeight.w700)),
                    )),
                    const SizedBox(width: spaceSm),
                    Expanded(flex: 2, child: Semantics(identifier: 'closed_save', container: true, button: true, child: ElevatedButton.icon(
                      onPressed: saving ? null : () async {
                        final name = nameCtrl.text.trim();
                        if (name.isEmpty || days.isEmpty) {
                          setS(() => error = name.isEmpty ? tr('כתוב שם', 'Write a name') : tr('בחר לפחות יום אחד', 'Pick at least one day'));
                          return;
                        }
                        setS(() { saving = true; error = null; });
                        try {
                          final col = FirebaseFirestore.instance.collection('recurring_blocks');
                          final snap = await col.where('stadiumId', isEqualTo: widget.stadiumId).get();
                          final sortedDays = days.toList()..sort();
                          final clash = fixedClash([for (final d in snap.docs) {'id': d.id, ...d.data()}],
                            sortedDays, minutesOfTime(from), endMinutes(to));
                          if (clash != null) {
                            setS(() {
                              saving = false;
                              error = tr('חופף ל"${clash['reason'] ?? ''}" (${fixedDaysLabel(clash)} · \u200E${fixedTimeLabel(clash)})',
                                'Overlaps "${clash['reason'] ?? ''}" (${fixedDaysLabel(clash)} · ${fixedTimeLabel(clash)})');
                            });
                            return;
                          }
                          await col.add({
                            'stadiumId': widget.stadiumId,
                            'stadiumName': widget.stadiumName,
                            'kind': kind,
                            'reason': name,
                            'days': sortedDays,
                            'dayOfWeek': sortedDays.first,
                            'dayName': trainingDayNames[sortedDays.first],
                            'startTime': from,
                            'endTime': to,
                            'time': '$from - $to',
                            if (until != null)
                              'until': '${until!.year}-${until!.month.toString().padLeft(2, '0')}-${until!.day.toString().padLeft(2, '0')}',
                            'skipDates': <String>[],
                            'createdAt': DateTime.now().toIso8601String(),
                            'active': true,
                          });
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                              content: Text(tr('השעות נסגרו: $name · ${fixedDaysLabel({'days': sortedDays})}', 'Closed: $name · ${fixedDaysLabel({'days': sortedDays})}')),
                              backgroundColor: accentGreen,
                            ));
                          }
                        } catch (e) {
                          setS(() { saving = false; error = tr('שגיאה בשמירה', 'Error saving'); });
                        }
                      },
                      icon: saving
                          ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: onAccent))
                          : const Icon(Icons.lock_clock_outlined, size: 18),
                      label: Text(saving ? tr('שומר...', 'Saving...') : tr('סגור את השעות', 'Close these hours'),
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accentGreen,
                        foregroundColor: onAccent, iconColor: onAccent,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                        elevation: 0,
                      ),
                    ))),
                  ]),
                ]),
              ),
            ),
          );
        },
      ),
    );
    disposeAfterDialog(nameCtrl);
  }

  /// A fixed slot in the schedule: free it for this date only, or cancel it.
  Future<void> _fixedSlotMenu(String blockId, String label) async {
    final date = _days[_selDay]['date']!;
    final choice = await showDialog<String>(context: context, builder: (dctx) => SimpleDialog(
      backgroundColor: cardColor,
      title: Text(tr('שעות קבועות · \u200E$label', 'Fixed hours · $label'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
      children: [
        Semantics(identifier: 'fixed_free_once', container: true, button: true, child: SimpleDialogOption(
          onPressed: () => Navigator.pop(dctx, 'once'),
          child: Row(children: [
            Icon(Icons.event_available, color: accentGreen),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('לפנות רק ב-$date', 'Free only on $date'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
              Text(tr('לא מגיעים באותו יום: כל השעות שלהם בתאריך הזה נפתחות להזמנה. בשבוע הבא חוזר לקבוע.', 'Not coming that day: all their hours on this date open for booking. Fixed again next week.'),
                style: TextStyle(color: textSecondary, fontSize: 12)),
            ])),
          ]),
        )),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(dctx, 'all'),
          child: Row(children: [
            const Icon(Icons.delete_outline, color: Colors.red),
            const SizedBox(width: 10),
            Text(tr('לבטל לכל השבועות', 'Cancel every week'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w800)),
          ]),
        ),
      ],
    ));
    if (choice == 'once') await _setFixedFree(blockId, date, true);
    if (choice == 'all') await _cancelRecurringBlock(blockId, label);
  }

  Future<void> _setFixedFree(String blockId, String date, bool free) async {
    try {
      await FirebaseFirestore.instance.collection('recurring_blocks').doc(blockId).update({
        'skipDates': free ? FieldValue.arrayUnion([date]) : FieldValue.arrayRemove([date]),
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(free ? tr('ב-$date השעות פנויות להזמנה', '$date is free to book') : tr('השעות חזרו להיות קבועות', 'Fixed again')),
        backgroundColor: accentGreen,
      ));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  Future<void> _cancelRecurringBlock(String docId, String label) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: cardColor,
        title: Text(tr('ביטול הזמנה קבועה?', 'Cancel Recurring Block?'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
        content: Text(tr('זה יסיר את ה"$label" מכל השבועות הבאים.', 'This removes "$label" from all upcoming weeks.'), style: TextStyle(color: textSecondary)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('השאר', 'KEEP'), style: TextStyle(color: textSecondary))),
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('בטל', 'CANCEL'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await FirebaseFirestore.instance.collection('recurring_blocks').doc(docId).delete();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('ההזמנה הקבועה בוטלה ✓', 'Recurring block cancelled ✓')),
          backgroundColor: accentGreen,
        ));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('שגיאה בביטול', 'Error cancelling')),
          backgroundColor: colorError,
        ));
      }
    }
  }

  Widget _buildBookingsList({required bool upcoming}) {
    // Cap to 200 most-recent bookings per stadium. Older ones live in
    // exports/reports tab. Keeps reads + memory bounded as data grows.
    return StreamBuilder(
      stream: FirebaseFirestore.instance
          .collection('bookings')
          .where('stadiumName', isEqualTo: widget.stadiumName)
          .snapshots(),
      builder: (ctx, snap) {
        if (!snap.hasData) return Center(child: CircularProgressIndicator(color: accentGreen));
        final now = DateTime.now();
        // bookingStart reads "d/m" across the new year (January after December).
        var docs = snap.data!.docs.where((d) {
          final start = bookingStart(d.data());
          if (start == null) return upcoming;
          return upcoming ? start.isAfter(now) : start.isBefore(now);
        }).toList()
          ..sort((a, b) {
            final da = bookingStart(a.data()), db = bookingStart(b.data());
            if (da == null || db == null) return 0;
            return upcoming ? da.compareTo(db) : db.compareTo(da);
          });

        // Search filter
        if (_search.isNotEmpty) {
          docs = docs.where((d) {
            final b = d.data();
            return (b['userName'] as String? ?? '').toLowerCase().contains(_search.toLowerCase()) ||
                   (b['date'] as String? ?? '').contains(_search) ||
                   (b['phone'] as String? ?? '').contains(_search) ||
                   (b['bookingCode']?.toString() ?? '').contains(_search.trim());
          }).toList();
        }

        if (docs.isEmpty) return Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(upcoming ? Icons.calendar_today_outlined : Icons.history, color: mutedIcon, size: 48),
          const SizedBox(height: 12),
          Text(upcoming ? tr('אין הזמנות עתידיות','No upcoming bookings') : tr('אין היסטוריה','No history'), style: TextStyle(color: textSecondary)),
        ]));

        final allBookings = docs.map((d) => d.data()).toList();
        return ListView(padding: const EdgeInsets.all(12), children: [
          SizedBox(width: double.infinity, child: ElevatedButton.icon(
            onPressed: () => exportToCSV(context, allBookings, '${widget.stadiumId}_${upcoming ? 'upcoming' : 'history'}'),
            icon: const Icon(Icons.download_outlined, size: 16),
            label: Text(upcoming ? tr('ייצוא עתידיות','Export Upcoming') : tr('ייצוא היסטוריה','Export History')),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.green.shade700, foregroundColor: Colors.white, iconColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
          )),
          const SizedBox(height: 12),
          AdaptiveGrid(children: [for (final d in docs) _adminBookCard(d.data(), docId: d.id, context: context)]),
        ]);
      },
    );
  }

  List<QueryDocumentSnapshot<Map<String, dynamic>>> _filterByRange(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs, DateTime from, DateTime to) {
    return docs.where((d) {
      try {
        final parts = (d.data()['date'] as String).split('/');
        final date = DateTime(DateTime.now().year, int.parse(parts[1]), int.parse(parts[0]));
        return !date.isBefore(DateTime(from.year, from.month, from.day)) &&
               !date.isAfter(DateTime(to.year, to.month, to.day));
      } catch (_) { return false; }
    }).toList();
  }

  Widget _periodRow({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
    required String exportName,
  }) {
    final rev = docs.fold(0, (s, d) => s + (int.tryParse((d.data()['price'] as String? ?? '0').split('/').first.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0));
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(color: cardColor, border: Border.all(color: borderColor)),
      child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(width: 3, color: color),
        Expanded(child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        leading: Container(
          width: 40, height: 40,
          decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
          child: Icon(icon, color: color, size: 20),
        ),
        title: Text(title, style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 13)),
        subtitle: Text(
          '${docs.length} ${tr('הזמנות', 'bookings')}  ·  ₪$rev'
          '${docs.fold<int>(0, (s, d) => s + bookingMissingAmount(d.data())) > 0 ? '  ·  ${tr('חסר', 'owed')} ₪${docs.fold<int>(0, (s, d) => s + bookingMissingAmount(d.data()))}' : ''}'
          '  ·  $subtitle',
          style: TextStyle(color: docs.isEmpty ? textSecondary : color.withValues(alpha: 0.8), fontSize: 11),
        ),
        trailing: docs.isEmpty
          ? Icon(Icons.download_outlined, color: borderColor, size: 22)
          : IconButton(
              icon: Icon(Icons.download_outlined, color: color, size: 22),
              tooltip: tr('ייצוא', 'Export'),
              onPressed: () => exportToCSV(context, docs.map((d) => d.data()).toList(), exportName),
            ),
        )),
      ])),
    ));
  }

  Widget _chip(String value, String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20)),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(value, style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 13)),
      Text(label, style: TextStyle(color: textSecondary, fontSize: 9)),
    ]),
  );

  Widget _buildStadiumReports() {
    return StreamBuilder(
      stream: _bookingsStream,
      builder: (context, snap) {
        if (!snap.hasData) return Center(child: CircularProgressIndicator(color: accentGreen));
        final docs = snap.data!.docs;
        final now = DateTime.now();

        final dayDocs   = _filterByRange(docs, DateTime(now.year, now.month, now.day), now);
        final weekStart = now.subtract(Duration(days: now.weekday - 1));
        final weekDocs  = _filterByRange(docs, weekStart, now);
        final monthDocs = _filterByRange(docs, DateTime(now.year, now.month, 1), now);
        final customDocs = _filterByRange(docs, _reportFrom, _reportTo);

        final monthNames   = ['','ינואר','פברואר','מרץ','אפריל','מאי','יוני','יולי','אוגוסט','ספטמבר','אוקטובר','נובמבר','דצמבר'];
        final monthNamesEn = ['','Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];

        final Map<String, List<QueryDocumentSnapshot<Map<String, dynamic>>>> byMonth = {};
        for (final d in docs) {
          try {
            final parts = (d.data()['date'] as String).split('/');
            final key = '${parts[1]}/${now.year}';
            byMonth.putIfAbsent(key, () => []).add(d);
          } catch (_) {}
        }
        final sortedMonths = byMonth.keys.toList()
          ..sort((a, b) => (int.tryParse(b.split('/')[0]) ?? 0).compareTo(int.tryParse(a.split('/')[0]) ?? 0));

        // Custom date-picker helper
        Widget datePicker(DateTime val, bool isFrom) => GestureDetector(
          onTap: () async {
            final picked = await showDatePicker(
              context: context, initialDate: val,
              firstDate: DateTime(2024),
              lastDate: isFrom ? DateTime.now() : DateTime.now().add(const Duration(days: 1)),
              builder: (_, child) => Theme(data: appThemeData(), child: child!));
            if (picked != null) setState(() { if (isFrom) _reportFrom = picked; else _reportTo = picked; });
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(color: bgColor, borderRadius: BorderRadius.circular(8), border: Border.all(color: accentGreen.withValues(alpha: 0.35))),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.calendar_today_outlined, color: accentGreen, size: 13),
              const SizedBox(width: 5),
              Text('${val.day}/${val.month}/${val.year}', style: TextStyle(color: accentGreen, fontSize: 12, fontWeight: FontWeight.bold)),
            ]),
          ),
        );

        final customRev = customDocs.fold(0, (s, d) => s + (int.tryParse((d.data()['price'] as String? ?? '0').split('/').first.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0));
        final customPlayers = customDocs.fold(0, (s, d) => s + ((d.data()['players'] as List?)?.length ?? 0));

        return ListView(padding: const EdgeInsets.all(14), children: [
          // ── header ──
          secTitle(tr('ייצוא מהיר', 'QUICK EXPORT')), const SizedBox(height: 10),

          _periodRow(icon: Icons.today, color: accentGreen, title: tr('יומי', 'Daily'),
            subtitle: '${now.day}/${now.month}/${now.year}', docs: dayDocs,
            exportName: '${widget.stadiumId}_daily_${now.day}-${now.month}'),

          _periodRow(icon: Icons.date_range, color: Colors.blue, title: tr('שבועי', 'Weekly'),
            subtitle: tr('${weekStart.day}/${weekStart.month} — ${now.day}/${now.month}', '${weekStart.day}/${weekStart.month} — ${now.day}/${now.month}'),
            docs: weekDocs, exportName: '${widget.stadiumId}_weekly_${weekStart.day}-${weekStart.month}'),

          _periodRow(icon: Icons.calendar_month, color: Colors.purple, title: tr('חודשי', 'Monthly'),
            subtitle: tr(monthNames[now.month], monthNamesEn[now.month]) + ' ${now.year}',
            docs: monthDocs, exportName: '${widget.stadiumId}_monthly_${now.month}-${now.year}'),

          const SizedBox(height: 4),

          // ── custom range card ──
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Container(
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(color: cardColor, border: Border.all(color: borderColor)),
            child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(width: 3, color: colorWarning),
              Expanded(child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(width: 36, height: 36, decoration: BoxDecoration(color: colorWarning.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
                  child: Icon(Icons.tune, color: colorWarning, size: 18)),
                const SizedBox(width: 10),
                Text(tr('טווח מותאם', 'Custom Range'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 13)),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                datePicker(_reportFrom, true),
                Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('→', style: TextStyle(color: textSecondary, fontSize: 16))),
                datePicker(_reportTo, false),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                _chip('${customDocs.length}', tr('הזמנות', 'bookings'), colorWarning),
                const SizedBox(width: 6),
                _chip('$customPlayers', tr('שחקנים', 'players'), Colors.blue),
                const SizedBox(width: 6),
                _chip('₪$customRev', tr('הכנסות', 'revenue'), accentGreen),
                const SizedBox(width: 6),
                _chip('₪${customDocs.fold<int>(0, (s, d) => s + bookingMissingAmount(d.data()))}', tr('חסר', 'owed'), colorError),
                const Spacer(),
                ElevatedButton.icon(
                  onPressed: customDocs.isEmpty ? null : () => exportToCSV(context, customDocs.map((d) => d.data()).toList(),
                    '${widget.stadiumId}_custom_${_reportFrom.day}-${_reportFrom.month}_${_reportTo.day}-${_reportTo.month}'),
                  icon: const Icon(Icons.download_outlined, size: 14),
                  label: Text(tr('ייצוא', 'Export'), style: const TextStyle(fontSize: 12)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: customDocs.isEmpty ? borderColor : colorWarning,
                    foregroundColor: Colors.white, iconColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  ),
                ),
              ]),
            ]),
          )),
        ])),
      )),
          const SizedBox(height: 12),
          secTitle(tr('היסטוריה חודשית', 'MONTHLY HISTORY')), const SizedBox(height: 10),

          if (sortedMonths.isEmpty)
            Center(child: Padding(padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text(tr('אין נתונים', 'No data'), style: TextStyle(color: textSecondary)))),

          ...sortedMonths.map((month) {
            final mDocs    = byMonth[month]!;
            final mRev     = mDocs.fold(0, (s, d) => s + (int.tryParse((d.data()['price'] as String? ?? '0').split('/').first.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0));
            final mPlayers = mDocs.fold(0, (s, d) => s + ((d.data()['players'] as List?)?.length ?? 0));
            final mNum     = int.tryParse(month.split('/')[0]) ?? 0;
            final mLabel   = tr(monthNames[mNum], monthNamesEn[mNum]);
            return Container(
              margin: const EdgeInsets.only(bottom: 6),
              decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(10), border: Border.all(color: borderColor)),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                leading: Container(width: 38, height: 38,
                  decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
                  child: Center(child: Text('$mNum', style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold, fontSize: 13)))),
                title: Text(mLabel, style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 13)),
                subtitle: Text('${mDocs.length} ${tr('הזמנות', 'bookings')}  ·  $mPlayers ${tr('שחקנים', 'players')}'
                  '${mDocs.fold<int>(0, (s, d) => s + bookingMissingAmount(d.data())) > 0 ? '  ·  ${tr('חסר', 'owed')} ₪${mDocs.fold<int>(0, (s, d) => s + bookingMissingAmount(d.data()))}' : ''}',
                  style: TextStyle(color: textSecondary, fontSize: 11)),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text('₪$mRev', style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold, fontSize: 14)),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: Icon(Icons.download_outlined, color: accentGreen, size: 20),
                    onPressed: () => exportToCSV(context, mDocs.map((d) => d.data()).toList(), '${widget.stadiumId}_${month.replaceAll('/', '-')}'),
                  ),
                ]),
              ),
            );
          }),
          const SizedBox(height: 16),
        ]);
      },
    );
  }

  Widget _daySelector() =>
        SizedBox(height: 80, child: ListView.builder(
      scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      itemCount: _days.length,
      itemBuilder: (ctx, i) {
        final isSel = _selDay == i;
        return GestureDetector(
          onTap: () => setState(() => _selDay = i),
          child: Container(margin: const EdgeInsets.only(right: 8), padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(color: isSel ? accentGreen : cardColor, borderRadius: BorderRadius.circular(10), border: Border.all(color: isSel ? accentGreen : i==0 ? accentGreen.withValues(alpha: 0.4) : borderColor)),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(_days[i]['name']!, style: TextStyle(color: isSel?bgColor:textSecondary, fontWeight: FontWeight.bold, fontSize: 11)),
              Text(_days[i]['date']!, style: TextStyle(color: isSel?bgColor.withValues(alpha: 0.7):const Color(0xFF555555), fontSize: 10)),
              if (i==0) Text(tr('היום', 'TODAY'), style: TextStyle(color: isSel?bgColor:accentGreen, fontSize: 8, fontWeight: FontWeight.w900)),
            ]),
          ),
        );
      },
    ));

  @override
  Widget build(BuildContext context) {
    if (widget.mode == AdminTabMode.schedule) {
      return Column(children: [_daySelector(), Expanded(child: _buildScheduleView())]);
    }
    if (widget.mode == AdminTabMode.reports) {
      return DefaultTabController(
        length: 2,
        child: Column(children: [
          TabBar(
            indicatorColor: accentGreen, labelColor: accentGreen, unselectedLabelColor: textSecondary,
            tabs: [
              Tab(text: tr('הכנסות', 'Income')),
              Tab(text: tr('הזמנות שעברו', 'Past bookings')),
            ],
          ),
          Expanded(child: TabBarView(children: [
            _buildStadiumReports(),
            Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                child: Semantics(identifier: 'past_search', container: true, child: TextField(
                  onChanged: (v) => setState(() => _search = v),
                  style: TextStyle(color: textPrimary, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: tr('חיפוש לפי מספר הזמנה, שם או טלפון', 'Search by booking number, name or phone'),
                    hintStyle: TextStyle(color: textSecondary, fontSize: 12),
                    prefixIcon: Icon(Icons.search, color: textSecondary, size: 18),
                    filled: true, fillColor: cardColor, contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: borderColor)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: borderColor)),
                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: accentGreen, width: 1.5)),
                  ),
                )),
              ),
              Expanded(child: _buildBookingsList(upcoming: false)),
            ]),
          ])),
        ]),
      );
    }
    final isReports = _tabIndex == 3;
    return Column(children: [
      if (!isReports) ...[
        _daySelector(),
        // Search bar
        Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4), child: TextField(
          onChanged: (v) => setState(() => _search = v),
          style: TextStyle(color: textPrimary, fontSize: 13),
          decoration: InputDecoration(
            hintText: tr('חפש לפי שם, תאריך, טלפון...', 'Search by name, date, phone...'),
            hintStyle: TextStyle(color: textSecondary, fontSize: 12),
            prefixIcon: Icon(Icons.search, color: textSecondary, size: 18),
            filled: true, fillColor: cardColor, contentPadding: const EdgeInsets.symmetric(vertical: 8),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: borderColor)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: borderColor)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: accentGreen, width: 1.5)),
          ),
        )),
      ],
      // Tabs
      TabBar(
        controller: _tabController,
        indicatorColor: accentGreen, labelColor: accentGreen, unselectedLabelColor: textSecondary,
        isScrollable: true,
        tabs: [
          Tab(text: tr('לוח זמנים','Schedule')),
          Tab(text: tr('עתידיות','Upcoming')),
          Tab(text: tr('היסטוריה','History')),
          Tab(text: tr('דוחות','Reports')),
        ],
      ),
      Expanded(child: TabBarView(controller: _tabController, children: [
        _buildScheduleView(),
        _buildBookingsList(upcoming: true),
        _buildBookingsList(upcoming: false),
        _buildStadiumReports(),
      ])),
    ]);
  }

  Widget _buildScheduleView() {
    final simple = widget.mode == AdminTabMode.schedule;
    return StreamBuilder(
      stream: FirebaseFirestore.instance.collection('recurring_blocks').where('stadiumId', isEqualTo: widget.stadiumId).snapshots(),
      builder: (ctx, recurSnap) {
        final recurringBlocks = (recurSnap.data?.docs ?? []).map((d) => {'id': d.id, ...d.data()}).toList();
        return StreamBuilder(
      stream: FirebaseFirestore.instance.collection('school_groups').where('stadiumId', isEqualTo: widget.stadiumId).snapshots(),
      builder: (ctx, trainSnap) {
        final trainingGroups = schoolGroupsAsTraining(trainSnap.data?.docs ?? const []);
        return StreamBuilder(
          stream: FirebaseFirestore.instance.collection('bookings').where('stadiumId', isEqualTo: widget.stadiumId).where('date', isEqualTo: _days[_selDay]['date']).snapshots(),
          builder: (ctx, bookSnap) => StreamBuilder(
            stream: FirebaseFirestore.instance.collection('admin_schedule').doc(_docId).snapshots(),
            builder: (ctx, schedSnap) {
          final bookedDocs = bookSnap.data?.docs ?? [];
          final bookedLabels = bookedDocs.map((d) => d.data()['time'] as String).toSet();
          final schedData = schedSnap.hasData && schedSnap.data!.exists ? schedSnap.data!.data() : null;
          final blockedLabels = schedData != null ? Set<String>.from(schedData['blocked'] ?? []) : <String>{};
          final slots = _getDaySlots(schedData);
          final isToday = _selDay == 0;
          final now = DateTime.now();
          final selectedDate = _days[_selDay]['date']!;
          final dayBookings = bookedDocs
              .where((b) => (b.data()['date'] as String?) == selectedDate)
              .map((d) => d.data())
              .toList();
          final totalBookings = dayBookings.length;
          final totalRevenue = totalBookings * widget.price;

          return ListView(padding: const EdgeInsets.all(spaceSm), children: [
            appCard(
              padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
              child: IntrinsicHeight(
                child: Row(children: [
                  Expanded(child: appStatCell('$totalBookings', tr('הזמנות','BOOKINGS'))),
                  Container(width: 1, color: borderColor),
                  Expanded(child: appStatCell('₪$totalRevenue', tr('הכנסות','REVENUE'))),
                ]),
              ),
            ),
            const SizedBox(height: spaceMd),
            if (simple) ...[
              adminHint(tr('בחר יום למעלה. ירוק = פנוי, כתום = מוזמן. אפשר לסגור שעה (למשל לתיקון המגרש) וללחוץ על הזמנה כדי לראות פרטים או לבטל.',
                  'Pick a day above. Green = free, orange = booked. You can close a time (e.g. for repairs) and tap a booking to see it or cancel.')),
              const SizedBox(height: spaceMd),
            ],
            appPrimaryButton(
              label: simple ? tr('הוספת הזמנה', 'Add a booking') : tr('הוסף הזמנה ידנית','Add Manual Booking'),
              icon: Icons.add_circle_outline,
              onPressed: () => showManualBookingDialog(context, widget.stadiumName, widget.stadiumId, widget.price),
            ),
            const SizedBox(height: spaceMd),
            if (!simple) Row(children: [
              if (!widget.limitedTools) ...[
                Expanded(child: appToolButton(
                  icon: Icons.category_outlined,
                  label: tr('סוגים','Types'),
                  onTap: () => navigateTo(context, BookingTypesScreen(stadiumId: widget.stadiumId, stadiumName: widget.stadiumName)),
                )),
                const SizedBox(width: spaceXs),
                Expanded(child: appToolButton(
                  icon: Icons.image_outlined,
                  label: tr('תמונה','Image'),
                  onTap: () => navigateTo(context, StadiumImageScreen(stadiumId: widget.stadiumId, stadiumName: widget.stadiumName)),
                )),
                const SizedBox(width: spaceXs),
                Expanded(child: appToolButton(
                  icon: Icons.groups_outlined,
                  label: tr('קבוצות','Groups'),
                  onTap: () => navigateTo(context, OwnerSchoolScreen(courtId: widget.stadiumId)),
                )),
                const SizedBox(width: spaceXs),
              ],
              Expanded(child: appToolButton(
                icon: Icons.file_download_outlined,
                label: tr('ייצוא','Export'),
                onTap: dayBookings.isEmpty ? null : () => exportToCSV(context, dayBookings, '${widget.stadiumId}_${_days[_selDay]['date']}'),
              )),
            ]),
            const SizedBox(height: spaceSm),
            SizedBox(
              width: double.infinity, height: 46,
              child: OutlinedButton.icon(
                onPressed: () => _showRecurringBlockDialog(),
                icon: const Icon(Icons.event_repeat_outlined, size: 18, color: Colors.purple),
                label: Text(
                  tr('שעות סגורות קבועות (קבוצה / בית ספר)', 'Closed hours every week (group / school)'),
                  style: const TextStyle(color: Colors.purple, fontSize: 13, fontWeight: FontWeight.w800),
                ),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: Colors.purple.withValues(alpha: 0.4)),
                  backgroundColor: Colors.purple.withValues(alpha: 0.06),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(children: [
              secTitle(simple ? '${tr('השעות של', 'TIMES ON')} ${_days[_selDay]['name']} ${_days[_selDay]['date']}' : '${tr('לוח זמנים', 'SCHEDULE')} — ${_days[_selDay]['date']}'), const Spacer(),
              PopupMenuButton<int>(
                tooltip: tr('אורך משבצת', 'Slot length'),
                icon: simple ? null : Icon(Icons.schedule, color: textSecondary, size: 18),
                child: simple
                    ? Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.schedule, color: textSecondary, size: 16),
                          const SizedBox(width: 4),
                          Text(tr('אורך משחק', 'Game length'), style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w700)),
                        ]),
                      )
                    : null,
                color: cardColor,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(radiusLg),
                  side: BorderSide(color: borderColor),
                ),
                itemBuilder: (_) => [
                  for (final mins in (sportDefaults[_sport]!['slotOptions'] as List).cast<int>())
                    PopupMenuItem<int>(value: mins, child: Text(tr('$mins דקות', '$mins min'), style: TextStyle(color: textPrimary, fontSize: 13))),
                ],
                onSelected: (mins) => _setDayDuration(mins, bookedLabels.isNotEmpty),
              ),
              if (schedData != null && schedData['slots'] != null)
                TextButton(onPressed: _resetDay, child: Text(tr('איפוס', 'RESET'), style: TextStyle(color: colorWarning, fontSize: 11, fontWeight: FontWeight.w900))),
            ]),
            const SizedBox(height: 6),
            Row(children: [
              _dot(accentGreen, tr('פנוי','Free')), const SizedBox(width: 12),
              _dot(colorWarning, tr('תפוס','Booked')), const SizedBox(width: 12),
              _dot(Colors.red, tr('חסום','Blocked')), const SizedBox(width: 12),
              _dot(Colors.purple, tr('קבוע','Fixed')), const SizedBox(width: 12),
              _dot(Colors.blue, tr('בית ספר','School')),
            ]),
            const SizedBox(height: 12),
            AdaptiveGrid(minItemWidth: 420, children: slots.map<Widget>((slot) {
              final label = slotRangeLabel(slot);
              final isBooked  = bookedLabels.contains(label);
              final isBlocked = blockedLabels.contains(label);
              final fixedBlock = fixedBlockForSlot(recurringBlocks, widget.stadiumId, _days[_selDay]['date']!, label);
              final isFixed   = fixedBlock != null;
              final fixedClr  = fixedKindColor(fixedBlock?['kind'] as String?);
              final schoolName = (isBooked || isFixed) ? null
                  : trainingNameForSlot(trainingGroups, widget.stadiumId, _days[_selDay]['date']!, label);
              final fixedReason = isFixed ? recurringReasonForSlot(recurringBlocks, widget.stadiumId, _days[_selDay]['date']!, label) : null;
              final fixedId   = isFixed ? recurringIdForSlot(recurringBlocks, widget.stadiumId, _days[_selDay]['date']!, label) : null;
              final freedFixed = isFixed ? null : freedFixedForSlot(recurringBlocks, widget.stadiumId, _days[_selDay]['date']!, label);
              if (isToday) {
                final h = int.parse(slot['start']!.split(':')[0]);
                if (h < now.hour) return const SizedBox.shrink();
              }
              Color bg, border, textClr;
              if (isBooked)        { bg = colorWarning.withValues(alpha: 0.1); border = colorWarning.withValues(alpha: 0.5); textClr = colorWarning; }
              else if (isFixed)    { bg = fixedClr.withValues(alpha: 0.1); border = fixedClr.withValues(alpha: 0.5); textClr = fixedClr; }
              else if (schoolName != null) { bg = Colors.blue.withValues(alpha: 0.08); border = Colors.blue.withValues(alpha: 0.45); textClr = Colors.blue; }
              else if (isBlocked)  { bg = Colors.red.withValues(alpha: 0.08);   border = Colors.red.withValues(alpha: 0.4);    textClr = Colors.red; }
              else                 { bg = cardColor; border = accentGreen.withValues(alpha: 0.3); textClr = textPrimary; }
              return GestureDetector(
                onLongPress: (isFixed && fixedId != null) ? () => _fixedSlotMenu(fixedId, label) : null,
                child: Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12), border: Border.all(color: border)),
                child: Row(children: [
                  SizedBox(width: 120, child: Text(label, textDirection: TextDirection.ltr, style: TextStyle(color: textClr, fontWeight: FontWeight.w900, fontSize: 15))),
                  if (isBooked)        _badge(tr('תפוס','BOOKED'), colorWarning)
                  else if (isFixed)    Flexible(child: _badge('${fixedKindLabel(fixedBlock['kind'] as String?)} · ${fixedReason ?? ''}', fixedClr))
                  else if (schoolName != null) Flexible(child: _badge(schoolName, Colors.blue))
                  else if (isBlocked)  _badge(tr('חסום','BLOCKED'), Colors.red)
                  else if (freedFixed != null) _badge(tr('פנוי · הקבועים לא מגיעים', 'FREE · fixed group off'), accentGreen)
                  else                 _badge(tr('פנוי','FREE'), accentGreen),
                  const Spacer(),
                  if (isFixed) ...[
                    Semantics(identifier: 'fixed_options_$label', container: true, button: true, child: TextButton(
                      onPressed: fixedId != null ? () => _fixedSlotMenu(fixedId, label) : null,
                      child: Text(tr('אפשרויות', 'Options'), style: TextStyle(color: fixedClr, fontWeight: FontWeight.w800, fontSize: 12)),
                    )),
                  ] else if (schoolName != null) ...[
                    Text(tr('אימון', 'Training'), style: const TextStyle(color: Colors.blue, fontSize: 12, fontWeight: FontWeight.w700)),
                  ] else if (!isBooked) ...[
                    if (freedFixed != null)
                      IconButton(
                        icon: const Icon(Icons.undo_rounded, size: 18),
                        color: Colors.purple,
                        tooltip: tr('החזר לקבוע', 'Back to fixed'),
                        onPressed: () => _setFixedFree(freedFixed['id'] as String, _days[_selDay]['date']!, false),
                      ),
                    IconButton(icon: const Icon(Icons.edit_outlined, size: 18), color: textSecondary, tooltip: tr('שינוי השעות', 'Change times'), onPressed: () => _editSlot(slot, slots.indexOf(slot), bookedLabels, slots)),
                    if (simple)
                      TextButton(
                        onPressed: () => _toggleBlock(slot, isBlocked, bookedLabels),
                        child: Text(isBlocked ? tr('פתח', 'Open') : tr('סגור שעה', 'Close'),
                          style: TextStyle(color: isBlocked ? accentGreen : Colors.red, fontWeight: FontWeight.w800, fontSize: 12)),
                      )
                    else
                      IconButton(icon: Icon(isBlocked ? Icons.lock_open_outlined : Icons.block_outlined, size: 18), color: isBlocked ? accentGreen : Colors.red, onPressed: () => _toggleBlock(slot, isBlocked, bookedLabels)),
                  ] else ...[
                    Builder(builder: (ctx) {
                      try {
                        final match = bookedDocs.where((d) => d.data()['time'] == label).toList();
                        // Open booking (trial period): several groups at one time.
                        if (match.length > 1) {
                          return TextButton(
                            onPressed: () => showModalBottomSheet<void>(
                              context: context,
                              backgroundColor: cardColor,
                              shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
                              builder: (sheetCtx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
                                ListTile(title: Text(tr('${match.length} הזמנות ב-$label', '${match.length} bookings at $label'),
                                  style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900))),
                                for (final m in match)
                                  ListTile(
                                    leading: Icon(Icons.person_outline, color: colorWarning),
                                    title: Text((m.data()['userName'] as String?) ?? '', style: TextStyle(color: textPrimary)),
                                    subtitle: Text((m.data()['phone'] as String?) ?? '', style: TextStyle(color: textSecondary)),
                                    trailing: Icon(Icons.info_outline, color: accentGreen, size: 18),
                                    onTap: () {
                                      Navigator.pop(sheetCtx);
                                      showBookingDetails(context, m.data(), isAdmin: true, docId: m.id);
                                    }),
                                const SizedBox(height: spaceSm),
                              ])),
                            ),
                            child: Text(tr('${match.length} הזמנות · פרטים', '${match.length} bookings · details'),
                              style: TextStyle(color: colorWarning, fontWeight: FontWeight.w800, fontSize: 12)),
                          );
                        }
                        if (match.isNotEmpty) {
                          final bookingData = match.first.data();
                          final count = ((bookingData['players'] as List?) ?? []).length;
                          final phone = bookingData['phone'] as String? ?? '';
                          if (simple) {
                            return TextButton(
                              onPressed: () => showBookingDetails(context, bookingData, isAdmin: true, docId: match.first.id),
                              child: Text('${(bookingData['userName'] as String?) ?? ''} · ${tr('פרטים', 'Details')}',
                                style: TextStyle(color: colorWarning, fontWeight: FontWeight.w800, fontSize: 12)),
                            );
                          }
                          return GestureDetector(
                            onTap: () => showBookingDetails(context, bookingData, isAdmin: true, docId: match.first.id),
                            child: Row(children: [
                              if (phone.isNotEmpty) ...[Text(phone, style: TextStyle(color: accentGreen, fontSize: 11)), const SizedBox(width: 4)],
                              Text('$count/${bookingData['maxPlayers'] ?? 15}', style: TextStyle(color: textSecondary, fontSize: 12)),
                              const SizedBox(width: 4),
                              Icon(Icons.info_outline, color: accentGreen, size: 16),
                            ]),
                          );
                        }
                        return Text(tr('תפוס','booked'), style: TextStyle(color: textSecondary, fontSize: 12));
                      } catch (_) { return Text(tr('תפוס','booked'), style: TextStyle(color: textSecondary, fontSize: 12)); }
                    }),
                  ],
                ]),
              ),
              );
            }).toList()),
            const SizedBox(height: 8),
            if (!simple) Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.blue.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.blue.withValues(alpha: 0.2))),
              child: Row(children: [const Icon(Icons.info_outline, color: Colors.blue, size: 14), const SizedBox(width: 8), Expanded(child: Text('${tr('ערוך','Edit')} · ${tr('חסום/בטל','Block')} · ${tr('לחץ לפרטים וביטול','Tap for details and cancel')}', style: const TextStyle(color: Colors.blue, fontSize: 11)))])),
          ]);
        },
      ),
    );
    },
  );
    },
  );
  }

  Widget _dot(Color c, String l) => Row(children: [Container(width: 8, height: 8, decoration: BoxDecoration(color: c, shape: BoxShape.circle)), const SizedBox(width: 3), Text(l, style: TextStyle(color: textSecondary, fontSize: 10))]);
  Widget _badge(String t, Color c) => Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), decoration: BoxDecoration(color: c.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(6), border: Border.all(color: c.withValues(alpha: 0.4))), child: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c, fontSize: 10, fontWeight: FontWeight.w900)));
}

// ==================== COURT ADMIN (one or more courts) ====================
/// The court admin's app, made for people who are not technical: a bottom
/// bar with plain-language tabs, and today's bookings first.
/// Shown to someone listed as a court admin whose email isn't verified yet.
class CourtAdminVerifyScreen extends StatefulWidget {
  /// A kids-school coach rather than a court manager (only the wording changes).
  final bool coach;
  const CourtAdminVerifyScreen({super.key, this.coach = false});
  @override State<CourtAdminVerifyScreen> createState() => _CourtAdminVerifyScreenState();
}

class _CourtAdminVerifyScreenState extends State<CourtAdminVerifyScreen> with WidgetsBindingObserver {
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Coming back from the mail app checks again on its own.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check(quiet: true);
  }

  void _snack(String text, Color color) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), backgroundColor: color));

  Future<void> _check({bool quiet = false}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || _checking) return;
    setState(() => _checking = true);
    try {
      final next = await homeScreenForUser(user);
      if (!mounted) return;
      if (next is CourtAdminVerifyScreen) {
        if (!quiet) _snack(tr('עדיין לא אומת. לחץ על הקישור במייל ונסה שוב', 'Not verified yet. Open the link in the email and try again'), colorWarning);
      } else {
        Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => next), (route) => false);
      }
    } catch (_) {
      if (mounted && !quiet) _snack(tr('לא הצלחנו לבדוק, נסה שוב', "Couldn't check, please try again"), colorError);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _resend() async {
    try {
      await FirebaseAuth.instance.currentUser?.sendEmailVerification();
      if (mounted) _snack(tr('נשלח שוב. בדוק גם בספאם', 'Sent again. Check spam too'), accentGreen);
    } catch (_) {
      if (mounted) _snack(tr('אפשר לשלוח שוב בעוד כמה דקות', 'You can resend in a few minutes'), colorWarning);
    }
  }

  @override
  Widget build(BuildContext context) {
    final email = FirebaseAuth.instance.currentUser?.email ?? '';
    return Scaffold(
      backgroundColor: bgColor,
      body: SafeArea(child: Center(child: SingleChildScrollView(
        padding: const EdgeInsets.all(spaceLg),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Semantics(
            identifier: 'court_admin_verify_screen',
            container: true,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Icon(Icons.mark_email_unread_outlined, color: accentGreen, size: 64),
              const SizedBox(height: spaceMd),
              Text(widget.coach ? tr('אתה מאמן בבית הספר! עוד צעד אחד', "You're a school coach! One more step") : tr('אתה מנהל מגרש! עוד צעד אחד', "You're a court manager! One more step"),
                textAlign: TextAlign.center,
                style: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900)),
              const SizedBox(height: spaceSm),
              Text(tr('שלחנו מייל אימות אל:', 'We sent a verification email to:'),
                textAlign: TextAlign.center, style: TextStyle(color: textSecondary, fontSize: 14)),
              Text(email, textAlign: TextAlign.center, textDirection: TextDirection.ltr,
                style: TextStyle(color: textPrimary, fontSize: 15, fontWeight: FontWeight.w800)),
              const SizedBox(height: spaceSm),
              Text(tr('פתח את המייל (בדוק גם בספאם), לחץ על הקישור, וחזור לכאן.',
                      'Open the email (check spam too), tap the link, and come back here.'),
                textAlign: TextAlign.center, style: TextStyle(color: textSecondary, fontSize: 14, height: 1.4)),
              const SizedBox(height: spaceLg),
              appPrimaryButton(
                label: _checking ? tr('בודק...', 'Checking...') : widget.coach ? tr('אימתתי — פתח את הקבוצות שלי', "I've verified — open my groups") : tr('אימתתי — פתח את ניהול המגרש', "I've verified — open my court"),
                icon: _checking ? null : Icons.check_rounded,
                onPressed: _checking ? null : _check,
                identifier: 'court_admin_verify_check',
              ),
              const SizedBox(height: spaceSm),
              OutlinedButton.icon(
                onPressed: _resend,
                icon: Icon(Icons.refresh_rounded, color: accentGreen),
                label: Text(tr('שלח את המייל שוב', 'Send the email again'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: accentGreen.withValues(alpha: 0.5)),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                ),
              ),
              const SizedBox(height: spaceMd),
              TextButton(
                onPressed: () async {
                  await forgetPushToken();
                  await FirebaseAuth.instance.signOut();
                  if (!context.mounted) return;
                  Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const LoginScreen()), (route) => false);
                },
                child: Text(tr('התנתק', 'Sign out'), style: TextStyle(color: textSecondary)),
              ),
            ]),
          ),
        ),
      ))),
    );
  }
}

/// Top of the court admin screen: a red "players can't see your court yet"
/// banner until a price is set, otherwise a small "court settings" row.
class _CourtSetupBar extends StatelessWidget {
  final Map<String, dynamic> court;
  final VoidCallback onSaved;
  const _CourtSetupBar({required this.court, required this.onSaved});

  Future<void> _open(BuildContext context) async {
    final saved = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => CourtSettingsScreen(court: court)));
    if (saved == true) onSaved();
  }

  @override
  Widget build(BuildContext context) {
    final ready = courtIsReady(court);
    final price = (court['pricePerHour'] as num?)?.round();
    final summary = [
      if (price != null) '₪$price / ${tr('שעה', 'hour')}',
      '${court['openTime'] ?? '08:00'}–${court['closeTime'] ?? '23:00'}',
      slotLengthLabel((court['slotMinutes'] as int?) ?? (sportDefaults[sportOf(court)]!['defaultSlotMinutes'] as int)),
      tr('עד ${courtMaxPlayers(court)} שחקנים', 'up to ${courtMaxPlayers(court)} players'),
    ].join('  ·  ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceMd, 0),
      child: Semantics(
        identifier: ready ? 'court_settings_open' : 'court_setup_needed',
        button: true,
        container: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(radiusMd),
          onTap: () => _open(context),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: spaceMd, vertical: 12),
            decoration: BoxDecoration(
              color: ready ? cardColor : colorError.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(radiusMd),
              border: Border.all(color: ready ? borderColor : colorError, width: ready ? 1 : 2),
            ),
            child: Row(children: [
              Icon(ready ? Icons.settings_outlined : Icons.warning_amber_rounded, color: ready ? textSecondary : colorError),
              const SizedBox(width: spaceSm),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(ready ? tr('הגדרות המגרש', 'Court settings') : tr('קבע מחיר ושעות פתיחה', 'Set the price and opening hours'),
                  style: TextStyle(color: ready ? textPrimary : colorError, fontWeight: FontWeight.w900, fontSize: 14)),
                const SizedBox(height: 2),
                Text(ready ? summary : tr('השחקנים לא רואים את המגרש עד שתקבע מחיר', "Players can't see the court until you set a price"),
                  style: TextStyle(color: textSecondary, fontSize: 12)),
              ])),
              Icon(Icons.chevron_left_rounded, color: textSecondary),
            ]),
          ),
        ),
      ),
    );
  }
}

/// "Booking link": the court admin sends players a link that opens right on
/// this court's booking page (WhatsApp, copy, share, or a QR code to hang up).
class _CourtLinkBar extends StatelessWidget {
  final Map<String, dynamic> court;
  const _CourtLinkBar({required this.court});

  void _qr(BuildContext context, String link, String name) {
    showDialog(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: cardColor,
      title: Text(name, textAlign: TextAlign.center, style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(radiusMd)),
          child: QrImageView(data: link, size: 220, backgroundColor: Colors.white, padding: EdgeInsets.zero),
        ),
        const SizedBox(height: spaceSm),
        Text(tr('סורקים במצלמה ומגיעים ישר להזמנת המגרש. אפשר לצלם מסך ולהדפיס.',
            'Scan with the camera to book this court. Take a screenshot to print it.'),
          textAlign: TextAlign.center, style: TextStyle(color: textSecondary, fontSize: 12)),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('סגור', 'Close')))],
    ));
  }

  @override
  Widget build(BuildContext context) {
    final id = court['id'] as String;
    final name = (court['name'] as String?) ?? '';
    final link = courtBookingLink(id);
    final message = tr('להזמנת $name בקליק: $link', 'Book $name in one tap: $link');
    Widget btn(String sid, IconData icon, String label, Color color, VoidCallback onTap) => Semantics(
      identifier: sid, button: true, container: true,
      child: TextButton.icon(
        onPressed: onTap,
        style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8), visualDensity: VisualDensity.compact),
        icon: Icon(icon, size: 18, color: color),
        label: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 13)),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(spaceMd, spaceXs, spaceMd, 0),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: spaceSm, vertical: 4),
        decoration: BoxDecoration(
          color: colorInfo.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(radiusMd),
          border: Border.all(color: colorInfo.withValues(alpha: 0.3)),
        ),
        child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.link_rounded, color: colorInfo, size: 20),
              const SizedBox(width: 6),
              Text(tr('קישור להזמנה ישירה', 'Direct booking link'),
                style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, fontSize: 14)),
            ]),
          ),
          btn('court_link_whatsapp', Icons.chat_rounded, tr('וואטסאפ', 'WhatsApp'), const Color(0xFF25D366), () => sendWhatsApp(context, message)),
          btn('court_link_copy', Icons.copy_rounded, tr('העתק', 'Copy'), colorInfo, () async {
            await Clipboard.setData(ClipboardData(text: link));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('הקישור הועתק', 'Link copied')), backgroundColor: accentGreen));
            }
          }),
          btn('court_link_share', Icons.share_outlined, tr('שתף', 'Share'), colorInfo, () async {
            try {
              await SharePlus.instance.share(ShareParams(text: message, subject: name));
            } catch (_) {
              await Clipboard.setData(ClipboardData(text: link));
            }
          }),
          btn('court_link_qr', Icons.qr_code_2_rounded, 'QR', textPrimary, () => _qr(context, link, name)),
        ]),
      ),
    );
  }
}

/// Court settings: add / remove photos (saved right away).
class CourtPhotosEditor extends StatefulWidget {
  final String courtId;
  const CourtPhotosEditor({super.key, required this.courtId});
  @override State<CourtPhotosEditor> createState() => _CourtPhotosEditorState();
}

class _CourtPhotosEditorState extends State<CourtPhotosEditor> {
  List<String> _photos = [];
  List<String> _thumbs = [];
  bool _loading = true;
  bool _busy = false;

  DocumentReference<Map<String, dynamic>> get _doc =>
      FirebaseFirestore.instance.collection('court_photos').doc(widget.courtId);

  @override
  void initState() {
    super.initState();
    _doc.get().then((d) {
      if (!mounted) return;
      setState(() {
        final lists = courtPhotoLists(d.data());
        _photos = lists.$1;
        _thumbs = lists.$2;
        _loading = false;
      });
    }).catchError((_) { if (mounted) setState(() => _loading = false); });
  }

  Future<void> _save(List<String> photos, List<String> thumbs) async {
    final batch = FirebaseFirestore.instance.batch()
      ..set(_doc, {'urls': photos, 'thumbUrls': thumbs, 'updatedAt': DateTime.now().toIso8601String()})
      ..update(FirebaseFirestore.instance.collection('stadiums').doc(widget.courtId),
          {'thumbUrl': thumbs.isEmpty ? FieldValue.delete() : thumbs.first, 'thumb': FieldValue.delete()});
    await batch.commit().timeout(const Duration(seconds: 30));
    final court = stadiumById(widget.courtId);
    if (court != null) {
      court.remove('thumb');
      if (thumbs.isEmpty) { court.remove('thumbUrl'); } else { court['thumbUrl'] = thumbs.first; }
    }
    if (mounted) setState(() { _photos = photos; _thumbs = thumbs; });
  }

  Future<void> _add() async {
    setState(() => _busy = true);
    try {
      final p = await pickCourtPhoto(widget.courtId);
      if (p != null) await _save([..._photos, p.$1], [..._thumbs, p.$2]);
    } catch (e) {
      if (mounted) showAppError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(int i) async {
    setState(() => _busy = true);
    try {
      final gone = [_photos[i], _thumbs[i]];
      await _save([..._photos]..removeAt(i), [..._thumbs]..removeAt(i));
      await deleteCourtPhotoFiles(gone);
    } catch (e) {
      if (mounted) showAppError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _makeFirst(int i) async {
    if (i == 0) return;
    setState(() => _busy = true);
    try {
      final p = [..._photos], t = [..._thumbs];
      p.insert(0, p.removeAt(i));
      t.insert(0, t.removeAt(i));
      await _save(p, t);
    } catch (e) {
      if (mounted) showAppError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Padding(padding: EdgeInsets.all(spaceMd), child: Center(child: CircularProgressIndicator()));
    final canAdd = _thumbs.length < kMaxCourtPhotos && !_busy;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: spaceSm,
        crossAxisSpacing: spaceSm,
        childAspectRatio: 4 / 3,
        children: [
          for (var i = 0; i < _thumbs.length; i++)
            Semantics(identifier: 'court_photo_$i', container: true, child: ClipRRect(
              borderRadius: BorderRadius.circular(radiusMd),
              child: Stack(fit: StackFit.expand, children: [
                courtPhoto(_thumbs[i]),
                if (i == 0)
                  PositionedDirectional(top: 6, start: 6, child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: accentGreen, borderRadius: BorderRadius.circular(10)),
                    child: Text(tr('תמונה ראשית', 'Cover'), style: TextStyle(color: onAccent, fontSize: 11, fontWeight: FontWeight.w800)),
                  ))
                else
                  PositionedDirectional(top: 4, start: 4, child: Material(
                    color: Colors.black54, shape: const StadiumBorder(),
                    child: InkWell(
                      customBorder: const StadiumBorder(),
                      onTap: _busy ? null : () => _makeFirst(i),
                      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        child: Text(tr('הפוך לראשית', 'Make cover'), style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700))),
                    ),
                  )),
                PositionedDirectional(top: 4, end: 4, child: Material(
                  color: Colors.black54, shape: const CircleBorder(),
                  child: IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: _busy ? null : () => _remove(i),
                    icon: const Icon(Icons.close_rounded, color: Colors.white, size: 18),
                  ),
                )),
              ]),
            )),
          if (_thumbs.length < kMaxCourtPhotos)
            Semantics(identifier: 'court_photo_add', button: true, container: true, child: InkWell(
              borderRadius: BorderRadius.circular(radiusMd),
              onTap: canAdd ? _add : null,
              child: Container(
                decoration: BoxDecoration(
                  color: accentGreen.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(radiusMd),
                  border: Border.all(color: accentGreen.withValues(alpha: 0.5)),
                ),
                child: Center(child: _busy
                    ? const CircularProgressIndicator()
                    : Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.add_a_photo_outlined, color: accentGreen, size: 30),
                        const SizedBox(height: 6),
                        Text(tr('הוסף תמונה', 'Add photo'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
                      ])),
              ),
            )),
        ],
      ),
      const SizedBox(height: 6),
      Text(tr('עד $kMaxCourtPhotos תמונות. הראשונה מופיעה בכרטיס המגרש בדף הבית. התמונות נשמרות מיד.',
              'Up to $kMaxCourtPhotos photos. The first shows on the Home card. Photos save right away.'),
        style: TextStyle(color: textSecondary, fontSize: 12)),
    ]);
  }
}

/// Court admin sets the hourly price, opening hours and booking length.
class CourtSettingsScreen extends StatefulWidget {
  final Map<String, dynamic> court;
  const CourtSettingsScreen({super.key, required this.court});
  @override State<CourtSettingsScreen> createState() => _CourtSettingsScreenState();
}

class _CourtSettingsScreenState extends State<CourtSettingsScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _priceCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _addressCtrl;
  late final TextEditingController _mapsCtrl;
  late Set<String> _amenities;
  late int _slotMinutes;
  late int _maxPlayers;
  late bool _payCash;
  late bool _payPaybox;
  late final TextEditingController _payboxCtrl;
  late String _open;
  late String _close;
  bool _saving = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    final c = widget.court;
    _maxPlayers = courtMaxPlayers(c);
    _payCash = c['payCash'] != false;
    _payPaybox = c['payPaybox'] == true;
    _payboxCtrl = TextEditingController(text: payboxLinkOf(c));
    final p = (c['pricePerHour'] as num?)?.round();
    _priceCtrl = TextEditingController(text: p?.toString() ?? '');
    _phoneCtrl = TextEditingController(text: (c['contactPhone'] as String?) ?? '');
    _addressCtrl = TextEditingController(text: courtAddress(c));
    _mapsCtrl = TextEditingController(text: courtMapsLink(c));
    _amenities = courtAmenities(c).toSet();
    final options = (sportDefaults[sportOf(c)]!['slotOptions'] as List).cast<int>();
    final m = (c['slotMinutes'] as int?) ?? (sportDefaults[sportOf(c)]!['defaultSlotMinutes'] as int);
    _slotMinutes = options.contains(m) ? m : options.first;
    _open = kCourtTimes.contains(c['openTime']) ? c['openTime'] as String : '08:00';
    _close = kCourtTimes.contains(c['closeTime']) ? c['closeTime'] as String : '23:00';
  }

  @override
  void dispose() {
    _priceCtrl.dispose();
    _phoneCtrl.dispose();
    _addressCtrl.dispose();
    _mapsCtrl.dispose();
    _payboxCtrl.dispose();
    super.dispose();
  }

  Widget _timeDropdown(String label, String id, String value, List<String> items, ValueChanged<String> onChanged) =>
      Semantics(
        identifier: id,
        container: true,
        child: DropdownButtonFormField<String>(
          value: value,
          items: [for (final t in items) DropdownMenuItem(value: t, child: Text(t, textDirection: TextDirection.ltr))],
          isExpanded: true,
          dropdownColor: cardColor,
          style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w700),
          decoration: InputDecoration(
            labelText: label,
            labelStyle: TextStyle(color: textSecondary),
            filled: true,
            fillColor: cardColor,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
          ),
          onChanged: (v) { if (v != null) onChanged(v); },
        ),
      );

  Future<void> _save() async {
    setState(() => _error = '');
    if (!_formKey.currentState!.validate()) return;
    if (buildSlotsBetween(_open, _close, _slotMinutes).isEmpty) {
      setState(() => _error = tr('בין שעת הפתיחה לסגירה אין מספיק זמן להזמנה אחת', 'The opening hours are too short for one booking'));
      return;
    }
    if (!_payCash && !_payPaybox) {
      setState(() => _error = tr('בחר לפחות דרך תשלום אחת', 'Choose at least one way to pay'));
      return;
    }
    if (_payPaybox && _payboxCtrl.text.trim().isEmpty) {
      setState(() => _error = tr('הדבק את קישור התשלום שלך מ-PayBox', 'Paste your PayBox payment link'));
      return;
    }
    final pricePerHour = int.parse(_priceCtrl.text.trim());
    setState(() => _saving = true);
    try {
      await FirebaseFirestore.instance.collection('stadiums').doc(widget.court['id'] as String).update({
        'pricePerHour': pricePerHour,
        'price': priceForSlot(pricePerHour, _slotMinutes),
        'openTime': _open,
        'closeTime': _close,
        'slotMinutes': _slotMinutes,
        'maxPlayers': _maxPlayers,
        'contactPhone': _phoneCtrl.text.trim(),
        'address': _addressCtrl.text.trim(),
        'mapsLink': _mapsCtrl.text.trim(),
        'amenities': kAmenities.keys.where(_amenities.contains).toList(),
        'payCash': _payCash,
        'payPaybox': _payPaybox,
        'payboxLink': _payboxCtrl.text.trim(),
      }).timeout(const Duration(seconds: 15));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('נשמר ✓', 'Saved ✓')),
        backgroundColor: accentGreen,
      ));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final options = (sportDefaults[sportOf(widget.court)]!['slotOptions'] as List).cast<int>();
    final price = int.tryParse(_priceCtrl.text.trim());
    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: bgColor,
        foregroundColor: textPrimary,
        title: Semantics(identifier: 'court_settings_screen', container: true,
          child: Text('${tr('הגדרות', 'Settings')} — ${widget.court['name']}', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900))),
      ),
      // Phone: one column. Computer: two columns side by side.
      body: LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth >= 1000;
        final colA = <Widget>[
          choiceLabel(tr('טלפון של המגרש', "Court's phone")),
          appTextField(
            controller: _phoneCtrl,
            label: tr('טלפון ליצירת קשר', 'Contact phone'),
            icon: Icons.phone_outlined,
            keyboardType: TextInputType.phone,
            identifier: 'court_settings_phone',
          ),
          const SizedBox(height: 4),
          Text(tr('שחקן שכבר הזמין היום ורוצה עוד שעה יתבקש להתקשר למספר הזה.',
                  'A player who already booked today and wants another time is asked to call this number.'),
            style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: spaceLg),
          choiceLabel(tr('מחיר לשעה', 'Price per hour')),
          appTextField(
            controller: _priceCtrl,
            label: tr('מחיר לשעה (₪)', 'Price per hour (₪)'),
            icon: Icons.payments_outlined,
            keyboardType: TextInputType.number,
            identifier: 'court_settings_price',
            validator: (v) {
              final n = int.tryParse((v ?? '').trim());
              return (n == null || n <= 0) ? tr('כתוב מחיר במספרים, למשל 300', 'Enter a number, e.g. 300') : null;
            },
          ),
          const SizedBox(height: spaceLg),
          choiceLabel(tr('כמה זמן כל הזמנה?', 'How long is each booking?')),
          Semantics(identifier: 'court_settings_slot', container: true, child: choiceRow<int>(
            [for (final m in options) (m, slotLengthLabel(m))],
            _slotMinutes,
            (m) => setState(() => _slotMinutes = m),
          )),
          if (price != null && price > 0) ...[
            const SizedBox(height: 6),
            Text(tr('מחיר להזמנה של ${slotLengthLabel(_slotMinutes)}: ₪${priceForSlot(price, _slotMinutes)}',
                    'Price for ${slotLengthLabel(_slotMinutes)}: ₪${priceForSlot(price, _slotMinutes)}'),
              style: TextStyle(color: accentGreen, fontSize: 13, fontWeight: FontWeight.w700)),
          ],
          const SizedBox(height: spaceLg),
          choiceLabel(tr('איך משלמים לך?', 'How do players pay you?')),
          Container(
            decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusMd), border: Border.all(color: borderColor)),
            child: Column(children: [
              Semantics(identifier: 'court_settings_pay_cash', container: true, child: SwitchListTile(
                value: _payCash,
                activeColor: accentGreen,
                onChanged: (v) => setState(() => _payCash = v),
                secondary: Icon(Icons.payments_outlined, color: accentGreen),
                title: Text(tr('מזומן במגרש', 'Cash at the court'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
              )),
              Divider(height: 1, color: borderColor),
              Semantics(identifier: 'court_settings_pay_paybox', container: true, child: SwitchListTile(
                value: _payPaybox,
                activeColor: accentGreen,
                onChanged: (v) => setState(() => _payPaybox = v),
                secondary: Icon(Icons.phone_iphone, color: const Color(0xFF00A3E0)),
                title: Text('PayBox', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
                subtitle: Text(tr('השחקן משלם מראש בקישור שלך', 'The player pays ahead with your link'),
                  style: TextStyle(color: textSecondary, fontSize: 12)),
              )),
              if (_payPaybox)
                Padding(
                  padding: const EdgeInsets.fromLTRB(spaceSm, 0, spaceSm, spaceSm),
                  child: appTextField(
                    controller: _payboxCtrl,
                    label: tr('קישור התשלום שלך מ-PayBox', 'Your PayBox payment link'),
                    icon: Icons.link,
                    keyboardType: TextInputType.url,
                    identifier: 'court_settings_paybox_link',
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 4),
          Text(tr('רק מי שמזמין משלם על כל ההזמנה. חברים שמצטרפים מתחשבנים איתו, לא איתך. כשהכסף אצלך, סמן "שולם" בהזמנה.',
                  'Only the person who books pays, for the whole booking. Friends who join settle with them, not you. When you have the money, mark the booking "paid".'),
            style: TextStyle(color: textSecondary, fontSize: 12, height: 1.4)),
          const SizedBox(height: spaceLg),
          choiceLabel(tr('כמה שחקנים בהזמנה אחת?', 'How many players per booking?')),
          Semantics(identifier: 'court_settings_players', container: true, child: Container(
            padding: const EdgeInsets.symmetric(horizontal: spaceSm, vertical: 6),
            decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusMd), border: Border.all(color: borderColor)),
            child: Row(children: [
              IconButton(
                onPressed: _maxPlayers > 2 ? () => setState(() => _maxPlayers--) : null,
                icon: Icon(Icons.remove_circle_outline, color: _maxPlayers > 2 ? accentGreen : textTertiary, size: 30),
              ),
              Expanded(child: Text(tr('$_maxPlayers שחקנים', '$_maxPlayers players'), textAlign: TextAlign.center,
                style: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900))),
              IconButton(
                onPressed: _maxPlayers < 30 ? () => setState(() => _maxPlayers++) : null,
                icon: Icon(Icons.add_circle_outline, color: _maxPlayers < 30 ? accentGreen : textTertiary, size: 30),
              ),
            ]),
          )),
          const SizedBox(height: 4),
          Text(tr('ההזמנה מתמלאת כשמגיעים למספר הזה. ברירת מחדל: פאדל וטניס 4, כדורגל 15.',
                  'A booking is full at this number. Default: padel and tennis 4, football 15.'),
            style: TextStyle(color: textSecondary, fontSize: 12)),
        ];
        final colB = <Widget>[
          choiceLabel(tr('שעות פתיחה', 'Opening hours')),
          Row(children: [
            Expanded(child: _timeDropdown(tr('פותחים ב-', 'Opens at'), 'court_settings_open', _open,
              kCourtTimes.where((t) => t != '00:00').toList(), (t) => setState(() => _open = t))),
            const SizedBox(width: spaceSm),
            Expanded(child: _timeDropdown(tr('סוגרים ב-', 'Closes at'), 'court_settings_close', _close,
              kCourtTimes, (t) => setState(() => _close = t))),
          ]),
          const SizedBox(height: spaceLg),
          choiceLabel(tr('איפה המגרש?', 'Where is the court?')),
          appTextField(
            controller: _addressCtrl,
            label: tr('כתובת, למשל: פאולוס השישי 12, נצרת', 'Address, e.g. 12 Main St, Nazareth'),
            icon: Icons.place_outlined,
            identifier: 'court_settings_address',
          ),
          const SizedBox(height: spaceSm),
          appTextField(
            controller: _mapsCtrl,
            label: tr('קישור מ-Waze או Google Maps (לא חובה)', 'Waze or Google Maps link (optional)'),
            icon: Icons.link,
            keyboardType: TextInputType.url,
            identifier: 'court_settings_maps',
          ),
          const SizedBox(height: 4),
          Text(tr('השחקנים יקבלו כפתור "נווט" ב-Waze וב-Google Maps.', 'Players get a "Navigate" button for Waze and Google Maps.'),
            style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: spaceLg),
          choiceLabel(tr('מה יש במגרש?', 'What does the court have?')),
          Semantics(identifier: 'court_settings_amenities', container: true, child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in kAmenities.entries)
              FilterChip(
                selected: _amenities.contains(e.key),
                onSelected: (v) => setState(() => v ? _amenities.add(e.key) : _amenities.remove(e.key)),
                avatar: Icon(e.value.$3, size: 16, color: _amenities.contains(e.key) ? onAccent : accentGreen),
                label: Text(tr(e.value.$1, e.value.$2)),
                showCheckmark: false,
                selectedColor: accentGreen,
                backgroundColor: cardColor,
                labelStyle: TextStyle(color: _amenities.contains(e.key) ? onAccent : textPrimary, fontWeight: FontWeight.w700),
                side: BorderSide(color: _amenities.contains(e.key) ? accentGreen : borderColor),
              ),
          ])),
        ];
        return Center(child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: wide ? 1100 : 520),
          child: Form(key: _formKey, child: ListView(padding: const EdgeInsets.all(spaceMd), children: [
            if (wide)
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: colA)),
                const SizedBox(width: spaceXl),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: colB)),
              ])
            else ...[...colA, const SizedBox(height: spaceLg), ...colB],
          if (_error.isNotEmpty) ...[
            const SizedBox(height: spaceSm),
            Text(_error, style: TextStyle(color: colorError, fontWeight: FontWeight.w700)),
          ],
          const SizedBox(height: spaceLg),
          appPrimaryButton(
            label: _saving ? tr('שומר...', 'Saving...') : tr('שמור', 'Save'),
            icon: _saving ? null : Icons.check_rounded,
            onPressed: _saving ? null : _save,
            identifier: 'court_settings_save',
          ),
          const SizedBox(height: spaceSm),
          adminHint(tr('שינוי אורך ההזמנה או השעות לא משנה הזמנות שכבר נקבעו.', "Changing the length or hours doesn't change existing bookings.")),
          const SizedBox(height: spaceXl),
          choiceLabel(tr('תמונות המגרש', 'Court photos')),
          CourtPhotosEditor(courtId: widget.court['id'] as String),
          const SizedBox(height: spaceXl),
          ])),
        ));
      }),
    );
  }
}

class CourtAdminScreen extends StatefulWidget {
  final List<String> stadiumIds;
  const CourtAdminScreen({super.key, required this.stadiumIds});
  @override State<CourtAdminScreen> createState() => _CourtAdminScreenState();
}

class _CourtAdminScreenState extends State<CourtAdminScreen> {
  bool _loaded = false;
  int _courtIdx = 0;
  String _tab = 'today';

  @override
  void initState() {
    super.initState();
    loadCatalog().then((_) { if (mounted) setState(() => _loaded = true); });
  }

  Widget _title(String text) => Semantics(
        identifier: 'court_admin_screen',
        container: true,
        child: Text(text, style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
      );

  Widget _navItem(String id, IconData icon, String label) {
    final sel = _tab == id;
    return Expanded(
      child: Semantics(
        identifier: 'admin_tab_$id',
        button: true,
        selected: sel,
        container: true,
        child: InkWell(
          onTap: () => setState(() => _tab = id),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                decoration: BoxDecoration(
                  color: sel ? accentGreen.withValues(alpha: 0.15) : Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(icon, size: 24, color: sel ? accentGreen : textSecondary),
              ),
              const SizedBox(height: 3),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, fontWeight: sel ? FontWeight.w800 : FontWeight.w600, color: sel ? accentGreen : textSecondary)),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return Scaffold(backgroundColor: bgColor, appBar: AdminAppBar(title: _title(tr('ניהול המגרש', 'MY COURT'))), body: appLoading());
    }
    final courts = allStadiums.where((s) => widget.stadiumIds.contains(s['id'])).toList();
    if (courts.isEmpty) {
      return Scaffold(
        backgroundColor: bgColor,
        appBar: AdminAppBar(title: _title(tr('ניהול המגרש', 'MY COURT'))),
        body: appEmptyState(
          icon: Icons.sports_tennis,
          title: tr('אין מגרשים פעילים', 'No active courts'),
          subtitle: tr('פנה לבעל המערכת', 'Contact the app owner'),
        ),
      );
    }
    if (_courtIdx >= courts.length) _courtIdx = 0;
    final court = courts[_courtIdx];
    final id = court['id'] as String;
    final name = court['name'] as String;
    final price = (court['price'] as num?)?.round() ?? 0;
    final venue = venueForStadium(id);
    if (_tab == 'school' || _tab == 'reports') _tab = 'more';

    final Widget body;
    switch (_tab) {
      case 'schedule':
        body = AdminStadiumTab(key: ValueKey('sched_$id'), stadiumName: name, stadiumId: id, price: price, limitedTools: true, mode: AdminTabMode.schedule);
        break;
      case 'requests':
        body = FixedRequestsAdminView(key: ValueKey('req_$id'), court: court);
        break;
      case 'customers':
        // Free for every venue.
        body = CrmHome(key: ValueKey('crm_${venue?['id']}'), venueId: venue?['id'] as String? ?? '');
        break;
      case 'more':
        body = VenueMoreView(key: ValueKey('more_$id'), court: court, venue: venue,
          onChanged: () => loadCatalog().then((_) { if (mounted) setState(() {}); }));
        break;
      default:
        body = CourtBookingsView(key: ValueKey('today_$id'), court: court, onOpenRequests: () => setState(() => _tab = 'requests'));
    }

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AdminAppBar(title: _title((venue?['name'] as String?) ?? tr('ניהול המגרש', 'MY COURT'))),
      // On a computer the page uses the screen (up to kAdminMaxWidth); lists go two per row.
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: kAdminMaxWidth), child: Column(children: [
        if (courts.length > 1)
          SizedBox(
            height: 56,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: spaceMd, vertical: 8),
              children: [
                for (var i = 0; i < courts.length; i++)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: Semantics(
                      identifier: 'admin_court_${courts[i]['id']}',
                      button: true,
                      selected: i == _courtIdx,
                      container: true,
                      child: ChoiceChip(
                        selected: i == _courtIdx,
                        onSelected: (_) => setState(() => _courtIdx = i),
                        avatar: Icon(sportIcon(sportOf(courts[i])), size: 16, color: i == _courtIdx ? bgColor : accentGreen),
                        label: Text(courts[i]['name'] as String),
                        showCheckmark: false,
                        labelStyle: TextStyle(color: i == _courtIdx ? bgColor : textPrimary, fontWeight: FontWeight.w800),
                        selectedColor: accentGreen,
                        backgroundColor: cardColor,
                        side: BorderSide(color: i == _courtIdx ? accentGreen : borderColor),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        _CourtSetupBar(court: court, onSaved: () => loadCatalog().then((_) { if (mounted) setState(() {}); })),
        if (_tab == 'today' && courtIsReady(court)) _CourtLinkBar(court: court),
        Expanded(child: body),
      ]))),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(color: cardColor, border: Border(top: BorderSide(color: borderColor))),
        child: SafeArea(
          top: false,
          child: Row(children: [
            _navItem('today', Icons.event_note_rounded, tr('הזמנות', 'Bookings')),
            _navItem('schedule', Icons.calendar_month_rounded, tr('לוח שעות', 'Schedule')),
            _navItem('requests', Icons.event_repeat_rounded, tr('בקשות', 'Requests')),
            _navItem('customers', Icons.people_alt_rounded, tr('לקוחות', 'Customers')),
            _navItem('more', Icons.grid_view_rounded, tr('עוד', 'More')),
          ]),
        ),
      ),
    );
  }
}

/// "Today": how many bookings and how much income, then each booking with
/// buttons to call or message the player.
/// "Bookings": everything from today on, one section per day ("Today",
/// "Tomorrow", "Wed 25/11"…), with search by name/phone and a date picker.
class CourtBookingsView extends StatefulWidget {
  final Map<String, dynamic> court;
  final VoidCallback onOpenRequests;
  const CourtBookingsView({super.key, required this.court, required this.onOpenRequests});
  @override State<CourtBookingsView> createState() => _CourtBookingsViewState();
}

class _CourtBookingsViewState extends State<CourtBookingsView> {
  final _searchCtrl = TextEditingController();
  String _search = '';
  /// 'all', 'today', 'tomorrow', 'week' or 'date' (then [_date]).
  String _range = 'all';
  DateTime? _date;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// "Today", "Tomorrow", "Day after tomorrow", else the weekday.
  static String dayTitle(DateTime day) {
    final diff = _day(day).difference(_day(DateTime.now())).inDays;
    if (diff == 0) return tr('היום', 'Today');
    if (diff == 1) return tr('מחר', 'Tomorrow');
    if (diff == 2) return tr('מחרתיים', 'Day after tomorrow');
    const he = ['שני', 'שלישי', 'רביעי', 'חמישי', 'שישי', 'שבת', 'ראשון'];
    const en = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    return isHebrew ? 'יום ${he[day.weekday - 1]}' : en[day.weekday - 1];
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date ?? now,
      firstDate: _day(now),
      lastDate: now.add(const Duration(days: 365)),
      builder: (_, child) => Theme(data: appThemeData(), child: child!),
    );
    if (picked != null) setState(() { _range = 'date'; _date = picked; });
  }

  bool _inRange(DateTime start) {
    final today = _day(DateTime.now());
    final day = _day(start);
    switch (_range) {
      case 'today': return day == today;
      case 'tomorrow': return day == today.add(const Duration(days: 1));
      case 'week': return day.isBefore(today.add(const Duration(days: 7)));
      case 'date': return _date != null && day == _day(_date!);
      default: return true;
    }
  }

  Widget _chip(String id, String label, {IconData? icon}) {
    final sel = _range == id;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 6),
      child: Semantics(
        identifier: 'bookings_filter_$id',
        button: true,
        selected: sel,
        container: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => setState(() { _range = id; if (id != 'date') _date = null; }),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: sel ? accentGreen : cardColor,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: sel ? accentGreen : borderColor),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[Icon(icon, size: 15, color: sel ? bgColor : textSecondary), const SizedBox(width: 4)],
              Text(label, style: TextStyle(color: sel ? bgColor : textPrimary, fontSize: 13, fontWeight: FontWeight.w800)),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _dayHeader(DateTime day, int count, int income) => Padding(
    padding: const EdgeInsets.only(top: spaceMd, bottom: spaceSm),
    child: Row(children: [
      Container(
        width: 46, height: 46,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _day(day) == _day(DateTime.now()) ? accentGreen : cardColor,
          borderRadius: BorderRadius.circular(radiusMd),
          border: Border.all(color: _day(day) == _day(DateTime.now()) ? accentGreen : borderColor),
        ),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text('${day.day}', style: TextStyle(
            color: _day(day) == _day(DateTime.now()) ? bgColor : textPrimary, fontSize: 17, fontWeight: FontWeight.w900, height: 1)),
          Text('/${day.month}', style: TextStyle(
            color: _day(day) == _day(DateTime.now()) ? bgColor : textSecondary, fontSize: 10, fontWeight: FontWeight.w700)),
        ]),
      ),
      const SizedBox(width: spaceSm),
      Expanded(child: Text(dayTitle(day), style: TextStyle(color: textPrimary, fontSize: 17, fontWeight: FontWeight.w900))),
      Text(count == 1 ? tr('הזמנה אחת', '1 booking') : tr('$count הזמנות', '$count bookings'),
        style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w700)),
      const SizedBox(width: 8),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: colorInfo.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(radiusSm)),
        child: Text('₪$income', style: TextStyle(color: colorInfo, fontSize: 12, fontWeight: FontWeight.w900)),
      ),
    ]),
  );

  Widget _bookingTile(QueryDocumentSnapshot<Map<String, dynamic>> d, DateTime start) {
    final b = d.data();
    final phone = (b['phone'] as String? ?? '').trim();
    final userName = (b['userName'] as String? ?? '').trim();
    final players = ((b['players'] as List?) ?? const []).length;
    final over = start.isBefore(DateTime.now().subtract(Duration(minutes: (b['durationMinutes'] as int?) ?? 60)));
    final manual = b['isManual'] == true;
    return Semantics(
      identifier: 'admin_booking_${d.id}',
      container: true,
      child: Opacity(
        opacity: over ? 0.55 : 1,
        child: Container(
          margin: const EdgeInsets.only(bottom: spaceSm),
          padding: const EdgeInsets.all(spaceSm),
          decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusLg), border: Border.all(color: borderColor)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(radiusMd)),
                child: Text((b['time'] as String?) ?? '', textDirection: TextDirection.ltr,
                  style: TextStyle(color: accentGreen, fontSize: 15, fontWeight: FontWeight.w900)),
              ),
              const SizedBox(width: spaceSm),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(userName.isEmpty ? tr('ללא שם', 'No name') : userName, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 2),
                  Text([
                    if ((b['bookingCode'] ?? '').toString().isNotEmpty) '#${b['bookingCode']}',
                    if (phone.isNotEmpty) phone,
                    players == 1 ? tr('שחקן אחד', '1 player') : tr('$players שחקנים', '$players players'),
                    if (manual) tr('נרשם ידנית', 'added by you'),
                    if (over) tr('הסתיים', 'finished'),
                  ].join(' · '), style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w600)),
                ]),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text('₪${bookingAmount(b)}', style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w900)),
                const SizedBox(height: 4),
                _payChip(d),
              ]),
            ]),
            const SizedBox(height: spaceSm),
            Row(children: [
              if (phone.isNotEmpty) ...[
                Expanded(child: adminActionButton('admin_call_${d.id}', Icons.call, tr('התקשר', 'Call'), accentGreen,
                  () => openExternalLink(context, Uri(scheme: 'tel', path: phone)))),
                const SizedBox(width: spaceXs),
                Expanded(child: adminActionButton('admin_whatsapp_${d.id}', Icons.chat, 'WhatsApp', const Color(0xFF25D366),
                  () => sendWhatsApp(context,
                    tr('שלום $userName, לגבי ההזמנה שלך ב-${b['date']} בשעה ${b['time']} ב-${b['stadiumName']}',
                       'Hi $userName, about your booking on ${b['date']} at ${b['time']} at ${b['stadiumName']}'),
                    phone: phone))),
                const SizedBox(width: spaceXs),
              ],
              Expanded(child: adminActionButton('admin_details_${d.id}', Icons.info_outline, tr('פרטים', 'Details'), textSecondary,
                () => showBookingDetails(context, b, isAdmin: true, docId: d.id))),
            ]),
            NoShowButton(docId: d.id, booking: b),
          ]),
        ),
      ),
    );
  }

  /// Payment status of a booking; a tap records how much came in.
  Widget _payChip(QueryDocumentSnapshot<Map<String, dynamic>> d) {
    final b = d.data();
    final state = bookingPayState(b);
    final amount = bookingAmount(b);
    final paid = bookingPaidAmount(b);
    final method = b['payMethod'] as String?;
    final color = state == 'paid' ? accentGreen : state == 'partial' ? colorWarning : colorError;
    final label = state == 'paid'
        ? (paid > amount ? tr('שולם (+₪${paid - amount})', 'Paid (+₪${paid - amount})') : tr('שולם ✓', 'Paid ✓'))
        : state == 'partial'
            ? tr('חסר ₪${bookingMissingAmount(b)}', '₪${bookingMissingAmount(b)} owed')
            : method == 'paybox' ? tr('לא שולם · PayBox', 'Unpaid · PayBox') : tr('לא שולם', 'Unpaid');
    return Semantics(
      identifier: 'admin_pay_${d.id}',
      button: true,
      container: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(radiusSm),
        onTap: () => _recordPayment(d),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(radiusSm),
            border: Border.all(color: color.withValues(alpha: 0.4))),
          child: Text(label, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w900)),
        ),
      ),
    );
  }

  /// "How much came in?": the amount (full price filled in), cash or
  /// PayBox, and what's still owed or paid extra.
  Future<void> _recordPayment(QueryDocumentSnapshot<Map<String, dynamic>> d) async {
    final b = d.data();
    final amount = bookingAmount(b);
    final state = bookingPayState(b);
    final ctrl = TextEditingController(text: '${state == 'unpaid' || state == 'none' ? amount : bookingPaidAmount(b)}');
    var method = (b['paidBy'] as String?) ?? (b['payMethod'] as String?) ?? 'cash';
    final result = await showDialog<int>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
      final got = int.tryParse(ctrl.text.trim()) ?? 0;
      final diff = got - amount;
      final note = got <= 0
          ? (tr('לא התקבל כסף', 'Nothing received'), colorError)
          : diff == 0 ? (tr('שולם במלואו ✓', 'Paid in full ✓'), accentGreen)
          : diff < 0 ? (tr('חסר ₪${-diff}', '₪${-diff} still owed'), colorWarning)
          : (tr('שולם ₪$diff יותר מהמחיר', '₪$diff more than the price'), colorInfo);
      Widget methodBtn(String m, String text) => Expanded(child: InkWell(
        borderRadius: BorderRadius.circular(radiusMd),
        onTap: () => setD(() => method = m),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: method == m ? accentGreen.withValues(alpha: 0.15) : bgColor,
            borderRadius: BorderRadius.circular(radiusMd),
            border: Border.all(color: method == m ? accentGreen : borderColor, width: method == m ? 2 : 1),
          ),
          child: Text(text, style: TextStyle(color: method == m ? accentGreen : textPrimary, fontWeight: FontWeight.w800)),
        ),
      ));
      return AlertDialog(
        backgroundColor: cardColor,
        title: Semantics(identifier: 'record_payment_dialog', container: true,
          child: Text(tr('כמה התקבל?', 'How much came in?'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900))),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('#${b['bookingCode'] ?? ''} · ${b['userName'] ?? ''} · ${b['date']} ${b['time']}',
            style: TextStyle(color: textSecondary, fontSize: 13)),
          const SizedBox(height: 4),
          Text(tr('מחיר ההזמנה: ₪$amount', 'Booking price: ₪$amount'),
            style: TextStyle(color: textPrimary, fontSize: 15, fontWeight: FontWeight.w900)),
          const SizedBox(height: spaceSm),
          Semantics(identifier: 'record_payment_amount', container: true, child: TextField(
            controller: ctrl,
            keyboardType: TextInputType.number,
            autofocus: true,
            onChanged: (_) => setD(() {}),
            style: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900),
            decoration: InputDecoration(prefixText: '₪ ', labelText: tr('סכום שהתקבל', 'Amount received'),
              labelStyle: TextStyle(color: textSecondary)),
          )),
          const SizedBox(height: 6),
          Text(note.$1, style: TextStyle(color: note.$2, fontWeight: FontWeight.w800)),
          const SizedBox(height: spaceSm),
          Row(children: [methodBtn('cash', tr('מזומן', 'Cash')), const SizedBox(width: 8), methodBtn('paybox', 'PayBox')]),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
          TextButton(onPressed: () => Navigator.pop(ctx, 0), child: Text(tr('לא שולם', 'Unpaid'), style: TextStyle(color: colorError))),
          Semantics(identifier: 'record_payment_save', button: true, container: true, child: TextButton(
            onPressed: () => Navigator.pop(ctx, got < 0 ? 0 : got),
            child: Text(tr('שמור', 'Save'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900)))),
        ],
      );
    }));
    disposeAfterDialog(ctrl);
    if (result == null) return;
    final status = result <= 0 ? 'unpaid' : result >= amount ? 'paid' : 'partial';
    try {
      await d.reference.update({
        'paidAmount': result,
        'paymentStatus': status,
        'paidBy': method,
        'paidAt': result > 0 ? DateTime.now().toIso8601String() : FieldValue.delete(),
      });
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  Widget _pendingBanner(String id) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance.collection('fixed_requests').where('stadiumId', isEqualTo: id).snapshots(),
    builder: (ctx, rSnap) {
      final pending = (rSnap.data?.docs ?? const []).where((d) => d.data()['status'] == 'pending').length;
      if (pending == 0) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: spaceMd),
        child: Semantics(
          identifier: 'admin_pending_requests',
          button: true,
          container: true,
          child: Material(
            color: colorWarning.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(radiusLg),
            child: InkWell(
              onTap: widget.onOpenRequests,
              borderRadius: BorderRadius.circular(radiusLg),
              child: Padding(
                padding: const EdgeInsets.all(spaceSm),
                child: Row(children: [
                  Icon(Icons.notifications_active_outlined, color: colorWarning),
                  const SizedBox(width: spaceSm),
                  Expanded(child: Text(
                    pending == 1
                        ? tr('בקשה אחת לשעה קבועה מחכה לתשובה שלך', 'A fixed-slot request is waiting for you')
                        : tr('$pending בקשות לשעה קבועה מחכות לתשובה שלך', '$pending fixed-slot requests are waiting for you'),
                    style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w800))),
                  Icon(isHebrew ? Icons.chevron_left : Icons.chevron_right, color: colorWarning),
                ]),
              ),
            ),
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final id = widget.court['id'] as String;
    final name = widget.court['name'] as String;
    final price = (widget.court['price'] as num?)?.round() ?? 0;
    final today = _day(DateTime.now());
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('bookings').where('stadiumId', isEqualTo: widget.court['id']).snapshots(),
      builder: (ctx, snap) {
        // Every booking with its start time read once; most views start today.
        final all = <(QueryDocumentSnapshot<Map<String, dynamic>>, DateTime)>[];
        for (final d in snap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) {
          final start = bookingStart(d.data());
          if (start != null) all.add((d, start));
        }
        all.sort((a, b) => a.$2.compareTo(b.$2));
        final upcoming = all.where((e) => !_day(e.$2).isBefore(today)).toList();
        // Still owed, past games included: that's what the admin chases.
        final owedList = all.where((e) => bookingMissingAmount(e.$1.data()) > 0).toList();
        final owedTotal = owedList.fold<int>(0, (s, e) => s + bookingMissingAmount(e.$1.data()));

        final todayList = upcoming.where((e) => _day(e.$2) == today).toList();
        final todayIncome = todayList.fold<int>(0, (s, e) => s + bookingAmount(e.$1.data()));
        final tomorrowCount = upcoming.where((e) => _day(e.$2) == today.add(const Duration(days: 1))).length;

        final q = _search.trim().toLowerCase();
        final shown = (_range == 'unpaid' ? owedList : upcoming).where((e) {
          if (_range != 'unpaid' && !_inRange(e.$2)) return false;
          if (q.isEmpty) return true;
          final b = e.$1.data();
          final digits = q.replaceAll(RegExp(r'[^0-9]'), '');
          final phone = ((b['phone'] as String?) ?? '').replaceAll(RegExp(r'[^0-9]'), '');
          return ((b['userName'] as String?) ?? '').toLowerCase().contains(q)
              || (digits.isNotEmpty && phone.contains(digits))
              || (digits.isNotEmpty && (b['bookingCode'] ?? '').toString() == digits);
        }).toList();

        // Group by day, in order.
        final days = <DateTime, List<(QueryDocumentSnapshot<Map<String, dynamic>>, DateTime)>>{};
        for (final e in shown) {
          days.putIfAbsent(_day(e.$2), () => []).add(e);
        }

        return ListView(padding: const EdgeInsets.all(spaceMd), children: [
          Row(children: [
            Expanded(child: adminStatTile('${todayList.length}', tr('הזמנות היום', 'Bookings today'), Icons.event_available, accentGreen)),
            const SizedBox(width: spaceSm),
            Expanded(child: adminStatTile('₪$todayIncome', tr('הכנסה היום', 'Income today'), Icons.payments_outlined, colorInfo)),
          ]),
          const SizedBox(height: spaceSm),
          Center(child: Text(
            tomorrowCount == 0 ? tr('מחר עוד אין הזמנות', 'No bookings tomorrow yet')
              : tomorrowCount == 1 ? tr('מחר: הזמנה אחת', 'Tomorrow: 1 booking')
              : tr('מחר: $tomorrowCount הזמנות', 'Tomorrow: $tomorrowCount bookings'),
            style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w700))),
          if (owedTotal > 0) ...[
            const SizedBox(height: spaceSm),
            Semantics(identifier: 'admin_owed_total', button: true, container: true, child: Material(
              color: colorError.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(radiusLg),
              child: InkWell(
                borderRadius: BorderRadius.circular(radiusLg),
                onTap: () => setState(() { _range = 'unpaid'; _date = null; }),
                child: Padding(
                  padding: const EdgeInsets.all(spaceSm),
                  child: Row(children: [
                    Icon(Icons.account_balance_wallet_outlined, color: colorError),
                    const SizedBox(width: spaceSm),
                    Expanded(child: Text(
                      owedList.length == 1
                          ? tr('חסר לגבות ₪$owedTotal · הזמנה אחת', '₪$owedTotal owed · 1 booking')
                          : tr('חסר לגבות ₪$owedTotal · ${owedList.length} הזמנות', '₪$owedTotal owed · ${owedList.length} bookings'),
                      style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w800))),
                    Icon(isHebrew ? Icons.chevron_left : Icons.chevron_right, color: colorError),
                  ]),
                ),
              ),
            )),
          ],
          const SizedBox(height: spaceMd),
          _pendingBanner(id),
          appPrimaryButton(
            label: tr('הוספת הזמנה', 'Add a booking'),
            icon: Icons.add_circle_outline,
            identifier: 'admin_add_booking',
            onPressed: () => showManualBookingDialog(context, name, id, price).catchError((Object e) {
              debugPrint('Add booking failed: $e');
              if (mounted) showAppError(context, e);
            }),
          ),
          const SizedBox(height: 4),
          Text(tr('למשל כשמישהו מזמין בטלפון', 'For example when someone books by phone'),
            textAlign: TextAlign.center, style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: spaceLg),

          // Search + filters
          Semantics(
            identifier: 'bookings_search',
            container: true,
            child: TextField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _search = v),
              style: TextStyle(color: textPrimary, fontSize: 14),
              decoration: InputDecoration(
                hintText: tr('חיפוש לפי שם, טלפון או קוד הזמנה', 'Search by name, phone or booking code'),
                hintStyle: TextStyle(color: textTertiary, fontSize: 13),
                prefixIcon: Icon(Icons.search, color: textSecondary, size: 20),
                suffixIcon: _search.isEmpty ? null : IconButton(
                  icon: Icon(Icons.close, color: textSecondary, size: 18),
                  onPressed: () => setState(() { _searchCtrl.clear(); _search = ''; }),
                ),
                filled: true, fillColor: cardColor,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: accentGreen, width: 1.5)),
              ),
            ),
          ),
          const SizedBox(height: spaceSm),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              _chip('all', tr('הכל', 'All')),
              _chip('today', tr('היום', 'Today')),
              _chip('tomorrow', tr('מחר', 'Tomorrow')),
              _chip('week', tr('7 ימים', '7 days')),
              _chip('unpaid', tr('לא שולם', 'Unpaid')),
              Semantics(
                identifier: 'bookings_pick_date',
                button: true,
                container: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: _pickDate,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: _range == 'date' ? accentGreen : cardColor,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: _range == 'date' ? accentGreen : borderColor),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.calendar_month_outlined, size: 15, color: _range == 'date' ? bgColor : textSecondary),
                      const SizedBox(width: 4),
                      Text(_range == 'date' && _date != null ? '${_date!.day}/${_date!.month}' : tr('בחר תאריך', 'Pick a date'),
                        style: TextStyle(color: _range == 'date' ? bgColor : textPrimary, fontSize: 13, fontWeight: FontWeight.w800)),
                    ]),
                  ),
                ),
              ),
            ]),
          ),

          if (!snap.hasData)
            Padding(padding: const EdgeInsets.only(top: spaceLg), child: appLoading())
          else if (days.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: spaceLg),
              child: appEmptyState(
                icon: q.isNotEmpty ? Icons.search_off : Icons.event_busy_outlined,
                title: q.isNotEmpty
                    ? tr('לא נמצאה הזמנה', 'No booking found')
                    : _range == 'unpaid' ? tr('אין חובות, הכל שולם', 'Nothing owed')
                    : _range == 'all' ? tr('אין הזמנות קרובות', 'No upcoming bookings') : tr('אין הזמנות בזמן הזה', 'No bookings then'),
                subtitle: tr('הזמנות חדשות יופיעו כאן לבד', 'New bookings show up here by themselves'),
              ),
            )
          else
            for (final entry in days.entries) ...[
              _dayHeader(entry.key, entry.value.length,
                entry.value.fold<int>(0, (s, e) => s + bookingAmount(e.$1.data()))),
              AdaptiveGrid(children: [for (final e in entry.value) _bookingTile(e.$1, e.$2)]),
            ],
        ]);
      },
    );
  }
}

/// "Requests": players ask for the same time every week; the admin approves
/// (it becomes a weekly fixed slot) or declines. Below, the fixed slots.
class FixedRequestsAdminView extends StatelessWidget {
  final Map<String, dynamic> court;
  const FixedRequestsAdminView({super.key, required this.court});

  void _toast(BuildContext context, String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), backgroundColor: error ? colorError : accentGreen));
  }

  Future<void> _decide(BuildContext context, QueryDocumentSnapshot<Map<String, dynamic>> d, bool approve) async {
    final r = d.data();
    final db = FirebaseFirestore.instance;
    final day = (r['dayOfWeek'] as int?) ?? 0;
    final dayName = isHebrew ? trainingDayNames[day] : trainingDayNamesEn[day];
    try {
      if (approve) {
        final existing = await db.collection('recurring_blocks').where('stadiumId', isEqualTo: r['stadiumId']).get();
        final want = fixedRange({'time': r['time']});
        final clash = want != null && fixedClash([for (final x in existing.docs) x.data()], [day], want.$1, want.$2) != null;
        if (clash) {
          if (context.mounted) _toast(context, tr('השעה הזאת כבר קבועה למישהו אחר', 'This time is already someone else\'s fixed slot'), error: true);
          return;
        }
        await db.collection('recurring_blocks').add({
          'stadiumId': r['stadiumId'],
          'stadiumName': r['stadiumName'],
          'dayOfWeek': day,
          'dayName': trainingDayNames[day],
          'time': r['time'],
          'reason': ((r['userName'] as String?) ?? '').isEmpty ? tr('קבוע', 'Fixed') : r['userName'],
          'kind': 'group',
          'weeks': -1,
          'createdAt': DateTime.now().toIso8601String(),
          'active': true,
          'requestId': d.id,
          'userId': r['userId'],
          'phone': r['phone'],
        });
      }
      await d.reference.update({'status': approve ? 'approved' : 'declined', 'decidedAt': DateTime.now().toIso8601String()});
      try {
        await db.collection('notifications').add({
          'userId': r['userId'],
          'title': approve
              ? tr('השעה הקבועה שלך אושרה', 'Your fixed slot was approved')
              : tr('הבקשה לשעה קבועה לא אושרה', 'Your fixed-slot request was declined'),
          'body': tr('${r['stadiumName']} · כל יום $dayName · ${r['time']}', '${r['stadiumName']} · every $dayName · ${r['time']}'),
          'read': false,
          'createdAt': DateTime.now().toIso8601String(),
        });
      } catch (_) {/* the decision is saved either way */}
      if (context.mounted) {
        _toast(context, approve ? tr('אושר. השעה שמורה לו כל שבוע ✓', 'Approved. The slot is theirs every week ✓') : tr('הבקשה נדחתה', 'Request declined'));
      }
    } catch (e) {
      if (context.mounted) showAppError(context, e);
    }
  }

  Future<void> _cancelFixed(BuildContext context, String docId, String label) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: cardColor,
      title: Text(tr('לבטל את השעה הקבועה?', 'Cancel this fixed slot?'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
      content: Text(label, style: TextStyle(color: textSecondary)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('השאר', 'Keep'), style: TextStyle(color: textSecondary))),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('בטל שעה קבועה', 'Cancel it'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold))),
      ],
    ));
    if (ok != true) return;
    try {
      await FirebaseFirestore.instance.collection('recurring_blocks').doc(docId).delete();
      if (context.mounted) _toast(context, tr('השעה הקבועה בוטלה', 'Fixed slot cancelled'));
    } catch (e) {
      if (context.mounted) showAppError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = court['id'] as String;
    String dayLabel(Object? d) {
      final i = (d as int?) ?? 0;
      return isHebrew ? 'כל יום ${trainingDayNames[i]}' : 'Every ${trainingDayNamesEn[i]}';
    }
    String untilLine(Map<String, dynamic> b) {
      final u = fixedUntil(b);
      return u == null ? '' : '\n${tr('עד', 'Until')} ${u.day}/${u.month}/${u.year}';
    }
    String freedLine(Map<String, dynamic> b) {
      final skip = fixedSkipDates(b);
      final f = nextFixedDates(b, count: 26).map(fixedDateKey).where(skip.contains).toList();
      return f.isEmpty ? '' : '\n${tr('פנוי חד-פעמי', 'Free once')}: ${f.join(', ')}';
    }
    return ListView(padding: const EdgeInsets.all(spaceMd), children: [
      adminHint(tr('שחקנים יכולים לבקש את אותה שעה כל שבוע. כשאתה מאשר, השעה נשמרת להם קבוע ואף אחד אחר לא יכול להזמין אותה.',
          'Players can ask for the same time every week. When you approve, that time is kept for them and nobody else can book it.')),
      const SizedBox(height: spaceMd),
      appSectionTitle(tr('בקשות חדשות', 'NEW REQUESTS')),
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('fixed_requests').where('stadiumId', isEqualTo: id).snapshots(),
        builder: (ctx, snap) {
          if (snap.hasError) return Text(tr('לא הצלחנו לטעון בקשות', "Couldn't load requests"), style: TextStyle(color: colorError));
          if (!snap.hasData) return appLoading();
          final pending = snap.data!.docs.where((d) => d.data()['status'] == 'pending').toList()
            ..sort((a, b) => ((a.data()['createdAt'] as String?) ?? '').compareTo((b.data()['createdAt'] as String?) ?? ''));
          if (pending.isEmpty) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: spaceMd),
              child: Text(tr('אין בקשות חדשות', 'No new requests'), textAlign: TextAlign.center, style: TextStyle(color: textSecondary)),
            );
          }
          return AdaptiveGrid(children: [
            for (final d in pending)
              Semantics(
                identifier: 'fixed_request_${d.id}',
                container: true,
                child: Container(
                  margin: const EdgeInsets.only(bottom: spaceSm),
                  padding: const EdgeInsets.all(spaceSm),
                  decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusLg), border: Border.all(color: Colors.purple.withValues(alpha: 0.35))),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text((d.data()['userName'] as String?)?.isNotEmpty == true ? d.data()['userName'] as String : tr('ללא שם', 'No name'),
                      style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w900)),
                    const SizedBox(height: 2),
                    Text('${dayLabel(d.data()['dayOfWeek'])} · ${d.data()['time'] ?? ''}',
                      style: const TextStyle(color: Colors.purple, fontSize: 14, fontWeight: FontWeight.w800)),
                    if (((d.data()['phone'] as String?) ?? '').isNotEmpty)
                      Text(d.data()['phone'] as String, textDirection: TextDirection.ltr, textAlign: TextAlign.start,
                        style: TextStyle(color: textSecondary, fontSize: 12)),
                    if (((d.data()['note'] as String?) ?? '').isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text('"${d.data()['note']}"', style: TextStyle(color: textSecondary, fontSize: 13, fontStyle: FontStyle.italic)),
                      ),
                    const SizedBox(height: spaceSm),
                    Row(children: [
                      Expanded(child: adminActionButton('fixed_approve_${d.id}', Icons.check_circle_outline, tr('אשר', 'Approve'), accentGreen,
                        () => _decide(context, d, true))),
                      const SizedBox(width: spaceXs),
                      Expanded(child: adminActionButton('fixed_decline_${d.id}', Icons.cancel_outlined, tr('דחה', 'Decline'), colorError,
                        () => _decide(context, d, false))),
                      if (((d.data()['phone'] as String?) ?? '').isNotEmpty) ...[
                        const SizedBox(width: spaceXs),
                        Expanded(child: adminActionButton('fixed_call_${d.id}', Icons.call, tr('התקשר', 'Call'), textSecondary,
                          () => openExternalLink(context, Uri(scheme: 'tel', path: d.data()['phone'] as String)))),
                      ],
                    ]),
                  ]),
                ),
              ),
          ]);
        },
      ),
      const SizedBox(height: spaceLg),
      appSectionTitle(tr('השעות הקבועות', 'FIXED SLOTS')),
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('recurring_blocks').where('stadiumId', isEqualTo: id).snapshots(),
        builder: (ctx, snap) {
          if (!snap.hasData) return appLoading();
          final fixed = snap.data!.docs.where((d) => (d.data()['active'] ?? true) == true && nextFixedDates(d.data(), count: 1).isNotEmpty).toList()
            ..sort((a, b) {
              final c = ((a.data()['dayOfWeek'] as int?) ?? 0).compareTo((b.data()['dayOfWeek'] as int?) ?? 0);
              return c != 0 ? c : ((a.data()['time'] as String?) ?? '').compareTo((b.data()['time'] as String?) ?? '');
            });
          if (fixed.isEmpty) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: spaceMd),
              child: Text(tr('עוד אין שעות קבועות', 'No fixed slots yet'), textAlign: TextAlign.center, style: TextStyle(color: textSecondary)),
            );
          }
          return AdaptiveGrid(children: [
            for (final d in fixed)
              Container(
                margin: const EdgeInsets.only(bottom: spaceXs),
                padding: const EdgeInsets.symmetric(horizontal: spaceSm, vertical: 6),
                decoration: BoxDecoration(color: Colors.purple.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(radiusMd), border: Border.all(color: Colors.purple.withValues(alpha: 0.25))),
                child: Row(children: [
                  Icon(Icons.event_repeat, color: fixedKindColor(d.data()['kind'] as String?), size: 20),
                  const SizedBox(width: spaceXs),
                  Expanded(child: Text('${fixedKindLabel(d.data()['kind'] as String?)} · ${d.data()['reason'] ?? ''}\n${fixedDaysLabel(d.data())} · \u200E${fixedTimeLabel(d.data())}${untilLine(d.data())}${freedLine(d.data())}',
                    style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w700, height: 1.4))),
                  Semantics(identifier: 'fixed_skip_open_${d.id}', container: true, button: true, child: TextButton(
                    onPressed: () => showFixedSkipDialog(context, d.id, d.data()),
                    child: Text(tr('פנה תאריך', 'Free a date'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
                  )),
                  TextButton(
                    onPressed: () => _cancelFixed(context, d.id, '${fixedDaysLabel(d.data())} · ${fixedTimeLabel(d.data())}'),
                    child: Text(tr('בטל', 'Cancel'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w800)),
                  ),
                ]),
              ),
          ]);
        },
      ),
    ]);
  }
}

/// "School": the parents' sign-up link to send, and the training groups.
class SchoolAdminView extends StatelessWidget {
  final Map<String, dynamic> court;
  final Map<String, dynamic> venue;
  final VoidCallback onChanged;
  const SchoolAdminView({super.key, required this.court, required this.venue, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final venueName = (venue['name'] as String?) ?? '';
    final link = schoolSignupLink(venue['id'] as String);
    final message = tr('ההרשמה לבית הספר של $venueName פתוחה! ⚽\nלפרטים ולהרשמה: $link',
        'Sign-up for the $venueName school is open! ⚽\nDetails and sign-up: $link');
    final venueId = venue['id'] as String;
    return ListView(padding: const EdgeInsets.all(spaceMd), children: [
      _schoolSwitch('school_on_off', true, (v) async {
        if (await setSchoolOn(context, venueId, v)) onChanged();
      }, tr('בית הספר פעיל', 'The school is on'), tr('ההורים רואים אותו ויכולים להירשם', 'Parents can see it and sign up')),
      const SizedBox(height: spaceMd),
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('school_registrations')
            .where('venueId', isEqualTo: venueId).where('status', isEqualTo: kRegPending).snapshots(),
        builder: (context, snap) {
          final n = snap.data?.size ?? 0;
          return schoolMenuTile(context, id: 'school_registrations_open', icon: Icons.how_to_reg_rounded,
            title: n > 0 ? tr('הרשמות · $n ממתינות לאישור', 'Sign-ups · $n to approve') : tr('הרשמות', 'Sign-ups'),
            subtitle: tr('אישור, רשימת המתנה, העברה בין קבוצות', 'Approve, waitlist, move between groups'),
            onTap: () => navigateTo(context, SchoolRegistrationsScreen(venueId: venueId)));
        },
      ),
      const SizedBox(height: spaceSm),
      schoolMenuTile(context, id: 'school_summary_open', icon: Icons.insights_rounded,
        title: tr('סיכום', 'Summary'),
        subtitle: tr('רשומים, ממתינים, מי לא שילם, נוכחות לפי קבוצה', 'Signed up, waiting, who owes, attendance by group'),
        onTap: () => navigateTo(context, SchoolSummaryScreen(venueId: venueId))),
      const SizedBox(height: spaceSm),
      schoolMenuTile(context, id: 'school_attendance_open', icon: Icons.fact_check_rounded,
        title: tr('נוכחות', 'Attendance'),
        subtitle: tr('מי הגיע לאימון (לא חובה). בכרטיסייה יורד אימון.', 'Who came (optional). Punch cards go down.'),
        onTap: () => navigateTo(context, SchoolAttendanceGroupsScreen(venueId: venueId))),
      const SizedBox(height: spaceSm),
      schoolMenuTile(context, id: 'school_message_open', icon: Icons.campaign_rounded,
        title: tr('עדכון להורים', 'Update the parents'),
        subtitle: tr('הודעה לקבוצה במייל ובהתראה', 'A message to a group by email and notification'),
        onTap: () => navigateTo(context, SchoolMessageScreen(venueId: venueId))),
      const SizedBox(height: spaceSm),
      schoolMenuTile(context, id: 'school_coaches_open', icon: Icons.sports_rounded,
        title: tr('מאמנים', 'Coaches'),
        subtitle: tr('תמונה, טלפון, כמה מילים, וכניסה לאפליקציה', 'Photo, phone, a few words, and an app login'),
        onTap: () => navigateTo(context, SchoolCoachesScreen(venueId: venueId))),
      const SizedBox(height: spaceSm),
      schoolMenuTile(context, id: 'school_plans_open', icon: Icons.card_membership_rounded,
        title: tr('מנויים ומחירים', 'Plans & prices'),
        subtitle: tr('חודשי, עונתי או כרטיסייה', 'Monthly, season or punch card'),
        onTap: () => navigateTo(context, SchoolPlansScreen(venueId: venueId))),
      const SizedBox(height: spaceSm),
      schoolMenuTile(context, id: 'school_groups_open', icon: Icons.groups_rounded,
        title: tr('קבוצות', 'Groups'),
        subtitle: tr('שנתון, מאמן, ימים, שעות ומספר מקומות', 'Birth years, coach, days, times and places'),
        onTap: () => navigateTo(context, SchoolGroupsScreen(venueId: venueId, defaultCourtId: court['id'] as String))),
      const SizedBox(height: spaceMd),
      Container(
        padding: const EdgeInsets.all(spaceMd),
        decoration: BoxDecoration(
          color: colorInfo.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(radiusXl),
          border: Border.all(color: colorInfo.withValues(alpha: 0.35)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(Icons.campaign_outlined, color: colorInfo, size: 28),
            const SizedBox(width: spaceSm),
            Expanded(child: Text(tr('קישור הרשמה להורים', 'Parents sign-up link'),
              style: TextStyle(color: textPrimary, fontSize: 17, fontWeight: FontWeight.w900))),
          ]),
          const SizedBox(height: spaceXs),
          Text(tr('שלח את הקישור בקבוצות הוואטסאפ של ההורים. ההורה לוחץ ומגיע ישר לקבוצות האימון ולהרשמה.',
              "Send this link to the parents' WhatsApp groups. A parent taps it and lands right on the groups and sign-up."),
            style: TextStyle(color: textSecondary, fontSize: 13, height: 1.4)),
          const SizedBox(height: spaceSm),
          Container(
            padding: const EdgeInsets.all(spaceSm),
            decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusMd), border: Border.all(color: borderColor)),
            child: SelectableText(link, textDirection: TextDirection.ltr, style: TextStyle(color: textPrimary, fontSize: 12)),
          ),
          const SizedBox(height: spaceSm),
          Semantics(
            identifier: 'school_link_whatsapp',
            button: true,
            container: true,
            child: ElevatedButton.icon(
              onPressed: () => sendWhatsApp(context, message),
              icon: const Icon(Icons.chat),
              label: Text(tr('שלח בוואטסאפ', 'Send on WhatsApp'), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF25D366),
                foregroundColor: Colors.white, iconColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
              ),
            ),
          ),
          const SizedBox(height: spaceXs),
          Row(children: [
            Expanded(child: adminActionButton('school_link_copy', Icons.link, tr('העתק קישור', 'Copy link'), colorInfo, () async {
              await Clipboard.setData(ClipboardData(text: link));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('הקישור הועתק', 'Link copied')), backgroundColor: accentGreen));
              }
            })),
            const SizedBox(width: spaceXs),
            Expanded(child: adminActionButton('school_link_share', Icons.share_outlined, tr('שתף', 'Share'), colorInfo, () async {
              try {
                await SharePlus.instance.share(ShareParams(text: message, subject: venueName));
              } catch (_) {
                await Clipboard.setData(ClipboardData(text: message));
              }
            })),
          ]),
        ]),
      ),
      const SizedBox(height: spaceMd),
    ]);
  }
}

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

class AddCourtScreen extends StatefulWidget {
  final Map<String, List<String>> adminsByCourt;
  const AddCourtScreen({super.key, required this.adminsByCourt});
  @override State<AddCourtScreen> createState() => _AddCourtScreenState();
}

class _AddCourtScreenState extends State<AddCourtScreen> {
  static const String _newClub = '__new__';
  final _formKey = GlobalKey<FormState>();
  final _clubNameCtrl = TextEditingController();
  final _cityHeCtrl = TextEditingController();
  final _cityEnCtrl = TextEditingController();
  final _courtNameCtrl = TextEditingController();
  final _adminCtrl = TextEditingController();
  String _clubId = _newClub;
  String _sport = kSportFootball;
  bool _saving = false;
  String _error = '';

  @override
  void dispose() {
    for (final c in [_clubNameCtrl, _cityHeCtrl, _cityEnCtrl, _courtNameCtrl, _adminCtrl]) {
      c.dispose();
    }
    super.dispose();
  }

  /// A new court in an existing club starts with that club's admin filled in.
  void _onClubChanged(String id) {
    setState(() => _clubId = id);
    if (id == _newClub) return;
    final club = venueById(id);
    for (final courtId in ((club?['stadiumIds'] as List?) ?? const []).cast<String>()) {
      final admins = widget.adminsByCourt[courtId];
      if (admins != null && admins.isNotEmpty) {
        _adminCtrl.text = admins.first;
        return;
      }
    }
  }

  Widget _dropdown<T>(String label, String id, T value, List<DropdownMenuItem<T>> items, ValueChanged<T> onChanged) {
    return Semantics(
      identifier: id,
      container: true,
      child: DropdownButtonFormField<T>(
        value: value,
        items: items,
        isExpanded: true,
        dropdownColor: cardColor,
        style: TextStyle(color: textPrimary, fontSize: 14),
        decoration: InputDecoration(labelText: label, labelStyle: TextStyle(color: textSecondary)),
        onChanged: (v) { if (v != null) onChanged(v); },
      ),
    );
  }

  String? _required(String? v) => (v ?? '').trim().isEmpty ? tr('שדה חובה', 'Required') : null;

  Future<void> _save() async {
    setState(() => _error = '');
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final name = _courtNameCtrl.text.trim();
      // Availability is looked up by court name, so names must stay unique,
      // including removed courts whose bookings still exist.
      await loadCatalog();
      final taken = [...allStadiums, ...hiddenCourts]
          .any((c) => (c['name'] as String).toLowerCase() == name.toLowerCase());
      if (taken) {
        setState(() {
          _saving = false;
          _error = tr('כבר קיים מגרש בשם "$name". בחר שם אחר.', 'A court named "$name" already exists. Choose another name.');
        });
        return;
      }

      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      var venueId = _clubId;
      var cityHe = (venueById(_clubId)?['region'] as String?) ?? '';
      if (_clubId == _newClub) {
        final clubName = _clubNameCtrl.text.trim();
        // One place per real club: no second copy under the same name.
        final same = venues.where((v) =>
            normalizeVenueName((v['name'] as String?) ?? '') == normalizeVenueName(clubName)).toList();
        if (same.isNotEmpty) {
          setState(() {
            _saving = false;
            _error = tr('כבר קיים מקום בשם "${same.first['name']}". בחר אותו ברשימת המקומות במקום ליצור חדש.',
                'A place named "${same.first['name']}" already exists. Pick it from the list instead of creating a new one.');
          });
          return;
        }
        // Both names come from the list entry of the Hebrew city, so the
        // English one can't be a different (or mistyped) place.
        final listed = exactCity(_cityHeCtrl.text) ?? (_cityHeCtrl.text.trim(), _cityEnCtrl.text.trim());
        cityHe = listed.$1;
        final cityEn = listed.$2;
        final ref = db.collection('venues').doc();
        venueId = ref.id;
        const sportHe = {kSportPadel: 'פאדל', kSportTennis: 'טניס', kSportFootball: 'כדורגל'};
        batch.set(ref, {
          'name': clubName, 'nameEn': clubName,
          'region': cityHe, 'regionEn': cityEn,
          'description': 'מועדון ${sportHe[_sport]} ב$cityHe',
          'descriptionEn': '${_sport == kSportFootball ? 'Football' : _sport} club in $cityEn',
          'color': 'green',
          'emoji': isRacketSport(_sport) ? '🎾' : '🏟️',
          'hasTraining': false,
          'active': true,
          'createdAt': DateTime.now().toIso8601String(),
        });
      }
      final courtRef = db.collection('stadiums').doc();
      batch.set(courtRef, {
        'name': name,
        'venueId': venueId,
        'type': _sport,
        // Price, hours and booking length are set by the court admin
        // (court settings). Until a price is set players don't see the court.
        'location': cityHe,
        'openTime': '08:00',
        'closeTime': '23:00',
        'slotMinutes': sportDefaults[_sport]!['defaultSlotMinutes'] as int,
        // Trial period: until real use, a booking doesn't block others.
        'openBooking': true,
        'active': true,
        'createdAt': DateTime.now().toIso8601String(),
      });
      batch.set(
        db.collection('court_admins').doc(_adminCtrl.text.trim().toLowerCase()),
        {'stadiumIds': FieldValue.arrayUnion([courtRef.id])},
        SetOptions(merge: true),
      );
      await batch.commit().timeout(const Duration(seconds: 15));
      await loadCatalog();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('$name נוסף ✓', '$name added ✓')),
        backgroundColor: accentGreen,
      ));
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      appBar: AdminAppBar(title: Semantics(
        identifier: 'add_court_screen',
        container: true,
        child: Text(tr('הוספת מגרש', 'ADD COURT'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
      )),
      body: Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Form(key: _formKey, child: ListView(padding: const EdgeInsets.all(spaceMd), children: [
          _dropdown<String>(tr('מועדון', 'Club'), 'add_court_club', _clubId, [
            DropdownMenuItem(value: _newClub, child: Text(tr('מועדון חדש', 'New club'))),
            for (final v in venues) DropdownMenuItem(value: v['id'] as String, child: Text(v['name'] as String)),
          ], _onClubChanged),
          const SizedBox(height: spaceSm),
          if (_clubId == _newClub) ...[
            appTextField(controller: _clubNameCtrl, label: tr('שם המועדון', 'Club name'), icon: Icons.storefront_outlined, validator: _required),
            const SizedBox(height: spaceSm),
            // Picking a city fills both the Hebrew and English names.
            CityField(controller: _cityHeCtrl, label: tr('עיר (עברית)', 'City (Hebrew)'), validator: _required,
              onPicked: (c) => _cityEnCtrl.text = c.$2),
            const SizedBox(height: spaceSm),
            CityField(controller: _cityEnCtrl, label: tr('עיר (אנגלית)', 'City (English)'), validator: _required, english: true,
              onPicked: (c) => _cityHeCtrl.text = c.$1),
            const SizedBox(height: spaceSm),
          ],
          appTextField(controller: _courtNameCtrl, label: tr('שם המגרש (ייחודי, לא ניתן לשינוי)', 'Court name (unique, cannot be changed)'), icon: Icons.label_outline, validator: _required),
          const SizedBox(height: spaceSm),
          choiceLabel(tr('איזה ספורט?', 'Which sport?')),
          Semantics(identifier: 'add_court_sport', container: true, child: choiceRow<String>(
            [
              (kSportFootball, sportLabel(kSportFootball)),
              (kSportPadel, sportLabel(kSportPadel)),
              (kSportTennis, sportLabel(kSportTennis)),
            ],
            _sport,
            (sp) => setState(() => _sport = sp),
          )),
          const SizedBox(height: spaceMd),
          appTextField(
            controller: _adminCtrl,
            label: tr('מייל האדמין של המגרש', 'Court admin email'),
            icon: Icons.alternate_email,
            keyboardType: TextInputType.emailAddress,
            validator: validateAdminEmail,
          ),
          const SizedBox(height: 6),
          Text(
            tr('מנהל המגרש נכנס עם המייל הזה וקובע בעצמו מחיר, שעות פתיחה ואורך הזמנה. עד אז השחקנים לא רואים את המגרש.',
               'The court admin signs in with this email and sets the price, hours and booking length. Players see the court only after that.'),
            style: TextStyle(color: textSecondary, fontSize: 12),
          ),
          if (_error.isNotEmpty) ...[
            const SizedBox(height: spaceSm),
            Semantics(identifier: 'add_court_error', container: true, child: errBox(_error)),
          ],
          const SizedBox(height: spaceMd),
          appPrimaryButton(
            label: _saving ? tr('שומר...', 'Saving...') : tr('שמור מגרש', 'Save Court'),
            icon: Icons.check_circle_outline,
            identifier: 'add_court_save',
            onPressed: _saving ? null : _save,
          ),
        ])),
      )),
    );
  }
}

// ==================== BOOKING TYPES SCREEN ====================
class BookingTypesScreen extends StatefulWidget {
  final String stadiumId;
  final String stadiumName;
  const BookingTypesScreen({super.key, required this.stadiumId, required this.stadiumName});
  @override State<BookingTypesScreen> createState() => _BookingTypesScreenState();
}
class _BookingTypesScreenState extends State<BookingTypesScreen> {
  final _col = FirebaseFirestore.instance.collection('booking_types');
  bool _loading = false;

  Future<void> _loadDefaults() async {
    setState(() => _loading = true);
    final stadium = allStadiums.firstWhere((s) => s['id'] == widget.stadiumId, orElse: () => {'price': 300});
    for (final t in defaultBookingTypes) {
      await _col.add({...t, 'stadiumId': widget.stadiumId, 'price': stadium['price'] ?? t['price']});
    }
    setState(() => _loading = false);
  }

  Future<void> _showTypeDialog({Map<String, dynamic>? type, String? docId}) async {
    final nameCtrl   = TextEditingController(text: type?['name']   ?? '');
    final nameEnCtrl = TextEditingController(text: type?['nameEn'] ?? '');
    final priceCtrl  = TextEditingController(text: '${type?['price'] ?? 300}');
    String selIcon  = type?['icon']  ?? 'soccer';
    String selColor = type?['color'] ?? 'green';
    const icons  = ['soccer', 'cake', 'celebration', 'groups', 'party'];
    const colors = ['green',  'pink', 'purple',      'blue',   'orange'];
    bool saving = false;

    await showDialog(context: context, builder: (_) => StatefulBuilder(
      builder: (ctx, setS) => Dialog(
        backgroundColor: cardColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: SingleChildScrollView(padding: const EdgeInsets.all(20), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(docId == null ? tr('הוסף סוג', 'Add Type') : tr('ערוך סוג', 'Edit Type'),
            style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 16),
          dialogTf(nameCtrl,   tr('שם (עברית)',  'Name (Hebrew)'),  Icons.label_outline),
          const SizedBox(height: 10),
          dialogTf(nameEnCtrl, tr('שם (אנגלית)', 'Name (English)'), Icons.label_outline),
          const SizedBox(height: 10),
          dialogTf(priceCtrl,  tr('מחיר', 'Price'), Icons.attach_money, type: TextInputType.number),
          const SizedBox(height: 14),
          Text(tr('אייקון', 'Icon'), style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: icons.map((ic) {
            final isSel = selIcon == ic;
            return GestureDetector(
              onTap: () => setS(() => selIcon = ic),
              child: Container(padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: isSel ? accentGreen.withValues(alpha: 0.15) : bgColor, borderRadius: BorderRadius.circular(8), border: Border.all(color: isSel ? accentGreen : borderColor)),
                child: Icon(iconForType(ic), color: isSel ? accentGreen : textSecondary, size: 22)),
            );
          }).toList()),
          const SizedBox(height: 14),
          Text(tr('צבע', 'Color'), style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: colors.map((c) {
            final isSel = selColor == c;
            final col = colorForType(c);
            return GestureDetector(
              onTap: () => setS(() => selColor = c),
              child: Container(width: 32, height: 32, decoration: BoxDecoration(color: col, shape: BoxShape.circle, border: isSel ? Border.all(color: textPrimary, width: 3) : null)),
            );
          }).toList()),
          const SizedBox(height: 20),
          Row(children: [
            Expanded(child: TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary)))),
            const SizedBox(width: 8),
            Expanded(child: ElevatedButton(
              onPressed: saving ? null : () async {
                if (nameCtrl.text.trim().isEmpty) return;
                setS(() => saving = true);
                final data = {'name': nameCtrl.text.trim(), 'nameEn': nameEnCtrl.text.trim(), 'price': int.tryParse(priceCtrl.text.trim()) ?? 300, 'icon': selIcon, 'color': selColor, 'stadiumId': widget.stadiumId};
                if (docId == null) { await _col.add(data); } else { await _col.doc(docId).update(data); }
                setS(() => saving = false);
                if (ctx.mounted) Navigator.pop(ctx);
              },
              style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor),
              child: saving ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: bgColor, strokeWidth: 2))
                : Text(tr('שמור', 'SAVE'), style: const TextStyle(fontWeight: FontWeight.w900)),
            )),
          ]),
        ])),
      ),
    ));
  }

  Future<void> _deleteType(String docId) async {
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      backgroundColor: cardColor,
      title: Text(tr('מחק סוג?', 'Delete Type?'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
      content: Text(tr('האם למחוק סוג הזמנה זה?', 'Delete this booking type?'), style: TextStyle(color: textSecondary)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
        TextButton(onPressed: () => Navigator.pop(context, true),  child: Text(tr('מחק',   'Delete'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold))),
      ],
    ));
    if (ok == true) await _col.doc(docId).delete();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: bgColor,
    appBar: AppBar(backgroundColor: bgColor, elevation: 0, iconTheme: IconThemeData(color: textSecondary),
      title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('סוגי הזמנות', 'Booking Types'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, fontSize: 16)),
        Text(widget.stadiumName, style: TextStyle(color: accentGreen, fontSize: 11)),
      ]),
      actions: [IconButton(icon: Icon(Icons.add_circle_outline, color: accentGreen), onPressed: () => _showTypeDialog()), langButton(context)],
    ),
    body: StreamBuilder(
      stream: _col.where('stadiumId', isEqualTo: widget.stadiumId).snapshots(),
      builder: (ctx, snap) {
        if (!snap.hasData) return Center(child: CircularProgressIndicator(color: accentGreen));
        final docs = snap.data!.docs;
        if (docs.isEmpty) {
          return Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.category_outlined, color: textSecondary, size: 56), const SizedBox(height: 16),
            Text(tr('אין סוגי הזמנות', 'No booking types'), style: TextStyle(color: textSecondary, fontSize: 15)),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: _loading ? null : _loadDefaults,
              icon: _loading ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: bgColor, strokeWidth: 2)) : const Icon(Icons.download_outlined, size: 18),
              label: Text(tr('טען ברירות מחדל', 'Load Defaults')),
              style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor, iconColor: bgColor, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)), padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12)),
            ),
          ]));
        }
        return ListView(padding: const EdgeInsets.all(16), children: [
          secTitle(tr('סוגי הזמנות', 'BOOKING TYPES')), const SizedBox(height: 12),
          ...docs.map((doc) {
            final t = doc.data();
            final col = colorForType(t['color'] as String?);
            return ClipRRect(borderRadius: BorderRadius.circular(12), child: Container(
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(color: cardColor, border: Border.all(color: borderColor)),
              child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Container(width: 3, color: col),
                Expanded(child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  leading: Container(width: 40, height: 40, decoration: BoxDecoration(color: col.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)), child: Icon(iconForType(t['icon'] as String?), color: col, size: 20)),
                  title: Text('${t['name'] ?? ''} / ${t['nameEn'] ?? ''}', style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 13)),
                  subtitle: Text('₪${t['price'] ?? ''}/2hr', style: TextStyle(color: col.withValues(alpha: 0.8), fontSize: 11)),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(icon: Icon(Icons.edit_outlined,   size: 18, color: textSecondary), onPressed: () => _showTypeDialog(type: t, docId: doc.id)),
                    IconButton(icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),     onPressed: () => _deleteType(doc.id)),
                  ]),
                )),
              ])),
            ));
          }),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _loading ? null : _loadDefaults,
            icon: const Icon(Icons.refresh, size: 16),
            label: Text(tr('טען ברירות מחדל', 'Load Defaults')),
            style: OutlinedButton.styleFrom(foregroundColor: textSecondary, side: BorderSide(color: borderColor), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
          ),
        ]);
      },
    ),
  );
}

// ==================== STADIUM IMAGE SCREEN ====================
class StadiumImageScreen extends StatefulWidget {
  final String stadiumId, stadiumName;
  const StadiumImageScreen({super.key, required this.stadiumId, required this.stadiumName});
  @override State<StadiumImageScreen> createState() => _StadiumImageScreenState();
}

class _StadiumImageScreenState extends State<StadiumImageScreen> {
  String? _currentUrl;
  bool _loading = true, _uploading = false;
  double _progress = 0;

  @override void initState() { super.initState(); _loadCurrent(); }

  Future<void> _loadCurrent() async {
    try {
      final doc = await FirebaseFirestore.instance.collection('stadium_config').doc(widget.stadiumId).get();
      if (doc.exists) _currentUrl = doc.data()?['backgroundImage'] as String?;
    } catch (_) {}
    setState(() => _loading = false);
  }

  Future<void> _pickAndUpload() async {
    try {
      final picker = ImagePicker();
      final XFile? picked = await picker.pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85);
      if (picked == null) return;
      setState(() { _uploading = true; _progress = 0; });

      final Uint8List bytes = await picked.readAsBytes();
      final fileName = '${widget.stadiumId}_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final ref = FirebaseStorage.instance.ref().child('stadium_images').child(fileName);

      final task = ref.putData(bytes, SettableMetadata(contentType: 'image/jpeg'));
      task.snapshotEvents.listen((s) {
        if (s.totalBytes > 0) setState(() => _progress = s.bytesTransferred / s.totalBytes);
      });
      await task;
      final url = await ref.getDownloadURL();

      await FirebaseFirestore.instance.collection('stadium_config').doc(widget.stadiumId).set(
        {'backgroundImage': url, 'updatedAt': DateTime.now().toIso8601String()},
        SetOptions(merge: true),
      );

      setState(() { _currentUrl = url; _uploading = false; });
      if (mounted) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('התמונה הועלתה!', 'Image uploaded!')), backgroundColor: accentGreen)); }
    } catch (e) {
      setState(() => _uploading = false);
      if (mounted) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('שגיאה: $e', 'Error: $e')), backgroundColor: Colors.red)); }
    }
  }

  Future<void> _removeImage() async {
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      backgroundColor: cardColor,
      title: Text(tr('להסיר תמונה?', 'Remove image?'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
      content: Text(tr('תחזור לתמונת ברירת המחדל', 'Will restore default image'), style: TextStyle(color: textSecondary)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
        TextButton(onPressed: () => Navigator.pop(context, true),  child: Text(tr('הסר',  'Remove'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold))),
      ],
    ));
    if (ok == true) {
      await FirebaseFirestore.instance.collection('stadium_config').doc(widget.stadiumId).update({'backgroundImage': FieldValue.delete()});
      setState(() => _currentUrl = null);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: bgColor,
    appBar: playerAppBarFor('${tr('תמונת רקע', 'IMAGE')} — ${widget.stadiumName}', context),
    body: _loading
      ? Center(child: CircularProgressIndicator(color: accentGreen))
      : ListView(padding: const EdgeInsets.all(16), children: [
          secTitle(tr('תצוגה מקדימה', 'PREVIEW')), const SizedBox(height: 10),
          ClipRRect(borderRadius: BorderRadius.circular(16),
            child: Container(
              height: 200, width: double.infinity,
              decoration: BoxDecoration(
                gradient: _currentUrl == null
                  ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
                      colors: [accentGreen.withValues(alpha: 0.25), gradientEnd])
                  : null,
              ),
              child: _currentUrl != null
                ? Image.network(_currentUrl!, fit: BoxFit.cover,
                    cacheHeight: 400, cacheWidth: 1200,
                    loadingBuilder: (_, child, p) => p == null ? child
                      : Center(child: CircularProgressIndicator(color: accentGreen)),
                    errorBuilder: (_, __, ___) => Center(child: Icon(Icons.broken_image, color: Colors.red.withValues(alpha: 0.6), size: 48)))
                : Center(child: Icon(Icons.sports_soccer, color: accentGreen.withValues(alpha: 0.6), size: 80)),
            )),
          const SizedBox(height: 6),
          if (_currentUrl == null)
            Text(tr('ברירת מחדל (אין תמונה)', 'Default (no image)'), textAlign: TextAlign.center, style: TextStyle(color: textSecondary, fontSize: 11)),
          const SizedBox(height: 24),
          if (_uploading) ...[
            Container(padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
              child: Column(children: [
                Row(children: [
                  Icon(Icons.cloud_upload_outlined, color: accentGreen, size: 18), const SizedBox(width: 8),
                  Text(tr('מעלה תמונה...', 'Uploading...'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold)),
                ]),
                const SizedBox(height: 10),
                ClipRRect(borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(value: _progress, backgroundColor: bgColor, valueColor: AlwaysStoppedAnimation<Color>(accentGreen), minHeight: 8)),
                const SizedBox(height: 6),
                Text('${(_progress * 100).toInt()}%', style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold)),
              ])),
          ] else ...[
            SizedBox(width: double.infinity, height: 54,
              child: ElevatedButton.icon(
                onPressed: _pickAndUpload,
                icon: const Icon(Icons.add_photo_alternate_outlined, size: 22),
                label: Text(tr('בחר תמונה מהגלריה', 'CHOOSE IMAGE FROM GALLERY'), style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 1)),
                style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor, iconColor: bgColor, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
              )),
            if (_currentUrl != null) ...[
              const SizedBox(height: 10),
              SizedBox(width: double.infinity, height: 48,
                child: TextButton.icon(
                  onPressed: _removeImage,
                  icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
                  label: Text(tr('הסר תמונה', 'REMOVE IMAGE'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w900)),
                  style: TextButton.styleFrom(backgroundColor: Colors.red.withValues(alpha: 0.08), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: Colors.red.withValues(alpha: 0.3)))),
                )),
            ],
          ],
          const SizedBox(height: 24),
          Container(padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.blue.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.blue.withValues(alpha: 0.2))),
            child: Row(children: [
              const Icon(Icons.info_outline, color: Colors.blue, size: 16), const SizedBox(width: 8),
              Expanded(child: Text(
                tr('התמונה תוצג במסך הבית של האפליקציה על כרטיס המגרש', 'The image will appear on the stadium card in the home screen'),
                style: const TextStyle(color: Colors.blue, fontSize: 12))),
            ])),
        ]),
  );
}

// ==================== VENUE IMAGE (admin upload) ====================
class VenueImageScreen extends StatefulWidget {
  final String venueId, venueName;
  const VenueImageScreen({super.key, required this.venueId, required this.venueName});
  @override State<VenueImageScreen> createState() => _VenueImageScreenState();
}

class _VenueImageScreenState extends State<VenueImageScreen> {
  String? _currentUrl;
  bool _loading = true, _uploading = false;
  double _progress = 0;

  @override void initState() { super.initState(); _loadCurrent(); }

  Future<void> _loadCurrent() async {
    try {
      final doc = await FirebaseFirestore.instance.collection('venue_config').doc(widget.venueId).get();
      if (doc.exists) _currentUrl = doc.data()?['backgroundImage'] as String?;
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _pickAndUpload() async {
    // Save as base64 in Firestore instead of Firebase Storage (Storage
    // requires the Blaze plan since 2024). Firestore is on the free tier.
    // We compress aggressively to stay well under the 1MB document limit.
    try {
      final picker = ImagePicker();
      final XFile? picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 800,        // small enough for a 110px-tall card header
        imageQuality: 60,     // ~50–80KB JPEG → ~70–110KB base64
      );
      if (picked == null) return;
      setState(() { _uploading = true; _progress = 0.1; });

      final Uint8List bytes = await picked.readAsBytes();
      if (bytes.isEmpty) {
        throw Exception(tr('הקובץ ריק או לא ניתן לקריאה', 'File is empty or unreadable'));
      }
      // Hard cap: Firestore docs cap at 1MB. base64 inflates by ~33%, so
      // we limit the raw image to ~700KB to leave headroom for other fields.
      if (bytes.length > 700 * 1024) {
        throw Exception(tr(
          'התמונה גדולה מדי (${(bytes.length / 1024).round()} KB). מקסימום ~700 KB. בחר תמונה קטנה יותר או ירד באיכות.',
          'Image too large (${(bytes.length / 1024).round()} KB). Max ~700 KB. Pick a smaller image.',
        ));
      }

      setState(() => _progress = 0.5);
      final dataUrl = 'data:image/jpeg;base64,${base64Encode(bytes)}';

      setState(() => _progress = 0.8);
      await FirebaseFirestore.instance.collection('venue_config').doc(widget.venueId).set(
        {
          'backgroundImage': dataUrl,
          'updatedAt': DateTime.now().toIso8601String(),
        },
        SetOptions(merge: true),
      );

      if (!mounted) return;
      setState(() { _currentUrl = dataUrl; _uploading = false; _progress = 1; });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('התמונה נשמרה!', 'Image saved!')),
        backgroundColor: accentGreen,
      ));
    } on FirebaseException catch (e) {
      if (!mounted) return;
      setState(() => _uploading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr(
          'שגיאת Firebase (${e.code}): ${e.message ?? ""}',
          'Firebase error (${e.code}): ${e.message ?? ""}',
        )),
        backgroundColor: Colors.red,
        duration: const Duration(seconds: 8),
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('שגיאה: $e', 'Error: $e')),
        backgroundColor: Colors.red,
        duration: const Duration(seconds: 6),
      ));
    }
  }

  Future<void> _removeImage() async {
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      backgroundColor: cardColor,
      title: Text(tr('להסיר תמונה?', 'Remove image?'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
      content: Text(tr('תחזור לתמונת ברירת המחדל', 'Will restore default image'), style: TextStyle(color: textSecondary)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
        TextButton(onPressed: () => Navigator.pop(context, true),  child: Text(tr('הסר',  'Remove'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold))),
      ],
    ));
    if (ok == true) {
      // Storage write requires Blaze plan; we now store as base64 in
      // Firestore, so removal is a single field delete. If a legacy URL
      // (gs://… or https://…firebasestorage…) is present, try to delete
      // the underlying Storage file too — best-effort, won't block.
      final value = _currentUrl;
      try {
        if (value != null && value.isNotEmpty && !value.startsWith('data:')) {
          await FirebaseStorage.instance.refFromURL(value).delete();
        }
      } catch (_) {/* legacy file may be missing or Storage unavailable — ignore */}
      try {
        await FirebaseFirestore.instance.collection('venue_config').doc(widget.venueId).update({'backgroundImage': FieldValue.delete()});
      } catch (_) {/* doc may not exist; that's fine */}
      if (mounted) {
        setState(() => _currentUrl = null);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('התמונה הוסרה', 'Image removed')), backgroundColor: accentGreen,
        ));
      }
    }
  }

  /// Renders either an `Image.memory` (for base64 data URLs stored in
  /// Firestore — current free-tier path) or `Image.network` (for legacy
  /// Firebase Storage URLs).
  Widget _buildPreview(String src) {
    if (src.startsWith('data:image')) {
      try {
        final base64Part = src.split(',').last;
        final bytes = base64Decode(base64Part);
        return Image.memory(
          bytes,
          fit: BoxFit.cover,
          cacheHeight: 400, cacheWidth: 1200,
          errorBuilder: (_, __, ___) => Center(
            child: Icon(Icons.broken_image, color: Colors.red.withValues(alpha: 0.6), size: 48),
          ),
        );
      } catch (_) {
        return Center(child: Icon(Icons.broken_image, color: Colors.red.withValues(alpha: 0.6), size: 48));
      }
    }
    return Image.network(
      src,
      fit: BoxFit.cover,
      cacheHeight: 400, cacheWidth: 1200,
      loadingBuilder: (_, child, p) => p == null ? child
          : Center(child: CircularProgressIndicator(color: accentGreen)),
      errorBuilder: (_, __, ___) => Center(
        child: Icon(Icons.broken_image, color: Colors.red.withValues(alpha: 0.6), size: 48),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: bgColor,
    appBar: AppBar(
      backgroundColor: bgColor,
      elevation: 0,
      iconTheme: IconThemeData(color: textSecondary),
      title: Text(
        '${tr('תמונת מתחם', 'VENUE IMAGE')} — ${widget.venueName}',
        style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 2, fontSize: 16),
      ),
    ),
    body: _loading
      ? Center(child: CircularProgressIndicator(color: accentGreen))
      : ListView(padding: const EdgeInsets.all(16), children: [
          secTitle(tr('תצוגה מקדימה', 'PREVIEW')), const SizedBox(height: 10),
          ClipRRect(borderRadius: BorderRadius.circular(radiusXl),
            child: Container(
              height: 200, width: double.infinity,
              decoration: BoxDecoration(
                gradient: _currentUrl == null
                  ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
                      colors: [accentGreen.withValues(alpha: 0.25), gradientEnd])
                  : null,
              ),
              child: _currentUrl != null
                ? _buildPreview(_currentUrl!)
                : Center(child: Icon(Icons.stadium_rounded, color: accentGreen, size: 80)),
            )),
          const SizedBox(height: 6),
          if (_currentUrl == null)
            Text(tr('ברירת מחדל (אין תמונה)', 'Default (no image)'), textAlign: TextAlign.center, style: TextStyle(color: textSecondary, fontSize: 11)),
          const SizedBox(height: 24),
          if (_uploading) ...[
            Container(padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
              child: Column(children: [
                Row(children: [
                  Icon(Icons.cloud_upload_outlined, color: accentGreen, size: 18), const SizedBox(width: 8),
                  Text(tr('מעלה תמונה...', 'Uploading...'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold)),
                ]),
                const SizedBox(height: 10),
                ClipRRect(borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(value: _progress, backgroundColor: bgColor, valueColor: AlwaysStoppedAnimation<Color>(accentGreen), minHeight: 8)),
                const SizedBox(height: 6),
                Text('${(_progress * 100).toInt()}%', style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold)),
              ])),
          ] else ...[
            SizedBox(width: double.infinity, height: 54,
              child: ElevatedButton.icon(
                onPressed: _pickAndUpload,
                icon: const Icon(Icons.add_photo_alternate_outlined, size: 22),
                label: Text(tr('בחר תמונה מהגלריה', 'CHOOSE IMAGE FROM GALLERY'), style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 1)),
                style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor, iconColor: bgColor, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
              )),
            if (_currentUrl != null) ...[
              const SizedBox(height: 10),
              SizedBox(width: double.infinity, height: 48,
                child: TextButton.icon(
                  onPressed: _removeImage,
                  icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
                  label: Text(tr('הסר תמונה', 'REMOVE IMAGE'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w900)),
                  style: TextButton.styleFrom(backgroundColor: Colors.red.withValues(alpha: 0.08), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: Colors.red.withValues(alpha: 0.3)))),
                )),
            ],
          ],
          const SizedBox(height: 24),
          Container(padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.blue.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.blue.withValues(alpha: 0.2))),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.info_outline, color: Colors.blue, size: 16), const SizedBox(width: 8),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                  tr('התמונה תוצג בכרטיס המתחם במסך הבית', 'The image will appear on the venue card in the home screen'),
                  style: const TextStyle(color: Colors.blue, fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  tr('מומלץ: יחס 16:9 • מקסימום ~700KB (התמונה נדחסת אוטומטית ל-800px)',
                     'Recommended: 16:9 • max ~700KB (auto-compressed to 800px width)'),
                  style: TextStyle(color: textSecondary, fontSize: 11),
                ),
              ])),
            ])),
        ]),
  );
}

// ==================== CONTACT CONFIG (SUPER ADMIN) ====================
class AppContactConfigScreen extends StatefulWidget {
  const AppContactConfigScreen({super.key});

  @override
  State<AppContactConfigScreen> createState() => _AppContactConfigScreenState();
}

class _AppContactConfigScreenState extends State<AppContactConfigScreen> {
  final _formKey  = GlobalKey<FormState>();
  final _nameCtrl  = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _noteCtrl  = TextEditingController();
  bool _loading = true;
  bool _saving  = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final doc = await FirebaseFirestore.instance.collection('app_config').doc('contact').get();
      if (doc.exists) {
        final d = doc.data() ?? <String, dynamic>{};
        _nameCtrl.text  = (d['name']  as String?) ?? '';
        _emailCtrl.text = (d['email'] as String?) ?? '';
        _phoneCtrl.text = (d['phone'] as String?) ?? '';
        _noteCtrl.text  = (d['note']  as String?) ?? '';
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await FirebaseFirestore.instance.collection('app_config').doc('contact').set({
        'name':  _nameCtrl.text.trim(),
        'email': _emailCtrl.text.trim(),
        'phone': _phoneCtrl.text.trim(),
        'note':  _noteCtrl.text.trim(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('פרטי הקשר נשמרו ✓', 'Contact details saved ✓')),
        backgroundColor: accentGreen,
      ));
    } catch (e) {
      if (mounted) showAppError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final isMobile = width < 700;
    return Scaffold(
      backgroundColor: bgColor,
      appBar: AdminAppBar(
        title: Text(
          tr('ערוך פרטי קשר', 'Edit Contact Info'),
          style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 1, fontSize: 16),
        ),
      ),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: accentGreen))
          : SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: EdgeInsets.symmetric(
                    horizontal: isMobile ? spaceMd : spaceXl,
                    vertical: spaceLg,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Form(
                      key: _formKey,
                      child: Container(
                        padding: const EdgeInsets.all(spaceLg),
                        decoration: BoxDecoration(
                          color: cardColor,
                          borderRadius: BorderRadius.circular(radiusXl),
                          border: Border.all(color: borderColor),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            appTextField(
                              controller: _nameCtrl,
                              label: tr('שם', 'Name'),
                              icon: Icons.person_outline,
                            ),
                            const SizedBox(height: spaceMd),
                            appTextField(
                              controller: _emailCtrl,
                              label: tr('אימייל', 'Email'),
                              icon: Icons.email_outlined,
                              keyboardType: TextInputType.emailAddress,
                            ),
                            const SizedBox(height: spaceMd),
                            appTextField(
                              controller: _phoneCtrl,
                              label: tr('טלפון', 'Phone'),
                              icon: Icons.phone_outlined,
                              keyboardType: TextInputType.phone,
                            ),
                            const SizedBox(height: spaceMd),
                            TextFormField(
                              controller: _noteCtrl,
                              maxLines: 4,
                              style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w500),
                              decoration: InputDecoration(
                                labelText: tr('הערה', 'Note'),
                                labelStyle: TextStyle(color: textSecondary, fontSize: 13),
                                filled: true,
                                fillColor: cardColor,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
                                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
                                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: accentGreen, width: 2)),
                              ),
                            ),
                            const SizedBox(height: spaceLg),
                            appPrimaryButton(
                              label: _saving ? tr('שומר...', 'Saving...') : tr('שמור', 'Save'),
                              icon: _saving ? null : Icons.save_outlined,
                              onPressed: _saving ? null : _save,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}
