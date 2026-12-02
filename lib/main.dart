import 'dart:async';
import 'dart:convert' show base64Decode, base64Encode;
import 'dart:typed_data' show Uint8List;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'push_env.dart';
import 'package:image_picker/image_picker.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:image/image.dart' as img;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'firebase_options.dart';
import 'israel_cities.dart';
import 'excel_report.dart';
import 'export_stub.dart' if (dart.library.html) 'export_web.dart';
import 'school/school_logic.dart';

part 'school/school_admin.dart';
part 'school/school_parent.dart';
part 'school/school_registrations.dart';
part 'school/school_attendance.dart';
part 'school/school_payments.dart';
part 'school/school_coach.dart';
part 'school/school_summary.dart';

// ==================== LANGUAGE ====================
bool isHebrew = true;
String tr(String he, String en) => isHebrew ? he : en;

// ==================== CONFIG ====================
/// Hard-coded fallback contact email shown on the Contact screen when the
/// `app_config/contact` doc is missing, empty, or unreadable.
const String kDefaultContactEmail = 'MANSOURSHADY69@gmail.com';

/// Clubs and courts all come from the owner's screen (Firestore `venues` and
/// `stadiums`, merged in by loadCatalog). Nothing is defined in code.
final List<Map<String, dynamic>> allStadiums = [];

final List<Map<String, dynamic>> venues = [];

Map<String, dynamic>? venueForStadium(String stadiumId) {
  for (final v in venues) {
    if ((v['stadiumIds'] as List).contains(stadiumId)) return v;
  }
  return null;
}

/// A court the owner opened but whose admin hasn't set a price yet is not
/// shown to players.
bool courtIsReady(Map<String, dynamic> court) => court['pricePerHour'] is num || court['price'] is num;

/// Venues players can see: at least one court with a price.
bool venueIsReady(Map<String, dynamic> venue) {
  final ids = (venue['stadiumIds'] as List? ?? const []).cast<String>();
  return allStadiums.any((s) => ids.contains(s['id']) && courtIsReady(s));
}

Map<String, dynamic>? venueById(String id) {
  try { return venues.firstWhere((v) => v['id'] == id); } catch (_) { return null; }
}

// ==================== SPORTS (padel / tennis) ====================
// Sport lives on each court as the existing `type` field. A missing value
// means Football, so the live football venues need no data migration.
const String kSportFootball = 'Football';
const String kSportPadel    = 'Padel';
const String kSportTennis   = 'Tennis';

/// Per-sport defaults. Football values mirror today's behaviour exactly
/// (2h default slots, 60/90/120 options, 18-player display cap) so football
/// screens stay identical; only padel/tennis read the other entries.
const Map<String, Map<String, dynamic>> sportDefaults = {
  kSportFootball: {'slotOptions': [60, 90, 120], 'defaultSlotMinutes': 120, 'maxPlayers': 15},
  kSportPadel:    {'slotOptions': [60, 90, 120], 'defaultSlotMinutes': 90,  'maxPlayers': 4},
  kSportTennis:   {'slotOptions': [60, 90, 120], 'defaultSlotMinutes': 60,  'maxPlayers': 4, 'singlesPlayers': 2},
};

/// Sport of a court map (from `allStadiums`). Missing/unknown → Football.
String sportOf(Map<String, dynamic>? stadium) {
  final t = stadium?['type'] as String?;
  return (t == kSportPadel || t == kSportTennis) ? t! : kSportFootball;
}

bool isRacketSport(String sport) => sport == kSportPadel || sport == kSportTennis;

/// How a court takes payment, as the court admin chose: 'cash' (at the
/// court) and/or 'paybox'. Only the person who booked pays, for the whole
/// booking; friends who join settle with them, not with the court.
List<String> courtPayMethods(Map<String, dynamic>? court) => [
  if (court?['payCash'] != false) 'cash',
  if (court?['payPaybox'] == true && payboxLinkOf(court).isNotEmpty) 'paybox',
];

String payboxLinkOf(Map<String, dynamic>? court) => ((court?['payboxLink'] as String?) ?? '').trim();

String payMethodLabel(String? m) => m == 'paybox' ? 'PayBox' : tr('מזומן במגרש', 'Cash at the court');

/// Paid in full, as the court admin recorded it.
bool bookingPaid(Map<String, dynamic> b) => bookingPayState(b) == 'paid';

/// Opens the court's PayBox link (the one the admin pasted from the app).
Future<void> openPaybox(BuildContext context, Map<String, dynamic>? court) {
  final link = payboxLinkOf(court);
  return openExternalLink(context, Uri.parse(link.startsWith('http') ? link : 'https://$link'));
}

/// Most players in one booking on this court: the court admin's setting,
/// else 4 for padel/tennis and 15 for football.
int courtMaxPlayers(Map<String, dynamic>? court) =>
    (court?['maxPlayers'] as num?)?.toInt() ?? (sportDefaults[sportOf(court)]!['maxPlayers'] as int);

/// Sports offered by a venue, derived from its courts.
Set<String> sportsOfVenue(Map<String, dynamic> venue) {
  final ids = (venue['stadiumIds'] as List? ?? const []).cast<String>();
  return allStadiums.where((s) => ids.contains(s['id'])).map(sportOf).toSet();
}

/// Primary sport of a venue (first non-football sport if any).
String venueSport(Map<String, dynamic> venue) {
  final s = sportsOfVenue(venue);
  if (s.contains(kSportPadel)) return kSportPadel;
  if (s.contains(kSportTennis)) return kSportTennis;
  return kSportFootball;
}

/// Stable city key for a venue (English name, falls back to Hebrew), built
/// from the existing region/regionEn fields. Missing → Nazareth, matching
/// the fallback _VenueCard already uses for display.
String venueCityKey(Map<String, dynamic> venue) =>
    (venue['regionEn'] as String?) ?? (venue['region'] as String?) ?? 'Nazareth';

/// Display name of a city key in the current language.
String cityLabel(String key) {
  for (final v in venues) {
    if (venueCityKey(v) == key) {
      return isHebrew ? ((v['region'] as String?) ?? key) : key;
    }
  }
  return key;
}

IconData sportIcon(String sport) =>
    sport == kSportFootball ? Icons.sports_soccer : Icons.sports_tennis;

String sportLabel(String sport) {
  switch (sport) {
    case kSportPadel:  return tr('פאדל', 'Padel');
    case kSportTennis: return tr('טניס', 'Tennis');
    default:           return tr('כדורגל', 'Football');
  }
}

/// "Court" wording for padel/tennis. For football returns [footballHe] /
/// [footballEn] unchanged, so every existing football string is preserved.
String courtWord(String sport, String footballHe, String footballEn, {bool plural = false}) {
  switch (sport) {
    case kSportPadel:  return tr(plural ? 'מגרשי פאדל' : 'מגרש פאדל', plural ? 'courts' : 'Court');
    case kSportTennis: return tr(plural ? 'מגרשי טניס' : 'מגרש טניס', plural ? 'courts' : 'Court');
    default:           return tr(footballHe, footballEn);
  }
}

/// Build slots of [durationMinutes] between [open] and [close] ("HH:mm").
/// Used only for racket-sport courts that define opening hours.
List<Map<String, String>> buildSlotsBetween(String open, String close, int durationMinutes) {
  final slots = <Map<String, String>>[];
  var cursor = _minutesOf(open);
  var end = _minutesOf(close);
  if (end <= cursor) end += 24 * 60;
  while (cursor + durationMinutes <= end) {
    final m = cursor % (24 * 60);
    final start = '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
    slots.add({'start': start, 'end': _addMinutes(start, durationMinutes)});
    cursor += durationMinutes;
  }
  return slots;
}

/// Default day schedule for a court when no admin_schedule override exists.
/// Football → the existing [defaultSlots] (unchanged).
List<Map<String, String>> defaultSlotsForStadium(Map<String, dynamic>? stadium) {
  final sport = sportOf(stadium);
  if (!courtHasOwnHours(stadium)) return List.from(defaultSlots);
  final mins = (stadium?['slotMinutes'] as int?) ?? (sportDefaults[sport]!['defaultSlotMinutes'] as int);
  return buildSlotsBetween(
    (stadium?['openTime'] as String?) ?? '08:00',
    (stadium?['closeTime'] as String?) ?? '00:00',
    mins,
  );
}

// ==================== COURT CATALOG & ROLES ====================
// Owner of the whole app. Must match isOwner() in firestore.rules.
const String kOwnerEmail = 'mansourshady69@gmail.com';
bool isOwnerEmail(String? email) => email?.trim().toLowerCase() == kOwnerEmail;

/// The code-defined venues/courts, captured once so reloads start clean.
List<Map<String, dynamic>>? _baseStadiums;
List<Map<String, dynamic>>? _baseVenues;

/// Courts the owner removed. Kept so they can be restored, and so their names
/// stay reserved: availability is looked up by court name.
final List<Map<String, dynamic>> hiddenCourts = [];

/// Merges the `venues` and `stadiums` collections over the code-defined lists.
/// A doc with the same id as a code-defined entry overrides it (active:false
/// hides it). On any failure the current lists stay as they are, so the
/// football venues keep working.
Future<void> loadCatalog() async {
  try {
    final db = FirebaseFirestore.instance;
    final results = await Future.wait([
      db.collection('venues').get(),
      db.collection('stadiums').get(),
    ]).timeout(const Duration(seconds: 8));
    applyCatalog(
      [for (final d in results[0].docs) {...d.data(), 'id': d.id}],
      [for (final d in results[1].docs) {...d.data(), 'id': d.id}],
    );
  } catch (_) {/* keep the current lists */}
}

void applyCatalog(List<Map<String, dynamic>> venueDocs, List<Map<String, dynamic>> courtDocs) {
  _baseStadiums ??= List.of(allStadiums);
  _baseVenues ??= List.of(venues);

  final courts = <String, Map<String, dynamic>>{
    for (final c in _baseStadiums!) c['id'] as String: Map<String, dynamic>.of(c),
  };
  for (final d in courtDocs) {
    courts[d['id'] as String] = {...?courts[d['id']], ...d};
  }

  final clubs = <String, Map<String, dynamic>>{
    for (final v in _baseVenues!)
      v['id'] as String: {...v, 'stadiumIds': List<String>.from(v['stadiumIds'] as List)},
  };
  for (final d in venueDocs) {
    final existing = clubs[d['id']];
    clubs[d['id'] as String] = {...?existing, ...d, 'stadiumIds': existing?['stadiumIds'] ?? <String>[]};
  }

  for (final c in courts.values) {
    final ids = clubs[c['venueId']]?['stadiumIds'] as List<String>?;
    if (ids != null && !ids.contains(c['id'])) ids.add(c['id'] as String);
  }

  final hidden = courts.values.where((c) => c['active'] == false).toList();
  final hiddenIds = hidden.map((c) => c['id']).toSet();
  for (final c in hidden) {
    for (final club in clubs.values) {
      if ((club['stadiumIds'] as List<String>).contains(c['id'])) {
        c['venueName'] = club['name'];
        c['venueId'] ??= club['id'];
      }
    }
  }
  for (final club in clubs.values) {
    (club['stadiumIds'] as List<String>).removeWhere(hiddenIds.contains);
  }

  allStadiums
    ..clear()
    ..addAll(courts.values.where((c) => c['active'] != false));
  venues
    ..clear()
    ..addAll(clubs.values.where((v) => v['active'] != false && (v['stadiumIds'] as List).isNotEmpty));
  hiddenCourts
    ..clear()
    ..addAll(hidden);
}

Map<String, dynamic>? stadiumById(String id) {
  for (final s in allStadiums) {
    if (s['id'] == id) return s;
  }
  return null;
}

/// Courts with their own opening hours and hourly price: padel, tennis and
/// anything added from the owner's screen. The three original football courts
/// have no openTime, so they keep the existing 2-hour schedule.
bool courtHasOwnHours(Map<String, dynamic>? stadium) =>
    isRacketSport(sportOf(stadium)) || stadium?['openTime'] != null;

/// The single booking type offered on such a court.
Map<String, dynamic> plainCourtType(Map<String, dynamic>? stadium) {
  final sport = sportOf(stadium);
  const he = {kSportPadel: 'מגרש פאדל', kSportTennis: 'מגרש טניס', kSportFootball: 'כדורגל'};
  const en = {kSportPadel: 'Padel court', kSportTennis: 'Tennis court', kSportFootball: 'Football'};
  return {
    'name': he[sport], 'nameEn': en[sport],
    'icon': isRacketSport(sport) ? 'tennis' : 'soccer', 'color': 'green',
    'price': stadium?['price'], 'pricePerHour': stadium?['pricePerHour'],
  };
}

/// Where a signed-in user lands. The three original admin emails are unchanged.
/// The owner and court admins need a verified email (firestore.rules requires
/// it too); until then they get the normal player home with its verify banner.
Future<Widget> homeScreenForUser(User user) async {
  if (user.isAnonymous) return const PlayerShell();
  final email = user.email ?? '';

  final lower = email.toLowerCase();
  try {
    if (isOwnerEmail(lower)) {
      if (await _refreshVerified(user)) return const SuperAdminScreen();
      return const PlayerShell();
    }
    final doc = await FirebaseFirestore.instance
        .collection('court_admins').doc(lower).get()
        .timeout(const Duration(seconds: 5));
    final ids = List<String>.from((doc.data()?['stadiumIds'] as List?) ?? const []);
    if (ids.isNotEmpty) {
      if (await _refreshVerified(user)) return CourtAdminScreen(stadiumIds: ids);
      // A court admin who hasn't opened the verification email yet is told
      // so, instead of silently landing on the player screens.
      return const CourtAdminVerifyScreen();
    }
    // A kids-school coach (the email on an active coach card).
    if (lower.isNotEmpty && (await myCoachCards(lower)).isNotEmpty) {
      if (await _refreshVerified(user)) return const CoachHomeScreen();
      return const CourtAdminVerifyScreen(coach: true);
    }
  } catch (_) {/* fall through to the player home */}
  return const PlayerShell();
}

/// Picks up an email verified moments ago, including in the ID token the
/// security rules read.
Future<bool> _refreshVerified(User user) async {
  await user.reload();
  final fresh = FirebaseAuth.instance.currentUser;
  if (fresh == null || !fresh.emailVerified) return false;
  await fresh.getIdToken(true);
  return true;
}

/// The player's main screen: Home, My Bookings, School, Join a game, Profile tabs.
class PlayerShell extends StatefulWidget {
  final int initialTab;
  const PlayerShell({super.key, this.initialTab = 0});
  @override
  State<PlayerShell> createState() => _PlayerShellState();
}

class _PlayerShellState extends State<PlayerShell> {
  /// The shell on screen, so menus on pushed screens can switch its tab.
  static _PlayerShellState? current;

  late int _tab = widget.initialTab;
  // Bumped on every tab change so My Bookings / Profile reload fresh data.
  int _visit = 0;

  @override
  void initState() {
    super.initState();
    current = this;
    // Apps ask once; the web asks only after a tap (banner / profile).
    syncPushToken(ask: !kIsWeb);
  }

  @override
  void dispose() {
    if (current == this) current = null;
    super.dispose();
  }

  void select(int tab) => setState(() { _tab = tab; _visit++; });

  Widget _item(int i, String id, IconData icon, String label) {
    final sel = _tab == i;
    return Expanded(
      child: Semantics(
        identifier: id,
        button: true,
        selected: sel,
        container: true,
        child: InkWell(
          onTap: () => select(i),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                decoration: BoxDecoration(
                  color: sel ? accentGreen.withValues(alpha: 0.15) : Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(icon, size: 22, color: sel ? accentGreen : textSecondary),
              ),
              const SizedBox(height: 3),
              Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, fontWeight: sel ? FontWeight.w800 : FontWeight.w600, color: sel ? accentGreen : textSecondary)),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Back on another tab returns to Home before leaving the app.
      canPop: _tab == 0,
      onPopInvokedWithResult: (didPop, _) { if (!didPop) select(0); },
      child: Scaffold(
        backgroundColor: bgColor,
        body: IndexedStack(index: _tab, children: [
          const VenueSelectionScreen(),
          _tab != 1 ? const SizedBox.shrink()
            : isGuestUser ? GuestGate(title: tr('ההזמנות שלי', 'MY BOOKINGS'), message: tr('התחבר כדי לראות את ההזמנות שלך', 'Sign in to see your bookings'))
            : MyBookingsScreen(key: ValueKey('bookings$_visit')),
          _tab == 2 ? SchoolsScreen(key: ValueKey('school$_visit')) : const SizedBox.shrink(),
          _tab == 3 ? JoinByCodeScreen(key: ValueKey('join$_visit')) : const SizedBox.shrink(),
          _tab != 4 ? const SizedBox.shrink()
            : isGuestUser ? GuestGate(title: tr('פרופיל', 'PROFILE'), message: tr('התחבר כדי לראות ולערוך את הפרטים שלך', 'Sign in to see and edit your details'))
            : ProfileScreen(key: ValueKey('profile$_visit')),
        ]),
        bottomNavigationBar: Container(
          decoration: BoxDecoration(
            color: cardColor,
            border: Border(top: BorderSide(color: borderColor)),
          ),
          child: SafeArea(
            top: false,
            child: Row(children: [
              _item(0, 'tab_home', Icons.home_rounded, tr('בית', 'Home')),
              _item(1, 'tab_bookings', Icons.calendar_month_rounded, tr('ההזמנות שלי', 'My bookings')),
              _item(3, 'tab_join', Icons.group_add_rounded, tr('הצטרף', 'Join')),
              _item(2, 'tab_school', Icons.school_rounded, tr('בית ספר', 'School')),
              _item(4, 'tab_profile', Icons.person_rounded, tr('פרופיל', 'Profile')),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Opens a tab of the player's main screen from anywhere (a pushed screen
/// returns to it first); without one, as admins have, opens the page itself.
void openPlayerTab(BuildContext context, int tab) {
  final shell = _PlayerShellState.current;
  if (shell != null && shell.mounted) {
    Navigator.of(context).popUntil((r) => r.isFirst);
    shell.select(tab);
    return;
  }
  const pages = [VenueSelectionScreen(), MyBookingsScreen(), SchoolsScreen(), JoinByCodeScreen(), ProfileScreen()];
  navigateTo(context, pages[tab]);
}

/// Venue card -> straight to the times of its first court; the booking
/// screen switches between the venue's courts.
void openVenueBooking(BuildContext context, Map<String, dynamic> venue) {
  final ids = (venue['stadiumIds'] as List? ?? const []).cast<String>();
  final courts = [
    for (final id in ids) ...allStadiums.where((s) => s['id'] == id && courtIsReady(s)),
  ];
  if (courts.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr('אין כרגע מגרשים להזמנה במקום הזה', 'No courts to book here right now')),
      backgroundColor: colorWarning,
    ));
    return;
  }
  navigateTo(context, BookingScreen(stadium: courts.first, courts: courts));
}

/// Shown once per device: the "how it works" card on Home.
bool seenWelcome = false;

/// Booking opened through a shared link (?join=<booking id>), waiting until
/// someone is signed in.
String? pendingJoinBookingId;

/// Venue id from a parents' school link (?school=…), opened after sign-in.
String? pendingSchoolVenueId;

/// Shows the booking from a shared link on top of the user's home screen, so
/// Back returns to their normal home whatever their role.
void openPendingJoin(NavigatorState nav) {
  final id = pendingJoinBookingId;
  if (id != null && id.isNotEmpty) {
    pendingJoinBookingId = null;
    nav.push(MaterialPageRoute(builder: (_) => JoinByCodeScreen(bookingId: id)));
    return;
  }
  final school = pendingSchoolVenueId;
  if (school != null && school.isNotEmpty) {
    pendingSchoolVenueId = null;
    nav.push(MaterialPageRoute(builder: (_) => SchoolVenueScreen(venueId: school)));
  }
}

/// Links the booking's document, not its 4-digit code: codes can repeat.
/// Always the website, so it opens on any phone without the app installed.
String bookingJoinLink(String bookingId) {
  final origin = kIsWeb ? Uri.base.origin : 'https://stadium-d5b5f.web.app';
  return '$origin/?${Uri(queryParameters: {'join': bookingId}).query}';
}

/// Code, QR and link for inviting friends to a booking.
class BookingSharePanel extends StatelessWidget {
  final String bookingId;
  final String code;
  final String summary;

  const BookingSharePanel({super.key, required this.bookingId, required this.code, required this.summary});

  void _snack(BuildContext context, String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(text),
      backgroundColor: accentGreen,
      duration: const Duration(seconds: 2),
    ));
  }

  Future<void> _sendLink(BuildContext context, String link) async {
    final text = tr('הצטרף למשחק: $summary\nקוד: $code\n$link', 'Join the game: $summary\nCode: $code\n$link');
    try {
      await SharePlus.instance.share(ShareParams(text: text, subject: 'STADIUM'));
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: text));
      if (context.mounted) _snack(context, tr('הקישור הועתק 📋', 'Link copied 📋'));
    }
  }

  Widget _action(String id, IconData icon, String label, VoidCallback onTap) => Expanded(
    child: Semantics(
      identifier: id,
      button: true,
      container: true,
      child: OutlinedButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 16, color: accentGreen),
        label: Text(label, style: TextStyle(color: accentGreen, fontSize: 12, fontWeight: FontWeight.w800)),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
          side: BorderSide(color: accentGreen.withValues(alpha: 0.4)),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final link = bookingJoinLink(bookingId);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Semantics(
        identifier: 'share_whatsapp',
        button: true,
        container: true,
        child: SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: () => sendWhatsApp(context,
              tr('בואו לשחק! ⚽ $summary\nלהצטרפות: $link\nקוד: $code', "Let's play! ⚽ $summary\nJoin: $link\nCode: $code")),
            icon: const Icon(Icons.chat),
            label: Text(tr('שלח לחברים בוואטסאפ', 'Send to friends on WhatsApp'), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF25D366),
              foregroundColor: Colors.white, iconColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
            ),
          ),
        ),
      ),
      const SizedBox(height: 14),
      Text(tr('או שלח את הקוד', 'OR SHARE THE CODE'), style: TextStyle(color: textSecondary, fontSize: 11, letterSpacing: isHebrew ? 0 : 2)),
      const SizedBox(height: 8),
      GestureDetector(
        onTap: () async {
          await Clipboard.setData(ClipboardData(text: code));
          if (context.mounted) _snack(context, tr('הקוד הועתק! 📋', 'Code copied! 📋'));
        },
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12), border: Border.all(color: accentGreen.withValues(alpha: 0.3))),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Semantics(
                identifier: 'share_code',
                container: true,
                child: Text(code, style: TextStyle(color: accentGreen, fontSize: 40, fontWeight: FontWeight.w900, letterSpacing: 10)),
              ),
              const SizedBox(width: 12),
              Icon(Icons.copy_outlined, color: accentGreen, size: 20),
            ]),
          ),
        ),
      ),
      const SizedBox(height: 4),
      Text(tr('לחץ על הקוד להעתקה', 'Tap code to copy'), style: TextStyle(color: textSecondary, fontSize: 11)),
      const SizedBox(height: 14),
      // QR codes need dark modules on white to scan, in either app theme.
      Semantics(
        identifier: 'share_qr',
        container: true,
        image: true,
        label: tr('ברקוד להצטרפות', 'Join QR code'),
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
          child: QrImageView(data: link, size: 170, backgroundColor: Colors.white, padding: EdgeInsets.zero),
        ),
      ),
      const SizedBox(height: 6),
      Text(tr('סריקה במצלמת הטלפון פותחת את ההזמנה', "Scan with a phone camera to open the booking"), style: TextStyle(color: textSecondary, fontSize: 11), textAlign: TextAlign.center),
      const SizedBox(height: 14),
      Row(children: [
        _action('share_send_link', Icons.send_rounded, tr('שלח קישור', 'Send link'), () => _sendLink(context, link)),
        const SizedBox(width: 8),
        _action('share_copy_link', Icons.link_rounded, tr('העתק קישור', 'Copy link'), () async {
          await Clipboard.setData(ClipboardData(text: link));
          if (context.mounted) _snack(context, tr('הקישור הועתק 📋', 'Link copied 📋'));
        }),
      ]),
    ]);
  }
}

Color _colorForVenue(String? color) {
  switch (color) {
    case 'blue':   return Colors.blue;
    case 'purple': return Colors.purple;
    case 'orange': return colorWarning;
    default:       return accentGreen;
  }
}

int _weekdayFromDateString(String date) {
  final parts = date.split('/');
  final now = DateTime.now();
  var d = DateTime(now.year, int.parse(parts[1]), int.parse(parts[0]));
  if (now.difference(d).inDays > 180) d = DateTime(now.year + 1, d.month, d.day);
  return d.weekday % 7; // 0=Sun … 6=Sat
}

int _minutesOf(String hhmm) {
  final p = hhmm.split(':');
  return int.parse(p[0]) * 60 + int.parse(p[1]);
}

bool trainingOverlapForSlot(List<Map<String, dynamic>> groups, String stadiumId, String dateStr, String slotLabel) {
  final wd = _weekdayFromDateString(dateStr);
  final parts = slotLabel.split(' - ');
  if (parts.length < 2) return false;
  final sMin = _minutesOf(parts[0].trim());
  final eMin = _minutesOf(parts[1].trim());
  for (final g in groups) {
    if ((g['stadiumId'] ?? '') != stadiumId) continue;
    final days = (g['days'] as List? ?? []);
    if (!days.contains(wd)) continue;
    final gStart = _minutesOf(g['startTime'] as String? ?? '00:00');
    final gEnd   = _minutesOf(g['endTime']   as String? ?? '00:00');
    if (sMin < gEnd && eMin > gStart) return true;
  }
  return false;
}

String? trainingNameForSlot(List<Map<String, dynamic>> groups, String stadiumId, String dateStr, String slotLabel) {
  final wd = _weekdayFromDateString(dateStr);
  final parts = slotLabel.split(' - ');
  if (parts.length < 2) return null;
  final sMin = _minutesOf(parts[0].trim());
  final eMin = _minutesOf(parts[1].trim());
  for (final g in groups) {
    if ((g['stadiumId'] ?? '') != stadiumId) continue;
    final days = (g['days'] as List? ?? []);
    if (!days.contains(wd)) continue;
    final gStart = _minutesOf(g['startTime'] as String? ?? '00:00');
    final gEnd   = _minutesOf(g['endTime']   as String? ?? '00:00');
    if (sMin < gEnd && eMin > gStart) return g['name'] as String? ?? tr('אימון', 'Training');
  }
  return null;
}

// ----- Recurring weekly blocks (admin-defined fixed reservations) -----
// Convention used in this app:
//   - dayOfWeek 0=Sun … 6=Sat (matches _weekdayFromDateString output).
//   - time field can be either a slot label "HH:mm - HH:mm" (exact match)
//     or "startTime"/"endTime" pair for time-range overlap checking.

/// Days of a fixed block (0=Sun … 6=Sat): the `days` list, or the single
/// `dayOfWeek` of older blocks.
List<int> fixedDays(Map<String, dynamic> b) {
  final d = b['days'];
  if (d is List && d.isNotEmpty) return d.map((e) => (e as num).toInt()).toList();
  return [(b['dayOfWeek'] as num?)?.toInt() ?? 0];
}

/// An end time in minutes; "00:00" as an end is midnight at night.
int _endMinutes(String hhmm) {
  final m = _minutesOf(hhmm);
  return m == 0 ? 24 * 60 : m;
}

/// Start and end minutes of a fixed block: its from-to hours, or the one
/// slot of older blocks.
(int, int)? fixedRange(Map<String, dynamic> b) {
  try {
    final st = b['startTime'] as String?;
    final en = b['endTime'] as String?;
    if (st != null && en != null) return (_minutesOf(st), _endMinutes(en));
    final p = ((b['time'] as String?) ?? '').split(' - ');
    if (p.length < 2) return null;
    return (_minutesOf(p[0].trim()), _endMinutes(p[1].trim()));
  } catch (_) {
    return null;
  }
}

/// Whether a slot label ("HH:mm - HH:mm") overlaps a range.
bool _labelOverlaps(String? label, (int, int) r) {
  final p = (label ?? '').split(' - ');
  if (p.length < 2) return false;
  try {
    return _minutesOf(p[0].trim()) < r.$2 && _endMinutes(p[1].trim()) > r.$1;
  } catch (_) {
    return false;
  }
}

/// A "d/M" date as a DateTime (a January date seen in December is next year).
DateTime _dateOfKey(String dateStr) {
  final parts = dateStr.split('/');
  final now = DateTime.now();
  var d = DateTime(now.year, int.parse(parts[1]), int.parse(parts[0]));
  if (now.difference(d).inDays > 180) d = DateTime(now.year + 1, d.month, d.day);
  return d;
}

/// Last day of a fixed block (`until`, yyyy-MM-dd), or null for no end.
DateTime? fixedUntil(Map<String, dynamic> b) => DateTime.tryParse((b['until'] as String?) ?? '');

/// Whether the block closes this slot on this date, freed dates aside.
bool _fixedCovers(Map<String, dynamic> b, String stadiumId, String dateStr, String slotLabel) {
  if ((b['active'] ?? true) != true) return false;
  if ((b['stadiumId'] ?? '') != stadiumId) return false;
  try {
    if (!fixedDays(b).contains(_weekdayFromDateString(dateStr))) return false;
    final until = fixedUntil(b);
    if (until != null && _dateOfKey(dateStr).isAfter(until)) return false;
  } catch (_) {
    return false;
  }
  final r = fixedRange(b);
  return r != null && _labelOverlaps(slotLabel, r);
}

/// The fixed block closing this slot on this date (not freed for it).
Map<String, dynamic>? fixedBlockForSlot(List<Map<String, dynamic>> blocks, String stadiumId, String dateStr, String slotLabel) {
  for (final b in blocks) {
    if (_fixedCovers(b, stadiumId, dateStr, slotLabel) && !fixedSkipDates(b).contains(dateStr)) return b;
  }
  return null;
}

bool recurringBlockForSlot(List<Map<String, dynamic>> blocks, String stadiumId, String dateStr, String slotLabel) =>
    fixedBlockForSlot(blocks, stadiumId, dateStr, slotLabel) != null;

String? recurringReasonForSlot(List<Map<String, dynamic>> blocks, String stadiumId, String dateStr, String slotLabel) {
  final b = fixedBlockForSlot(blocks, stadiumId, dateStr, slotLabel);
  if (b == null) return null;
  final r = ((b['reason'] as String?) ?? '').trim();
  return r.isEmpty ? tr('קבוע', 'FIXED') : r;
}

String? recurringIdForSlot(List<Map<String, dynamic>> blocks, String stadiumId, String dateStr, String slotLabel) =>
    fixedBlockForSlot(blocks, stadiumId, dateStr, slotLabel)?['id'] as String?;

/// An active, unexpired fixed block on one of [days] whose hours overlap.
Map<String, dynamic>? fixedClash(List<Map<String, dynamic>> blocks, List<int> days, int start, int end) {
  final today = DateTime.now();
  for (final b in blocks) {
    if ((b['active'] ?? true) != true) continue;
    final until = fixedUntil(b);
    if (until != null && until.isBefore(DateTime(today.year, today.month, today.day))) continue;
    if (!fixedDays(b).any(days.contains)) continue;
    final r = fixedRange(b);
    if (r != null && start < r.$2 && end > r.$1) return b;
  }
  return null;
}

String fixedDaysLabel(Map<String, dynamic> b) {
  final ds = fixedDays(b)..sort();
  final names = isHebrew ? trainingDayNames : trainingDayNamesEn;
  if (ds.length == 1) return isHebrew ? 'כל יום ${names[ds.first]}' : 'Every ${names[ds.first]}';
  if (ds.length == 7) return tr('כל יום', 'Every day');
  return isHebrew ? 'ימי ${ds.map((i) => names[i]).join(', ')}' : ds.map((i) => names[i]).join(', ');
}

String fixedTimeLabel(Map<String, dynamic> b) =>
    b['startTime'] != null ? '${b['startTime']} - ${b['endTime']}' : ((b['time'] as String?) ?? '');

String fixedKindLabel(String? kind) => switch (kind) {
      'school' => tr('בית ספר', 'School'),
      'other' => tr('אחר', 'Other'),
      _ => tr('קבוצה', 'Group'),
    };

Color fixedKindColor(String? kind) => switch (kind) {
      'school' => Colors.blue,
      'other' => Colors.blueGrey,
      _ => Colors.purple,
    };

/// Dates ("d/M") a weekly fixed slot is free this once: the group isn't
/// coming, so anyone can book it. The week after it is theirs again.
List<String> fixedSkipDates(Map<String, dynamic> block) =>
    ((block['skipDates'] as List?) ?? const []).map((e) => e.toString()).toList();

String fixedDateKey(DateTime d) => '${d.day}/${d.month}';

/// The fixed block freed for this date, if any (to show it and take it back).
Map<String, dynamic>? freedFixedForSlot(List<Map<String, dynamic>> blocks, String stadiumId, String dateStr, String slotLabel) {
  for (final b in blocks) {
    if (_fixedCovers(b, stadiumId, dateStr, slotLabel) && fixedSkipDates(b).contains(dateStr)) return b;
  }
  return null;
}

/// The next [count] dates of a fixed block (up to its last day); today
/// counts while its start time is still ahead.
List<DateTime> nextFixedDates(Map<String, dynamic> block, {int count = 6, DateTime? now}) {
  final t = now ?? DateTime.now();
  final days = fixedDays(block);
  final startMin = fixedRange(block)?.$1 ?? 0;
  final until = fixedUntil(block);
  final out = <DateTime>[];
  var d = DateTime(t.year, t.month, t.day);
  for (var i = 0; i < 400 && out.length < count; i++) {
    if (until != null && d.isAfter(until)) break;
    if (days.contains(d.weekday % 7)) {
      final isToday = d.year == t.year && d.month == t.month && d.day == t.day;
      if (!isToday || startMin > t.hour * 60 + t.minute) out.add(d);
    }
    d = DateTime(d.year, d.month, d.day + 1);
  }
  return out;
}

/// Picks the dates a fixed slot is free once (court admin or the player it
/// belongs to). A date someone already booked can't be taken back.
Future<void> showFixedSkipDialog(BuildContext context, String blockId, Map<String, dynamic> block) async {
  final dates = nextFixedDates(block);
  final before = fixedSkipDates(block).toSet();
  final chosen = await showDialog<Set<String>>(context: context, builder: (dctx) {
    final sel = {...before};
    return StatefulBuilder(builder: (dctx, setD) => AlertDialog(
      backgroundColor: cardColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(tr('לא מגיעים? לפנות את השעה', 'Not coming? Free the slot'),
        style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('בתאריך שתסמן, השעות \u200E${fixedTimeLabel(block)}\u200F יהיו פנויות וכל אחד יוכל להזמין. בשבוע שאחרי הן חוזרות להיות קבועות.',
            'On the dates you mark, ${fixedTimeLabel(block)} is free for anyone to book. The week after, it is fixed again.'),
          style: TextStyle(color: textSecondary, fontSize: 13, height: 1.4)),
        const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final d in dates)
            Semantics(identifier: 'fixed_skip_${d.day}_${d.month}', container: true, button: true, child: FilterChip(
              label: Text('${hebrewWeekday(d.weekday, isHebrew)} ${d.day}/${d.month}'),
              selected: sel.contains(fixedDateKey(d)),
              onSelected: (v) => setD(() => v ? sel.add(fixedDateKey(d)) : sel.remove(fixedDateKey(d))),
              backgroundColor: bgSecondary,
              selectedColor: accentGreen,
              checkmarkColor: onAccent,
              labelStyle: TextStyle(color: sel.contains(fixedDateKey(d)) ? onAccent : textPrimary, fontWeight: FontWeight.w700),
              side: BorderSide(color: sel.contains(fixedDateKey(d)) ? accentGreen : borderColor),
            )),
        ]),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dctx), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
        Semantics(identifier: 'fixed_skip_save', container: true, button: true, child: ElevatedButton(
          onPressed: () => Navigator.pop(dctx, sel),
          style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: onAccent, iconColor: onAccent),
          child: Text(tr('שמור', 'Save'), style: const TextStyle(fontWeight: FontWeight.w900)),
        )),
      ],
    ));
  });
  if (chosen == null) return;
  // Only upcoming dates are kept, so old ones don't pile up.
  final upcoming = nextFixedDates(block, count: 26).map(fixedDateKey).toSet();
  final keep = chosen.where(upcoming.contains).toSet();
  try {
    final takenBack = before.difference(keep).where(upcoming.contains).toList();
    if (takenBack.isNotEmpty) {
      final booked = await FirebaseFirestore.instance.collection('bookings')
          .where('stadiumId', isEqualTo: block['stadiumId']).get();
      final range = fixedRange(block);
      final clash = takenBack.where((dk) => booked.docs.any((b) => b.data()['date'] == dk
          && range != null && _labelOverlaps(b.data()['time'] as String?, range))).toList();
      if (clash.isNotEmpty) {
        keep.addAll(clash);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(tr('ב-${clash.join(', ')} מישהו כבר הזמין את השעה, אז היא נשארת פנויה', 'Someone already booked ${clash.join(', ')}, so it stays free')),
            backgroundColor: colorWarning,
          ));
        }
        return _saveSkips(context, blockId, keep, quiet: true);
      }
    }
    await _saveSkips(context, blockId, keep);
  } catch (e) {
    if (context.mounted) showAppError(context, e);
  }
}

Future<void> _saveSkips(BuildContext context, String blockId, Set<String> keep, {bool quiet = false}) async {
  try {
    await FirebaseFirestore.instance.collection('recurring_blocks').doc(blockId).update({'skipDates': keep.toList()});
    if (quiet || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(keep.isEmpty ? tr('השעה הקבועה שמורה בכל השבועות', 'Kept every week')
          : tr('פנוי לאחרים ב: ${keep.join(', ')}', 'Free for others on: ${keep.join(', ')}')),
      backgroundColor: accentGreen,
    ));
  } catch (e) {
    if (context.mounted) showAppError(context, e);
  }
}

/// On My bookings: the player's own weekly fixed slots, with "not coming"
/// to free a date for others.
class MyFixedSlotsCard extends StatelessWidget {
  const MyFixedSlotsCard({super.key});

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return const SizedBox.shrink();
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('recurring_blocks').where('userId', isEqualTo: uid).snapshots(),
      builder: (ctx, snap) {
        final mine = (snap.data?.docs ?? const []).where((d) =>
            (d.data()['active'] ?? true) == true && nextFixedDates(d.data(), count: 1).isNotEmpty).toList();
        if (mine.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(children: [
            for (final d in mine) _slot(context, d.id, d.data()),
          ]),
        );
      },
    );
  }

  Widget _slot(BuildContext context, String id, Map<String, dynamic> b) {
    final next = nextFixedDates(b, count: 1).first;
    final freed = fixedSkipDates(b).toSet();
    final upcomingFreed = nextFixedDates(b, count: 26).map(fixedDateKey).where(freed.contains).toList();
    final nextFree = freed.contains(fixedDateKey(next));
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.purple.withValues(alpha: 0.4))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.event_repeat, color: Colors.purple, size: 18),
          const SizedBox(width: 6),
          Text(tr('השעה הקבועה שלך', 'YOUR FIXED SLOT'), style: const TextStyle(color: Colors.purple, fontSize: 11, fontWeight: FontWeight.w900)),
        ]),
        const SizedBox(height: 6),
        Text((b['stadiumName'] as String?) ?? '', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, fontSize: 16)),
        const SizedBox(height: 2),
        Text('${fixedDaysLabel(b)} · \u200E${fixedTimeLabel(b)}',
          style: TextStyle(color: textSecondary, fontSize: 13)),
        const SizedBox(height: 4),
        Text(nextFree
              ? tr('ב-${fixedDateKey(next)} פינית את השעה לאחרים', 'On ${fixedDateKey(next)} you freed it for others')
              : tr('הבא: ${hebrewWeekday(next.weekday, isHebrew)} ${fixedDateKey(next)}', 'Next: ${hebrewWeekday(next.weekday, isHebrew)} ${fixedDateKey(next)}'),
          style: TextStyle(color: nextFree ? colorWarning : accentGreen, fontSize: 13, fontWeight: FontWeight.w800)),
        if (upcomingFreed.isNotEmpty && !(upcomingFreed.length == 1 && nextFree))
          Text(tr('פנוי לאחרים: ${upcomingFreed.join(', ')}', 'Free for others: ${upcomingFreed.join(', ')}'),
            style: TextStyle(color: textSecondary, fontSize: 12)),
        const SizedBox(height: 8),
        Semantics(identifier: 'my_fixed_skip_$id', container: true, button: true, child: OutlinedButton.icon(
          onPressed: () => showFixedSkipDialog(context, id, b),
          icon: Icon(Icons.event_busy_outlined, size: 18, color: accentGreen),
          label: Text(tr('לא מגיעים? לפנות תאריך', 'Not coming? Free a date'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
          style: OutlinedButton.styleFrom(side: BorderSide(color: accentGreen.withValues(alpha: 0.5)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
        )),
      ]),
    );
  }
}

// Default booking types (used if none defined in Firestore)
final List<Map<String, dynamic>> defaultBookingTypes = [
  {'name': 'כדורגל',      'nameEn': 'Football',   'icon': 'soccer',      'price': 300, 'color': 'green'},
  {'name': 'יום הולדת',   'nameEn': 'Birthday',   'icon': 'cake',        'price': 500, 'color': 'pink'},
  {'name': 'אירוע',       'nameEn': 'Event',      'icon': 'celebration', 'price': 600, 'color': 'purple'},
  {'name': 'אימון קבוצתי','nameEn': 'Training',   'icon': 'groups',      'price': 400, 'color': 'blue'},
];

final List<String> trainingDayNames   = ['ראשון','שני','שלישי','רביעי','חמישי','שישי','שבת'];
final List<String> trainingDayNamesEn = ['Sunday','Monday','Tuesday','Wednesday','Thursday','Friday','Saturday'];

IconData _iconForType(String? icon) {
  switch (icon) {
    case 'cake':        return Icons.cake;
    case 'celebration': return Icons.celebration;
    case 'groups':      return Icons.groups;
    case 'party':       return Icons.emoji_events;
    case 'tennis':      return Icons.sports_tennis;
    default:            return Icons.sports_soccer;
  }
}

Color _colorForType(String? color) {
  switch (color) {
    case 'pink':   return Colors.pink;
    case 'purple': return Colors.purple;
    case 'blue':   return Colors.blue;
    case 'orange': return colorWarning;
    default:       return accentGreen;
  }
}
/// Default slot length in minutes. Used when an admin hasn't customised the
/// schedule for a given day. Stored alongside per-day overrides as
/// `slotDurationMinutes` in `admin_schedule/{stadiumId_date}`.
const int kDefaultSlotMinutes = 120;

final List<Map<String, String>> defaultSlots = [
  {'start': '08:00', 'end': '10:00'},
  {'start': '10:00', 'end': '12:00'},
  {'start': '12:00', 'end': '14:00'},
  {'start': '14:00', 'end': '16:00'},
  {'start': '16:00', 'end': '18:00'},
  {'start': '18:00', 'end': '20:00'},
  {'start': '20:00', 'end': '22:00'},
  {'start': '22:00', 'end': '00:00'},
];

final List<String> allStartTimes = [
  '08:00','08:30','09:00','09:30','10:00','10:30','11:00','11:30',
  '12:00','12:30','13:00','13:30','14:00','14:30','15:00','15:30',
  '16:00','16:30','17:00','17:30','18:00','18:30','19:00','19:30',
  '20:00','20:30','21:00','21:30','22:00','22:30','23:00','23:30',
];

/// Convert "HH:mm" to minutes since midnight. "00:00" stays 0; use
/// [_slotDurationMinutes] when you need to treat 00:00 as end-of-day.
int _toMinutesStr(String t) {
  final p = t.split(':');
  return int.parse(p[0]) * 60 + int.parse(p[1]);
}

/// Add `durationMinutes` to a "HH:mm" string, wrapping around midnight.
/// 23:30 + 60 → "00:30", 22:00 + 120 → "00:00".
String _addMinutes(String start, int durationMinutes) {
  final total = (_toMinutesStr(start) + durationMinutes) % (24 * 60);
  final h = total ~/ 60;
  final m = total % 60;
  return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
}

/// Returns the duration (in minutes) between two "HH:mm" times. Treats
/// "00:00" as end-of-day when it appears as the end time, so 22:00→00:00
/// returns 120 (not -1320).
int _slotDurationMinutes(String start, String end) {
  final s = _toMinutesStr(start);
  var e = _toMinutesStr(end);
  if (e <= s) e += 24 * 60;
  return e - s;
}

/// Compute the price for a slot of [durationMinutes] at [pricePerHour].
/// Rounds to the nearest integer shekel.
int _priceForSlot(int pricePerHour, int durationMinutes) {
  return (pricePerHour * durationMinutes / 60).round();
}

/// Format a price label like "₪225/1.5h" or "₪300/2h". Whole-hour
/// durations drop the trailing ".0".
String _priceLabel(int price, int durationMinutes) {
  final hours = durationMinutes / 60;
  final hoursStr = hours == hours.truncateToDouble()
      ? hours.toInt().toString()
      : hours.toStringAsFixed(1);
  return '₪$price/${hoursStr}h';
}

/// Build a schedule of fixed-length slots starting at 08:00 and ending
/// when the next slot would extend past midnight. Mirrors the layout
/// of [defaultSlots] but for any duration (60 / 90 / 120…).
List<Map<String, String>> buildDefaultSlots(int durationMinutes) {
  final slots = <Map<String, String>>[];
  var cursor = 8 * 60; // 08:00
  const endOfDay = 24 * 60;
  while (cursor + durationMinutes <= endOfDay) {
    final start = '${(cursor ~/ 60).toString().padLeft(2, '0')}:${(cursor % 60).toString().padLeft(2, '0')}';
    final end = _addMinutes(start, durationMinutes);
    slots.add({'start': start, 'end': end});
    cursor += durationMinutes;
  }
  return slots;
}

/// Backward-compat shim: existing call sites use this for the +2h default.
String _addTwoHours(String start) => _addMinutes(start, 120);

String _slotLabel(Map<String, String> slot) => '${slot['start']} - ${slot['end']}';

// ==================== NAVIGATION HELPERS ====================
/// Push a screen with a fast (200ms) fade transition.
/// Drop-in replacement for `navigateTo(context, page)`.
Future<T?> navigateTo<T>(BuildContext context, Widget page) {
  return Navigator.push<T>(
    context,
    PageRouteBuilder<T>(
      pageBuilder: (_, __, ___) => page,
      transitionDuration: const Duration(milliseconds: 200),
      reverseTransitionDuration: const Duration(milliseconds: 200),
      transitionsBuilder: (_, animation, __, child) {
        return FadeTransition(opacity: animation, child: child);
      },
    ),
  );
}

// ==================== ERROR HANDLER ====================
/// Maps any thrown error to a user-friendly Hebrew/English message and shows
/// it in a SnackBar. Use this everywhere Firestore writes / FirebaseAuth /
/// network calls might fail.
///
///   try {
///     await FirebaseFirestore.instance.collection('x').doc(id).update(...);
///   } catch (e) {
///     showAppError(context, e);
///   }
String _errorMessageFor(Object error) {
  if (error is FirebaseException) {
    switch (error.code) {
      case 'permission-denied':
        return tr('אין הרשאה לפעולה זו', "You don't have permission for this action");
      case 'unavailable':
      case 'network-request-failed':
        return tr('בעיית חיבור — נסה שוב', 'Connection error — try again');
      case 'not-found':
        return tr('הפריט לא נמצא', 'Item not found');
      case 'cancelled':
      case 'aborted':
        return tr('הפעולה בוטלה — נסה שוב', 'Action cancelled — try again');
      case 'deadline-exceeded':
      case 'resource-exhausted':
        return tr('בעיית חיבור — נסה שוב', 'Connection error — try again');
      case 'already-exists':
        return tr('הפריט כבר קיים', 'Item already exists');
      case 'unauthenticated':
        return tr('יש להתחבר מחדש', 'Please sign in again');
    }
  }
  if (error is FirebaseAuthException) {
    switch (error.code) {
      case 'wrong-password':
      case 'invalid-credential':
        return tr('אימייל או סיסמה שגויים', 'Wrong email or password');
      case 'user-not-found':
        return tr('משתמש לא נמצא', 'User not found');
      case 'email-already-in-use':
        return tr('האימייל כבר רשום במערכת', 'Email already registered');
      case 'weak-password':
        return tr('סיסמה חלשה — מינימום 6 תווים', 'Weak password — min 6 chars');
      case 'invalid-email':
        return tr('אימייל לא תקין', 'Invalid email');
      case 'too-many-requests':
        return tr('יותר מדי ניסיונות — נסה שוב מאוחר יותר', 'Too many attempts — try later');
      case 'network-request-failed':
        return tr('בעיית חיבור — נסה שוב', 'Connection error — try again');
    }
  }
  if (error is TimeoutException) {
    return tr('בעיית חיבור — נסה שוב', 'Connection error — try again');
  }
  return tr('שגיאה — אנא רענן את הדף', 'Error — please refresh');
}

void showAppError(BuildContext context, Object error) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(_errorMessageFor(error)),
    backgroundColor: colorError,
    duration: const Duration(seconds: 3),
  ));
}

// ==================== AUTH HELPERS ====================
/// The privacy policy page (web/privacy.html), on whichever site is open.
String privacyUrl() => '${kIsWeb ? Uri.base.origin : 'https://stadium-d5b5f.web.app'}/privacy.html';

Widget privacyLink(BuildContext context) => Semantics(
  identifier: 'privacy_link',
  button: true,
  container: true,
  child: TextButton(
    onPressed: () => openExternalLink(context, Uri.parse(privacyUrl())),
    child: Text(tr('מדיניות פרטיות', 'Privacy policy'),
      style: TextStyle(color: textSecondary, fontSize: 12, decoration: TextDecoration.underline)),
  ),
);

/// A dialog's text field stays on screen while the dialog fades out and the
/// keyboard closes (which redraws it), so its
/// controller is disposed only after that ("_dependents.isEmpty" otherwise).
void disposeAfterDialog(TextEditingController c) =>
    Future.delayed(const Duration(seconds: 2), c.dispose);

class _DeleteCancelled implements Exception {}

/// Firebase deletes an account only right after a sign-in, so the person
/// signs in once more (Google, or their password) before anything is erased.
Future<void> _reauthenticateForDelete(BuildContext context, User user) async {
  final providers = user.providerData.map((p) => p.providerId).toSet();
  if (providers.contains('google.com')) {
    if (kIsWeb) {
      await user.reauthenticateWithPopup(GoogleAuthProvider()..setCustomParameters({'prompt': 'select_account'}));
    } else {
      final gs = GoogleSignIn.instance;
      if (!_googleSignInReady) {
        await gs.initialize(serverClientId: _googleWebClientId);
        _googleSignInReady = true;
      }
      final GoogleSignInAccount account;
      try {
        account = await gs.authenticate();
      } on GoogleSignInException catch (e) {
        if (e.code == GoogleSignInExceptionCode.canceled) throw _DeleteCancelled();
        rethrow;
      }
      await user.reauthenticateWithCredential(GoogleAuthProvider.credential(idToken: account.authentication.idToken));
    }
    return;
  }
  final email = user.email;
  if (email == null) throw _DeleteCancelled();
  final passCtrl = TextEditingController();
  final pass = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
    backgroundColor: cardColor,
    title: Text(tr('הכנס את הסיסמה שלך', 'Enter your password'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
    content: Semantics(identifier: 'delete_password', container: true, child: TextField(
      controller: passCtrl,
      obscureText: true,
      autofocus: true,
      style: TextStyle(color: textPrimary),
      decoration: InputDecoration(hintText: tr('סיסמה', 'Password'), hintStyle: TextStyle(color: textTertiary)),
    )),
    actions: [
      TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
      TextButton(onPressed: () => Navigator.pop(ctx, passCtrl.text),
        child: Text(tr('המשך', 'Continue'), style: TextStyle(color: colorError, fontWeight: FontWeight.w900))),
    ],
  ));
  disposeAfterDialog(passCtrl);
  if (pass == null || pass.isEmpty) throw _DeleteCancelled();
  await user.reauthenticateWithCredential(EmailAuthProvider.credential(email: email, password: pass));
}

/// Erases what belongs to the person, then the account itself:
/// future bookings they made, their place in games they joined, fixed-time
/// requests, school sign-ups (and the spots they held), notifications and the
/// profile. Past bookings stay for the court's records, without name or phone.
Future<void> _eraseMyData(User user) async {
  final db = FirebaseFirestore.instance;
  final uid = user.uid;
  final myName = user.displayName ?? user.email ?? '';
  final now = DateTime.now();
  final bookings = db.collection('bookings');

  for (final d in (await bookings.where('userId', isEqualTo: uid).get()).docs) {
    final start = bookingStart(d.data());
    if (start == null || start.isAfter(now)) {
      await d.reference.delete();
    } else {
      await d.reference.update({'userName': tr('משתמש שנמחק', 'Deleted user'), 'phone': ''});
    }
  }
  final joined = <String, DocumentReference<Map<String, dynamic>>>{};
  for (final d in (await bookings.where('playerIds', arrayContains: uid).get()).docs) {
    if (d.data()['userId'] != uid) joined[d.id] = d.reference;
  }
  if (myName.isNotEmpty) {
    for (final d in (await bookings.where('players', arrayContains: myName).get()).docs) {
      if (d.data()['userId'] != uid) joined[d.id] = d.reference;
    }
  }
  for (final ref in joined.values) {
    await ref.update({
      'players': FieldValue.arrayRemove([myName]),
      'playerIds': FieldValue.arrayRemove([uid]),
    });
  }
  for (final d in (await db.collection('fixed_requests').where('userId', isEqualTo: uid).get()).docs) {
    await d.reference.delete();
  }
  for (final d in (await db.collection('training_registrations').where('parentUserId', isEqualTo: uid).get()).docs) {
    final groupId = (d.data()['groupId'] as String?) ?? '';
    final batch = db.batch()..delete(d.reference);
    if (groupId.isNotEmpty) batch.delete(groupSeats(groupId).doc(d.id));
    await batch.commit();
  }
  for (final d in (await db.collection('notifications').where('userId', isEqualTo: uid).get()).docs) {
    await d.reference.delete();
  }
  await db.collection('users').doc(uid).delete();
}

/// "Delete my account" (required by the App Store and Google Play).
Future<void> deleteMyAccount(BuildContext context) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null || user.isAnonymous) return;
  final confirmCtrl = TextEditingController();
  final word = tr('מחק', 'DELETE');
  final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(
    builder: (ctx, setD) => AlertDialog(
      backgroundColor: cardColor,
      title: Semantics(identifier: 'delete_account_dialog', container: true,
        child: Text(tr('למחוק את החשבון?', 'Delete your account?'), style: TextStyle(color: colorError, fontWeight: FontWeight.w900))),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('יימחקו: הפרטים שלך, ההזמנות העתידיות שלך, ההרשמות לבית הספר וההתראות. תוסר גם מהמשחקים שהצטרפת אליהם. אי אפשר לבטל את זה.',
                'This erases your details, your upcoming bookings, school sign-ups and notifications, and removes you from games you joined. It cannot be undone.'),
          style: TextStyle(color: textSecondary, height: 1.4)),
        const SizedBox(height: spaceMd),
        Text(tr('כדי לאשר, כתוב: $word', 'To confirm, type: $word'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Semantics(identifier: 'delete_account_confirm_field', container: true, child: TextField(
          controller: confirmCtrl,
          onChanged: (_) => setD(() {}),
          style: TextStyle(color: textPrimary),
          decoration: InputDecoration(hintText: word, hintStyle: TextStyle(color: textTertiary)),
        )),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
        Semantics(identifier: 'delete_account_confirm', button: true, container: true, child: TextButton(
          onPressed: confirmCtrl.text.trim().toUpperCase() == word.toUpperCase() ? () => Navigator.pop(ctx, true) : null,
          child: Text(tr('מחק לצמיתות', 'Delete forever'), style: TextStyle(
            color: confirmCtrl.text.trim().toUpperCase() == word.toUpperCase() ? colorError : textTertiary, fontWeight: FontWeight.w900)),
        )),
      ],
    ),
  ));
  disposeAfterDialog(confirmCtrl);
  if (ok != true || !context.mounted) return;

  try {
    await _reauthenticateForDelete(context, user);
  } on _DeleteCancelled {
    return;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('הכניסה לא אושרה, החשבון לא נמחק', "Sign-in wasn't confirmed; nothing was deleted")),
        backgroundColor: colorError,
      ));
    }
    return;
  }
  if (!context.mounted) return;

  final nav = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  showDialog(context: context, barrierDismissible: false, builder: (_) => PopScope(
    canPop: false,
    child: Center(child: Card(color: cardColor, child: Padding(
      padding: const EdgeInsets.all(spaceLg),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        CircularProgressIndicator(color: colorError),
        const SizedBox(height: spaceMd),
        Text(tr('מוחק את החשבון...', 'Deleting your account...'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
      ]),
    ))),
  ));
  try {
    await _eraseMyData(user);
    await user.delete();
  } catch (e) {
    nav.pop();
    debugPrint('Account delete failed: $e');
    messenger.showSnackBar(SnackBar(
      content: Text(tr('המחיקה לא הושלמה. נסה שוב או כתוב לנו', "Couldn't finish deleting. Try again or email us")),
      backgroundColor: colorError,
    ));
    return;
  }
  nav.pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const LoginScreen()), (route) => false);
  messenger.showSnackBar(SnackBar(
    content: Text(tr('החשבון נמחק', 'Your account was deleted')),
    backgroundColor: accentGreen,
  ));
}

Future<void> _signOut([BuildContext? context]) async {
  await forgetPushToken();
  await FirebaseAuth.instance.signOut();
  // After login uses pushReplacement to admin/venue screens, the auth-gate
  // StreamBuilder is no longer in the widget tree, so it can't route us back
  // to LoginScreen on signOut. Navigate explicitly when a context is provided.
  if (context != null && context.mounted) {
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }
}

/// Guests are signed in anonymously so they can look at courts, times and
/// schools; firestore.rules blocks every write from them.
bool get isGuestUser {
  final u = FirebaseAuth.instance.currentUser;
  return u == null || u.isAnonymous;
}

/// "Continue as guest" on the login screen.
Future<void> continueAsGuest(BuildContext context) async {
  try {
    if (FirebaseAuth.instance.currentUser == null) {
      await FirebaseAuth.instance.signInAnonymously();
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('אי אפשר להיכנס כאורח כרגע, נסה שוב', "Couldn't continue as guest, please try again")),
        backgroundColor: colorError,
      ));
    }
    return;
  }
  if (!context.mounted) return;
  final nav = Navigator.of(context);
  nav.pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const PlayerShell()), (route) => false);
  openPendingJoin(nav);
}

/// Runs before booking, joining a game or signing up for a school. Guests
/// are asked to sign in; accounts with no phone number (e.g. from Google)
/// are asked to add one. True when the action may go ahead.
Future<bool> requireAccount(BuildContext context) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null || user.isAnonymous) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cardColor,
        title: Text(tr('צריך חשבון', 'Account needed'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
        content: Text(
          tr('כדי להזמין מגרש, להצטרף למשחק או להירשם לבית ספר צריך להתחבר עם שם ומספר טלפון.',
             'To book a court, join a game or sign up for a school, please sign in with your name and phone number.'),
          style: TextStyle(color: textSecondary, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('לא עכשיו', 'Not now'), style: TextStyle(color: textSecondary)),
          ),
          TextButton(
            onPressed: () { Navigator.pop(ctx); navigateTo(context, const RegisterScreen()); },
            child: Text(tr('הרשמה', 'Register'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
          ),
          Semantics(
            identifier: 'guest_gate_sign_in',
            button: true,
            container: true,
            child: ElevatedButton(
              onPressed: () { Navigator.pop(ctx); navigateTo(context, const LoginScreen()); },
              style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor, iconColor: bgColor, elevation: 0),
              child: Text(tr('כניסה', 'Sign in'), style: const TextStyle(fontWeight: FontWeight.w900)),
            ),
          ),
        ],
      ),
    );
    return false;
  }
  Map<String, dynamic> profile;
  try {
    profile = (await FirebaseFirestore.instance.collection('users').doc(user.uid).get()).data() ?? {};
  } catch (_) {
    return true; // A failed read must not block a booking.
  }
  if (((profile['phone'] as String?) ?? '').trim().isNotEmpty) return true;
  if (!context.mounted) return false;
  final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
    builder: (_) => EditProfileScreen(initial: {'name': user.displayName ?? '', ...profile}, completing: true),
  ));
  return saved == true;
}

/// "Continue with Google". New accounts are asked for their phone number
/// straight away, since courts are only booked with contact details.
/// Web OAuth client ("client_type": 3 in google-services.json). Native sign-in
/// needs it to get an ID token Firebase accepts.
const _googleWebClientId = '252689987865-f34p13d4brf6luis98k92pq0bm7ha82l.apps.googleusercontent.com';
bool _googleSignInReady = false;

/// On phones, signs in with the Google account already on the device (no
/// browser, so no "confirm on your other device" prompt). On web, a popup.
Future<UserCredential?> _googleCredential() async {
  if (kIsWeb) {
    final provider = GoogleAuthProvider()..setCustomParameters({'prompt': 'select_account'});
    return FirebaseAuth.instance.signInWithPopup(provider);
  }
  final gs = GoogleSignIn.instance;
  if (!_googleSignInReady) {
    await gs.initialize(serverClientId: _googleWebClientId);
    _googleSignInReady = true;
  }
  final GoogleSignInAccount account;
  try {
    account = await gs.authenticate();
  } on GoogleSignInException catch (e) {
    if (e.code == GoogleSignInExceptionCode.canceled) return null;
    rethrow;
  }
  final idToken = account.authentication.idToken;
  return FirebaseAuth.instance.signInWithCredential(GoogleAuthProvider.credential(idToken: idToken));
}

Future<void> signInWithGoogle(BuildContext context) async {
  try {
    final cred = await _googleCredential();
    if (cred == null) return; // the person closed the account picker
    final user = cred.user!;
    final ref = FirebaseFirestore.instance.collection('users').doc(user.uid);
    final existing = (await ref.get()).data() ?? {};
    await ref.set({
      if (((existing['name'] as String?) ?? '').isEmpty) 'name': user.displayName ?? '',
      'email': user.email ?? '',
      if (existing['createdAt'] == null) 'createdAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    if (!context.mounted) return;
    final nav = Navigator.of(context);
    if (((existing['phone'] as String?) ?? '').trim().isEmpty) {
      await nav.push<bool>(MaterialPageRoute(
        builder: (_) => EditProfileScreen(initial: {'name': user.displayName ?? '', ...existing}, completing: true),
      ));
    }
    final next = await homeScreenForUser(user);
    nav.pushAndRemoveUntil(MaterialPageRoute(builder: (_) => next), (route) => false);
    openPendingJoin(nav);
  } catch (e) {
    // Every failure is shown (with its code) so a silent stop never happens.
    final code = e is FirebaseException ? e.code : e.runtimeType.toString();
    final msg = e is FirebaseException ? (e.message ?? '') : e.toString();
    debugPrint('Google sign-in failed: [$code] $msg');
    if (!context.mounted) return;
    const cancelled = {'popup-closed-by-user', 'cancelled-popup-request', 'web-context-canceled', 'canceled'};
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 8),
      content: Text(cancelled.contains(code)
          ? tr('הכניסה עם Google בוטלה או לא חזרה לאפליקציה ($code)', 'Google sign-in was cancelled ($code)')
          : tr('הכניסה עם Google נכשלה', 'Google sign-in failed') + ' [$code] $msg'),
      backgroundColor: colorError,
    ));
  }
}

/// Shown to guests on tabs that need an account (My bookings, Profile).
class GuestGate extends StatelessWidget {
  final String title;
  final String message;
  const GuestGate({super.key, required this.title, required this.message});

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: bgColor,
    appBar: PlayerAppBar(title: title),
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(spaceLg),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Icon(Icons.lock_outline_rounded, color: textSecondary, size: 56),
            const SizedBox(height: spaceMd),
            Text(message, textAlign: TextAlign.center,
              style: TextStyle(color: textSecondary, fontSize: 15, height: 1.4)),
            const SizedBox(height: spaceLg),
            appPrimaryButton(
              label: tr('כניסה', 'Sign in'),
              icon: Icons.login,
              onPressed: () => navigateTo(context, const LoginScreen()),
              identifier: 'guest_tab_sign_in',
            ),
            const SizedBox(height: spaceSm),
            TextButton(
              onPressed: () => navigateTo(context, const RegisterScreen()),
              child: Text(tr('אין לך חשבון? הירשם', 'No account? Register'),
                style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
            ),
          ]),
        ),
      ),
    ),
  );
}

// ====================================================
// DESIGN SYSTEM - STADIUM v1.0
// ====================================================

// Colors. Light is one tap away and the choice is saved per device; the
// dark look comes from one of the palettes below.
bool isLightMode = false;

/// Dark palettes: bg, bgSecondary, card, border, borderActive, accent,
/// onAccent (text on the accent), text 1/2/3, cover gradient (2).
const Map<String, List<int>> kDarkPalettes = {
  // Deep green-black with an emerald accent.
  'emerald': [0xFF0E1311, 0xFF121A16, 0xFF18221D, 0xFF25312B, 0xFF34433B,
              0xFF2FBF71, 0xFFFFFFFF, 0xFFF2F5F3, 0xFFA3AEA8, 0xFF6A7570, 0xFF1E4A34, 0xFF0F1F18],
  // Charcoal with a soft gold accent.
  'gold':    [0xFF111214, 0xFF16171A, 0xFF1C1E22, 0xFF2B2E34, 0xFF3A3E46,
              0xFFC9A55C, 0xFF17130B, 0xFFF4F1EA, 0xFFB0AA9D, 0xFF726D63, 0xFF3B3122, 0xFF17140F],
  // Navy with a mint accent.
  'navy':    [0xFF0C1320, 0xFF101A2A, 0xFF162235, 0xFF24324A, 0xFF33445F,
              0xFF5CD3A0, 0xFF0A1A13, 0xFFF1F5FA, 0xFFA2AFC2, 0xFF6A778A, 0xFF1C3A5C, 0xFF0D1A2B],
  // Charcoal with a soft lime accent and an olive cover.
  'lime':    [0xFF181818, 0xFF1F1F1F, 0xFF262626, 0xFF333333, 0xFF444444,
              0xFFD2E37A, 0xFF1B1E10, 0xFFF3F3EE, 0xFFABABA3, 0xFF74746C, 0xFF4B5A2C, 0xFF1E2116],
  // The olive + lime look.
  'olive':   [0xFF13150F, 0xFF191C14, 0xFF22261B, 0xFF333A29, 0xFF48513A,
              0xFFC6E06A, 0xFF1A1D12, 0xFFF1F3EA, 0xFFA6AD98, 0xFF6F7765, 0xFF3E4C1F, 0xFF1C2213],
};
String darkPalette = 'lime';
List<int> get _dp => kDarkPalettes[darkPalette] ?? kDarkPalettes['emerald']!;

Color get bgColor => Color(isLightMode ? 0xFFF4F5F7 : _dp[0]);
Color get bgSecondary => Color(isLightMode ? 0xFFECEEF1 : _dp[1]);
Color get cardColor => Color(isLightMode ? 0xFFFFFFFF : _dp[2]);
Color get borderColor => Color(isLightMode ? 0xFFDDE1E6 : _dp[3]);
Color get borderActive => Color(isLightMode ? 0xFFC4CAD1 : _dp[4]);

Color get accentGreen => Color(isLightMode ? 0xFF00843D : _dp[5]);
Color get accentGreenSoft => accentGreen.withValues(alpha: 0.2);
/// Text and icons on top of the accent.
Color get onAccent => Color(isLightMode ? 0xFFFFFFFF : _dp[6]);
/// Big numbers (prices, dates): a condensed face, Hebrew falls back to Heebo.
const String kNumberFont = 'Oswald';
const List<String> kNumberFontFallback = ['Heebo'];
/// Oswald ships as one variable font; this picks its semi-bold weight.
const List<FontVariation> kNumberWeight = [FontVariation('wght', 600)];

/// Cover for courts without a photo.
List<Color> get coverGradient => isLightMode
    ? [const Color(0xFF00843D), const Color(0xFF3FA66B)]
    : [Color(_dp[10]), Color(_dp[11])];

Color get textPrimary => Color(isLightMode ? 0xFF14181D : _dp[7]);
Color get textSecondary => Color(isLightMode ? 0xFF566070 : _dp[8]);
Color get textTertiary => Color(isLightMode ? 0xFF7A8391 : _dp[9]);

Color get colorError => Color(isLightMode ? 0xFFD32F2F : 0xFFF44336);
Color get colorWarning => Color(isLightMode ? 0xFFB85C00 : 0xFFFF9800);
Color get colorInfo => Color(isLightMode ? 0xFF1565C0 : 0xFF2196F3);
Color get accentAmber => Color(isLightMode ? 0xFF9A6200 : 0xFFFFC107);
Color get accentOrange => Color(isLightMode ? 0xFFB45309 : 0xFFF59E0B);
Color get accentTeal => Color(isLightMode ? 0xFF0F766E : 0xFF14B8A6);
Color get mutedIcon => isLightMode ? const Color(0xFFC4CAD1) : borderActive;
Color get bgMuted => isLightMode ? const Color(0xFFECEEF1) : bgSecondary;
Color get gradientEnd => isLightMode ? const Color(0xFFFFFFFF) : bgSecondary;

/// Also used for date pickers, which are shown outside the screens' own colours.
ThemeData appThemeData() {
  final base = isLightMode ? ThemeData.light() : ThemeData.dark();
  return base.copyWith(
    scaffoldBackgroundColor: bgColor,
    colorScheme: isLightMode
        ? ColorScheme.light(primary: accentGreen, surface: cardColor, onPrimary: onAccent, outlineVariant: borderColor)
        : ColorScheme.dark(primary: accentGreen, surface: cardColor, onPrimary: onAccent, outlineVariant: borderColor),
    // Snack bars sit on the accent / status colours: dark text reads on lime.
    snackBarTheme: SnackBarThemeData(
      contentTextStyle: TextStyle(color: onAccent,
        fontFamily: 'Heebo', fontWeight: FontWeight.w700),
      behavior: SnackBarBehavior.floating,
    ),
    // 'Heebo' supports both Hebrew and Latin glyphs; loaded from Google
    // Fonts in web/index.html. On native platforms it falls back to the
    // system font (which is fine for Hebrew on Android/iOS).
    textTheme: base.textTheme.apply(fontFamily: 'Heebo'),
    primaryTextTheme: base.primaryTextTheme.apply(fontFamily: 'Heebo'),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.linux: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.macOS: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
      },
    ),
  );
}

/// Switches light/dark everywhere at once, including screens further back in
/// the navigation stack, and remembers the choice on this device.
void toggleAppTheme() {
  isLightMode = !isLightMode;
  void rebuild(Element e) {
    e.markNeedsBuild();
    e.visitChildren(rebuild);
  }
  WidgetsBinding.instance.rootElement?.visitChildren(rebuild);
  SharedPreferences.getInstance().then((p) => p.setBool('lightMode', isLightMode)).catchError((_) => false);
}

// Spacing
const double spaceMicro = 4;
const double spaceXs    = 8;
const double spaceSm    = 12;
const double spaceMd    = 16;
const double spaceLg    = 24;
const double spaceXl    = 32;

// Border Radius
const double radiusXs   = 6;
const double radiusSm   = 8;
const double radiusMd   = 10;
const double radiusLg   = 12;
const double radiusXl   = 14;

// ====================================================
// HELPER WIDGETS - DESIGN SYSTEM
// ====================================================

String hebrewWeekday(int weekday, bool isHebrew) {
  if (isHebrew) {
    const days = ['ב\'', 'ג\'', 'ד\'', 'ה\'', 'ו\'', 'ש\'', 'א\''];
    return days[weekday - 1];
  } else {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return days[weekday - 1];
  }
}

Widget appPrimaryButton({
  required String label,
  required VoidCallback? onPressed,
  IconData? icon,
  String? identifier,
}) {
  final button = SizedBox(
    width: double.infinity,
    height: 52,
    child: ElevatedButton.icon(
      onPressed: onPressed,
      icon: icon != null ? Icon(icon, size: 20) : const SizedBox.shrink(),
      label: Text(
        label,
        style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14, letterSpacing: isHebrew ? 0 : 1),
      ),
      style: ElevatedButton.styleFrom(
        backgroundColor: accentGreen,
        foregroundColor: bgColor, iconColor: bgColor,
        disabledBackgroundColor: borderColor,
        disabledForegroundColor: textTertiary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusLg)),
        elevation: 0,
      ),
    ),
  );
  return identifier == null ? button : Semantics(identifier: identifier, child: button);
}

Widget appToolButton({
  required IconData icon,
  required String label,
  VoidCallback? onTap,
}) {
  final enabled = onTap != null;
  return InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(radiusLg),
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(radiusLg),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: enabled ? accentGreen : textTertiary, size: 22),
          const SizedBox(height: spaceXs),
          Text(
            label,
            style: TextStyle(
              color: enabled ? textPrimary : textTertiary,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    ),
  );
}

Widget appStatCell(String value, String label, {Color? valueColor}) {
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        value,
        style: TextStyle(
          color: valueColor ?? accentGreen,
          fontSize: 28,
          fontWeight: FontWeight.w900,
        ),
      ),
      const SizedBox(height: spaceMicro),
      Text(
        label,
        style: TextStyle(
          color: textSecondary,
          fontSize: 10,
          letterSpacing: isHebrew ? 0 : 2,
          fontWeight: FontWeight.w700,
        ),
      ),
    ],
  );
}

Widget appCard({required Widget child, EdgeInsets? padding}) {
  return Container(
    padding: padding ?? const EdgeInsets.all(spaceMd),
    decoration: BoxDecoration(
      color: cardColor,
      borderRadius: BorderRadius.circular(radiusXl),
      border: Border.all(color: borderColor),
    ),
    child: child,
  );
}

Widget appBadge(String text, Color color) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.15),
      borderRadius: BorderRadius.circular(radiusXs),
      border: Border.all(color: color.withValues(alpha: 0.3)),
    ),
    child: Text(
      text,
      style: TextStyle(
        color: color,
        fontSize: 10,
        fontWeight: FontWeight.w800,
        letterSpacing: isHebrew ? 0 : 1,
      ),
    ),
  );
}

// ====================================================
// SECONDARY BUTTON (outlined green)
// ====================================================
Widget appSecondaryButton({
  required String label,
  required VoidCallback? onPressed,
  IconData? icon,
}) {
  return SizedBox(
    width: double.infinity,
    height: 48,
    child: OutlinedButton.icon(
      onPressed: onPressed,
      icon: icon != null ? Icon(icon, size: 18, color: accentGreen) : const SizedBox.shrink(),
      label: Text(
        label,
        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, letterSpacing: isHebrew ? 0 : 0.5, color: accentGreen),
      ),
      style: OutlinedButton.styleFrom(
        side: BorderSide(color: accentGreen, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusLg)),
        backgroundColor: cardColor,
      ),
    ),
  );
}

// ====================================================
// TERTIARY BUTTON (subtle, gray border)
// ====================================================
Widget appTertiaryButton({
  required String label,
  required VoidCallback? onPressed,
  IconData? icon,
}) {
  return SizedBox(
    width: double.infinity,
    height: 44,
    child: OutlinedButton.icon(
      onPressed: onPressed,
      icon: icon != null ? Icon(icon, size: 16, color: textSecondary) : const SizedBox.shrink(),
      label: Text(
        label,
        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: textPrimary),
      ),
      style: OutlinedButton.styleFrom(
        side: BorderSide(color: borderColor),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
        backgroundColor: bgSecondary,
      ),
    ),
  );
}

// ====================================================
// INPUT FIELD (text input with icon)
// ====================================================
Widget appTextField({
  required TextEditingController controller,
  required String label,
  String? hint,
  IconData? icon,
  bool obscure = false,
  TextInputType keyboardType = TextInputType.text,
  String? Function(String?)? validator,
  VoidCallback? onTap,
  bool readOnly = false,
  String? identifier,
  TextInputAction? textInputAction,
  ValueChanged<String>? onSubmitted,
}) {
  final field = TextFormField(
    controller: controller,
    obscureText: obscure,
    textInputAction: textInputAction,
    onFieldSubmitted: onSubmitted,
    keyboardType: keyboardType,
    textDirection: obscure || keyboardType == TextInputType.emailAddress || keyboardType == TextInputType.phone
        ? TextDirection.ltr
        : null,
    validator: validator,
    onTap: onTap,
    readOnly: readOnly,
    style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w500),
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: icon != null ? Icon(icon, color: textSecondary, size: 20) : null,
      labelStyle: TextStyle(color: textSecondary, fontSize: 13),
      hintStyle: TextStyle(color: textTertiary, fontSize: 13),
      filled: true,
      fillColor: cardColor,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(radiusMd),
        borderSide: BorderSide(color: borderColor),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(radiusMd),
        borderSide: BorderSide(color: borderColor),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(radiusMd),
        borderSide: BorderSide(color: accentGreen, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(radiusMd),
        borderSide: BorderSide(color: colorError),
      ),
    ),
  );
  return identifier == null
      ? field
      : Semantics(identifier: identifier, container: true, child: field);
}

/// Tidies a person's name: single spaces, and a name entered twice in a row
/// ("Dana Levi Dana Levi", e.g. typed after the name Google filled in) is
/// kept once.
String cleanPersonName(String raw) {
  final words = raw.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.length >= 2 && words.length.isEven) {
    final half = words.length ~/ 2;
    if (words.sublist(0, half).join(' ') == words.sublist(half).join(' ')) {
      return words.sublist(0, half).join(' ');
    }
  }
  return words.join(' ');
}

/// City input that suggests Israeli cities from the first letter typed
/// (Hebrew or English). Only listed cities pass validation.
/// [onPicked] gets the (Hebrew, English) pair when a suggestion is chosen.
class CityField extends StatefulWidget {
  final TextEditingController controller;
  final String label;
  final String? Function(String?)? validator;
  final bool english;
  final void Function((String, String) city)? onPicked;
  final String? identifier;
  const CityField({
    super.key,
    required this.controller,
    required this.label,
    this.validator,
    this.english = false,
    this.onPicked,
    this.identifier,
  });

  @override
  State<CityField> createState() => _CityFieldState();
}

class _CityFieldState extends State<CityField> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  String _name((String, String) c) => widget.english ? c.$2 : c.$1;

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<(String, String)>(
      textEditingController: widget.controller,
      focusNode: _focus,
      optionsBuilder: (value) => matchCities(value.text),
      displayStringForOption: _name,
      onSelected: (c) => widget.onPicked?.call(c),
      fieldViewBuilder: (context, controller, focusNode, onSubmit) {
        final field = TextFormField(
          controller: controller,
          focusNode: focusNode,
          // Only cities from the list: free text like "kika nazareth" can't
          // be matched to courts later.
          validator: (v) {
            final base = widget.validator?.call(v);
            if (base != null) return base;
            if ((v ?? '').trim().isEmpty) return null;
            return exactCity(v!) == null
                ? tr('בחר עיר מהרשימה שנפתחת', 'Pick a city from the list')
                : null;
          },
          onEditingComplete: () {
            // "נצרת " or "nazareth" becomes the list's exact spelling.
            final c = exactCity(controller.text);
            if (c != null) {
              controller.text = widget.english ? c.$2 : c.$1;
              widget.onPicked?.call(c);
            }
            focusNode.unfocus();
          },
          textDirection: widget.english ? TextDirection.ltr : null,
          style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w500),
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: tr('הקלד את תחילת השם ובחר מהרשימה', 'Type the start and pick from the list'),
            prefixIcon: Icon(Icons.location_city_outlined, color: textSecondary, size: 20),
            labelStyle: TextStyle(color: textSecondary, fontSize: 13),
            hintStyle: TextStyle(color: textTertiary, fontSize: 13),
            filled: true,
            fillColor: cardColor,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: accentGreen, width: 2)),
            errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: colorError)),
          ),
          onFieldSubmitted: (_) => onSubmit(),
        );
        return widget.identifier == null
            ? field
            : Semantics(identifier: widget.identifier, container: true, child: field);
      },
      optionsViewBuilder: (context, onSelected, options) => Align(
        alignment: AlignmentDirectional.topStart,
        child: Material(
          color: cardColor,
          elevation: 6,
          borderRadius: BorderRadius.circular(radiusMd),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260, maxWidth: 420),
            child: ListView(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              children: [
                for (final c in options)
                  ListTile(
                    dense: true,
                    leading: Icon(Icons.place_outlined, color: accentGreen, size: 18),
                    title: Text(_name(c), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600)),
                    subtitle: Text(widget.english ? c.$1 : c.$2, style: TextStyle(color: textTertiary, fontSize: 11)),
                    onTap: () => onSelected(c),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ====================================================
// SCREEN HEADER (page title with back button)
// ====================================================
Widget appScreenHeader(BuildContext context, String title, {String? subtitle, List<Widget>? actions}) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: spaceMd, vertical: spaceMd),
    decoration: BoxDecoration(
      color: bgColor,
      border: Border(bottom: BorderSide(color: borderColor)),
    ),
    child: Row(children: [
      IconButton(
        onPressed: () => Navigator.pop(context),
        icon: Icon(Icons.arrow_back, color: textPrimary, size: 22),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(),
      ),
      const SizedBox(width: spaceSm),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: TextStyle(color: textPrimary, fontSize: 18, fontWeight: FontWeight.w800)),
            if (subtitle != null) ...[
              const SizedBox(height: 2),
              Text(subtitle, style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w500)),
            ],
          ],
        ),
      ),
      if (actions != null) ...actions,
    ]),
  );
}

// ====================================================
// SECTION TITLE (section header with optional action)
// ====================================================
Widget appSectionTitle(String title, {String? action, VoidCallback? onActionTap, String? identifier}) {
  final widget = Padding(
    padding: const EdgeInsets.symmetric(horizontal: spaceXs, vertical: spaceSm),
    child: Row(children: [
      Expanded(
        child: Text(title, style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: isHebrew ? 0 : 1.5)),
      ),
      if (action != null)
        TextButton(
          onPressed: onActionTap,
          style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(50, 24)),
          child: Text(action, style: TextStyle(color: accentGreen, fontSize: 12, fontWeight: FontWeight.w700)),
        ),
    ]),
  );
  return identifier == null
      ? widget
      : Semantics(identifier: identifier, container: true, child: widget);
}

// ====================================================
// EMPTY STATE (when nothing to show)
// ====================================================
Widget appEmptyState({required IconData icon, required String title, String? subtitle, Widget? action}) {
  return Center(
    child: Padding(
      padding: const EdgeInsets.all(spaceXl),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 72, height: 72,
            decoration: BoxDecoration(
              color: cardColor,
              borderRadius: BorderRadius.circular(36),
              border: Border.all(color: borderColor),
            ),
            child: Icon(icon, color: textSecondary, size: 32),
          ),
          const SizedBox(height: spaceMd),
          Text(title, style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w700), textAlign: TextAlign.center),
          if (subtitle != null) ...[
            const SizedBox(height: spaceXs),
            Text(subtitle, style: TextStyle(color: textSecondary, fontSize: 13), textAlign: TextAlign.center),
          ],
          if (action != null) ...[
            const SizedBox(height: spaceLg),
            action,
          ],
        ],
      ),
    ),
  );
}

// ====================================================
// LIST TILE (list item, professional style)
// ====================================================
Widget appListTile({
  required IconData icon,
  required String title,
  String? subtitle,
  Widget? trailing,
  VoidCallback? onTap,
  Color? iconColor,
}) {
  return InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(radiusLg),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: spaceMd, vertical: spaceSm + 2),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(radiusLg),
        border: Border.all(color: borderColor),
      ),
      child: Row(children: [
        Container(
          width: 40, height: 40,
          decoration: BoxDecoration(
            color: (iconColor ?? accentGreen).withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: iconColor ?? accentGreen, size: 20),
        ),
        const SizedBox(width: spaceSm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w700)),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(subtitle, style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w500)),
              ],
            ],
          ),
        ),
        if (trailing != null) trailing,
      ]),
    ),
  );
}

// ====================================================
// CHIP (small filter/tag chip)
// ====================================================
Widget appChip(String label, {bool active = false, VoidCallback? onTap, IconData? icon}) {
  return InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(radiusXs),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: active ? accentGreen : cardColor,
        borderRadius: BorderRadius.circular(radiusXs),
        border: Border.all(color: active ? accentGreen : borderColor),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[
          Icon(icon, size: 14, color: active ? bgColor : textSecondary),
          const SizedBox(width: 5),
        ],
        Text(
          label,
          style: TextStyle(
            color: active ? bgColor : textPrimary,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ]),
    ),
  );
}

// ====================================================
// LOADING STATE
// ====================================================
Widget appLoading({String? message}) {
  return Center(
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        CircularProgressIndicator(color: accentGreen, strokeWidth: 2.5),
        if (message != null) ...[
          const SizedBox(height: spaceMd),
          Text(message, style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
        ],
      ],
    ),
  );
}

// ==================== EXCEL EXPORT ====================
/// Downloads the bookings as a tidy Excel report (see excel_report.dart).
Future<void> exportToCSV(BuildContext context, List<Map<String,dynamic>> bookings, String filename) async {
  final bytes = buildBookingsReport(bookings, hebrew: isHebrew);
  if (bytes == null) return;
  // "WyO80…_monthly_11-2026" -> "shadystadium_חודשי_11-2026": court names, not ids.
  var name = filename;
  for (final c in [...allStadiums, ...hiddenCourts]) {
    final id = c['id'] as String;
    if (name.contains(id)) name = name.replaceAll(id, c['name'] as String);
  }
  if (isHebrew) {
    const words = {'daily': 'יומי', 'weekly': 'שבועי', 'monthly': 'חודשי', 'custom': 'טווח',
      'upcoming': 'עתידיות', 'history': 'היסטוריה', 'report': 'דוח', 'all_bookings': 'כל_ההזמנות'};
    words.forEach((en, he) => name = name.replaceAll(en, he));
  }
  name = name.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_');
  final path = await saveExcelFile(bytes, '$name.xlsx');
  if (!context.mounted) return;
  final total = bookings.fold<int>(0, (s, b) => s + reportAmount(b));
  final owed = bookings.fold<int>(0, (s, b) => s + bookingMissingAmount(b));
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(path.isNotEmpty
        ? tr('הקובץ הורד 📊  ${bookings.length} הזמנות · ₪$total${owed > 0 ? ' · חסר ₪$owed' : ''}',
             'File downloaded 📊  ${bookings.length} bookings · ₪$total${owed > 0 ? ' · ₪$owed owed' : ''}')
        : tr('שגיאה בשמירה', 'Save failed')),
    backgroundColor: path.isNotEmpty ? accentGreen : Colors.red,
    duration: const Duration(seconds: 3),
  ));
}

// ==================== FETCH PHONE ====================
Future<String> _fetchPhone(String? userId) async {
  if (userId == null) return '';
  try {
    final doc = await FirebaseFirestore.instance.collection('users').doc(userId).get();
    return doc.data()?['phone'] ?? '';
  } catch(_) { return ''; }
}

// ==================== BOOKING DETAILS DIALOG ====================
void showBookingDetails(BuildContext context, Map<String,dynamic> b, {bool isAdmin = false, String? docId}) async {
  // Prefer the phone embedded on the booking doc itself (manual bookings
  // and bookings created by _book() store it). Fall back to the user's
  // profile only when the booking doesn't carry one.
  String phone = (b['phone'] as String?)?.trim() ?? '';
  if (phone.isEmpty) {
    phone = await _fetchPhone(b['userId'] as String?);
  }
  final players = (b['players'] as List?)??[];
  if (!context.mounted) return;

  showDialog(context: context, builder: (_) => AlertDialog(
    backgroundColor: cardColor,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    title: Row(children: [
      Icon(Icons.sports_soccer, color: accentGreen, size: 20), const SizedBox(width: 8),
      Text(tr('פרטי הזמנה','Booking Details'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 16)),
    ]),
    content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _detailRow(Icons.sports_soccer_outlined, courtWord(b['sport'] as String? ?? kSportFootball, 'מגרש', 'Stadium'), b['stadiumName']??''),
      if ((b['bookingType'] as String?)?.isNotEmpty == true)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(children: [
            Icon(_iconForType(b['bookingTypeIcon'] as String?), color: _colorForType(b['bookingTypeColor'] as String?), size: 16),
            const SizedBox(width: 8),
            Text('${tr('סוג','Type')}: ', style: TextStyle(color: textSecondary, fontSize: 13)),
            Expanded(child: Text(isHebrew ? (b['bookingType'] ?? '') : (b['bookingTypeEn'] ?? b['bookingType'] ?? ''), style: TextStyle(color: _colorForType(b['bookingTypeColor'] as String?), fontSize: 13, fontWeight: FontWeight.bold))),
          ]),
        ),
      _detailRow(Icons.calendar_today_outlined, tr('תאריך','Date'), '${b['day']??''} ${b['date']??''}'),
      _detailRow(Icons.access_time_outlined, tr('שעה','Time'), b['time']??''),
      _detailRow(Icons.attach_money, tr('מחיר','Price'), b['price']??''),
      _detailRow(Icons.person_outline, tr('מארגן','Organizer'), b['userName']??''),
      if (phone.isNotEmpty)
        GestureDetector(
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: phone));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(tr('הטלפון הועתק 📋', 'Phone copied 📋')),
                backgroundColor: accentGreen,
                duration: const Duration(seconds: 2),
              ));
            }
          },
          child: Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.phone_outlined, color: accentGreen, size: 16),
              const SizedBox(width: 8),
              Flexible(
                child: Text('${tr('טלפון','Phone')}: ',
                  style: TextStyle(color: textSecondary, fontSize: 13),
                  overflow: TextOverflow.ellipsis),
              ),
              Expanded(
                child: Text(phone,
                  style: TextStyle(color: accentGreen, fontSize: 13, fontWeight: FontWeight.bold, decoration: TextDecoration.underline),
                  overflow: TextOverflow.ellipsis, maxLines: 1),
              ),
              Icon(Icons.copy_outlined, color: accentGreen, size: 14),
            ]),
          ),
        ),
      _detailRow(Icons.tag, tr('קוד','Code'), b['bookingCode']??''),
      const SizedBox(height: 12),
      Divider(color: borderColor), const SizedBox(height: 8),
      Text(tr('שחקנים (${players.length}/${b['maxPlayers'] ?? 15})','Players (${players.length}/${b['maxPlayers'] ?? 15})'),
        style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 2)),
      const SizedBox(height: 8),
      Wrap(spacing: 6, runSpacing: 6, children: players.map((p) =>
        Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20), border: Border.all(color: accentGreen.withValues(alpha: 0.3))),
          child: Text(p.toString(), style: TextStyle(color: accentGreen, fontSize: 12)))).toList()),
    ])),
    actions: [
      if (isAdmin && docId != null && () {
        try {
          final parts = (b['date'] as String).split('/');
          final h = int.parse((b['time'] as String).split(':')[0]);
          return DateTime(DateTime.now().year, int.parse(parts[1]), int.parse(parts[0]), h).isAfter(DateTime.now());
        } catch(_) { return false; }
      }())
        TextButton(
          onPressed: () async {
            Navigator.pop(context);
            final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
              backgroundColor: cardColor,
              title: Text(tr('ביטול הזמנה?','Cancel Booking?'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
              content: Text(tr('האם לבטל את ההזמנה הזו?','Cancel this booking?'), style: TextStyle(color: textSecondary)),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('לא','No'), style: TextStyle(color: textSecondary))),
                TextButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('בטל','Cancel'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold))),
              ],
            ));
            if (ok == true) await FirebaseFirestore.instance.collection('bookings').doc(docId).delete();
          },
          child: Text(tr('בטל הזמנה','Cancel Booking'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
        ),
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('סגור','Close'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold))),
    ],
  ));
}

Widget _detailRow(IconData icon, String label, String value) => Padding(
  padding: const EdgeInsets.only(bottom: 10),
  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Icon(icon, color: accentGreen, size: 16), const SizedBox(width: 8),
    Flexible(
      child: Text('$label: ', style: TextStyle(color: textSecondary, fontSize: 13), overflow: TextOverflow.ellipsis),
    ),
    Expanded(
      child: Text(value, style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis, maxLines: 2),
    ),
  ]),
);

// ==================== MANUAL BOOKING DIALOG ====================
Future<void> showManualBookingDialog(BuildContext context, String stadiumName, String stadiumId, int price) async {
  final nameCtrl = TextEditingController();
  final phoneCtrl = TextEditingController();
  final now = DateTime.now();
  final names = isHebrew ? ['אח','ב','ג','ד','ה','ו','ש'] : ['Sun','Mon','Tue','Wed','Thu','Fri','Sat'];
  final days = List.generate(14, (i) {
    final d = now.add(Duration(days: i));
    return {'name': names[d.weekday%7], 'date': '${d.day}/${d.month}'};
  });
  String selectedDate = days[0]['date']!;
  final court = stadiumById(stadiumId);
  final courtSlots = defaultSlotsForStadium(court);
  String selectedTime = _slotLabel(courtSlots.first);
  bool saving = false;
  String error = '';

  // The window opens straight away with the usual booking types. Nothing is
  // awaited before showDialog, so a slow or failed lookup can never leave the
  // button doing nothing. The court's own types replace them if they exist.
  List<Map<String, dynamic>> bookingTypes = defaultBookingTypes.map((t) => {...t, 'price': price}).toList();
  Map<String, dynamic>? selectedType = bookingTypes.isNotEmpty ? bookingTypes.first : null;
  void Function(void Function())? refreshDialog;
  FirebaseFirestore.instance.collection('booking_types').where('stadiumId', isEqualTo: stadiumId).get().then((tSnap) {
    if (tSnap.docs.isEmpty) return;
    final own = tSnap.docs.map((d) => {'id': d.id, ...d.data()}).toList();
    void apply() { bookingTypes = own; selectedType = own.first; }
    try {
      refreshDialog != null ? refreshDialog!(apply) : apply();
    } catch (_) {/* window already closed */}
  }).catchError((_) {/* keep the usual types */});

  await showDialog(context: context, builder: (_) => StatefulBuilder(
    builder: (ctx, setS) { refreshDialog = setS; return Dialog(
      backgroundColor: cardColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.add_circle_outline, color: accentGreen, size: 20), const SizedBox(width: 8),
            Text(tr('הזמנה ידנית','Manual Booking'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 16)),
          ]),
          const SizedBox(height: 4),
          Text(stadiumName, style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold, fontSize: 13)),
          const SizedBox(height: 16),
          _dialogTf(nameCtrl, tr('שם לקוח','Customer Name'), Icons.person_outline),
          const SizedBox(height: 12),
          _dialogTf(phoneCtrl, tr('מספר טלפון','Phone Number'), Icons.phone_outlined, type: TextInputType.phone),
          const SizedBox(height: 12),
          Text(tr('תאריך','Date'), style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: 6),
          // Wrap instead of ListView to avoid layout crash
          Wrap(spacing: 6, runSpacing: 6, children: days.map((d) {
            final isSel = selectedDate == d['date'];
            return GestureDetector(
              onTap: () => setS(() => selectedDate = d['date']!),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(color: isSel ? accentGreen : bgColor, borderRadius: BorderRadius.circular(8), border: Border.all(color: isSel ? accentGreen : borderColor)),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(d['name']!, style: TextStyle(color: isSel ? bgColor : textSecondary, fontSize: 10, fontWeight: FontWeight.bold)),
                  Text(d['date']!, style: TextStyle(color: isSel ? bgColor : textSecondary, fontSize: 10)),
                ]),
              ),
            );
          }).toList()),
          const SizedBox(height: 12),
          Text(tr('שעה','Time'), style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: 6),
          DropdownButton<String>(
            value: selectedTime, isExpanded: true, dropdownColor: cardColor,
            items: courtSlots.map((s) {
              final label = '${s['start']} - ${s['end']}';
              return DropdownMenuItem(value: label, child: Text(label, style: TextStyle(color: textPrimary)));
            }).toList(),
            onChanged: (v) => setS(() => selectedTime = v!),
          ),
          const SizedBox(height: 12),
          Text(tr('סוג הזמנה','Booking Type'), style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: bookingTypes.map((t) {
            final isSel = selectedType == t || (selectedType?['name'] == t['name'] && selectedType?['icon'] == t['icon']);
            final col = _colorForType(t['color'] as String?);
            return GestureDetector(
              onTap: () => setS(() => selectedType = t),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: isSel ? col.withValues(alpha: 0.15) : bgColor, borderRadius: BorderRadius.circular(20), border: Border.all(color: isSel ? col : borderColor)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(_iconForType(t['icon'] as String?), color: col, size: 14),
                  const SizedBox(width: 5),
                  Text(isHebrew ? (t['name'] ?? '') : (t['nameEn'] ?? t['name'] ?? ''), style: TextStyle(color: isSel ? col : textSecondary, fontSize: 12, fontWeight: isSel ? FontWeight.bold : FontWeight.normal)),
                ]),
              ),
            );
          }).toList()),
          const SizedBox(height: 10),
          Container(width: double.infinity, padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(8)),
            child: Text(
              courtHasOwnHours(court)
                  ? _priceLabel((selectedType?['price'] ?? price) as int,
                      _slotDurationMinutes(selectedTime.split(' - ')[0], selectedTime.split(' - ')[1]))
                  : '₪${selectedType?['price'] ?? price}/2hr',
              textAlign: TextAlign.center, style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold))),
          if (error.isNotEmpty) ...[
            const SizedBox(height: 10),
            Semantics(identifier: 'manual_booking_error', container: true, child: Text(error,
              style: TextStyle(color: colorError, fontWeight: FontWeight.w700, fontSize: 13))),
          ],
          const SizedBox(height: 20),
          Row(children: [
            Expanded(child: TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('ביטול','Cancel'), style: TextStyle(color: textSecondary)),
            )),
            const SizedBox(width: 8),
            Expanded(child: ElevatedButton(
              onPressed: saving ? null : () async {
                if (nameCtrl.text.trim().isEmpty) {
                  setS(() => error = tr('כתוב את שם הלקוח', "Enter the customer's name"));
                  return;
                }
                setS(() { saving = true; error = ''; });
                try {
                // The same court, day and time can't be booked twice.
                final taken = await FirebaseFirestore.instance.collection('bookings')
                    .where('stadiumName', isEqualTo: stadiumName)
                    .where('date', isEqualTo: selectedDate)
                    .get();
                if (taken.docs.any((d) => d.data()['time'] == selectedTime)) {
                  setS(() { saving = false; error = tr('השעה הזו כבר תפוסה ביום הזה. בחר שעה אחרת.', 'That time is already booked on this day. Pick another.'); });
                  return;
                }
                final code = (1000 + DateTime.now().millisecondsSinceEpoch % 9000).toString();
                final dayName = days.firstWhere((d) => d['date'] == selectedDate)['name'] ?? '';
                final typePrice = selectedType?['price'] ?? price;
                final slotParts = selectedTime.split(' - ');
                final slotMins = _slotDurationMinutes(slotParts[0], slotParts[1]);
                final courtSport = sportOf(court);
                await FirebaseFirestore.instance.collection('bookings').add({
                  'userId': 'manual', 'userName': nameCtrl.text.trim(),
                  'phone': phoneCtrl.text.trim(),
                  'stadiumName': stadiumName, 'stadiumId': stadiumId,
                  'day': dayName, 'date': selectedDate, 'time': selectedTime,
                  'price': courtHasOwnHours(court) ? _priceLabel(typePrice as int, slotMins) : '₪$typePrice/2hr', 'bookingCode': code,
                  if (courtHasOwnHours(court)) 'durationMinutes': slotMins,
                  'maxPlayers': courtMaxPlayers(court),
                  'payMethod': 'cash', 'paymentStatus': 'unpaid',
                  if (isRacketSport(courtSport)) 'sport': courtSport,
                  if (court?['isDemo'] == true) 'isDemo': true,
                  'players': [nameCtrl.text.trim()],
                  'createdAt': DateTime.now().toIso8601String(), 'isManual': true,
                  if (selectedType != null) ...{
                    'bookingType':      selectedType!['name']   ?? '',
                    'bookingTypeEn':    selectedType!['nameEn'] ?? '',
                    'bookingTypeIcon':  selectedType!['icon']   ?? '',
                    'bookingTypeColor': selectedType!['color']  ?? '',
                  },
                });
                setS(() => saving = false);
                if (ctx.mounted) {
                  Navigator.pop(ctx);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(tr('ההזמנה נוספה! קוד: $code', 'Booking added! Code: $code')),
                      backgroundColor: accentGreen, duration: const Duration(seconds: 4),
                    ));
                  }
                }
                } catch (e) {
                  // Shown in the window, so a failed save never looks like "nothing happened".
                  debugPrint('Manual booking failed: $e');
                  setS(() { saving = false; error = '${tr('לא נשמר', 'Not saved')}: $e'; });
                }
              },
              style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor),
              child: saving
                ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: bgColor, strokeWidth: 2))
                : Text(tr('הוסף','ADD'), style: const TextStyle(fontWeight: FontWeight.w900)),
            )),
          ]),
        ]),
      ),
    ); },
  ));
}

Widget _dialogTf(TextEditingController c, String hint, IconData icon, {TextInputType? type}) => TextField(
  controller: c, keyboardType: type, style: TextStyle(color: textPrimary),
  decoration: InputDecoration(hintText: hint, hintStyle: TextStyle(color: textSecondary), prefixIcon: Icon(icon, color: textSecondary, size: 18), filled: true, fillColor: bgColor,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: borderColor)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: borderColor)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: accentGreen, width: 1.5))));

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

/// Toggles the global `isHebrew` flag and forces the current route to
/// rebuild so all `tr()` calls re-evaluate immediately.
///
/// `setState` on `_StadiumAppState` rebuilds the MaterialApp, but the
/// Navigator's already-pushed routes (e.g. admin screens reached via
/// pushAndRemoveUntil) keep their existing State objects — their build
/// methods don't re-run unless we explicitly mark them dirty.
void toggleAppLanguage(BuildContext context) {
  // Flip the global `isHebrew` on the app state.
  StadiumApp.of(context)?.toggleLanguage();

  // markNeedsBuild on ancestors alone is not enough: any `const` child
  // (e.g. `TabBarView(children: const [SomeTab(), ...])`) is
  // identity-equal across rebuilds, so Flutter skips its build pass and
  // cached `tr()` strings stay stale until the user navigates.
  //
  // To make the toggle visible immediately, re-push the current route with
  // a fresh `MaterialPageRoute` using the same `builder`. The framework
  // tears down the old route's State + widgets and constructs new ones,
  // so every `tr()` re-evaluates with the new language.
  final navigator = Navigator.of(context);
  final route = ModalRoute.of(context);
  if (route is MaterialPageRoute) {
    navigator.pushReplacement(MaterialPageRoute(
      builder: route.builder,
      maintainState: route.maintainState,
      fullscreenDialog: route.fullscreenDialog,
    ));
    return;
  }

  // Fallback for non-MaterialPageRoute (e.g. PageRouteBuilder created via
  // `navigateTo`): still mark ancestors dirty so the AppBar at minimum
  // refreshes. The `const` body issue may remain for these screens.
  (context as Element).visitAncestorElements((el) {
    el.markNeedsBuild();
    return true;
  });
}

Widget _langButton(BuildContext context) => TextButton(
  onPressed: () => toggleAppLanguage(context),
  child: Text(isHebrew ? 'EN' : 'עב', style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900, fontSize: 13)),
);

// ==================== SPLASH ====================
/// The app's logo (same picture as the launcher icon).
class AppLogo extends StatelessWidget {
  final double size;
  final double radius;
  final bool glow;
  const AppLogo({super.key, required this.size, required this.radius, this.glow = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size, height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: glow
            ? [BoxShadow(color: accentGreen.withValues(alpha: 0.25), blurRadius: 24, offset: const Offset(0, 8))]
            : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Image.asset('assets/icon/logo.png', width: size, height: size, fit: BoxFit.cover,
            filterQuality: FilterQuality.medium),
      ),
    );
  }
}

/// Cards one under the other on a phone; two (or three) per row on a
/// computer, so admin pages use the screen instead of a phone-width strip.
class AdaptiveGrid extends StatelessWidget {
  final List<Widget> children;
  final double minItemWidth;
  final double gap;
  const AdaptiveGrid({super.key, required this.children, this.minItemWidth = 460, this.gap = 12});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final cols = (box.maxWidth / minItemWidth).floor().clamp(1, 3);
      if (cols == 1 || children.length < 2) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < children.length; i += cols)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (var j = 0; j < cols; j++) ...[
              if (j > 0) SizedBox(width: gap),
              Expanded(child: i + j < children.length ? children[i + j] : const SizedBox()),
            ],
          ]),
      ]);
    });
  }
}

/// After this many "didn't show up" marks a player books through the court
/// (phone) instead of the app. Counted by the server on users/{uid}.noShows.
const int kNoShowLimit = 3;

/// Court admin: mark that the person who booked didn't come (or undo it).
/// Shown once the game has started, and only for bookings made in the app.
class NoShowButton extends StatelessWidget {
  final String docId;
  final Map<String, dynamic> booking;
  const NoShowButton({super.key, required this.docId, required this.booking});

  @override
  Widget build(BuildContext context) {
    final uid = (booking['userId'] as String?) ?? '';
    final start = bookingStart(booking);
    if (uid.isEmpty || uid == 'manual' || start == null || start.isAfter(DateTime.now())) {
      return const SizedBox.shrink();
    }
    final marked = booking['noShow'] == true;
    final name = ((booking['userName'] as String?) ?? '').trim();
    return Semantics(
      identifier: 'admin_noshow_$docId',
      button: true,
      container: true,
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          onPressed: () async {
            if (!marked) {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  backgroundColor: cardColor,
                  title: Text(tr('${name.isEmpty ? 'השחקן' : name} לא הגיע?', "${name.isEmpty ? 'The player' : name} didn't show up?"),
                    style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
                  content: Text(tr('אחרי $kNoShowLimit פעמים שלא הגיע, הוא יוכל להזמין רק דרכך (בטלפון). אפשר לבטל את הסימון.',
                      "After $kNoShowLimit times they can only book through you (by phone). You can undo this."),
                    style: TextStyle(color: textSecondary)),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
                    TextButton(onPressed: () => Navigator.pop(ctx, true),
                      child: Text(tr('סמן שלא הגיע', 'Mark no-show'), style: TextStyle(color: colorError, fontWeight: FontWeight.w900))),
                  ],
                ),
              );
              if (ok != true) return;
            }
            try {
              await FirebaseFirestore.instance.collection('bookings').doc(docId).update({'noShow': !marked});
            } catch (e) {
              if (context.mounted) showAppError(context, e);
            }
          },
          icon: Icon(marked ? Icons.person_off : Icons.person_off_outlined, size: 16, color: marked ? colorError : textSecondary),
          label: Text(
            marked ? tr('סומן: לא הגיע · ביטול הסימון', 'Marked no-show · undo') : tr('לא הגיע?', "Didn't show up?"),
            style: TextStyle(color: marked ? colorError : textSecondary, fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );
  }
}

// ---- push notifications ----
/// Web push certificate: Firebase console > Project settings > Cloud
/// Messaging > Web Push certificates (the public key). Empty = no web push yet.
const String kWebPushVapidKey = 'BBvT2yzMYzfeIGZ_S8w-cHaSkLMaSmb9Z7qEcQN6kJqe50_EzVvV8ZZPy6DXfS_m6WSG0yNi7HEpZkPAvI__6pI';
const String _kPushTokenPref = 'pushToken';
final appMessengerKey = GlobalKey<ScaffoldMessengerState>();

enum PushState { on, off, blocked, unsupported, iosHomeScreen }

Future<PushState> pushState() async {
  if (isGuestUser) return PushState.unsupported;
  if (kIsWeb) {
    if (iosNeedsHomeScreen()) return PushState.iosHomeScreen;
    if (!webPushSupported() || kWebPushVapidKey.isEmpty) return PushState.unsupported;
  }
  try {
    final s = await FirebaseMessaging.instance.getNotificationSettings();
    switch (s.authorizationStatus) {
      case AuthorizationStatus.authorized:
      case AuthorizationStatus.provisional:
        return PushState.on;
      case AuthorizationStatus.denied:
        return PushState.blocked;
      default:
        return PushState.off;
    }
  } catch (_) {
    return PushState.unsupported;
  }
}

/// Saves this device's push token on the signed-in user's profile (when
/// notifications are allowed). [ask] asks for permission first; on the web
/// that has to come right after a tap.
Future<PushState> syncPushToken({bool ask = false}) async {
  var state = await pushState();
  if (state == PushState.off && ask) {
    try {
      await FirebaseMessaging.instance.requestPermission(alert: true, badge: true, sound: true);
    } catch (_) {}
    state = await pushState();
  }
  if (state != PushState.on) return state;
  try {
    final token = await FirebaseMessaging.instance
        .getToken(vapidKey: kIsWeb ? kWebPushVapidKey : null)
        .timeout(const Duration(seconds: 20));
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (token != null && uid != null) {
      await FirebaseFirestore.instance.collection('users').doc(uid)
          .set({'fcmTokens': FieldValue.arrayUnion([token])}, SetOptions(merge: true));
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kPushTokenPref, token);
    }
  } catch (_) {/* notifications are optional */}
  return state;
}

/// On sign-out: this device stops getting the account's notifications.
Future<void> forgetPushToken() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_kPushTokenPref);
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (token != null && uid != null) {
      await FirebaseFirestore.instance.collection('users').doc(uid)
          .set({'fcmTokens': FieldValue.arrayRemove([token])}, SetOptions(merge: true))
          .timeout(const Duration(seconds: 5));
    }
    await prefs.remove(_kPushTokenPref);
  } catch (_) {}
}

bool _pushListening = false;

/// A notification that arrives while the app is open shows as a snack bar.
void listenForegroundPush() {
  if (_pushListening) return;
  _pushListening = true;
  try {
    FirebaseMessaging.onMessage.listen((m) {
      final n = m.notification;
      if (n == null) return;
      appMessengerKey.currentState?.showSnackBar(SnackBar(
        content: Text([n.title, n.body].whereType<String>().join('\n')),
        duration: const Duration(seconds: 6),
      ));
    });
  } catch (_) {}
}

/// Turns notifications on, or explains why they can't be.
Future<void> openPushSettings(BuildContext context) async {
  final state = await syncPushToken(ask: true);
  if (!context.mounted) return;
  final (String title, String body) = switch (state) {
    PushState.on => (
      tr('ההתראות פועלות 🔔', 'Notifications are on 🔔'),
      tr('תקבל התראה על תזכורות לפני משחק, מי שמצטרף אליך, ביטולים ושעות שהתפנו.',
         'You get reminders before games, who joins you, cancellations and freed times.'),
    ),
    PushState.blocked => (
      tr('ההתראות חסומות', 'Notifications are blocked'),
      kIsWeb
          ? tr('חסמת התראות מהאתר. כדי לפתוח: לוחצים על המנעול שליד הכתובת ← הרשאות ← התראות ← אפשר.',
               'You blocked notifications for this site. Tap the lock next to the address > Permissions > Notifications > Allow.')
          : tr('כדי לפתוח: הגדרות הטלפון ← אפליקציות ← Stadium IL ← התראות.',
               'Phone settings > Apps > Stadium IL > Notifications.'),
    ),
    PushState.iosHomeScreen => (
      tr('באייפון: קודם להוסיף למסך הבית', 'On iPhone: add to Home Screen first'),
      tr('אפל מאפשרת התראות רק לאתר שנוסף למסך הבית:\n1. בספארי לוחצים "שיתוף" ⬆️\n2. "הוסף למסך הבית"\n3. פותחים מהאייקון החדש ומפעילים כאן שוב.\n(צריך iOS 16.4 ומעלה)',
         'Apple allows notifications only for sites on the Home Screen:\n1. In Safari tap Share ⬆️\n2. "Add to Home Screen"\n3. Open it from the new icon and turn them on here.\n(iOS 16.4 or later)'),
    ),
    _ => (
      tr('התראות לא זמינות כאן', "Notifications aren't available here"),
      tr('הדפדפן הזה לא תומך בהתראות. נסו בכרום או באפליקציה.', "This browser doesn't support them. Try Chrome or the app."),
    ),
  };
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: cardColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusXl)),
      title: Semantics(identifier: 'push_dialog', container: true,
        child: Text(title, style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900))),
      content: Text(body, style: TextStyle(color: textSecondary, height: 1.4)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx),
          child: Text(tr('הבנתי', 'OK'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900))),
      ],
    ),
  );
}

/// Home: "turn on notifications" card, until they're on or it's closed.
class PushPromptBanner extends StatefulWidget {
  const PushPromptBanner({super.key});
  @override
  State<PushPromptBanner> createState() => _PushPromptBannerState();
}

class _PushPromptBannerState extends State<PushPromptBanner> {
  static const _kClosed = 'pushBannerClosed';
  bool _show = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    var closed = false;
    try { closed = (await SharedPreferences.getInstance()).getBool(_kClosed) ?? false; } catch (_) {}
    final state = await pushState();
    if (mounted) setState(() => _show = !closed && (state == PushState.off || state == PushState.iosHomeScreen));
  }

  Future<void> _close() async {
    setState(() => _show = false);
    try { (await SharedPreferences.getInstance()).setBool(_kClosed, true); } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (!_show) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: spaceMd),
      child: Semantics(identifier: 'push_banner', container: true, child: Container(
        padding: const EdgeInsets.all(spaceSm),
        decoration: BoxDecoration(
          color: accentAmber.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(radiusLg),
          border: Border.all(color: accentAmber.withValues(alpha: 0.35)),
        ),
        child: Row(children: [
          Icon(Icons.notifications_active_outlined, color: accentAmber, size: 22),
          const SizedBox(width: spaceSm),
          Expanded(child: Text(
            tr('קבל תזכורת לפני משחק והודעה כשמישהו מצטרף או כששעה מתפנה',
               'Get a reminder before games and a note when someone joins or a time frees up'),
            style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w700))),
          TextButton(
            onPressed: () async {
              await openPushSettings(context);
              await _check();
            },
            style: TextButton.styleFrom(backgroundColor: accentAmber, foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
            child: Text(tr('הפעל', 'Turn on'), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13)),
          ),
          IconButton(onPressed: _close, visualDensity: VisualDensity.compact,
            icon: Icon(Icons.close_rounded, color: textSecondary, size: 18)),
        ]),
      )),
    );
  }
}

/// Last data a tab loaded, per signed-in user. Opening the tab again shows
/// it at once while fresh data loads (the web has no local Firestore cache,
/// so without this every visit showed a spinner first).
class TabMemory<T> {
  String? _uid;
  T? _value;
  T? get value => _uid == FirebaseAuth.instance.currentUser?.uid ? _value : null;
  void save(T v) {
    _uid = FirebaseAuth.instance.currentUser?.uid;
    _value = v;
  }
}

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> with TickerProviderStateMixin {
  late final AnimationController _fadeController;
  late final AnimationController _spacingController;
  late final Animation<double> _fadeAnim;
  late final Animation<double> _spacingAnim;

  @override
  void initState() {
    super.initState();
    _fadeController = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    );
    _spacingController = AnimationController(
      duration: const Duration(milliseconds: 1800),
      vsync: this,
    );
    _fadeAnim = CurvedAnimation(parent: _fadeController, curve: Curves.easeIn);
    _spacingAnim = Tween<double>(begin: 2, end: 10).animate(
      CurvedAnimation(parent: _spacingController, curve: Curves.easeOutCubic),
    );
    _fadeController.forward();
    _spacingController.forward();

    Future.delayed(const Duration(milliseconds: 2500), _goNext);
  }

  Future<void> _goNext() async {
    if (!mounted) return;
    var user = FirebaseAuth.instance.currentUser;
    // A parent opening the school link sees the groups right away, as a guest;
    // signing up asks for an account.
    if (user == null && (pendingSchoolVenueId ?? '').isNotEmpty) {
      try {
        user = (await FirebaseAuth.instance.signInAnonymously()).user;
        await loadCatalog();
      } catch (_) {/* falls back to the login screen */}
      if (!mounted) return;
    }
    final Widget next = user == null ? const LoginScreen() : await homeScreenForUser(user);
    if (!mounted) return;
    final nav = Navigator.of(context);
    nav.pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 600),
        pageBuilder: (_, __, ___) => next,
        transitionsBuilder: (_, animation, __, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
    if (user != null) openPendingJoin(nav);
  }

  @override
  void dispose() {
    _fadeController.dispose();
    _spacingController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      body: Center(
        child: FadeTransition(
          opacity: _fadeAnim,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const AppLogo(size: 110, radius: 26),
              const SizedBox(height: 24),
              AnimatedBuilder(
                animation: _spacingAnim,
                builder: (_, __) => Text(
                  'STADIUM',
                  style: TextStyle(
                    color: textPrimary,
                    fontSize: 40,
                    fontWeight: FontWeight.w900,
                    letterSpacing: _spacingAnim.value,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                tr('הזמן את המשחק שלך', 'BOOK YOUR GAME'),
                style: TextStyle(color: accentGreen, fontSize: 12, letterSpacing: isHebrew ? 0 : 4),
              ),
              const SizedBox(height: 40),
              SizedBox(
                width: 24, height: 24,
                child: CircularProgressIndicator(color: accentGreen, strokeWidth: 2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ==================== LOGIN ====================
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _loading = false;
  bool _obscurePass = true;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _loading = true);
    try {
      await _signOut();
      try {
        await FirebaseFirestore.instance.clearPersistence();
      } catch (_) {
        // clearPersistence throws if Firestore is still running; safe to ignore.
      }
      final email = _emailCtrl.text.trim();
      final cred = await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email,
        password: _passCtrl.text,
      );
      final Widget next = await homeScreenForUser(cred.user!);
      if (!mounted) return;
      final nav = Navigator.of(context);
      nav.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => next),
        (route) => false,
      );
      openPendingJoin(nav);
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Semantics(
              identifier: 'login_error_message',
              child: Text(_errorMessageFor(e)),
            ),
            backgroundColor: colorError,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _showForgotPasswordDialog() async {
    final emailCtrl = TextEditingController(text: _emailCtrl.text.trim());
    bool sending = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Dialog(
          backgroundColor: cardColor,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusXl)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Padding(
              padding: const EdgeInsets.all(spaceLg),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 64, height: 64,
                      decoration: BoxDecoration(
                        color: accentGreen.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(Icons.lock_reset_rounded, color: accentGreen, size: 32),
                    ),
                  ),
                  const SizedBox(height: spaceMd),
                  Text(
                    tr('שיחזור סיסמה', 'Reset Password'),
                    style: TextStyle(
                      color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    tr('הזן את האימייל שלך ונשלח לך קישור איפוס',
                       'Enter your email and we\'ll send you a reset link'),
                    style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w500),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: spaceXs),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: colorWarning.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(radiusSm),
                      border: Border.all(color: colorWarning.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.warning_amber_rounded, color: colorWarning, size: 14),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            tr('לא רואה? בדוק בספאם 📬', 'Not in inbox? Check SPAM 📬'),
                            style: TextStyle(color: colorWarning, fontSize: 10, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: spaceLg),
                  TextField(
                    controller: emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    textDirection: TextDirection.ltr,
                    style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w500),
                    decoration: InputDecoration(
                      labelText: tr('אימייל', 'Email'),
                      prefixIcon: Icon(Icons.email_outlined, color: textSecondary, size: 20),
                      labelStyle: TextStyle(color: textSecondary, fontSize: 13),
                      filled: true,
                      fillColor: cardColor,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(radiusMd),
                        borderSide: BorderSide(color: borderColor),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(radiusMd),
                        borderSide: BorderSide(color: borderColor),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(radiusMd),
                        borderSide: BorderSide(color: accentGreen, width: 2),
                      ),
                    ),
                  ),
                  const SizedBox(height: spaceLg),
                  Row(children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx),
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(color: borderColor),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                        ),
                        child: Text(
                          tr('ביטול', 'Cancel'),
                          style: TextStyle(color: textSecondary, fontSize: 14, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    const SizedBox(width: spaceSm),
                    Expanded(
                      flex: 2,
                      child: ElevatedButton.icon(
                        onPressed: sending ? null : () async {
                          final email = emailCtrl.text.trim();
                          if (email.isEmpty) return;
                          setS(() => sending = true);
                          try {
                            await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
                            if (ctx.mounted) {
                              Navigator.pop(ctx);
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(tr('✉️ נשלח אימייל איפוס ל-$email • בדוק גם בספאם',
                                                    '✉️ Reset email sent to $email • Check SPAM too')),
                                  backgroundColor: accentGreen,
                                  duration: const Duration(seconds: 5),
                                ),
                              );
                            }
                          } on FirebaseAuthException catch (e) {
                            setS(() => sending = false);
                            String msg = tr('שגיאה - בדוק את האימייל', 'Error - check email');
                            if (e.code == 'user-not-found') {
                              msg = tr('משתמש לא נמצא', 'User not found');
                            } else if (e.code == 'invalid-email') {
                              msg = tr('אימייל לא תקין', 'Invalid email');
                            }
                            if (ctx.mounted) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                SnackBar(content: Text(msg), backgroundColor: colorError),
                              );
                            }
                          }
                        },
                        icon: sending
                            ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: bgColor))
                            : const Icon(Icons.send_rounded, size: 18),
                        label: Text(
                          sending ? tr('שולח...', 'Sending...') : tr('שלח קישור', 'Send Link'),
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: accentGreen,
                          foregroundColor: bgColor, iconColor: bgColor,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                          elevation: 0,
                        ),
                      ),
                    ),
                  ]),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final isMobile = width < 700;

    return Scaffold(
      backgroundColor: bgColor,
      body: SafeArea(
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: AppLogo(size: 84, radius: 20, glow: true),
                    ),
                    const SizedBox(height: spaceLg),
                    Text(
                      'STADIUM',
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 32,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 4,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: spaceXs),
                    Text(
                      tr('מזמינים מגרש בכמה לחיצות', 'Book a court in a few taps'),
                      style: TextStyle(
                        color: textSecondary,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: spaceXl),

                    Container(
                      padding: const EdgeInsets.all(spaceLg),
                      decoration: BoxDecoration(
                        color: cardColor,
                        borderRadius: BorderRadius.circular(radiusXl),
                        border: Border.all(color: borderColor),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            tr('כניסה לחשבון', 'Sign In'),
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            tr('הזן את פרטיך כדי להמשיך', 'Enter your credentials to continue'),
                            style: TextStyle(
                              color: textSecondary,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: spaceLg),
                          appTextField(
                            controller: _emailCtrl,
                            label: tr('אימייל', 'Email'),
                            icon: Icons.email_outlined,
                            keyboardType: TextInputType.emailAddress,
                            validator: (v) => (v == null || v.isEmpty) ? tr('שדה חובה', 'Required') : null,
                            identifier: 'login_email_field',
                            // Enter moves on to the password.
                            textInputAction: TextInputAction.next,
                          ),
                          const SizedBox(height: spaceMd),
                          Semantics(
                            identifier: 'login_password_field',
                            container: true,
                            child: TextFormField(
                              controller: _passCtrl,
                              obscureText: _obscurePass,
                              textDirection: TextDirection.ltr,
                              // Enter = "התחבר".
                              textInputAction: TextInputAction.go,
                              onFieldSubmitted: (_) { if (!_loading) _login(); },
                              style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w500),
                              validator: (v) => (v == null || v.isEmpty) ? tr('שדה חובה', 'Required') : null,
                              decoration: InputDecoration(
                                labelText: tr('סיסמה', 'Password'),
                                prefixIcon: Icon(Icons.lock_outline, color: textSecondary, size: 20),
                                suffixIcon: IconButton(
                                  onPressed: () => setState(() => _obscurePass = !_obscurePass),
                                  icon: Icon(
                                    _obscurePass ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                                    color: textSecondary, size: 20,
                                  ),
                                ),
                                labelStyle: TextStyle(color: textSecondary, fontSize: 13),
                                filled: true,
                                fillColor: cardColor,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(radiusMd),
                                  borderSide: BorderSide(color: borderColor),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(radiusMd),
                                  borderSide: BorderSide(color: borderColor),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(radiusMd),
                                  borderSide: BorderSide(color: accentGreen, width: 2),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: spaceLg),
                          appPrimaryButton(
                            label: _loading ? tr('מתחבר...', 'Signing in...') : tr('התחבר', 'Sign In'),
                            icon: _loading ? null : Icons.login,
                            onPressed: _loading ? null : _login,
                            identifier: 'login_submit_button',
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: spaceMd),

                    Row(children: [
                      Expanded(child: Divider(color: borderColor)),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: spaceSm),
                        child: Text(tr('או', 'or'), style: TextStyle(color: textSecondary, fontSize: 12)),
                      ),
                      Expanded(child: Divider(color: borderColor)),
                    ]),
                    const SizedBox(height: spaceMd),
                    Semantics(
                      identifier: 'login_google_button',
                      button: true,
                      container: true,
                      child: OutlinedButton(
                        onPressed: _loading ? null : () => signInWithGoogle(context),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: cardColor,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          side: BorderSide(color: borderColor),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                        ),
                        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                          const Text('G', style: TextStyle(color: Color(0xFF4285F4), fontSize: 18, fontWeight: FontWeight.w900)),
                          const SizedBox(width: 10),
                          Text(tr('המשך עם Google', 'Continue with Google'),
                            style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w800)),
                        ]),
                      ),
                    ),
                    const SizedBox(height: spaceSm),

                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton(
                        onPressed: () => _showForgotPasswordDialog(),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          minimumSize: const Size(50, 28),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          tr('שכחתי סיסמה?', 'Forgot password?'),
                          style: TextStyle(
                            color: accentGreen,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: spaceXs),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          tr('אין לך חשבון? ', "Don't have an account? "),
                          style: TextStyle(color: textSecondary, fontSize: 13),
                        ),
                        InkWell(
                          onTap: () {
                            navigateTo(context, const RegisterScreen(),);
                          },
                          child: Text(
                            tr('הירשם', 'Register'),
                            style: TextStyle(
                              color: accentGreen,
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: spaceSm),
                    Center(
                      child: Semantics(
                        identifier: 'login_guest_button',
                        button: true,
                        container: true,
                        child: TextButton.icon(
                          onPressed: _loading ? null : () => continueAsGuest(context),
                          icon: Icon(Icons.visibility_outlined, size: 16, color: textSecondary),
                          label: Text(tr('המשך כאורח — רק לצפייה', 'Continue as guest — view only'),
                            style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ),
                    Center(child: privacyLink(context)),

                    const SizedBox(height: spaceLg),

                    Center(
                      child: Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
                      InkWell(
                        onTap: () => toggleAppLanguage(context),
                        borderRadius: BorderRadius.circular(radiusSm),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(
                            color: cardColor,
                            borderRadius: BorderRadius.circular(radiusSm),
                            border: Border.all(color: borderColor),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.language, color: textSecondary, size: 14),
                              const SizedBox(width: 6),
                              Text(
                                isHebrew ? 'English' : 'עברית',
                                style: TextStyle(
                                  color: textPrimary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      InkWell(
                        onTap: toggleAppTheme,
                        borderRadius: BorderRadius.circular(radiusSm),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(
                            color: cardColor,
                            borderRadius: BorderRadius.circular(radiusSm),
                            border: Border.all(color: borderColor),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(isLightMode ? Icons.dark_mode_outlined : Icons.light_mode_outlined, color: textSecondary, size: 14),
                              const SizedBox(width: 6),
                              Text(
                                isLightMode ? tr('מצב כהה', 'Dark mode') : tr('מצב בהיר', 'Light mode'),
                                style: TextStyle(color: textPrimary, fontSize: 12, fontWeight: FontWeight.w700),
                              ),
                            ],
                          ),
                        ),
                      ),
                      ]),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ==================== REGISTER ====================
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _pass2Ctrl = TextEditingController();
  final _cityCtrl = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _loading = false;
  bool _obscurePass = true;
  bool _obscurePass2 = true;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _passCtrl.dispose();
    _pass2Ctrl.dispose();
    _cityCtrl.dispose();
    super.dispose();
  }

  Future<void> _register() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _loading = true);
    try {
      final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: _emailCtrl.text.trim(),
        password: _passCtrl.text,
      );
      await cred.user?.updateDisplayName(cleanPersonName(_nameCtrl.text));
      await FirebaseFirestore.instance.collection('users').doc(cred.user!.uid).set({
        'name': cleanPersonName(_nameCtrl.text),
        'phone': _phoneCtrl.text.trim(),
        'email': _emailCtrl.text.trim(),
        'city': _cityCtrl.text.trim(),
        'emailVerified': false,
        'createdAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      await cred.user?.sendEmailVerification();
      await cred.user?.reload();

      if (mounted) {
        await showDialog(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => Dialog(
            backgroundColor: cardColor,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusXl)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Padding(
                padding: const EdgeInsets.all(spaceLg),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 72, height: 72,
                      decoration: BoxDecoration(
                        color: accentGreen.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Icon(Icons.mark_email_read_rounded, color: accentGreen, size: 40),
                    ),
                    const SizedBox(height: spaceMd),
                    Text(
                      tr('✅ נרשמת בהצלחה!', '✅ Successfully registered!'),
                      style: TextStyle(
                        color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: spaceXs),
                    Text(
                      tr('שלחנו אימייל אימות ל-${_emailCtrl.text.trim()}\nאנא בדוק את תיבת הדואר שלך',
                         'We sent a verification email to ${_emailCtrl.text.trim()}\nPlease check your inbox'),
                      style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w500),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: spaceSm),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: colorWarning.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(radiusSm),
                        border: Border.all(color: colorWarning.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.warning_amber_rounded, color: colorWarning, size: 16),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              tr('לא רואה? בדוק בתיקיית הספאם 📬',
                                 "Don't see it? Check your SPAM folder 📬"),
                              style: TextStyle(color: colorWarning, fontSize: 11, fontWeight: FontWeight.w700),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: spaceLg),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: () {
                          // Close the dialog and navigate to the main player
                          // screen in one shot. We use the parent State's
                          // context (not the dialog's `ctx`) for navigation
                          // so the new route replaces RegisterScreen, not
                          // the dialog route.
                          Navigator.pop(ctx);
                          if (mounted) {
                            final nav = Navigator.of(context);
                            nav.pushAndRemoveUntil(
                              MaterialPageRoute(builder: (_) => const PlayerShell()),
                              (route) => false,
                            );
                            openPendingJoin(nav);
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: accentGreen,
                          foregroundColor: bgColor, iconColor: bgColor,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                          elevation: 0,
                        ),
                        child: Text(
                          tr('המשך', 'Continue'),
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        String msg = e.message ?? 'Registration failed';
        if (e.code == 'email-already-in-use') {
          msg = tr('האימייל כבר רשום במערכת', 'Email already registered');
        } else if (e.code == 'weak-password') {
          msg = tr('סיסמה חלשה - מינימום 6 תווים', 'Weak password - min 6 chars');
        } else if (e.code == 'invalid-email') {
          msg = tr('אימייל לא תקין', 'Invalid email');
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg), backgroundColor: colorError),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final isMobile = width < 700;

    return Scaffold(
      backgroundColor: bgColor,
      body: SafeArea(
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: InkWell(
                        onTap: () => Navigator.pop(context),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          width: 40, height: 40,
                          decoration: BoxDecoration(
                            color: cardColor,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: borderColor),
                          ),
                          child: Icon(
                            Icons.arrow_back,
                            color: textPrimary, size: 18,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: spaceLg),
                    Center(
                      child: Container(
                        width: 64, height: 64,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [accentGreen, accentGreen.withValues(alpha: 0.7)],
                          ),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Icon(Icons.person_add_alt_1_rounded, color: bgColor, size: 32),
                      ),
                    ),
                    const SizedBox(height: spaceMd),
                    Text(
                      tr('יצירת חשבון', 'Create Account'),
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tr('הצטרף ל-STADIUM וקבל גישה למתחמים', 'Join STADIUM and access venues'),
                      style: TextStyle(
                        color: textSecondary,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: spaceLg),
                    Container(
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
                            label: tr('שם מלא', 'Full Name'),
                            icon: Icons.person_outline,
                            validator: (v) => (v == null || v.isEmpty) ? tr('שדה חובה', 'Required') : null,
                          ),
                          const SizedBox(height: spaceMd),
                          appTextField(
                            controller: _phoneCtrl,
                            label: tr('טלפון', 'Phone'),
                            icon: Icons.phone_outlined,
                            keyboardType: TextInputType.phone,
                            validator: (v) => (v == null || v.isEmpty) ? tr('שדה חובה', 'Required') : null,
                          ),
                          const SizedBox(height: spaceMd),
                          CityField(
                            controller: _cityCtrl,
                            label: tr('עיר', 'City'),
                            identifier: 'register_city',
                          ),
                          const SizedBox(height: spaceMd),
                          appTextField(
                            controller: _emailCtrl,
                            label: tr('אימייל', 'Email'),
                            icon: Icons.email_outlined,
                            keyboardType: TextInputType.emailAddress,
                            validator: (v) => (v == null || v.isEmpty) ? tr('שדה חובה', 'Required') : null,
                          ),
                          const SizedBox(height: spaceMd),
                          TextFormField(
                            controller: _passCtrl,
                            obscureText: _obscurePass,
                            textDirection: TextDirection.ltr,
                            style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w500),
                            validator: (v) {
                              if (v == null || v.isEmpty) return tr('שדה חובה', 'Required');
                              if (v.length < 6) return tr('מינימום 6 תווים', 'Min 6 characters');
                              return null;
                            },
                            decoration: InputDecoration(
                              labelText: tr('סיסמה', 'Password'),
                              prefixIcon: Icon(Icons.lock_outline, color: textSecondary, size: 20),
                              suffixIcon: IconButton(
                                onPressed: () => setState(() => _obscurePass = !_obscurePass),
                                icon: Icon(
                                  _obscurePass ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                                  color: textSecondary, size: 20,
                                ),
                              ),
                              labelStyle: TextStyle(color: textSecondary, fontSize: 13),
                              filled: true,
                              fillColor: cardColor,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(radiusMd),
                                borderSide: BorderSide(color: borderColor),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(radiusMd),
                                borderSide: BorderSide(color: borderColor),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(radiusMd),
                                borderSide: BorderSide(color: accentGreen, width: 2),
                              ),
                            ),
                          ),
                          const SizedBox(height: spaceMd),
                          TextFormField(
                            controller: _pass2Ctrl,
                            obscureText: _obscurePass2,
                            textDirection: TextDirection.ltr,
                            style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w500),
                            validator: (v) {
                              if (v == null || v.isEmpty) return tr('שדה חובה', 'Required');
                              if (v != _passCtrl.text) return tr('הסיסמאות לא תואמות', 'Passwords do not match');
                              return null;
                            },
                            decoration: InputDecoration(
                              labelText: tr('אימות סיסמה', 'Confirm Password'),
                              prefixIcon: Icon(Icons.lock_outline, color: textSecondary, size: 20),
                              suffixIcon: IconButton(
                                onPressed: () => setState(() => _obscurePass2 = !_obscurePass2),
                                icon: Icon(
                                  _obscurePass2 ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                                  color: textSecondary, size: 20,
                                ),
                              ),
                              labelStyle: TextStyle(color: textSecondary, fontSize: 13),
                              filled: true,
                              fillColor: cardColor,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(radiusMd),
                                borderSide: BorderSide(color: borderColor),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(radiusMd),
                                borderSide: BorderSide(color: borderColor),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(radiusMd),
                                borderSide: BorderSide(color: accentGreen, width: 2),
                              ),
                              errorBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(radiusMd),
                                borderSide: BorderSide(color: colorError),
                              ),
                            ),
                          ),
                          const SizedBox(height: spaceLg),
                          appPrimaryButton(
                            label: _loading ? tr('יוצר חשבון...', 'Creating...') : tr('צור חשבון', 'Create Account'),
                            icon: _loading ? null : Icons.person_add_alt_1,
                            onPressed: _loading ? null : _register,
                          ),
                          const SizedBox(height: spaceXs),
                          Text(tr('ביצירת חשבון אתה מסכים למדיניות הפרטיות', 'By creating an account you agree to the privacy policy'),
                            textAlign: TextAlign.center, style: TextStyle(color: textTertiary, fontSize: 11)),
                          Center(child: privacyLink(context)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ==================== SUPER ADMIN ====================
class SuperAdminScreen extends StatefulWidget {
  const SuperAdminScreen({super.key});
  @override State<SuperAdminScreen> createState() => _SuperAdminScreenState();
}
/// Widest the admin pages get; wider screens show them centred.
const double kAdminMaxWidth = 1200;

/// The owner's screen: open clubs and courts, pick their admins, turn the
/// kids school on. Bookings and reports belong to each court's admin.
class _SuperAdminScreenState extends State<SuperAdminScreen> {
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
          Text(tr('מגרשים ומנהלים', 'Courts & admins'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
        ]),
      ),
    ),
    body: Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: kAdminMaxWidth),
      child: CourtsAdminTab(),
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
          Icon(_iconForType(b['bookingTypeIcon'] as String?), color: _colorForType(b['bookingTypeColor'] as String?), size: 16),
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

// ==================== ADMIN STADIUM TAB ====================
/// full: the owner's view with every tool. schedule / reports: one part of
/// it, in plainer words, for the court admin's bottom-bar tabs.
enum AdminTabMode { full, schedule, reports }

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
    _bookingsStream = FirebaseFirestore.instance.collection('bookings').where('stadiumName', isEqualTo: widget.stadiumName).snapshots();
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
    final label = _slotLabel(slot);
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
                selEnd = _addTwoHours(selStart);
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
    final label = _slotLabel(slot);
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

    List<String> endsAfter(String f) => [for (final e in ends) if (_endMinutes(e) > _minutesOf(f)) e];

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
                            sortedDays, _minutesOf(from), _endMinutes(to));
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
          _secTitle(tr('ייצוא מהיר', 'QUICK EXPORT')), const SizedBox(height: 10),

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
          _secTitle(tr('היסטוריה חודשית', 'MONTHLY HISTORY')), const SizedBox(height: 10),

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
          Tab(text: tr('עתידיות 📅','Upcoming 📅')),
          Tab(text: tr('היסטוריה 📖','History 📖')),
          Tab(text: tr('דוחות 📊','Reports 📊')),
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
      stream: FirebaseFirestore.instance.collection('training_groups').where('stadiumId', isEqualTo: widget.stadiumId).snapshots(),
      builder: (ctx, trainSnap) {
        final trainingGroups = (trainSnap.data?.docs ?? []).map((d) => {'id': d.id, ...d.data()}).toList();
        return StreamBuilder(
          stream: FirebaseFirestore.instance.collection('bookings').where('stadiumName', isEqualTo: widget.stadiumName).where('date', isEqualTo: _days[_selDay]['date']).snapshots(),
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
              _adminHint(tr('בחר יום למעלה. ירוק = פנוי, כתום = מוזמן. אפשר לסגור שעה (למשל לתיקון המגרש) וללחוץ על הזמנה כדי לראות פרטים או לבטל.',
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
                  onTap: () => navigateTo(context, TrainingGroupsAdminScreen(stadiumId: widget.stadiumId, stadiumName: widget.stadiumName)),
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
              _secTitle(simple ? '${tr('השעות של', 'TIMES ON')} ${_days[_selDay]['name']} ${_days[_selDay]['date']}' : '${tr('לוח זמנים', 'SCHEDULE')} — ${_days[_selDay]['date']}'), const Spacer(),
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
              final label = _slotLabel(slot);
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
                  else if (schoolName != null) Flexible(child: _badge('🎓 $schoolName', Colors.blue))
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
                        final match = bookedDocs.where((d) => d.data()['time'] == label);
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
              child: Row(children: [const Icon(Icons.info_outline, color: Colors.blue, size: 14), const SizedBox(width: 8), Expanded(child: Text('✏️ ${tr('ערוך','Edit')}  🚫 ${tr('חסום/בטל','Block')}  ℹ️ ${tr('לחץ לפרטים + ביטול','Tap for details + cancel')}', style: const TextStyle(color: Colors.blue, fontSize: 11)))])),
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

// ==================== CONTACT & SHARE HELPERS ====================
/// Israeli numbers (05x…) become 9725x… for WhatsApp links.
String waPhone(String phone) {
  final p = phone.replaceAll(RegExp(r'[^0-9+]'), '');
  if (p.startsWith('+')) return p.substring(1);
  if (p.startsWith('0')) return '972${p.substring(1)}';
  return p;
}

/// Opens a phone call, WhatsApp chat or web page outside the app.
Future<void> openExternalLink(BuildContext context, Uri uri) async {
  var ok = false;
  try {
    ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {}
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr('לא הצלחנו לפתוח', "Couldn't open it")),
      backgroundColor: colorError,
    ));
  }
}

/// WhatsApp with [text] ready to send, to [phone] or to a chat the user picks.
Future<void> sendWhatsApp(BuildContext context, String text, {String? phone}) => openExternalLink(
      context,
      Uri.parse('https://wa.me/${phone == null ? '' : waPhone(phone)}?text=${Uri.encodeComponent(text)}'),
    );

/// Bookings store their date as "day/month".
String dateKeyOf(DateTime d) => '${d.day}/${d.month}';

/// A booking's price field is text such as "₪300"; this is the number in it.
int bookingAmount(Map<String, dynamic> b) =>
    int.tryParse((b['price']?.toString() ?? '0').split('/').first.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;

/// Start of a booking ("d/m" + "HH:MM - HH:MM"), or null if it can't be read.
DateTime? bookingStart(Map<String, dynamic> b) {
  try {
    final d = (b['date'] as String).split('/');
    final t = (b['time'] as String).split('-').first.trim().split(':');
    final now = DateTime.now();
    var start = DateTime(now.year, int.parse(d[1]), int.parse(d[0]), int.parse(t[0]), int.parse(t[1]));
    // "2/1" seen in late December means next year.
    if (start.isBefore(now.subtract(const Duration(days: 180)))) {
      start = DateTime(now.year + 1, start.month, start.day, start.hour, start.minute);
    }
    return start;
  } catch (_) {
    return null;
  }
}

/// The parents' sign-up link for a venue's school. Always the website, so it
/// opens on any phone without the app installed.
String schoolSignupLink(String venueId) {
  final origin = kIsWeb ? Uri.base.origin : 'https://stadium-d5b5f.web.app';
  return '$origin/?${Uri(queryParameters: {'school': venueId}).query}';
}

/// 06:00 … 23:30, then 00:00 for closing at midnight.
final List<String> kCourtTimes = [
  for (var m = 6 * 60; m < 24 * 60; m += 30)
    '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}',
  '00:00',
];

String slotLengthLabel(int m) =>
    m == 60 ? tr('שעה', '1 hour') : m == 90 ? tr('שעה וחצי', '1.5 hours') : m == 120 ? tr('שעתיים', '2 hours') : tr('$m דקות', '$m min');

Widget choiceLabel(String text) => Padding(
  padding: const EdgeInsets.only(bottom: 6),
  child: Text(text, style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w800)),
);

/// Big tap targets in one row; the chosen one is filled green.
Widget choiceRow<T>(List<(T, String)> options, T selected, ValueChanged<T> onPick) {
  return Row(children: [
    for (var i = 0; i < options.length; i++) ...[
      if (i > 0) const SizedBox(width: spaceSm),
      Expanded(child: Semantics(
        identifier: 'choice_${options[i].$1}',
        button: true,
        selected: options[i].$1 == selected,
        child: InkWell(
          borderRadius: BorderRadius.circular(radiusMd),
          onTap: () => onPick(options[i].$1),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            height: 50,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: options[i].$1 == selected ? accentGreen.withValues(alpha: 0.18) : cardColor,
              borderRadius: BorderRadius.circular(radiusMd),
              border: Border.all(
                color: options[i].$1 == selected ? accentGreen : borderColor,
                width: options[i].$1 == selected ? 2 : 1,
              ),
            ),
            child: Text(options[i].$2,
              style: TextStyle(
                color: options[i].$1 == selected ? accentGreen : textPrimary,
                fontSize: 14, fontWeight: FontWeight.w800)),
          ),
        ),
      )),
    ],
  ]);
}


Widget _adminActionButton(String id, IconData icon, String label, Color color, VoidCallback onTap) => Semantics(
      identifier: id,
      button: true,
      container: true,
      child: OutlinedButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 18, color: color),
        label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(color: color, fontSize: 13, fontWeight: FontWeight.w800)),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
          side: BorderSide(color: color.withValues(alpha: 0.45)),
          backgroundColor: color.withValues(alpha: 0.06),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
        ),
      ),
    );

Widget _adminStatTile(String value, String label, IconData icon, Color color) => Container(
      padding: const EdgeInsets.all(spaceMd),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(radiusLg),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(children: [
        Icon(icon, color: color, size: 28),
        const SizedBox(width: spaceSm),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(value, style: TextStyle(color: textPrimary, fontSize: 22, fontWeight: FontWeight.w900)),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w600)),
          ]),
        ),
      ]),
    );

/// A short line under a tab's title that says, in plain words, what it is for.
Widget _adminHint(String text) => Container(
      padding: const EdgeInsets.all(spaceSm),
      decoration: BoxDecoration(
        color: colorInfo.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(radiusMd),
        border: Border.all(color: colorInfo.withValues(alpha: 0.25)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.lightbulb_outline, color: colorInfo, size: 18),
        const SizedBox(width: spaceXs),
        Expanded(child: Text(text, style: TextStyle(color: textPrimary, fontSize: 13, height: 1.4))),
      ]),
    );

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
      if (mounted) _snack(tr('✉️ נשלח שוב. בדוק גם בספאם', '✉️ Sent again. Check spam too'), accentGreen);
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

// ==================== COURT PHOTOS, LOCATION, AMENITIES ====================

/// What a court can have; the court admin ticks them in court settings.
const Map<String, (String, String, IconData)> kAmenities = {
  'parking':   ('חניה חינם', 'Free parking', Icons.local_parking_rounded),
  'lockers':   ('חדרי הלבשה', 'Changing rooms', Icons.checkroom_rounded),
  'showers':   ('מקלחות', 'Showers', Icons.shower_rounded),
  'lights':    ('תאורת לילה', 'Floodlights', Icons.light_mode_rounded),
  'turf':      ('דשא סינטטי', 'Artificial turf', Icons.grass_rounded),
  'indoor':    ('מקורה', 'Indoor', Icons.roofing_rounded),
  'equipment': ('ציוד להשאלה', 'Gear to borrow', Icons.sports_soccer_rounded),
  'kiosk':     ('שתייה וקיוסק', 'Drinks & kiosk', Icons.local_cafe_rounded),
};

List<String> courtAmenities(Map<String, dynamic>? c) =>
    ((c?['amenities'] as List?) ?? const []).cast<String>().where(kAmenities.containsKey).toList();

String courtAddress(Map<String, dynamic>? c) => ((c?['address'] as String?) ?? '').trim();
String courtMapsLink(Map<String, dynamic>? c) => ((c?['mapsLink'] as String?) ?? '').trim();
bool courtHasLocation(Map<String, dynamic>? c) => courtAddress(c).isNotEmpty || courtMapsLink(c).isNotEmpty;

Uri _fullUrl(String link) => Uri.parse(link.startsWith('http') ? link : 'https://$link');

/// Waze: the admin's Waze link if they pasted one, else a search for the address.
Uri wazeUri(Map<String, dynamic> c) {
  final link = courtMapsLink(c);
  if (link.contains('waze')) return _fullUrl(link);
  final q = courtAddress(c).isNotEmpty ? courtAddress(c) : (c['name'] as String? ?? '');
  return Uri.parse('https://waze.com/ul?q=${Uri.encodeComponent(q)}&navigate=yes');
}

/// Google Maps: the admin's Maps link if they pasted one, else a search.
Uri googleMapsUri(Map<String, dynamic> c) {
  final link = courtMapsLink(c);
  if (link.isNotEmpty && !link.contains('waze')) return _fullUrl(link);
  final q = courtAddress(c).isNotEmpty ? courtAddress(c) : (c['name'] as String? ?? '');
  return Uri.parse('https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(q)}');
}

/// "Navigate with Waze / Google Maps", shown when the court has a location.
Widget navigateButtons(BuildContext context, Map<String, dynamic> court) {
  if (!courtHasLocation(court)) return const SizedBox.shrink();
  Widget btn(String id, String label, Color color, Uri uri) => Expanded(child: Semantics(
    identifier: id,
    button: true,
    container: true,
    child: OutlinedButton.icon(
      onPressed: () => openExternalLink(context, uri),
      icon: Icon(Icons.navigation_rounded, size: 18, color: color),
      label: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w800)),
      style: OutlinedButton.styleFrom(
        side: BorderSide(color: color.withValues(alpha: 0.5)),
        padding: const EdgeInsets.symmetric(vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
      ),
    ),
  ));
  return Row(children: [
    btn('navigate_waze', tr('נווט ב-Waze', 'Waze'), const Color(0xFF1F9BD7), wazeUri(court)),
    const SizedBox(width: spaceSm),
    btn('navigate_maps', tr('Google Maps', 'Google Maps'), const Color(0xFF34A853), googleMapsUri(court)),
  ]);
}

/// Amenity chips ("Free parking", "Showers", ...).
Widget amenityChips(List<String> keys) => Wrap(spacing: 6, runSpacing: 6, children: [
  for (final k in keys)
    Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: accentGreen.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accentGreen.withValues(alpha: 0.55)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(kAmenities[k]!.$3, size: 14, color: accentGreen),
        const SizedBox(width: 4),
        Text(tr(kAmenities[k]!.$1, kAmenities[k]!.$2),
          style: TextStyle(color: accentGreen, fontSize: 12, fontWeight: FontWeight.w700)),
      ]),
    ),
]);

// ---- photos ----
// Court photos are files in Firebase Storage (courts/{courtId}/...jpg);
// court_photos/{courtId} {urls, thumbUrls} lists them and the court keeps its
// first thumbnail as `thumbUrl` for the Home cards.
// Before Storage they were base64 JPEG in Firestore ({photos, thumbs} and
// `thumb`); the server's migrateCourtPhotos moves those over, and until then
// a "photo" here is either a URL or base64, and courtPhoto() shows both.
const int kMaxCourtPhotos = 6;
const String kPhotoBucket = 'gs://stadium-d5b5f.firebasestorage.app';

/// Shows a court photo: a Storage URL, or (older) base64 JPEG.
Widget courtPhoto(String src, {BoxFit fit = BoxFit.cover}) {
  if (src.startsWith('http')) {
    return Image.network(src, fit: fit, gaplessPlayback: true, filterQuality: FilterQuality.medium,
      // On the web, fall back to a plain <img> if the browser blocks reading it.
      webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
      errorBuilder: (_, __, ___) => Container(color: cardColor));
  }
  final bytes = photoBytes(src);
  if (bytes == null || bytes.isEmpty) return Container(color: cardColor);
  return Image.memory(bytes, fit: fit, gaplessPlayback: true, filterQuality: FilterQuality.medium);
}

/// The court's photos from its court_photos doc (new URLs, else old base64).
(List<String>, List<String>) courtPhotoLists(Map<String, dynamic>? d) {
  List<String> list(String a, String b) =>
      ((d?[a] as List?) ?? (d?[b] as List?) ?? const []).cast<String>();
  return (list('urls', 'photos'), list('thumbUrls', 'thumbs'));
}

/// A court's Home-card thumbnail (URL, else old base64).
String? courtThumb(Map<String, dynamic> court) {
  final url = (court['thumbUrl'] as String?) ?? '';
  if (url.isNotEmpty) return url;
  final b64 = (court['thumb'] as String?) ?? '';
  return b64.isEmpty ? null : b64;
}

final Map<String, Uint8List> _b64Cache = {};

/// Bytes of a base64 image, decoded once.
Uint8List? photoBytes(String? b64) {
  if (b64 == null || b64.isEmpty) return null;
  final key = '${b64.length}:${b64.hashCode}';
  return _b64Cache[key] ??= (() {
    try { return base64Decode(b64); } catch (_) { return Uint8List(0); }
  })();
}

/// The first photo thumbnail of any court of a venue, for its Home card.
String? venueThumb(Map<String, dynamic> venue) {
  final ids = (venue['stadiumIds'] as List? ?? const []).cast<String>();
  for (final s in allStadiums) {
    if (ids.contains(s['id']) && courtThumb(s) != null) return courtThumb(s);
  }
  return null;
}

/// Picks a photo, shrinks it (photo + thumbnail JPEG) and uploads both to
/// Storage under courts/{courtId}/. Returns their download URLs.
Future<(String, String)?> pickCourtPhoto(String courtId) async {
  final picked = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 2560, imageQuality: 92);
  if (picked == null) return null;
  final raw = await picked.readAsBytes();
  final decoded = img.decodeImage(raw);
  if (decoded == null) throw Exception(tr('לא הצלחנו לקרוא את התמונה', "Couldn't read that image"));
  Uint8List shrink(int maxWidth, int quality) {
    final resized = decoded.width > maxWidth ? img.copyResize(decoded, width: maxWidth) : decoded;
    return Uint8List.fromList(img.encodeJpg(resized, quality: quality));
  }
  final name = DateTime.now().millisecondsSinceEpoch;
  final dir = FirebaseStorage.instanceFor(bucket: kPhotoBucket).ref('courts/$courtId');
  final meta = SettableMetadata(contentType: 'image/jpeg', cacheControl: 'public, max-age=31536000');
  Future<String> upload(String file, Uint8List bytes) async {
    final ref = dir.child(file);
    await ref.putData(bytes, meta).timeout(const Duration(seconds: 60));
    return ref.getDownloadURL();
  }
  // Sharp enough for the full-width photo on a computer screen.
  final full = await upload('$name.jpg', shrink(2048, 82));
  final thumb = await upload('${name}_t.jpg', shrink(640, 70));
  return (full, thumb);
}

/// Deletes photo files from Storage (old base64 entries have none).
Future<void> deleteCourtPhotoFiles(Iterable<String> srcs) async {
  for (final src in srcs) {
    if (!src.startsWith('http')) continue;
    try { await FirebaseStorage.instance.refFromURL(src).delete(); } catch (_) {/* already gone */}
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
        'price': _priceForSlot(pricePerHour, _slotMinutes),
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
            Text(tr('מחיר להזמנה של ${slotLengthLabel(_slotMinutes)}: ₪${_priceForSlot(price, _slotMinutes)}',
                    'Price for ${slotLengthLabel(_slotMinutes)}: ₪${_priceForSlot(price, _slotMinutes)}'),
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
          _adminHint(tr('שינוי אורך ההזמנה או השעות לא משנה הזמנות שכבר נקבעו.', "Changing the length or hours doesn't change existing bookings.")),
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
    final hasSchool = venue?['hasTraining'] == true;
    if (_tab == 'school' && venue == null) _tab = 'today';

    final Widget body;
    switch (_tab) {
      case 'schedule':
        body = AdminStadiumTab(key: ValueKey('sched_$id'), stadiumName: name, stadiumId: id, price: price, limitedTools: true, mode: AdminTabMode.schedule);
        break;
      case 'requests':
        body = FixedRequestsAdminView(key: ValueKey('req_$id'), court: court);
        break;
      case 'school':
        void refresh() { if (mounted) setState(() {}); }
        body = hasSchool
            ? SchoolAdminView(key: ValueKey('school_$id'), court: court, venue: venue!, onChanged: refresh)
            : SchoolOffView(key: ValueKey('school_off_$id'), venue: venue!, onChanged: refresh);
        break;
      case 'reports':
        body = AdminStadiumTab(key: ValueKey('rep_$id'), stadiumName: name, stadiumId: id, price: price, limitedTools: true, mode: AdminTabMode.reports);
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
            if (venue != null) _navItem('school', Icons.school_rounded, tr('בית ספר', 'School')),
            _navItem('reports', Icons.bar_chart_rounded, tr('דוחות', 'Reports')),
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
                Expanded(child: _adminActionButton('admin_call_${d.id}', Icons.call, tr('התקשר', 'Call'), accentGreen,
                  () => openExternalLink(context, Uri(scheme: 'tel', path: phone)))),
                const SizedBox(width: spaceXs),
                Expanded(child: _adminActionButton('admin_whatsapp_${d.id}', Icons.chat, 'WhatsApp', const Color(0xFF25D366),
                  () => sendWhatsApp(context,
                    tr('שלום $userName, לגבי ההזמנה שלך ב-${b['date']} בשעה ${b['time']} ב-${b['stadiumName']}',
                       'Hi $userName, about your booking on ${b['date']} at ${b['time']} at ${b['stadiumName']}'),
                    phone: phone))),
                const SizedBox(width: spaceXs),
              ],
              Expanded(child: _adminActionButton('admin_details_${d.id}', Icons.info_outline, tr('פרטים', 'Details'), textSecondary,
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
      stream: FirebaseFirestore.instance.collection('bookings').where('stadiumName', isEqualTo: name).snapshots(),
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
            Expanded(child: _adminStatTile('${todayList.length}', tr('הזמנות היום', 'Bookings today'), Icons.event_available, accentGreen)),
            const SizedBox(width: spaceSm),
            Expanded(child: _adminStatTile('₪$todayIncome', tr('הכנסה היום', 'Income today'), Icons.payments_outlined, colorInfo)),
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
                    : _range == 'unpaid' ? tr('אין חובות, הכל שולם 👍', 'Nothing owed 👍')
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
              ? tr('השעה הקבועה שלך אושרה ✅', 'Your fixed slot was approved ✅')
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
      _adminHint(tr('שחקנים יכולים לבקש את אותה שעה כל שבוע. כשאתה מאשר, השעה נשמרת להם קבוע ואף אחד אחר לא יכול להזמין אותה.',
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
                      Expanded(child: _adminActionButton('fixed_approve_${d.id}', Icons.check_circle_outline, tr('אשר', 'Approve'), accentGreen,
                        () => _decide(context, d, true))),
                      const SizedBox(width: spaceXs),
                      Expanded(child: _adminActionButton('fixed_decline_${d.id}', Icons.cancel_outlined, tr('דחה', 'Decline'), colorError,
                        () => _decide(context, d, false))),
                      if (((d.data()['phone'] as String?) ?? '').isNotEmpty) ...[
                        const SizedBox(width: spaceXs),
                        Expanded(child: _adminActionButton('fixed_call_${d.id}', Icons.call, tr('התקשר', 'Call'), textSecondary,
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
            Expanded(child: _adminActionButton('school_link_copy', Icons.link, tr('העתק קישור', 'Copy link'), colorInfo, () async {
              await Clipboard.setData(ClipboardData(text: link));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('הקישור הועתק 📋', 'Link copied 📋')), backgroundColor: accentGreen));
              }
            })),
            const SizedBox(width: spaceXs),
            Expanded(child: _adminActionButton('school_link_share', Icons.share_outlined, tr('שתף', 'Share'), colorInfo, () async {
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

// ==================== OWNER: COURTS & ADMINS ====================
String? _validateAdminEmail(String? v) {
  final email = (v ?? '').trim();
  if (email.isEmpty) return tr('חובה להזין מייל אדמין', 'Admin email is required');
  if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
    return tr('כתובת מייל לא תקינה', 'Invalid email address');
  }
  return null;
}

/// True when a booking date ("d/m", no year in the data) is today or later.
bool _bookingDateIsUpcoming(String? date, DateTime now) {
  final parts = (date ?? '').split('/');
  if (parts.length != 2) return false;
  final day = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  if (day == null || month == null) return false;
  final today = DateTime(now.year, now.month, now.day);
  var d = DateTime(now.year, month, day);
  // Bookings open at most 14 days ahead, so a date far behind is next year's.
  if (d.isBefore(today.subtract(const Duration(days: 180)))) d = DateTime(now.year + 1, month, day);
  return !d.isBefore(today);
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
        validator: _validateAdminEmail,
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
      final upcoming = snap.docs.where((d) => _bookingDateIsUpcoming(d.data()['date'] as String?, now)).length;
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
                courtIsReady(court) ? tr('מחיר נקבע ✓', 'Price set ✓') : tr('⚠️ המנהל עוד לא קבע מחיר', '⚠️ No price yet'),
                courtIsReady(court) ? accentGreen : colorWarning,
              ),
              if (_monthCount != null)
                _statusChip(monthBookingsLabel(_monthCount![court['name']] ?? 0), colorInfo),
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
            _secTitle(tr('מגרשים שהוסרו', 'REMOVED COURTS')),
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
              (kSportFootball, '⚽ ${sportLabel(kSportFootball)}'),
              (kSportPadel, '🎾 ${sportLabel(kSportPadel)}'),
              (kSportTennis, '🎾 ${sportLabel(kSportTennis)}'),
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
            validator: _validateAdminEmail,
          ),
          const SizedBox(height: 6),
          Text(
            tr('מנהל המגרש נכנס עם המייל הזה וקובע בעצמו מחיר, שעות פתיחה ואורך הזמנה. עד אז השחקנים לא רואים את המגרש.',
               'The court admin signs in with this email and sets the price, hours and booking length. Players see the court only after that.'),
            style: TextStyle(color: textSecondary, fontSize: 12),
          ),
          if (_error.isNotEmpty) ...[
            const SizedBox(height: spaceSm),
            Semantics(identifier: 'add_court_error', container: true, child: _errBox(_error)),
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

// ==================== VENUE SELECTION ====================
class VenueSelectionScreen extends StatefulWidget {
  const VenueSelectionScreen({super.key});

  @override
  State<VenueSelectionScreen> createState() => _VenueSelectionScreenState();
}

class _VenueSelectionScreenState extends State<VenueSelectionScreen> with WidgetsBindingObserver {
  /// Selected sport filter (null = all). Chips only render when the visible
  /// venues span more than one sport, so football-only sites look unchanged.
  String? _sportFilter;
  /// Selected city filter key (null = all). Same rule: chips only render
  /// when venues are in more than one city.
  String? _cityFilter;

  @override
  void initState() {
    super.initState();
    // Courts the owner added or removed show up without a new release.
    loadCatalog().then((_) { if (mounted) setState(() {}); _pickStartCity(); });
    WidgetsBinding.instance.addObserver(this);
    _checkVerified();
  }

  /// Opens on the city chosen last time, else the city in the profile, as
  /// long as there are courts there. "All cities" is one tap away.
  Future<void> _pickStartCity() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cities = {for (final v in venues.where(venueIsReady)) venueCityKey(v)};
      if (prefs.containsKey('homeCity')) {
        final saved = prefs.getString('homeCity') ?? '';
        if (mounted) setState(() => _cityFilter = cities.contains(saved) ? saved : null);
        return;
      }
      final user = FirebaseAuth.instance.currentUser;
      if (user == null || user.isAnonymous) return;
      final doc = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
      final mine = ((doc.data()?['city'] as String?) ?? '').trim();
      if (mine.isEmpty) return;
      for (final v in venues.where(venueIsReady)) {
        if (v['region'] == mine || v['regionEn'] == mine) {
          if (mounted) setState(() => _cityFilter = venueCityKey(v));
          return;
        }
      }
    } catch (_) {/* stay on all cities */}
  }

  void _setCity(String? c) {
    setState(() => _cityFilter = c);
    SharedPreferences.getInstance().then((p) => p.setString('homeCity', c ?? '')).catchError((_) => false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // The verification link usually opens elsewhere (mail app, another tab), so
  // check again whenever the user comes back to the app.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkVerified();
  }

  Future<void> _checkVerified({bool fromButton = false}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.isAnonymous || user.emailVerified) return;
    bool verified;
    try {
      verified = await _refreshVerified(user);
    } catch (_) {
      if (fromButton && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('לא הצלחנו לבדוק, נסה שוב', "Couldn't check, please try again")),
          backgroundColor: colorError,
        ));
      }
      return;
    }
    if (!mounted) return;
    if (!verified) {
      if (fromButton) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('עדיין לא אומת. פתח את הקישור שקיבלת במייל', 'Not verified yet. Open the link in the email')),
          backgroundColor: colorWarning,
        ));
      }
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr('האימייל אומת ✓', 'Email verified ✓')),
      backgroundColor: accentGreen,
      duration: const Duration(seconds: 2),
    ));
    // The owner and court admins get their screens as soon as they verify.
    final fresh = FirebaseAuth.instance.currentUser;
    final Widget home = fresh == null ? widget : await homeScreenForUser(fresh);
    if (!mounted) return;
    if (home is PlayerShell) {
      setState(() {});
    } else {
      Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => home), (route) => false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final readyVenues = venues.where(venueIsReady).toList();
    final allSports = <String>{for (final v in readyVenues) ...sportsOfVenue(v)};
    final showSportFilter = allSports.length > 1;
    final allCities = <String>[];
    for (final v in readyVenues) {
      final c = venueCityKey(v);
      if (!allCities.contains(c)) allCities.add(c);
    }
    final showCityFilter = allCities.length > 1;
    final shownVenues = readyVenues.where((v) {
      if (showSportFilter && _sportFilter != null && !sportsOfVenue(v).contains(_sportFilter)) return false;
      if (showCityFilter && _cityFilter != null && venueCityKey(v) != _cityFilter) return false;
      return true;
    }).toList();
    final width = MediaQuery.of(context).size.width;
    final isMobile = width < 700;
    final isNarrow = width < 360;
    final isTablet = width >= 700 && width < 1100;
    final crossAxisCount = isMobile ? 1 : (isTablet ? 2 : 3);

    // First name only — keeps the greeting tight in the hero header.
    // Falls back to email-prefix or just "Welcome" if neither is set.
    final user = FirebaseAuth.instance.currentUser;
    final fullName = (user?.displayName ?? '').trim();
    final firstName = fullName.isNotEmpty
        ? fullName.split(RegExp(r'\s+')).first
        : (user?.email?.split('@').first ?? '');
    final greeting = firstName.isNotEmpty
        ? tr('ברוך הבא, $firstName! 👋', 'Welcome, $firstName! 👋')
        : tr('ברוך הבא! 👋', 'Welcome! 👋');

    return Scaffold(
      backgroundColor: bgColor,
      body: SafeArea(
        child: Column(
          children: [
            // ============== HEADER ==============
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: isMobile ? spaceMd : spaceXl,
                vertical: spaceMd,
              ),
              decoration: BoxDecoration(
                color: bgColor,
                border: Border(bottom: BorderSide(color: borderColor)),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1400),
                  child: Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            const AppLogo(size: 40, radius: 11),
                            const SizedBox(width: spaceSm),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // Tagged 'home_screen' — this title is
                                  // always rendered (unlike the greeting
                                  // below, which depends on venues/name)
                                  // so automated tests can use it as proof
                                  // login succeeded and this screen was
                                  // reached. No visual change: same Text,
                                  // just wrapped.
                                  Semantics(
                                    identifier: 'home_screen',
                                    container: true,
                                    child: Text(
                                      'STADIUM',
                                      style: TextStyle(
                                        color: textPrimary,
                                        fontSize: isNarrow ? 14 : 22,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: isNarrow ? 1 : 2,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (!isMobile)
                                    Text(
                                      tr('הזמנת מגרשים בקלות', 'Book courts easily'),
                                      style: TextStyle(
                                        color: textSecondary,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: spaceSm),
                      StreamBuilder<QuerySnapshot>(
                        stream: FirebaseAuth.instance.currentUser != null
                            ? FirebaseFirestore.instance
                                .collection('notifications')
                                .where('userId', isEqualTo: FirebaseAuth.instance.currentUser!.uid)
                                .where('read', isEqualTo: false)
                                .snapshots()
                            : null,
                        builder: (ctx, snap) {
                          final unreadCount = snap.data?.docs.length ?? 0;
                          return _topIconButton(
                            icon: Icons.notifications_outlined,
                            onTap: () async {
                              if (!await requireAccount(context) || !context.mounted) return;
                              navigateTo(context, const NotificationsScreen(),);
                            },
                            badge: unreadCount > 0 ? '$unreadCount' : null,
                          );
                        },
                      ),
                      const SizedBox(width: spaceSm),
                      _menuButton(context),
                    ],
                  ),
                ),
              ),
            ),

            // ============== BODY ==============
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: isMobile ? spaceMd : spaceXl,
                  vertical: spaceMd,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1400),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          greeting,
                          style: TextStyle(color: textPrimary, fontSize: isMobile ? 18 : 22, fontWeight: FontWeight.w900),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          tr('בחר מקום, בחר שעה, והזמן חברים', 'Pick a place, pick a time, invite friends'),
                          style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w500),
                        ),

                        if (!seenWelcome) ...[
                          const SizedBox(height: spaceMd),
                          _welcomeCard(),
                        ],

                        const NextGameCard(),

                        if (!isGuestUser) const PushPromptBanner(),

                        if (isGuestUser) ...[
                          const SizedBox(height: spaceMd),
                          Semantics(
                            identifier: 'guest_banner',
                            container: true,
                            child: Container(
                              padding: const EdgeInsets.all(spaceSm),
                              decoration: BoxDecoration(
                                color: accentGreen.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(radiusLg),
                                border: Border.all(color: accentGreen.withValues(alpha: 0.3)),
                              ),
                              child: Row(children: [
                                Icon(Icons.visibility_outlined, color: accentGreen, size: 20),
                                const SizedBox(width: spaceSm),
                                Expanded(
                                  child: Text(tr('אתה גולש כאורח. כדי להזמין צריך להתחבר.', "You're browsing as a guest. Sign in to book."),
                                    style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w700)),
                                ),
                                TextButton(
                                  onPressed: () => navigateTo(context, const LoginScreen()),
                                  style: TextButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor,
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8)),
                                  child: Text(tr('כניסה', 'Sign in'), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13)),
                                ),
                              ]),
                            ),
                          ),
                        ],

                        Builder(builder: (ctx) {
                          final user = FirebaseAuth.instance.currentUser;
                          if (user == null || user.isAnonymous || user.emailVerified) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.only(top: spaceMd),
                            child: Container(
                              padding: const EdgeInsets.all(spaceMd),
                              decoration: BoxDecoration(
                                color: colorWarning.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(radiusLg),
                                border: Border.all(color: colorWarning.withValues(alpha: 0.3)),
                              ),
                              child: Row(children: [
                                Container(
                                  width: 40, height: 40,
                                  decoration: BoxDecoration(
                                    color: colorWarning.withValues(alpha: 0.2),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(Icons.mark_email_unread_rounded, color: colorWarning, size: 20),
                                ),
                                const SizedBox(width: spaceSm),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        tr('אימייל לא אומת', 'Email not verified'),
                                        style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w800),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        tr('בדוק את תיבת הדואר ואת הספאם 📬', 'Check inbox and SPAM folder 📬'),
                                        style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w500),
                                      ),
                                    ],
                                  ),
                                ),
                                Semantics(
                                  identifier: 'verify_check',
                                  button: true,
                                  container: true,
                                  child: TextButton(
                                    onPressed: () => _checkVerified(fromButton: true),
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                      backgroundColor: accentGreen.withValues(alpha: 0.15),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusSm)),
                                    ),
                                    child: Text(
                                      tr('אימתתי', "I've verified"),
                                      style: TextStyle(color: accentGreen, fontSize: 11, fontWeight: FontWeight.w800),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                TextButton(
                                  onPressed: () async {
                                    try {
                                      await user.sendEmailVerification();
                                      if (ctx.mounted) {
                                        ScaffoldMessenger.of(ctx).showSnackBar(
                                          SnackBar(
                                            content: Text(tr('✉️ נשלח שוב', '✉️ Resent')),
                                            backgroundColor: accentGreen,
                                          ),
                                        );
                                      }
                                    } catch (_) {}
                                  },
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                    backgroundColor: colorWarning.withValues(alpha: 0.15),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusSm)),
                                  ),
                                  child: Text(
                                    tr('שלח שוב', 'Resend'),
                                    style: TextStyle(color: colorWarning, fontSize: 11, fontWeight: FontWeight.w800),
                                  ),
                                ),
                              ]),
                            ),
                          );
                        }),

                        const SizedBox(height: spaceLg),

                        if (allSports.isNotEmpty) ...[
                          appSectionTitle(tr('בחר ספורט', 'CHOOSE YOUR SPORT')),
                          const SizedBox(height: spaceXs),
                          _SportCards(
                            sports: const [kSportFootball, kSportPadel, kSportTennis],
                            available: allSports,
                            selected: showSportFilter ? _sportFilter : null,
                            onSelected: (s) => setState(() {
                              _sportFilter = _sportFilter == s ? null : s;
                              // e.g. tennis while on Nazareth with no tennis there:
                              // show every city instead of an empty page.
                              final sport = _sportFilter, city = _cityFilter;
                              if (sport != null && city != null &&
                                  !readyVenues.any((v) => venueCityKey(v) == city && sportsOfVenue(v).contains(sport))) {
                                _cityFilter = null;
                              }
                            }),
                          ),
                          const SizedBox(height: spaceLg),
                        ],
                        appSectionTitle(_cityFilter != null
                            ? tr('מגרשים ב${cityLabel(_cityFilter!)}', 'COURTS IN ${cityLabel(_cityFilter!).toUpperCase()}')
                            : tr('מגרשים קרובים אליך', 'GROUNDS NEAR YOU')),

                        if (showCityFilter)
                          _CityFilterChips(
                            cities: allCities,
                            selected: _cityFilter,
                            onSelected: _setCity,
                          ),

                        if (readyVenues.isEmpty)
                          Semantics(
                            identifier: 'venues_empty',
                            container: true,
                            child: appEmptyState(
                              icon: Icons.stadium_outlined,
                              title: tr('עוד אין מגרשים', 'No courts yet'),
                              subtitle: tr('מגרשים חדשים יופיעו כאן בקרוב', 'New courts will show up here soon'),
                            ),
                          ),

                        if (shownVenues.isEmpty && (showSportFilter || showCityFilter))
                          Semantics(
                            identifier: 'venue_filter_empty',
                            container: true,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: spaceLg),
                              child: Text(
                                tr('אין מקומות שמתאימים לסינון', 'No places match these filters'),
                                textAlign: TextAlign.center,
                                style: TextStyle(color: textSecondary, fontSize: 14, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),

                        const SizedBox(height: spaceXs),

                        LayoutBuilder(builder: (ctx, box) {
                          final w = (box.maxWidth - spaceSm * (crossAxisCount - 1)) / crossAxisCount;
                          return Wrap(spacing: spaceSm, runSpacing: spaceSm, children: [
                            for (final v in shownVenues)
                              SizedBox(
                                width: w,
                                child: _VenueCard(
                                  venue: v,
                                  identifier: 'venue_card_${v['id']}',
                                  onTap: () => openVenueBooking(context, v),
                                ),
                              ),
                          ]);
                        }),
                        const SizedBox(height: spaceLg),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          ],
        ),
      ),
    );
  }

  Widget _welcomeCard() {
    Widget step(int n, IconData icon, String text) => Expanded(
      child: Column(children: [
        Container(
          width: 40, height: 40,
          decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.15), shape: BoxShape.circle),
          child: Icon(icon, color: accentGreen, size: 20),
        ),
        const SizedBox(height: 6),
        Text('$n. $text',
          textAlign: TextAlign.center,
          style: TextStyle(color: textPrimary, fontSize: 12, fontWeight: FontWeight.w700, height: 1.3)),
      ]),
    );
    return Semantics(
      identifier: 'welcome_card',
      container: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(spaceMd, spaceMd, spaceMd, spaceSm),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(radiusXl),
          border: Border.all(color: accentGreen.withValues(alpha: 0.35)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr('איך זה עובד?', 'How it works'), style: TextStyle(color: textPrimary, fontSize: 15, fontWeight: FontWeight.w900)),
          const SizedBox(height: spaceSm),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            step(1, Icons.place_rounded, tr('בוחרים מקום', 'Pick a place')),
            step(2, Icons.schedule_rounded, tr('בוחרים שעה ומזמינים', 'Pick a time and book')),
            step(3, Icons.send_rounded, tr('שולחים לחברים קישור להצטרפות', 'Send friends a join link')),
          ]),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Semantics(
              identifier: 'welcome_dismiss',
              button: true,
              container: true,
              child: TextButton(
                onPressed: () {
                  setState(() => seenWelcome = true);
                  SharedPreferences.getInstance().then((p) => p.setBool('seenWelcome', true)).catchError((_) => false);
                },
                child: Text(tr('הבנתי', 'Got it'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _topIconButton({required IconData icon, required VoidCallback onTap, String? badge}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 40, height: 40,
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: borderColor),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(icon, color: textPrimary, size: 18),
            if (badge != null)
              Positioned(
                bottom: 4, right: 4,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                    color: accentGreen,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    badge,
                    style: TextStyle(color: bgColor, fontSize: 7, fontWeight: FontWeight.w900),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _menuButton(BuildContext context) {
    return Container(
      width: 40, height: 40,
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
      ),
      child: PopupMenuButton<String>(
        tooltip: tr('תפריט', 'Menu'),
        icon: Icon(Icons.menu, color: textPrimary, size: 18),
        padding: EdgeInsets.zero,
        color: cardColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusLg),
          side: BorderSide(color: borderColor),
        ),
        offset: const Offset(0, 48),
        itemBuilder: (ctx) => [
          PopupMenuItem<String>(
            value: 'contact',
            child: _menuRow(Icons.contact_support_outlined, tr('צור קשר', 'Contact'), accentAmber),
          ),
          PopupMenuItem<String>(
            value: 'theme',
            child: _menuRow(isLightMode ? Icons.dark_mode_outlined : Icons.light_mode_outlined, isLightMode ? tr('מצב כהה', 'Dark mode') : tr('מצב בהיר', 'Light mode'), textPrimary),
          ),
          PopupMenuItem<String>(
            value: 'language',
            child: _menuRow(Icons.language, isHebrew ? 'English' : 'עברית', textPrimary),
          ),
          const PopupMenuDivider(),
          if (isGuestUser)
            PopupMenuItem<String>(
              value: 'login',
              child: _menuRow(Icons.login, tr('כניסה / הרשמה', 'Sign in / Register'), accentGreen),
            )
          else
            PopupMenuItem<String>(
              value: 'logout',
              child: _menuRow(Icons.logout, tr('יציאה', 'Sign Out'), Colors.red),
            ),
        ],
        onSelected: (value) async {
          switch (value) {
            case 'contact':
              navigateTo(context, const ContactScreen());
              break;
            case 'theme':
              toggleAppTheme();
              break;
            case 'language':
              toggleAppLanguage(context);
              break;
            case 'login':
              navigateTo(context, const LoginScreen());
              break;
            case 'logout':
              final ok = await showDialog<bool>(
                context: context,
                builder: (_) => AlertDialog(
                  backgroundColor: cardColor,
                  title: Text(
                    tr('יציאה?', 'Sign Out?'),
                    style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold),
                  ),
                  content: Text(
                    tr('האם אתה בטוח שברצונך לצאת?', 'Are you sure you want to sign out?'),
                    style: TextStyle(color: textSecondary),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary)),
                    ),
                    ElevatedButton(
                      onPressed: () => Navigator.pop(context, true),
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
                      child: Text(tr('יציאה', 'Sign Out'), style: const TextStyle(fontWeight: FontWeight.w900)),
                    ),
                  ],
                ),
              );
              if (ok == true && context.mounted) await _signOut(context);
              break;
          }
        },
      ),
    );
  }

  Widget _menuRow(IconData icon, String label, Color iconColor) {
    return Row(
      children: [
        Icon(icon, color: iconColor, size: 18),
        const SizedBox(width: spaceSm),
        Text(
          label,
          style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

// ====================================================
// VENUE CARD WIDGET
// ====================================================
/// Sport filter chips for the venue selection screen. Each chip carries a
/// Semantics identifier `sport_filter_{all|football|padel|tennis}` for E2E.
class _CityFilterChips extends StatelessWidget {
  final List<String> cities;
  final String? selected;
  final ValueChanged<String?> onSelected;
  const _CityFilterChips({required this.cities, required this.selected, required this.onSelected});

  Widget _chip(String id, String label, bool isSel, VoidCallback onTap) {
    return Semantics(
      identifier: 'city_filter_$id',
      container: true,
      button: true,
      selected: isSel,
      child: ChoiceChip(
        selected: isSel,
        onSelected: (_) => onTap(),
        avatar: Icon(Icons.location_on_outlined, size: 16, color: isSel ? bgColor : accentGreen),
        label: Text(label),
        showCheckmark: false,
        labelStyle: TextStyle(color: isSel ? bgColor : textPrimary, fontWeight: FontWeight.w700, fontSize: 13),
        selectedColor: accentGreen,
        backgroundColor: cardColor,
        side: BorderSide(color: isSel ? accentGreen : borderColor),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: spaceSm),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
        _chip('all', tr('כל הערים', 'All cities'), selected == null, () => onSelected(null)),
        for (final c in cities)
          _chip(c.toLowerCase().replaceAll(' ', '_'), cityLabel(c), selected == c, () => onSelected(c)),
        ].expand((w) => [w, const SizedBox(width: 8)]).toList()),
      ),
    );
  }
}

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
        final schools = venues.where((v) => v['hasTraining'] == true && open.contains(v['id'])).toList();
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

/// Home reminder: the player's next game, today or tomorrow.
/// "Starts in 2:14:05", ticking every second; days when it's further off,
/// "Playing now" during the game.
class GameCountdown extends StatefulWidget {
  final DateTime start;
  final int durationMinutes;
  final bool big;
  const GameCountdown({super.key, required this.start, this.durationMinutes = 60, this.big = false});
  @override State<GameCountdown> createState() => _GameCountdownState();
}

class _GameCountdownState extends State<GameCountdown> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) { if (mounted) setState(() {}); });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final left = widget.start.difference(now);
    final end = widget.start.add(Duration(minutes: widget.durationMinutes));
    String two(int n) => n.toString().padLeft(2, '0');
    final String text;
    final Color color;
    if (left.isNegative) {
      if (now.isBefore(end)) {
        text = tr('המשחק התחיל ⚽', 'Playing now ⚽');
        color = accentGreen;
      } else {
        return const SizedBox.shrink();
      }
    } else if (left.inHours >= 24) {
      // Calendar days: a game on Thursday seen on Monday is "in 3 days".
      final days = DateTime(widget.start.year, widget.start.month, widget.start.day)
          .difference(DateTime(now.year, now.month, now.day)).inDays;
      text = days == 1 ? tr('בעוד יום', 'In 1 day') : tr('בעוד $days ימים', 'In $days days');
      color = textSecondary;
    } else {
      // A left-to-right mark keeps "2:14:05" in order inside Hebrew text.
      final clock = '‎${left.inHours}:${two(left.inMinutes % 60)}:${two(left.inSeconds % 60)}';
      text = tr('מתחיל בעוד $clock', 'Starts in $clock');
      color = left.inMinutes < 60 ? colorWarning : accentGreen;
    }
    return Semantics(
      identifier: 'game_countdown',
      container: true,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: widget.big ? 12 : 8, vertical: widget.big ? 6 : 3),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.timer_outlined, size: widget.big ? 18 : 14, color: color),
          const SizedBox(width: 4),
          Text(text, style: TextStyle(color: color, fontSize: widget.big ? 16 : 12, fontWeight: FontWeight.w900,
            fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
      ),
    );
  }
}

class NextGameCard extends StatelessWidget {
  const NextGameCard({super.key});

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.isAnonymous) return const SizedBox.shrink();
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('bookings').where('userId', isEqualTo: user.uid).snapshots(),
      builder: (ctx, snap) {
        final now = DateTime.now();
        final until = DateTime(now.year, now.month, now.day + 2);
        Map<String, dynamic>? next;
        DateTime? nextStart;
        for (final d in snap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) {
          final s = bookingStart(d.data());
          if (s == null || s.isBefore(now) || !s.isBefore(until)) continue;
          if (nextStart == null || s.isBefore(nextStart)) {
            next = d.data();
            nextStart = s;
          }
        }
        if (next == null || nextStart == null) return const SizedBox.shrink();
        final isToday = nextStart.day == now.day && nextStart.month == now.month;
        final hhmm = '${nextStart.hour.toString().padLeft(2, '0')}:${nextStart.minute.toString().padLeft(2, '0')}';
        return Padding(
          padding: const EdgeInsets.only(top: spaceMd),
          child: Semantics(
            identifier: 'next_game_card',
            button: true,
            container: true,
            child: Material(
              color: accentGreen.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(radiusLg),
              child: InkWell(
                onTap: () => openPlayerTab(context, 1),
                borderRadius: BorderRadius.circular(radiusLg),
                child: Padding(
                  padding: const EdgeInsets.all(spaceSm),
                  child: Row(children: [
                    Icon(Icons.alarm, color: accentGreen, size: 28),
                    const SizedBox(width: spaceSm),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(isToday ? tr('יש לך משחק היום ב-$hhmm ⚽', 'You have a game today at $hhmm ⚽')
                                   : tr('יש לך משחק מחר ב-$hhmm ⚽', 'You have a game tomorrow at $hhmm ⚽'),
                        style: TextStyle(color: textPrimary, fontSize: 15, fontWeight: FontWeight.w900)),
                      const SizedBox(height: 2),
                      Text((next['stadiumName'] as String?) ?? '', style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      GameCountdown(start: nextStart, durationMinutes: (next['durationMinutes'] as int?) ?? 60, big: true),
                    ])),
                    Icon(isHebrew ? Icons.chevron_left : Icons.chevron_right, color: accentGreen),
                  ]),
                ),
              ),
            ),
          ),
        );
      },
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

/// "Choose your sport": the three sports side by side, sized to the space
/// they get; a sport without courts yet is dimmed as "soon". A tap filters.
class _SportCards extends StatelessWidget {
  final List<String> sports;
  final Set<String> available;
  final String? selected;
  final ValueChanged<String> onSelected;
  const _SportCards({required this.sports, required this.available, required this.selected, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth > 700;
      return SizedBox(
        height: wide ? 150 : 112,
        child: Row(children: [
          for (var i = 0; i < sports.length; i++) ...[
            if (i > 0) const SizedBox(width: spaceSm),
            Expanded(child: _card(sports[i], wide)),
          ],
        ]),
      );
    });
  }

  Widget _card(String sp, bool wide) {
    final sel = selected == sp;
    final open = available.contains(sp);
    return Semantics(
      identifier: 'sport_card_$sp',
      button: open,
      selected: sel,
      container: true,
      child: GestureDetector(
        onTap: open ? () => onSelected(sp) : null,
        child: Opacity(
          opacity: open ? 1 : 0.45,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(wide ? 26 : 20),
              border: Border.all(color: sel ? accentGreen : Colors.transparent, width: 2),
              gradient: LinearGradient(
                begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd,
                colors: coverGradient,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(children: [
              PositionedDirectional(end: -14, bottom: -18,
                child: Icon(sportIcon(sp), size: wide ? 140 : 90, color: Colors.white.withValues(alpha: 0.08))),
              Center(child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  FittedBox(fit: BoxFit.scaleDown, child: Text(sportLabel(sp).toUpperCase(),
                    style: TextStyle(color: Colors.white, fontSize: wide ? 44 : 26, fontWeight: FontWeight.w900,
                      fontFamily: kNumberFont, fontFamilyFallback: kNumberFontFallback, fontVariations: kNumberWeight, height: 1,
                      shadows: const [Shadow(blurRadius: 10, color: Colors.black45)]))),
                  if (!open) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.4), borderRadius: BorderRadius.circular(10)),
                      child: Text(tr('בקרוב', 'Soon'), style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ]),
              )),
              if (sel)
                PositionedDirectional(top: 8, start: 10, child: Icon(Icons.check_circle, color: accentGreen, size: 20)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _VenueCard extends StatelessWidget {
  final Map<String, dynamic> venue;
  final VoidCallback onTap;
  final String? identifier;

  const _VenueCard({required this.venue, required this.onTap, this.identifier});

  @override
  Widget build(BuildContext context) {
    final id = venue['id'] as String;
    final ids = (venue['stadiumIds'] as List? ?? const []).cast<String>();
    final name = isHebrew ? (venue['name'] as String? ?? '') : (venue['nameEn'] as String? ?? venue['name'] as String? ?? '');
    final city = cityLabel(venueCityKey(venue));
    final sports = sportsOfVenue(venue);
    final sport = venueSport(venue);
    final rates = <int>[
      for (final s in allStadiums)
        if (ids.contains(s['id']) && s['pricePerHour'] is num) (s['pricePerHour'] as num).round(),
    ];
    final lowest = rates.isEmpty ? null : rates.reduce((a, b) => a < b ? a : b);
    final photo = venueThumb(venue);
    final amen = <String>{
      for (final s in allStadiums) if (ids.contains(s['id'])) ...courtAmenities(s),
    }.take(3).toList();

    final picture = ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: SizedBox(height: 165, child: Stack(fit: StackFit.expand, children: [
        if (photo != null)
          courtPhoto(photo)
        else
          Container(
            decoration: BoxDecoration(gradient: LinearGradient(
              begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd, colors: coverGradient)),
            child: Center(child: Icon(sportIcon(sport), size: 64, color: isLightMode ? Colors.white.withValues(alpha: 0.9) : accentGreen)),
          ),
        PositionedDirectional(top: 10, start: 10, child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(20)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(sportIcon(sport), size: 13, color: Colors.white),
            const SizedBox(width: 4),
            Text(sports.map(sportLabel).join(' / '), style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
          ]),
        )),
      ])),
    );

    final card = Semantics(
      identifier: 'venue_book_$id',
      button: true,
      container: true,
      child: Material(
        color: cardColor,
        borderRadius: BorderRadius.circular(28),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              picture,
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 12, 8, 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: textPrimary, fontSize: 19, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text('$city · ${ids.length} ${courtWord(sport, 'מגרשים', 'fields', plural: true)}',
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
                    if (amen.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(spacing: 10, children: [
                        for (final k in amen) Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(kAmenities[k]!.$3, size: 13, color: accentGreen),
                          const SizedBox(width: 3),
                          Text(tr(kAmenities[k]!.$1, kAmenities[k]!.$2), style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w600)),
                        ]),
                      ]),
                    ],
                  ])),
                  if (lowest != null)
                    Semantics(identifier: 'venue_price_$id', container: true, child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
                        if (rates.toSet().length > 1)
                          Text(tr('החל מ-', 'from'), style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w600)),
                        Text('₪$lowest', style: TextStyle(color: textPrimary, fontSize: 30, fontWeight: FontWeight.w700,
                          fontFamily: kNumberFont, fontFamilyFallback: kNumberFontFallback, fontVariations: kNumberWeight, height: 1)),
                        Text(tr('לשעה', 'per hour'), style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w600)),
                      ],
                    )),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
    return identifier == null ? card : Semantics(identifier: identifier, container: true, child: card);
  }
}

// ==================== STADIUM CARD ====================
class StadiumCard extends StatelessWidget {
  final Map<String, dynamic> stadium;
  const StadiumCard({super.key, required this.stadium});
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: () => navigateTo(context, BookingScreen(stadium: stadium)),
    child: Container(margin: const EdgeInsets.only(bottom: 16), decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(16), border: Border.all(color: borderColor)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance.collection('stadium_config').doc(stadium['id'] as String).snapshots(),
          builder: (ctx, snap) {
            final bgImage = snap.hasData && snap.data!.exists ? (snap.data!.data()?['backgroundImage'] as String?) : null;
            final hasImage = bgImage != null && bgImage.isNotEmpty;
            Widget defaultBg = Container(
              height: 130,
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
                gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [accentGreen.withValues(alpha: 0.25), gradientEnd]),
              ),
              child: Center(child: Icon(stadium['type'] == 'Tennis' ? Icons.sports_tennis : Icons.sports_soccer, color: accentGreen.withValues(alpha: 0.6), size: 64)),
            );
            Widget imageWidget = hasImage
              ? ClipRRect(
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
                  child: Image.network(bgImage,
                    height: 130, width: double.infinity, fit: BoxFit.cover,
                    // Decode at the rendered size so we don't keep huge bitmaps
                    // in memory when the source URL points at a 4K photo.
                    cacheHeight: 260, cacheWidth: 1080,
                    loadingBuilder: (_, child, progress) => progress == null ? child
                      : SizedBox(height: 130, child: Container(decoration: BoxDecoration(borderRadius: BorderRadius.vertical(top: Radius.circular(16)), color: cardColor), child: Center(child: CircularProgressIndicator(color: accentGreen, strokeWidth: 2)))),
                    errorBuilder: (_, __, ___) => defaultBg,
                  ),
                )
              : defaultBg;
            return SizedBox(
              height: 130,
              child: Stack(children: [
                imageWidget,
                if (hasImage)
                  Positioned.fill(child: Container(
                    decoration: BoxDecoration(
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
                      color: Colors.black.withValues(alpha: 0.3),
                    ),
                  )),
                Positioned(top: 12, left: 12, child: Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5), decoration: BoxDecoration(color: bgColor.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(8), border: Border.all(color: accentGreen.withValues(alpha: 0.5))), child: Text(stadium['type'], style: TextStyle(color: accentGreen, fontSize: 11, fontWeight: FontWeight.bold)))),
                Positioned(top: 12, right: 12, child: Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5), decoration: BoxDecoration(color: accentGreen, borderRadius: BorderRadius.circular(8)), child: Text(stadium['pricePerHour'] != null ? '₪${stadium['pricePerHour']}/${tr('שעה', 'hr')}' : '₪${stadium['price']}/2hr', style: TextStyle(color: bgColor, fontSize: 11, fontWeight: FontWeight.w900)))),
              ]),
            );
          },
        ),
        Padding(padding: const EdgeInsets.all(14), child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(stadium['name'], style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, fontSize: 17, letterSpacing: 1)),
            const SizedBox(height: 4),
            Row(children: [Icon(Icons.location_on_outlined, color: textSecondary, size: 14), const SizedBox(width: 2), Text(stadium['location'], style: TextStyle(color: textSecondary, fontSize: 13))]),
          ])),
          ElevatedButton(onPressed: () => navigateTo(context, BookingScreen(stadium: stadium)),
            style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor, iconColor: bgColor, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)), padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10)),
            child: Text(tr('הזמן','BOOK'), style: const TextStyle(fontWeight: FontWeight.w900))),
        ])),
      ])),
  );
}

// ==================== BOOKING SCREEN ====================
class BookingScreen extends StatefulWidget {
  final Map<String, dynamic> stadium;
  /// All courts of the venue, for switching without going back.
  final List<Map<String, dynamic>>? courts;
  final int initialDay;
  const BookingScreen({super.key, required this.stadium, this.courts, this.initialDay = 0});
  @override State<BookingScreen> createState() => _BookingScreenState();
}
class _BookingScreenState extends State<BookingScreen> {
  int _selDay = 0; int? _selSlot; bool _booking = false;
  /// The court's photos (court_photos), shown at the top.
  List<String> _photos = [];
  int _photoIdx = 0;
  late List<Map<String, String>> _days;
  Set<String> _bookedSlots = {}, _blockedSlots = {};
  /// Taken times on this day the player asked to hear about (waitlist).
  Set<String> _waitingSlots = {};
  late List<Map<String, String>> _slots = defaultSlotsForStadium(widget.stadium);
  List<Map<String, dynamic>> _bookingTypes = [];
  Map<String, dynamic>? _selectedType;
  // Tennis only: singles (2 players) or doubles (4). Ignored for other sports.
  bool _tennisDoubles = false;
  /// How the booker will pay ('cash' / 'paybox'), from the court's methods.
  String? _payMethod;

  String get _sport => sportOf(widget.stadium);

  /// Max players for a new booking: the court's setting (default 4 for
  /// padel/tennis, 15 for football); tennis singles is always 2.
  int get _maxPlayersForBooking {
    if (_sport == kSportTennis && !_tennisDoubles) {
      return sportDefaults[kSportTennis]!['singlesPlayers'] as int;
    }
    return courtMaxPlayers(widget.stadium);
  }
  List<Map<String, dynamic>> _trainingGroups = [];
  List<Map<String, dynamic>> _recurringBlocks = [];

  @override void initState() { super.initState(); _selDay = widget.initialDay; _buildDays(); _loadData(); _loadPhotos(); }

  Future<void> _loadPhotos() async {
    try {
      final d = await FirebaseFirestore.instance.collection('court_photos').doc(widget.stadium['id'] as String).get();
      final list = courtPhotoLists(d.data()).$1.where((p) => p.isNotEmpty).toList();
      if (mounted && list.isNotEmpty) setState(() => _photos = list);
    } catch (_) {/* the thumbnail or the plain header is enough */}
  }

  /// Big header: the court's photos (swipe), its name, place and address.
  Widget _hero() {
    final venue = venueForStadium(widget.stadium['id'] as String);
    final thumb = courtThumb(widget.stadium);
    final images = _photos.isNotEmpty ? _photos : [if (thumb != null) thumb];
    final sport = sportOf(widget.stadium);
    final place = [sportLabel(sport), if (venue != null) venue['name'] as String, if (venue != null) cityLabel(venueCityKey(venue))].join(' · ');
    // Taller on a computer, where the photo spans a wide screen.
    final heroHeight = MediaQuery.of(context).size.width >= 1000 ? 420.0 : 300.0;
    return Semantics(identifier: 'booking_hero', container: true, child: ClipRect(
      child: SizedBox(height: heroHeight, child: Stack(fit: StackFit.expand, children: [
        if (images.isEmpty)
          Container(
            decoration: BoxDecoration(gradient: LinearGradient(
              begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd,
              colors: coverGradient,
            )),
            child: Align(alignment: const Alignment(0, -0.3),
              child: Icon(sportIcon(sport), size: 72, color: isLightMode ? Colors.white.withValues(alpha: 0.9) : accentGreen)),
          )
        else
          PageView.builder(
            itemCount: images.length,
            onPageChanged: (i) => setState(() => _photoIdx = i),
            itemBuilder: (_, i) => courtPhoto(images[i]),
          ),
        const IgnorePointer(child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
          begin: Alignment.topCenter, end: Alignment.bottomCenter,
          colors: [Colors.transparent, Color(0xCC000000)], stops: [0.3, 1],
        )))),
        PositionedDirectional(bottom: 46, start: 18, end: 18, child: IgnorePointer(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(place, style: const TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(widget.stadium['name'] as String, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w900)),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), border: Border.all(color: accentGreen, width: 1.5)),
              child: Text(sportLabel(sport), style: TextStyle(color: accentGreen, fontSize: 12, fontWeight: FontWeight.w800)),
            ),
            if (courtAddress(widget.stadium).isNotEmpty) ...[
              const SizedBox(height: 2),
              Row(children: [
                const Icon(Icons.place_outlined, size: 14, color: Colors.white70),
                const SizedBox(width: 3),
                Flexible(child: Text(courtAddress(widget.stadium), maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70, fontSize: 13))),
              ]),
            ],
          ],
        ))),
        if (images.length > 1)
          Positioned(top: 12, left: 0, right: 0, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 0; i < images.length; i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: i == _photoIdx ? 18 : 7, height: 7,
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: i == _photoIdx ? 1 : 0.6), borderRadius: BorderRadius.circular(4)),
              ),
          ])),
      ])),
    ));
  }

  /// Bottom bar once a time is picked: price, the time, and "Book now".
  Widget? _bookBar() {
    final i = _selSlot;
    if (i == null || i >= _visibleSlots.length) return null;
    final label = _slotLabel(_visibleSlots[i]);
    final price = _selectedType?['price'] ?? widget.stadium['price'];
    return Container(
      decoration: BoxDecoration(
        color: cardColor,
        border: Border(top: BorderSide(color: borderColor)),
        boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 12, offset: Offset(0, -2))],
      ),
      child: SafeArea(top: false, child: Padding(
        padding: const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceMd, spaceSm),
        child: Center(heightFactor: 1, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 720), child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(tr('מחיר', 'Price'), style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w600)),
            Text('₪$price', style: TextStyle(color: textPrimary, fontSize: 34, fontWeight: FontWeight.w700, height: 1.05,
              fontFamily: kNumberFont, fontFamilyFallback: kNumberFontFallback, fontVariations: kNumberWeight)),
            Text('${_selDay == 0 ? tr('היום', 'Today') : _selDay == 1 ? tr('מחר', 'Tomorrow') : _days[_selDay]['name']} ${_days[_selDay]['date']} · \u200E$label',
              style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w700)),
          ])),
          Semantics(identifier: 'book_now', button: true, container: true, child: SizedBox(height: 54, child: ElevatedButton.icon(
            onPressed: _booking ? null : _book,
            icon: const Icon(Icons.check_circle_outline, size: 20),
            label: Text(tr('הזמן עכשיו', 'Book now'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
            style: ElevatedButton.styleFrom(
              backgroundColor: accentGreen, foregroundColor: onAccent, iconColor: onAccent, elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 26),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
            ),
          ))),
        ]))),
      )),
    );
  }

  void _switchCourt(Map<String, dynamic> court) {
    if (court['id'] == widget.stadium['id']) return;
    Navigator.of(context).pushReplacement(PageRouteBuilder(
      transitionDuration: Duration.zero,
      pageBuilder: (_, __, ___) => BookingScreen(stadium: court, courts: widget.courts, initialDay: _selDay),
    ));
  }

  Widget _courtPicker() {
    final courts = widget.courts!;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      appSectionTitle(isRacketSport(_sport) ? tr('בחר ${courtWord(_sport, '', '')}', 'Choose a court') : tr('בחר מגרש', 'Choose a field')),
      const SizedBox(height: spaceXs),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final c in courts) Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: Semantics(
              identifier: 'stadium_card_${c['id']}',
              button: true,
              selected: c['id'] == widget.stadium['id'],
              container: true,
              child: ChoiceChip(
                selected: c['id'] == widget.stadium['id'],
                onSelected: (_) => _switchCourt(c),
                showCheckmark: false,
                avatar: Icon(sportIcon(sportOf(c)), size: 16, color: c['id'] == widget.stadium['id'] ? bgColor : accentGreen),
                label: Text(c['name'] as String),
                labelStyle: TextStyle(color: c['id'] == widget.stadium['id'] ? bgColor : textPrimary, fontWeight: FontWeight.w800, fontSize: 13),
                selectedColor: accentGreen,
                backgroundColor: cardColor,
                side: BorderSide(color: c['id'] == widget.stadium['id'] ? accentGreen : borderColor),
              ),
            ),
          ),
        ]),
      ),
      const SizedBox(height: spaceMd),
    ]);
  }

  void _buildDays() {
    final now = DateTime.now();
    _days = List.generate(14, (i) {
      final d = now.add(Duration(days: i));
      return {
        'name': hebrewWeekday(d.weekday, isHebrew),
        'date': '${d.day}/${d.month}',
        'full': '${d.year}-${d.month.toString().padLeft(2,'0')}-${d.day.toString().padLeft(2,'0')}',
      };
    });
  }

  String get _docId => '${widget.stadium['id']}_${_days[_selDay]['full']}';

  Future<void> _loadData() async {
    final date = _days[_selDay]['date']!;
    final results = await Future.wait([
      FirebaseFirestore.instance.collection('bookings').where('stadiumName', isEqualTo: widget.stadium['name']).where('date', isEqualTo: date).get(),
      FirebaseFirestore.instance.collection('admin_schedule').doc(_docId).get(),
      FirebaseFirestore.instance.collection('booking_types').where('stadiumId', isEqualTo: widget.stadium['id']).get(),
      FirebaseFirestore.instance.collection('training_groups').where('stadiumId', isEqualTo: widget.stadium['id']).get(),
      FirebaseFirestore.instance.collection('recurring_blocks').where('stadiumId', isEqualTo: widget.stadium['id']).get(),
    ]);
    _loadWaitlist(date);
    final bSnap = results[0] as QuerySnapshot<Map<String, dynamic>>;
    final sSnap = results[1] as DocumentSnapshot<Map<String, dynamic>>;
    final tSnap = results[2] as QuerySnapshot<Map<String, dynamic>>;
    final gSnap = results[3] as QuerySnapshot<Map<String, dynamic>>;
    final rSnap = results[4] as QuerySnapshot<Map<String, dynamic>>;
    List<Map<String, dynamic>> types = tSnap.docs.map((d) => {'id': d.id, ...d.data()}).toList();
    if (types.isEmpty && courtHasOwnHours(widget.stadium)) {
      types = [plainCourtType(widget.stadium)];
    }
    if (types.isEmpty) {
      types = defaultBookingTypes.map((t) => {...t, 'price': widget.stadium['price'] ?? t['price']}).toList();
    }
    setState(() {
      _bookedSlots = bSnap.docs.map((d) => d.data()['time'] as String).toSet();
      _trainingGroups = gSnap.docs.map((d) => {'id': d.id, ...d.data()}).toList();
      _recurringBlocks = rSnap.docs.map((d) => {'id': d.id, ...d.data()}).toList();
      _bookingTypes = types;
      if (_selectedType == null && types.isNotEmpty) _selectedType = types.first;
      if (sSnap.exists) {
        _blockedSlots = Set<String>.from(sSnap.data()?['blocked'] ?? []);
        if (sSnap.data()?['slots'] != null) {
          final raw = sSnap.data()!['slots'] as List;
          _slots = raw.map((s) => {'start': s['start'] as String, 'end': s['end'] as String}).toList();
        } else if (sSnap.data()?['slotDurationMinutes'] != null && courtHasOwnHours(widget.stadium)) {
          _slots = buildSlotsBetween(
            (widget.stadium['openTime'] as String?) ?? '08:00',
            (widget.stadium['closeTime'] as String?) ?? '00:00',
            sSnap.data()!['slotDurationMinutes'] as int,
          );
        } else { _slots = defaultSlotsForStadium(widget.stadium); }
      } else { _blockedSlots = {}; _slots = defaultSlotsForStadium(widget.stadium); }
    });
  }

  String _waitlistId(String date, String label) {
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final start = label.split('-').first.trim();
    return '${uid}_${widget.stadium['id']}_${date.replaceAll('/', '-')}_$start';
  }

  Future<void> _loadWaitlist(String date) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || isGuestUser) return;
    try {
      final snap = await FirebaseFirestore.instance.collection('waitlist').where('userId', isEqualTo: uid).get();
      if (!mounted) return;
      setState(() => _waitingSlots = {
        for (final d in snap.docs)
          if (d.data()['stadiumId'] == widget.stadium['id'] && d.data()['date'] == date) d.data()['time'] as String,
      });
    } catch (_) {/* waitlist is a nice-to-have */}
  }

  /// A taken time: ask to get an email if it frees up (or stop waiting).
  Future<void> _toggleWaitlist(String label) async {
    if (!await requireAccount(context) || !mounted) return;
    final date = _days[_selDay]['date']!;
    final waiting = _waitingSlots.contains(label);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cardColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusXl)),
        title: Semantics(identifier: 'waitlist_dialog', container: true, child: Row(children: [
          Icon(waiting ? Icons.notifications_off_outlined : Icons.notifications_active_outlined, color: accentAmber),
          const SizedBox(width: 8),
          Expanded(child: Text(waiting ? tr('להפסיק לחכות לשעה הזו?', 'Stop waiting for this time?') : tr('השעה תפוסה', 'This time is taken'),
            style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900))),
        ])),
        content: Text(
          waiting
              ? tr('לא נשלח לך מייל אם $label מתפנה.', "We won't email you if $label frees up.")
              : tr('רוצה שנשלח לך מייל אם $label מתפנה? מי שמזמין ראשון תופס.', 'Want an email if $label frees up? First to book gets it.'),
          style: TextStyle(color: textSecondary),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
          Semantics(identifier: 'waitlist_confirm', button: true, container: true, child: TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(waiting ? tr('הפסק לחכות', 'Stop waiting') : tr('תודיעו לי', 'Notify me'),
              style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900)),
          )),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final ref = FirebaseFirestore.instance.collection('waitlist').doc(_waitlistId(date, label));
    try {
      if (waiting) {
        await ref.delete();
      } else {
        await ref.set({
          'userId': FirebaseAuth.instance.currentUser!.uid,
          'stadiumId': widget.stadium['id'],
          'stadiumName': widget.stadium['name'] ?? '',
          'date': date,
          'time': label,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
      if (!mounted) return;
      setState(() => waiting ? _waitingSlots.remove(label) : _waitingSlots.add(label));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(waiting
          ? tr('הוסרת מרשימת ההמתנה', 'Removed from the waitlist')
          : tr('נשלח לך מייל אם השעה מתפנה 🔔', "We'll email you if it frees up 🔔"))));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  String _status(String label) {
    if (recurringBlockForSlot(_recurringBlocks, widget.stadium['id'] as String, _days[_selDay]['date']!, label)) return 'fixed';
    if (_blockedSlots.contains(label)) return 'blocked';
    if (_bookedSlots.contains(label))  return 'booked';
    if (trainingOverlapForSlot(_trainingGroups, widget.stadium['id'] as String, _days[_selDay]['date']!, label)) return 'training';
    return 'available';
  }

  String? _trainingNameFor(String label) =>
      trainingNameForSlot(_trainingGroups, widget.stadium['id'] as String, _days[_selDay]['date']!, label);

  String? _recurringReasonFor(String label) =>
      recurringReasonForSlot(_recurringBlocks, widget.stadium['id'] as String, _days[_selDay]['date']!, label);

  List<Map<String,String>> get _visibleSlots {
    final now = DateTime.now();
    return _slots.where((s) {
      if (_selDay != 0) return true;
      final h = int.parse(s['start']!.split(':')[0]);
      return h > now.hour;
    }).toList();
  }

  /// After kNoShowLimit "didn't show up" marks, booking goes through the court.
  /// True (after telling them whom to call) when that's the case.
  Future<bool> _blockedForNoShows() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;
    int count;
    try {
      final u = await FirebaseFirestore.instance.collection('users').doc(uid).get();
      count = (u.data()?['noShows'] as num?)?.toInt() ?? 0;
    } catch (_) {
      return false;
    }
    if (count < kNoShowLimit || !mounted) return false;
    final phone = ((widget.stadium['contactPhone'] as String?) ?? '').trim();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cardColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusXl)),
        title: Semantics(identifier: 'noshow_blocked_dialog', container: true, child: Row(children: [
          Icon(Icons.person_off_outlined, color: colorError),
          const SizedBox(width: 8),
          Expanded(child: Text(tr('הזמנה דרך המגרש', 'Book through the court'),
            style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900))),
        ])),
        content: Text(
          tr('סומנת $count פעמים שלא הגעת להזמנה. מעכשיו מזמינים דרך המגרש${phone.isEmpty ? '' : ' בטלפון $phone'}.',
             'You were marked $count times as not showing up. From now on, book through the court${phone.isEmpty ? '' : ' at $phone'}.'),
          style: TextStyle(color: textSecondary),
        ),
        actions: [
          if (phone.isNotEmpty)
            TextButton.icon(
              onPressed: () { Navigator.pop(ctx); openExternalLink(context, Uri(scheme: 'tel', path: phone)); },
              icon: Icon(Icons.call, color: accentGreen, size: 18),
              label: Text(tr('התקשר', 'Call'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900)),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('הבנתי', 'OK'), style: TextStyle(color: textSecondary))),
        ],
      ),
    );
    return true;
  }

  /// A player books one time per day at each place. Another one goes through
  /// the court admin, who adds it by hand (their bookings have no limit).
  /// True when the player already has one, after telling them whom to call.
  Future<bool> _alreadyBookedThatDay() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;
    final date = _days[_selDay]['date'];
    final venue = venueForStadium(widget.stadium['id'] as String);
    final ids = ((venue?['stadiumIds'] as List?) ?? [widget.stadium['id']]).cast<String>();
    final names = <String>{
      for (final id in ids) (stadiumById(id)?['name'] as String?) ?? '',
      widget.stadium['name'] as String,
    }..remove('');
    final user = FirebaseAuth.instance.currentUser!;
    final myName = user.displayName ?? user.email ?? '';
    final col = FirebaseFirestore.instance.collection('bookings');
    final List<QuerySnapshot<Map<String, dynamic>>> snaps;
    try {
      snaps = await Future.wait([
        col.where('userId', isEqualTo: uid).where('date', isEqualTo: date).get(),
        // games joined from a friend's link or code
        col.where('playerIds', arrayContains: uid).get(),
        // older bookings only kept the name
        if (myName.isNotEmpty) col.where('players', arrayContains: myName).get(),
      ]);
    } catch (_) {
      return false; // can't check right now: let the booking go ahead
    }
    final seen = <String>{};
    final mine = [
      for (final snap in snaps)
        for (final d in snap.docs)
          if (seen.add(d.id) && d.data()['date'] == date && names.contains(d.data()['stadiumName'])) d,
    ];
    if (mine.isEmpty || !mounted) return false;
    final b = mine.first.data();
    final joined = b['userId'] != uid;
    final phone = ((widget.stadium['contactPhone'] as String?) ?? '').trim();
    final isToday = _selDay == 0;
    final placeName = (venue?['name'] as String?) ?? (widget.stadium['name'] as String);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cardColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusXl)),
        title: Semantics(identifier: 'daily_limit_dialog', container: true, child: Row(children: [
          Icon(Icons.event_busy_outlined, color: colorWarning),
          const SizedBox(width: 8),
          Expanded(child: Text(isToday ? tr('כבר יש לך משחק היום', 'You already play today')
                                       : tr('כבר יש לך משחק ביום הזה', 'You already play that day'),
            style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, fontSize: 17))),
        ])),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(joined
              ? tr('הצטרפת למשחק של ${b['userName'] ?? 'חבר'}: ${b['date']} בשעה ${b['time']}.', "You joined ${b['userName'] ?? 'a friend'}'s game: ${b['date']} at ${b['time']}.")
              : tr('ההזמנה שלך: ${b['date']} בשעה ${b['time']}.', 'Your booking: ${b['date']} at ${b['time']}.'),
            style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(phone.isEmpty
              ? tr('אפשר להזמין שעה אחת ביום ב$placeName. רוצה עוד שעה? פנה למנהל המגרש והוא יוסיף אותה בשבילך.',
                   'You can book one time a day at $placeName. Want another? Ask the court manager to add it for you.')
              : tr('אפשר להזמין שעה אחת ביום ב$placeName. רוצה עוד שעה? התקשר למנהל המגרש והוא יוסיף אותה בשבילך.',
                   'You can book one time a day at $placeName. Want another? Call the court manager to add it for you.'),
            style: TextStyle(color: textSecondary, fontSize: 13, height: 1.4)),
          if (phone.isNotEmpty) ...[
            const SizedBox(height: spaceMd),
            Row(children: [
              Expanded(child: _adminActionButton('daily_limit_call', Icons.call, tr('התקשר', 'Call'), accentGreen,
                () => openExternalLink(ctx, Uri(scheme: 'tel', path: phone)))),
              const SizedBox(width: spaceXs),
              Expanded(child: _adminActionButton('daily_limit_whatsapp', Icons.chat, 'WhatsApp', const Color(0xFF25D366),
                () => sendWhatsApp(ctx,
                  tr('שלום, יש לי הזמנה ב-${b['date']} בשעה ${b['time']} ב$placeName ואני רוצה להזמין עוד שעה באותו יום: ${_slotLabel(_visibleSlots[_selSlot!])}',
                     'Hi, I have a booking on ${b['date']} at ${b['time']} at $placeName and would like another time that day: ${_slotLabel(_visibleSlots[_selSlot!])}'),
                  phone: phone))),
            ]),
          ],
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('סגור', 'Close'), style: TextStyle(color: textSecondary))),
        ],
      ),
    );
    return true;
  }

  Future<void> _book() async {
    if (_selSlot == null) return;
    if (!await requireAccount(context) || !mounted) return;
    if (await _blockedForNoShows() || !mounted) return;
    if (await _alreadyBookedThatDay() || !mounted) return;
    final slot = _visibleSlots[_selSlot!];
    final label = _slotLabel(slot);
    final payMethods = courtPayMethods(widget.stadium);
    _payMethod = payMethods.isEmpty ? null : (payMethods.contains(_payMethod) ? _payMethod : payMethods.first);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: cardColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusXl)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Padding(
            padding: const EdgeInsets.all(spaceLg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 64, height: 64,
                    decoration: BoxDecoration(
                      color: accentGreen.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(Icons.event_available_rounded, color: accentGreen, size: 32),
                  ),
                ),
                const SizedBox(height: spaceMd),
                Text(
                  tr('אישור הזמנה', 'Confirm Booking'),
                  style: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 4),
                Text(
                  tr('בדוק את הפרטים לפני האישור', 'Review details before confirming'),
                  style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w500),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: spaceLg),
                Container(
                  padding: const EdgeInsets.all(spaceMd),
                  decoration: BoxDecoration(
                    color: bgSecondary,
                    borderRadius: BorderRadius.circular(radiusLg),
                    border: Border.all(color: borderColor),
                  ),
                  child: Column(children: [
                    _confirmRow(sportIcon(sportOf(widget.stadium)), courtWord(sportOf(widget.stadium), 'מגרש', 'Field'), widget.stadium['name'] as String),
                    const SizedBox(height: 10),
                    _confirmRow(Icons.calendar_today_outlined, tr('תאריך', 'Date'), _days[_selDay]['date']!),
                    const SizedBox(height: 10),
                    _confirmRow(Icons.access_time, tr('שעה', 'Time'), label),
                    if (isRacketSport(_sport)) ...[
                      const SizedBox(height: 10),
                      StatefulBuilder(builder: (ctx2, setDlg) => Column(children: [
                        if (_sport == kSportTennis) ...[
                          Row(children: [
                            for (final doubles in [false, true]) ...[
                              Expanded(
                                child: Semantics(
                                  identifier: doubles ? 'booking_format_doubles' : 'booking_format_singles',
                                  container: true,
                                  button: true,
                                  selected: _tennisDoubles == doubles,
                                  child: ChoiceChip(
                                    selected: _tennisDoubles == doubles,
                                    onSelected: (_) { setState(() => _tennisDoubles = doubles); setDlg(() {}); },
                                    showCheckmark: false,
                                    label: SizedBox(
                                      width: double.infinity,
                                      child: Text(
                                        doubles ? tr('זוגות (4)', 'Doubles (4)') : tr('יחידים (2)', 'Singles (2)'),
                                        textAlign: TextAlign.center,
                                      ),
                                    ),
                                    labelStyle: TextStyle(color: _tennisDoubles == doubles ? bgColor : textPrimary, fontWeight: FontWeight.w700, fontSize: 13),
                                    selectedColor: accentGreen,
                                    backgroundColor: cardColor,
                                    side: BorderSide(color: _tennisDoubles == doubles ? accentGreen : borderColor),
                                  ),
                                ),
                              ),
                              if (!doubles) const SizedBox(width: 8),
                            ],
                          ]),
                          const SizedBox(height: 10),
                        ],
                        Semantics(
                          identifier: 'booking_players_count',
                          container: true,
                          child: _confirmRow(Icons.group_outlined, tr('מקסימום שחקנים', 'Max players'), '$_maxPlayersForBooking'),
                        ),
                      ])),
                    ],
                    if (_selectedType != null) ...[
                      const SizedBox(height: 10),
                      _confirmRow(
                        Icons.category_outlined,
                        tr('סוג', 'Type'),
                        isHebrew
                            ? (_selectedType!['name'] as String? ?? 'כדורגל')
                            : (_selectedType!['nameEn'] as String? ?? 'Football'),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Container(height: 1, color: borderColor),
                    const SizedBox(height: 10),
                    Row(children: [
                      Icon(Icons.payments_outlined, color: accentGreen, size: 16),
                      const SizedBox(width: 8),
                      Text(
                        tr('מחיר:', 'Price:'),
                        style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      const Spacer(),
                      Text(
                        '₪${_selectedType?['price'] ?? widget.stadium['price']}',
                        style: TextStyle(color: accentGreen, fontSize: 18, fontWeight: FontWeight.w900),
                      ),
                    ]),
                    if (payMethods.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(tr('איך תשלם?', 'How will you pay?'),
                        style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      StatefulBuilder(builder: (ctx3, setPay) => Row(children: [
                        for (final m in payMethods) ...[
                          if (m != payMethods.first) const SizedBox(width: 8),
                          Expanded(child: Semantics(
                            identifier: 'booking_pay_$m',
                            button: true,
                            selected: _payMethod == m,
                            container: true,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(radiusMd),
                              onTap: () { _payMethod = m; setPay(() {}); },
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 10),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: _payMethod == m ? accentGreen.withValues(alpha: 0.15) : bgColor,
                                  borderRadius: BorderRadius.circular(radiusMd),
                                  border: Border.all(color: _payMethod == m ? accentGreen : borderColor, width: _payMethod == m ? 2 : 1),
                                ),
                                child: Text(payMethodLabel(m), style: TextStyle(
                                  color: _payMethod == m ? accentGreen : textPrimary, fontSize: 13, fontWeight: FontWeight.w800)),
                              ),
                            ),
                          )),
                        ],
                      ])),
                      const SizedBox(height: 6),
                      Text(tr('אתה משלם על כל ההזמנה. חברים שמצטרפים מתחשבנים איתך.',
                              'You pay for the whole booking. Friends who join settle with you.'),
                        style: TextStyle(color: textTertiary, fontSize: 11)),
                    ],
                  ]),
                ),
                const SizedBox(height: spaceLg),
                Row(children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: borderColor),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                      ),
                      child: Text(
                        tr('ביטול', 'Cancel'),
                        style: TextStyle(color: textSecondary, fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  const SizedBox(width: spaceSm),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton.icon(
                      onPressed: () => Navigator.pop(ctx, true),
                      icon: const Icon(Icons.check_circle_outline, size: 18),
                      label: Text(
                        tr('אשר הזמנה', 'Confirm'),
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accentGreen,
                        foregroundColor: bgColor, iconColor: bgColor,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                        elevation: 0,
                      ),
                    ),
                  ),
                ]),
              ],
            ),
          ),
        ),
      ),
    );

    if (confirmed != true) return;
    if (!mounted) return;

    setState(() { _booking = true; });
    final user = FirebaseAuth.instance.currentUser;
    final myName = user?.displayName ?? user?.email ?? '';
    final date = _days[_selDay]['date']!;

    // Pre-flight checks (transactions can only do .get() on specific docs,
    // not queries — so these query-based safety checks live outside the txn):
    //   1) Slot-taken via legacy booking (any old random-ID doc in this slot)
    //   2) User has another booking at this same time on any stadium
    try {
      final stadiumName = (widget.stadium['name'] as String?) ?? '';
      final results = await Future.wait([
        FirebaseFirestore.instance
            .collection('bookings')
            .where('stadiumName', isEqualTo: stadiumName)
            .where('date', isEqualTo: date)
            .where('time', isEqualTo: label)
            .get(),
        FirebaseFirestore.instance
            .collection('bookings')
            .where('userId', isEqualTo: user?.uid)
            .where('date', isEqualTo: date)
            .where('time', isEqualTo: label)
            .get(),
      ]);
      final slotExisting = results[0];
      final userExisting = results[1];
      if (slotExisting.docs.isNotEmpty) {
        setState(() { _booking = false; });
        if (context.mounted) _dlg(
          tr('שעה תפוסה ❌', 'Slot Taken ❌'),
          tr('$label כבר תפוס. בחר שעה אחרת.', '$label is already booked.'),
          err: true,
        );
        return;
      }
      if (userExisting.docs.isNotEmpty) {
        setState(() { _booking = false; });
        final otherStadium = (userExisting.docs.first.data()['stadiumName'] as String?) ?? '';
        if (context.mounted) _dlg(
          tr('כבר הזמנת ❌', 'Already Booked ❌'),
          tr('כבר יש לך הזמנה באותה שעה ב-$otherStadium',
             'You already have a booking at this time at $otherStadium'),
          err: true,
        );
        return;
      }
    } catch (e) {
      setState(() { _booking = false; });
      if (context.mounted) showAppError(context, e);
      return;
    }

    String userPhone = '';
    try {
      final userDoc = await FirebaseFirestore.instance.collection('users').doc(user?.uid).get();
      userPhone = (userDoc.data()?['phone'] as String?) ?? '';
    } catch (_) {}

    final code = (1000 + DateTime.now().millisecondsSinceEpoch % 9000).toString();
    final bookedSlot = _visibleSlots[_selSlot!];
    final durationMins = _slotDurationMinutes(bookedSlot['start']!, bookedSlot['end']!);
    final stadiumPricePerHour = (widget.stadium['pricePerHour'] as int?)
        ?? (((widget.stadium['price'] as int?) ?? 300) ~/ 2);
    final typeRatePerHour = (_selectedType?['pricePerHour'] as int?)
        ?? (((_selectedType?['price'] as int?) ?? stadiumPricePerHour * 2) ~/ 2);
    final typePrice = _priceForSlot(typeRatePerHour, durationMins);

    // Atomic slot reservation via transaction. We use a deterministic doc ID
    // ({stadiumId}_{date}_{startTime}) so the bookings collection structurally
    // enforces "one booking per slot" — even if two users tap CONFIRM at the
    // exact same millisecond, only one transaction wins.
    final startTime = bookedSlot['start']!;
    final slotKey   = '${widget.stadium['id']}_${date.replaceAll('/', '-')}_$startTime';
    final bookingRef = FirebaseFirestore.instance.collection('bookings').doc(slotKey);

    final bookingData = <String, dynamic>{
      'userId': user?.uid ?? '',
      'userName': myName,
      'phone': userPhone,
      'stadiumName': widget.stadium['name'] ?? '',
      'stadiumId': widget.stadium['id'] ?? '',
      'day': _days[_selDay]['name'] ?? '',
      'date': date,
      'time': label,
      'price': _priceLabel(typePrice, durationMins),
      'priceAmount': typePrice,
      'durationMinutes': durationMins,
      'bookingCode': code,
      if (_payMethod != null) ...{'payMethod': _payMethod, 'paymentStatus': 'unpaid'},
      'players': [myName],
      'playerIds': [if (user != null) user.uid],
      'createdAt': DateTime.now().toIso8601String(),
      'maxPlayers': _maxPlayersForBooking,
      if (isRacketSport(_sport)) ...{
        'sport': _sport,
        if (_sport == kSportTennis) 'format': _tennisDoubles ? 'doubles' : 'singles',
      },
      if (widget.stadium['isDemo'] == true) 'isDemo': true,
      if (_selectedType != null) ...{
        'bookingType':      _selectedType!['name']   ?? '',
        'bookingTypeEn':    _selectedType!['nameEn'] ?? '',
        'bookingTypeIcon':  _selectedType!['icon']   ?? '',
        'bookingTypeColor': _selectedType!['color']  ?? '',
      },
    };

    try {
      await FirebaseFirestore.instance.runTransaction((txn) async {
        final snap = await txn.get(bookingRef);
        if (snap.exists) {
          // Another user grabbed this slot in the same millisecond — bail.
          throw FirebaseException(plugin: 'cloud_firestore', code: 'already-exists');
        }
        final cap = bookingData['maxPlayers'] as int?;
        if (cap != null && (bookingData['players'] as List).length > cap) {
          throw FirebaseException(plugin: 'cloud_firestore', code: 'failed-precondition', message: 'too-many-players');
        }
        txn.set(bookingRef, bookingData);
      });
    } catch (e) {
      setState(() { _booking = false; });
      if (e is FirebaseException && e.code == 'already-exists') {
        if (context.mounted) _dlg(
          tr('שעה תפוסה ❌', 'Slot Taken ❌'),
          tr('$label כבר תפוס. בחר שעה אחרת.', '$label is already booked.'),
          err: true,
        );
      } else if (context.mounted) {
        showAppError(context, e);
      }
      return;
    }

    // Best-effort notification — failure here doesn't roll back the booking.
    try {
      await FirebaseFirestore.instance.collection('notifications').add({
        'userId': user?.uid,
        'title': tr('ההזמנה אושרה ✅','Booking Confirmed ✅'),
        'body': tr('ההזמנה שלך ב-${widget.stadium['name']} ב-${_days[_selDay]['name']} $date • $label', 'Your booking at ${widget.stadium['name']} on ${_days[_selDay]['name']} $date • $label'),
        'read': false, 'createdAt': DateTime.now().toIso8601String(),
      });
    } catch (_) {/* non-critical */}

    await _loadData();
    setState(() { _booking = false; _selSlot = null; });
    if (!mounted) return;
    showDialog(context: context, builder: (dialogContext) => AlertDialog(
      scrollable: true,
      backgroundColor: cardColor, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(tr('ההזמנה אושרה! 🎉','Booking Confirmed! 🎉'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10)),
          child: Column(children: [Text(widget.stadium['name'], style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold)), Text('${_days[_selDay]['name']} $date • $label', style: TextStyle(color: textSecondary, fontSize: 13))])),
        if (courtHasLocation(widget.stadium)) ...[
          const SizedBox(height: 12),
          navigateButtons(dialogContext, widget.stadium),
        ],
        if (_payMethod == 'paybox') ...[
          const SizedBox(height: 14),
          Semantics(identifier: 'booking_pay_now', button: true, container: true, child: SizedBox(
            width: double.infinity, height: 50,
            child: ElevatedButton.icon(
              onPressed: () => openPaybox(dialogContext, widget.stadium),
              icon: const Icon(Icons.phone_iphone, size: 20),
              label: Text(tr('שלם ₪$typePrice ב-PayBox', 'Pay ₪$typePrice with PayBox'), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF00A3E0), foregroundColor: Colors.white, iconColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
            ),
          )),
          const SizedBox(height: 8),
          // The code tells the court admin which booking a PayBox payment is for.
          Row(children: [
            Expanded(child: Text(tr('חשוב: בהערה בתשלום כתוב $code', 'Important: write $code in the payment note'),
              style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w800))),
            TextButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: code));
                ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(
                  content: Text(tr('הקוד הועתק', 'Code copied')), backgroundColor: accentGreen, duration: const Duration(seconds: 1)));
              },
              icon: Icon(Icons.copy, size: 16, color: accentGreen),
              label: Text(tr('העתק', 'Copy'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
            ),
          ]),
        ] else if (_payMethod == 'cash') ...[
          const SizedBox(height: 12),
          Text(tr('התשלום: ₪$typePrice במזומן במגרש', 'Payment: ₪$typePrice cash at the court'),
            style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
        ],
        const SizedBox(height: 20),
        BookingSharePanel(bookingId: slotKey, code: code, summary: '${widget.stadium['name']} • ${_days[_selDay]['name']} $date • $label'
            '${courtHasLocation(widget.stadium) ? '\n📍 ${courtAddress(widget.stadium).isNotEmpty ? '${courtAddress(widget.stadium)} ' : ''}${wazeUri(widget.stadium)}' : ''}'),
      ]),
      actions: [ElevatedButton(onPressed: () => Navigator.pop(dialogContext), style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor, iconColor: bgColor, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))), child: Text(tr('הבנתי','GOT IT'), style: const TextStyle(fontWeight: FontWeight.w900)))],
    ));
  }

  Widget _fixedRequestCard() => Semantics(
    identifier: 'fixed_request_open',
    button: true,
    container: true,
    child: Material(
      color: cardColor,
      borderRadius: BorderRadius.circular(radiusLg),
      child: InkWell(
        onTap: _requestFixedSlot,
        borderRadius: BorderRadius.circular(radiusLg),
        child: Container(
          padding: const EdgeInsets.all(spaceSm),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(radiusLg), border: Border.all(color: borderColor)),
          child: Row(children: [
            Icon(Icons.event_repeat, color: accentGreen, size: 26),
            const SizedBox(width: spaceSm),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('משחקים כל שבוע באותה שעה?', 'Play at the same time every week?'),
                style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w900)),
              const SizedBox(height: 2),
              Text(tr('בקשו שעה קבועה, והמנהל יאשר', 'Ask for a fixed slot and the manager will approve'),
                style: TextStyle(color: textSecondary, fontSize: 12)),
            ])),
            Icon(isHebrew ? Icons.chevron_left : Icons.chevron_right, color: accentGreen),
          ]),
        ),
      ),
    ),
  );

  Future<void> _requestFixedSlot() async {
    if (!await requireAccount(context) || !mounted) return;
    final labels = _slots.map(_slotLabel).toList();
    var day = _weekdayFromDateString(_days[_selDay]['date']!);
    String? time;
    final noteCtrl = TextEditingController();
    final send = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) => AlertDialog(
        backgroundColor: cardColor,
        title: Text(tr('בקשה לשעה קבועה', 'Fixed weekly slot'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('באיזה יום?', 'Which day?'), style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (var i = 0; i < 7; i++)
                ChoiceChip(
                  selected: day == i,
                  onSelected: (_) => setS(() => day = i),
                  label: Text(isHebrew ? trainingDayNames[i] : trainingDayNamesEn[i]),
                  showCheckmark: false,
                  selectedColor: Colors.purple,
                  labelStyle: TextStyle(color: day == i ? Colors.white : textPrimary, fontWeight: FontWeight.w700, fontSize: 12),
                  backgroundColor: bgSecondary,
                ),
            ]),
            const SizedBox(height: spaceMd),
            Text(tr('באיזו שעה?', 'What time?'), style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final l in labels)
                ChoiceChip(
                  selected: time == l,
                  onSelected: (_) => setS(() => time = l),
                  label: Text(l, textDirection: TextDirection.ltr),
                  showCheckmark: false,
                  selectedColor: Colors.purple,
                  labelStyle: TextStyle(color: time == l ? Colors.white : textPrimary, fontWeight: FontWeight.w700, fontSize: 12),
                  backgroundColor: bgSecondary,
                ),
            ]),
            const SizedBox(height: spaceMd),
            appTextField(controller: noteCtrl, label: tr('הערה למנהל (לא חובה)', 'Note to the manager (optional)'), icon: Icons.notes),
          ])),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
          Semantics(
            identifier: 'fixed_request_send',
            button: true,
            container: true,
            child: ElevatedButton(
              onPressed: time == null ? null : () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(backgroundColor: Colors.purple, foregroundColor: Colors.white, iconColor: Colors.white, elevation: 0),
              child: Text(tr('שלח בקשה', 'Send request'), style: const TextStyle(fontWeight: FontWeight.w900)),
            ),
          ),
        ],
      )),
    );
    if (send != true || time == null || !mounted) return;
    try {
      final user = FirebaseAuth.instance.currentUser!;
      final profile = (await FirebaseFirestore.instance.collection('users').doc(user.uid).get()).data() ?? {};
      final id = widget.stadium['id'] as String;
      await FirebaseFirestore.instance.collection('fixed_requests').add({
        'stadiumId': id,
        'stadiumName': widget.stadium['name'],
        'venueId': venueForStadium(id)?['id'],
        'dayOfWeek': day,
        'time': time,
        'note': noteCtrl.text.trim(),
        'userId': user.uid,
        'userName': (profile['name'] as String?) ?? user.displayName ?? '',
        'phone': (profile['phone'] as String?) ?? '',
        'status': 'pending',
        'createdAt': DateTime.now().toIso8601String(),
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('הבקשה נשלחה למנהל. תקבל הודעה כשהוא יענה 🔔', "Request sent. You'll get a notification when the manager answers 🔔")),
        backgroundColor: accentGreen,
      ));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  void _dlg(String t, String msg, {bool err = false}) => showDialog(context: context, builder: (_) => AlertDialog(
    backgroundColor: cardColor, title: Text(t, style: TextStyle(color: err?Colors.red:accentGreen, fontWeight: FontWeight.bold)),
    content: Text(msg, style: TextStyle(color: textSecondary)),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('אישור','OK'), style: TextStyle(color: accentGreen)))],
  ));

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final isMobile = width < 700;
    final visible = _visibleSlots;

    return Scaffold(
      backgroundColor: bgColor,
      appBar: PlayerAppBar(title: widget.stadium['name'] as String),
      bottomNavigationBar: _bookBar(),
      body: SafeArea(
        child: Column(
          children: [
            // BODY
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: spaceMd),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _hero(),
                // The content rises over the photo with rounded corners.
                Transform.translate(offset: const Offset(0, -28), child: Container(
                  decoration: BoxDecoration(color: bgColor, borderRadius: const BorderRadius.vertical(top: Radius.circular(28))),
                  padding: EdgeInsets.fromLTRB(isMobile ? spaceMd : spaceXl, spaceLg, isMobile ? spaceMd : spaceXl, 0),
                  child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1100),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Tagged 'booking_screen' below: rendered as soon as
                        // this screen builds, before Firestore loads (E2E).
                        if (courtAmenities(widget.stadium).isNotEmpty) ...[
                          amenityChips(courtAmenities(widget.stadium)),
                          const SizedBox(height: spaceMd),
                        ],
                        if (courtHasLocation(widget.stadium)) ...[
                          navigateButtons(context, widget.stadium),
                          const SizedBox(height: spaceMd),
                        ],
                        if ((widget.courts?.length ?? 0) > 1) _courtPicker(),
                        appSectionTitle(tr('בחר תאריך', 'SELECT DATE'), identifier: 'booking_screen'),
                        const SizedBox(height: spaceXs),
                        SizedBox(
                          height: 92,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: _days.length,
                            separatorBuilder: (_, __) => const SizedBox(width: 8),
                            itemBuilder: (ctx, i) {
                              final d = _days[i];
                              final selected = i == _selDay;
                              return InkWell(
                                onTap: () { setState(() { _selDay = i; _selSlot = null; }); _loadData(); },
                                borderRadius: BorderRadius.circular(radiusLg),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  width: 70,
                                  decoration: BoxDecoration(
                                    color: selected ? accentGreen.withValues(alpha: 0.08) : cardColor,
                                    borderRadius: BorderRadius.circular(18),
                                    border: Border.all(
                                      color: selected ? accentGreen : cardColor,
                                      width: 2,
                                    ),
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        (d['date'] as String).split('/').first,
                                        style: TextStyle(
                                          color: selected ? accentGreen : textPrimary,
                                          fontSize: 32, fontWeight: FontWeight.w700, height: 1.05,
                                          fontFamily: kNumberFont, fontFamilyFallback: kNumberFontFallback, fontVariations: kNumberWeight,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        i == 0 ? tr('היום', 'Today') : i == 1 ? tr('מחר', 'Tmrw') : d['name'] as String,
                                        style: TextStyle(
                                          color: selected ? accentGreen : textSecondary,
                                          fontSize: 13, fontWeight: FontWeight.w700,
                                          letterSpacing: isHebrew ? 0 : 1,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        if (_bookingTypes.length > 1) ...[
                          const SizedBox(height: spaceLg),
                          appSectionTitle(tr('סוג הזמנה', 'BOOKING TYPE')),
                          const SizedBox(height: spaceXs),
                          SizedBox(
                            height: 96,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: _bookingTypes.length,
                              separatorBuilder: (_, __) => const SizedBox(width: 8),
                              itemBuilder: (ctx, i) {
                                final t = _bookingTypes[i];
                                final isSel = _selectedType == t || (_selectedType?['name'] == t['name'] && _selectedType?['icon'] == t['icon']);
                                final col = _colorForType(t['color'] as String?);
                                return InkWell(
                                  onTap: () => setState(() => _selectedType = t),
                                  borderRadius: BorderRadius.circular(radiusLg),
                                  child: Container(
                                    width: 110,
                                    decoration: BoxDecoration(
                                      color: isSel ? col.withValues(alpha: 0.18) : cardColor,
                                      borderRadius: BorderRadius.circular(radiusLg),
                                      border: Border.all(color: isSel ? col : borderColor, width: isSel ? 1.5 : 1),
                                    ),
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Icon(_iconForType(t['icon'] as String?), color: col, size: 24),
                                        const SizedBox(height: 4),
                                        Text(
                                          isHebrew ? (t['name'] ?? '') : (t['nameEn'] ?? t['name'] ?? ''),
                                          style: TextStyle(color: isSel ? col : textPrimary, fontSize: 11, fontWeight: FontWeight.bold),
                                          textAlign: TextAlign.center,
                                        ),
                                        const SizedBox(height: 2),
                                        Text('₪${t['price']}', style: TextStyle(color: isSel ? col : textSecondary, fontSize: 10)),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                        const SizedBox(height: spaceLg),
                        appSectionTitle(tr('בחר שעה', 'SELECT TIME')),
                        const SizedBox(height: spaceXs),
                        Text(
                          _selectedType?['price'] != null
                              ? tr('בחר שעה פנויה · ₪${_selectedType!['price']} להזמנה',
                                   'Pick a free time · ₪${_selectedType!['price']} per booking')
                              : tr('בחר שעה פנויה', 'Pick a free time'),
                          style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: spaceMd),
                        if (visible.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: spaceXl),
                            child: Center(
                              child: Column(
                                children: [
                                  Icon(Icons.schedule, color: textSecondary, size: 48),
                                  const SizedBox(height: 12),
                                  Text(tr('אין שעות פנויות היום', 'No more slots today'), style: TextStyle(color: textSecondary)),
                                  const SizedBox(height: 8),
                                  TextButton(
                                    onPressed: () { setState(() { _selDay = 1; _selSlot = null; }); _loadData(); },
                                    child: Text(tr('צפה במחר ←', 'View tomorrow →'), style: TextStyle(color: accentGreen)),
                                  ),
                                ],
                              ),
                            ),
                          )
                        else
                          GridView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: isMobile ? 2 : 4,
                              mainAxisSpacing: spaceXs,
                              crossAxisSpacing: spaceXs,
                              childAspectRatio: 2.4,
                            ),
                            itemCount: visible.length,
                            itemBuilder: (ctx, i) {
                              final slot = visible[i];
                              final label = _slotLabel(slot);
                              final status = _status(label);
                              return _SlotCard(
                                label: label,
                                status: status,
                                trainingName: status == 'training' ? _trainingNameFor(label) : null,
                                fixedReason: status == 'fixed' ? _recurringReasonFor(label) : null,
                                selected: _selSlot == i,
                                waiting: _waitingSlots.contains(label),
                                onTap: _booking
                                    ? null
                                    : status == 'available'
                                        ? () => setState(() => _selSlot = _selSlot == i ? null : i)
                                        // Taken by a booking or a weekly slot: these can free up.
                                        : (status == 'booked' || status == 'fixed') && !isGuestUser
                                            ? () => _toggleWaitlist(label)
                                            : null,
                              );
                            },
                          ),
                        if (_booking) ...[
                          const SizedBox(height: spaceMd),
                          appLoading(message: tr('מבצע הזמנה...', 'Booking...')),
                        ],
                        const SizedBox(height: spaceLg),
                        _fixedRequestCard(),
                      ],
                    ),
                  ),
                ),
                )),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _confirmRow(IconData icon, String label, String value) {
    return Row(children: [
      Icon(icon, color: textSecondary, size: 16),
      const SizedBox(width: 8),
      Text(
        label,
        style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w600),
      ),
      const Spacer(),
      Flexible(
        child: Text(
          value,
          style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w800),
          textAlign: TextAlign.end,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ]);
  }
}

class _SlotCard extends StatelessWidget {
  final String label;
  final String status;
  final String? trainingName;
  final String? fixedReason;
  final VoidCallback? onTap;
  final bool selected;
  /// On the waitlist for this taken time.
  final bool waiting;

  const _SlotCard({
    required this.label,
    required this.status,
    this.trainingName,
    this.fixedReason,
    this.onTap,
    this.selected = false,
    this.waiting = false,
  });

  @override
  Widget build(BuildContext context) {
    Color bgClr, brdClr, txtClr;
    String badge;

    // Players see two states only: free (green, tappable) or taken (dim).
    // Why a time is taken (booking, training, fixed, closed) is the admin's business.
    if (status == 'available' && selected) {
      bgClr = accentGreen.withValues(alpha: 0.10);
      brdClr = accentGreen;
      txtClr = accentGreen;
      badge = isHebrew ? 'נבחר ✓' : 'SELECTED ✓';
    } else if (status == 'available') {
      bgClr = cardColor;
      brdClr = isLightMode ? borderColor : cardColor;
      txtClr = textPrimary;
      badge = isHebrew ? 'פנוי' : 'FREE';
    } else {
      bgClr = cardColor.withValues(alpha: 0.4);
      brdClr = borderColor.withValues(alpha: 0.5);
      txtClr = textTertiary;
      badge = waiting ? tr('נודיע לך', "WE'LL TELL YOU") : (isHebrew ? 'תפוס' : 'TAKEN');
    }
    // A taken time you can wait for shows a bell.
    final bell = status != 'available' && onTap != null;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(radiusLg),
      child: Container(
        decoration: BoxDecoration(
          color: bgClr,
          borderRadius: BorderRadius.circular(radiusLg),
          border: Border.all(color: brdClr),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              textDirection: TextDirection.ltr,
              style: TextStyle(
                color: txtClr, fontSize: 15, fontWeight: FontWeight.w900,
                decoration: status == 'available' ? null : TextDecoration.lineThrough,
                decorationColor: txtClr,
              ),
            ),
            const SizedBox(height: 2),
            Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(child: Text(
                badge,
                style: TextStyle(
                  color: waiting ? accentAmber : txtClr, fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 1.2,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              )),
              if (bell) ...[
                const SizedBox(width: 3),
                Icon(waiting ? Icons.notifications_active : Icons.notifications_none, size: 11,
                  color: waiting ? accentAmber : txtClr),
              ],
            ]),
          ],
        ),
      ),
    );
  }
}

// ==================== ACCESS CODE ====================
class AccessCodeScreen extends StatefulWidget {
  const AccessCodeScreen({super.key});

  @override
  State<AccessCodeScreen> createState() => _AccessCodeScreenState();
}

class _AccessCodeScreenState extends State<AccessCodeScreen> {
  final _codeCtrl = TextEditingController();
  bool _loading = false;

  @override
  void dispose() {
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _checkCode() async {
    final code = _codeCtrl.text.trim();
    if (code.isEmpty) return;
    setState(() => _loading = true);
    try {
      final query = await FirebaseFirestore.instance
          .collection('bookings')
          .where('bookingCode', isEqualTo: code)
          .limit(1)
          .get();
      if (query.docs.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tr('קוד לא נמצא', 'Code not found')),
              backgroundColor: colorError,
            ),
          );
        }
      } else {
        final data = query.docs.first.data();
        if (mounted) {
          showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              backgroundColor: cardColor,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusXl)),
              title: Text(tr('פרטי הזמנה', 'Booking Details'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _detailRow(tr('שם', 'Name'), '${data['userName'] ?? '-'}'),
                  _detailRow(courtWord(data['sport'] as String? ?? kSportFootball, 'מגרש', 'Field'), '${data['stadiumName'] ?? '-'}'),
                  _detailRow(tr('תאריך', 'Date'), '${data['date'] ?? '-'}'),
                  _detailRow(tr('שעה', 'Time'), '${data['time'] ?? '-'}'),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(tr('סגור', 'Close'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
                ),
              ],
            ),
          );
        }
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Text('$label: ', style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
        Expanded(child: Text(value, style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w700))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final isMobile = width < 700;

    return Scaffold(
      backgroundColor: bgColor,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: isMobile ? spaceMd : spaceXl,
              vertical: spaceLg,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: InkWell(
                      onTap: () => Navigator.pop(context),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        width: 40, height: 40,
                        decoration: BoxDecoration(
                          color: cardColor,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: borderColor),
                        ),
                        child: Icon(
                          Icons.arrow_back,
                          color: textPrimary, size: 18,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: spaceLg),
                  Center(
                    child: Container(
                      width: 72, height: 72,
                      decoration: BoxDecoration(
                        color: accentOrange.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Icon(Icons.qr_code_2_rounded, color: accentOrange, size: 40),
                    ),
                  ),
                  const SizedBox(height: spaceMd),
                  Text(
                    tr('קוד גישה', 'Access Code'),
                    style: TextStyle(color: textPrimary, fontSize: 24, fontWeight: FontWeight.w900),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    tr('הזן את הקוד שקיבלת בעת ההזמנה', 'Enter the code you received'),
                    style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w500),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: spaceLg),
                  Container(
                    padding: const EdgeInsets.all(spaceLg),
                    decoration: BoxDecoration(
                      color: cardColor,
                      borderRadius: BorderRadius.circular(radiusXl),
                      border: Border.all(color: borderColor),
                    ),
                    child: Column(children: [
                      appTextField(
                        controller: _codeCtrl,
                        label: tr('קוד הזמנה', 'Booking code'),
                        icon: Icons.confirmation_number_outlined,
                        keyboardType: TextInputType.number,
                      ),
                      const SizedBox(height: spaceMd),
                      appPrimaryButton(
                        label: _loading ? tr('בודק...', 'Checking...') : tr('בדוק קוד', 'Check Code'),
                        icon: _loading ? null : Icons.search,
                        onPressed: _loading ? null : _checkCode,
                      ),
                    ]),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ==================== JOIN BY CODE ====================
class JoinByCodeScreen extends StatefulWidget {
  /// Set when opened from a shared link; the booking loads without typing.
  final String? bookingId;
  const JoinByCodeScreen({super.key, this.bookingId});
  @override State<JoinByCodeScreen> createState() => _JoinByCodeScreenState();
}
class _JoinByCodeScreenState extends State<JoinByCodeScreen> {
  final _ctrl = TextEditingController();
  bool _loading=false; String _error='',_success='';
  Map<String,dynamic>? _booking; bool _joined=false;
  String get _myName => FirebaseAuth.instance.currentUser?.displayName ?? FirebaseAuth.instance.currentUser?.email ?? '';

  @override
  void initState() {
    super.initState();
    if (widget.bookingId != null) _loadFromLink(widget.bookingId!);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _show(String id, Map<String, dynamic> data) {
    final booking = {'id': id, ...data};
    _ctrl.text = (data['bookingCode'] ?? '').toString();
    setState(() { _booking=booking; _joined=((data['players'] as List?)??[]).contains(_myName); _loading=false; });
  }

  Future<void> _loadFromLink(String id) async {
    setState(() { _loading=true; _error=''; });
    try {
      final d = await FirebaseFirestore.instance.collection('bookings').doc(id).get();
      if (!mounted) return;
      if (!d.exists || !_bookingDateIsUpcoming(d.data()?['date'] as String?, DateTime.now())) {
        setState(() { _error=tr('ההזמנה הזו בוטלה או שכבר הסתיימה','This booking was cancelled or has ended.'); _loading=false; });
        return;
      }
      _show(d.id, d.data()!);
    } catch (_) {
      if (mounted) setState(() { _error=tr('לא הצלחנו לפתוח את הקישור, נסה שוב','Could not open the link, please try again.'); _loading=false; });
    }
  }

  Future<void> _find() async {
    setState(() { _loading=true; _error=''; _booking=null; _success=''; });
    final s = await FirebaseFirestore.instance.collection('bookings').where('bookingCode', isEqualTo: _ctrl.text.trim()).get();
    // Four-digit codes come back around, so a code may also match old bookings.
    final now = DateTime.now();
    final upcoming = s.docs.where((d) => _bookingDateIsUpcoming(d.data()['date'] as String?, now)).toList();
    if (upcoming.isEmpty) { setState(() { _error=tr('קוד לא תקין','Invalid code.'); _loading=false; }); return; }
    _show(upcoming.first.id, upcoming.first.data());
  }

  /// Padel/tennis join: read-check-write in one transaction so two players
  /// can never take the last spot at the same time.
  /// Returns null on success, or an error message.
  Future<String?> _joinCapped() async {
    final ref = FirebaseFirestore.instance.collection('bookings').doc(_booking!['id']);
    try {
      return await FirebaseFirestore.instance.runTransaction<String?>((txn) async {
        final snap = await txn.get(ref);
        if (!snap.exists) return tr('ההזמנה לא נמצאה', 'Booking not found');
        final data = snap.data()!;
        final players = List<String>.from((data['players'] as List?) ?? const []);
        final cap = (data['maxPlayers'] as num).toInt();
        if (players.contains(_myName)) return null;
        if (players.length >= cap) return tr('ההזמנה מלאה ($cap/$cap)', 'Booking full ($cap/$cap)');
        txn.update(ref, {
          'players': [...players, _myName],
          'playerIds': FieldValue.arrayUnion([FirebaseAuth.instance.currentUser?.uid ?? '']),
        });
        return null;
      });
    } catch (e) {
      return tr('שגיאה בהצטרפות, נסה שוב', 'Could not join, please try again');
    }
  }

  Future<void> _join() async {
    if (!await requireAccount(context) || !mounted) return;
    if (_booking!['maxPlayers'] != null) {
      setState(() { _loading=true; _error=''; });
      final err = await _joinCapped();
      if (err != null) { setState(() { _error=err; _loading=false; }); return; }
      final user = FirebaseAuth.instance.currentUser;
      try {
        await FirebaseFirestore.instance.collection('notifications').add({
          'userId': user?.uid,
          'title': tr('הצטרפת למשחק! 🎾','You joined a game! 🎾'),
          'body': tr('הצטרפת ל-${_booking!['stadiumName']} ב-${_booking!['day']} ${_booking!['date']} • ${_booking!['time']}', 'You joined ${_booking!['stadiumName']} on ${_booking!['day']} ${_booking!['date']} • ${_booking!['time']}'),
          'read': false, 'createdAt': DateTime.now().toIso8601String(),
        });
        await FirebaseFirestore.instance.collection('notifications').add({
          'userId': _booking!['userId'],
          'title': tr('שחקן חדש הצטרף! 👥','New player joined! 👥'),
          'body': tr('$_myName הצטרף למשחק שלך ב-${_booking!['stadiumName']}', '$_myName joined your game at ${_booking!['stadiumName']}'),
          'read': false, 'createdAt': DateTime.now().toIso8601String(),
        });
      } catch (_) {/* non-critical */}
      final p = List<String>.from((_booking!['players'] as List?) ?? const []);
      if (!p.contains(_myName)) p.add(_myName);
      setState(() { _booking = {..._booking!, 'players': p}; _success=tr('הצטרפת! 🎉',"You're in! 🎉"); _loading=false; _joined=true; });
      return;
    }
    // Football (unchanged).
    final p=(_booking!['players'] as List?)??[];
    if (p.length>=15) { setState(() { _error=tr('הקבוצה מלאה (15/15)','Team full (15/15)'); }); return; }
    setState(() { _loading=true; });
    await FirebaseFirestore.instance.collection('bookings').doc(_booking!['id']).update({
      'players': FieldValue.arrayUnion([_myName]),
      'playerIds': FieldValue.arrayUnion([FirebaseAuth.instance.currentUser?.uid ?? '']),
    });
    final user = FirebaseAuth.instance.currentUser;
    await FirebaseFirestore.instance.collection('notifications').add({
      'userId': user?.uid,
      'title': tr('הצטרפת למשחק! ⚽','You joined a game! ⚽'),
      'body': tr('הצטרפת ל-${_booking!['stadiumName']} ב-${_booking!['day']} ${_booking!['date']} • ${_booking!['time']}', 'You joined ${_booking!['stadiumName']} on ${_booking!['day']} ${_booking!['date']} • ${_booking!['time']}'),
      'read': false, 'createdAt': DateTime.now().toIso8601String(),
    });
    await FirebaseFirestore.instance.collection('notifications').add({
      'userId': _booking!['userId'],
      'title': tr('שחקן חדש הצטרף! 👥','New player joined! 👥'),
      'body': tr('$_myName הצטרף למשחק שלך ב-${_booking!['stadiumName']}', '$_myName joined your game at ${_booking!['stadiumName']}'),
      'read': false, 'createdAt': DateTime.now().toIso8601String(),
    });
    setState(() { _success=tr('הצטרפת! 🎉',"You're in! 🎉"); _loading=false; _joined=true; });
  }

  Future<void> _leave() async {
    setState(() { _loading=true; });
    await FirebaseFirestore.instance.collection('bookings').doc(_booking!['id']).update({
      'players': FieldValue.arrayRemove([_myName]),
      'playerIds': FieldValue.arrayRemove([FirebaseAuth.instance.currentUser?.uid ?? '']),
    });
    setState(() { _success=tr('הוסרת מההזמנה ✓','Removed ✓'); _loading=false; _joined=false; _booking=null; });
  }

  @override
  Widget build(BuildContext context) => Scaffold(backgroundColor: bgColor, appBar: PlayerAppBar(title: tr('הצטרף למשחק','JOIN GAME')),
    body: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(32), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 400), child: Column(children: [
      Icon(Icons.group_add_outlined, color: accentGreen, size: 56), const SizedBox(height: 16),
      if (_myName.trim().isNotEmpty)
      Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8), decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(8), border: Border.all(color: accentGreen.withValues(alpha: 0.3))),
        child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.person_outline, color: accentGreen, size: 16), const SizedBox(width: 6), Text('${tr('מצטרף כ','Joining as')}: $_myName', style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold, fontSize: 13))])),
      const SizedBox(height: 28),
      Text(tr('הכנס את הקוד שקיבלת מחבר','ENTER THE CODE A FRIEND SENT YOU'), style: TextStyle(color: textSecondary, fontSize: 11, letterSpacing: isHebrew ? 0 : 3)), const SizedBox(height: 12),
      TextField(controller: _ctrl, textAlign: TextAlign.center, style: TextStyle(color: accentGreen, fontSize: 32, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 12), keyboardType: TextInputType.number, maxLength: 4,
        decoration: InputDecoration(hintText: '0000', hintStyle: TextStyle(color: mutedIcon, fontSize: 32, letterSpacing: 12), filled: true, fillColor: cardColor, counterText: '',
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: borderColor)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: borderColor)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: accentGreen, width: 1.5)))),
      const SizedBox(height: 16),
      if (_error.isNotEmpty) _errBox(_error),
      if (_success.isNotEmpty) Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)), child: Text(_success, style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold))),
      if (_booking==null&&_success.isEmpty) ...[
        const SizedBox(height: 16),
        SizedBox(width: double.infinity, height: 52, child: ElevatedButton(onPressed: _loading?null:_find,
          style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor, iconColor: bgColor, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
          child: _loading?SizedBox(width:20,height:20,child:CircularProgressIndicator(color:bgColor,strokeWidth:2)):Text(tr('חפש הזמנה','FIND BOOKING'), style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 2)))),
      ],
      if (_booking!=null) ...[
        const SizedBox(height: 20),
        Container(width: double.infinity, padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(14), border: Border.all(color: accentGreen.withValues(alpha: 0.3))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_booking!['stadiumName']??'', style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900, fontSize: 16)),
            const SizedBox(height: 4),
            Text('${_booking!['day']} ${_booking!['date']} • ${_booking!['time']}', style: TextStyle(color: textSecondary, fontSize: 13)),
            Text('${tr('מארגן','Organizer')}: ${_booking!['userName']??''}', style: TextStyle(color: textSecondary, fontSize: 12)),
            const SizedBox(height: 8),
            Semantics(identifier: 'join_players_count', container: true, child: Text('${tr('שחקנים','Players')}: ${(_booking!['players'] as List?)?.length??0}/${_booking!['maxPlayers'] ?? 15}', style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold))),
          ])),
        const SizedBox(height: 14),
        if (_success.isEmpty) ...[
          if (!_joined) SizedBox(width: double.infinity, height: 52, child: ElevatedButton(onPressed: _loading?null:_join,
            style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor, iconColor: bgColor, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
            child: Text(tr('הצטרף לקבוצה','JOIN TEAM'), style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 2)))),
          if (_joined) ...[
            Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(10), border: Border.all(color: accentGreen.withValues(alpha: 0.3))),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(Icons.check_circle_outline, color: accentGreen), const SizedBox(width: 8), Text(tr('אתה בתוך המשחק',"You're in this game"), style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold))])),
            const SizedBox(height: 10),
            SizedBox(width: double.infinity, height: 46, child: TextButton(onPressed: _loading?null:_leave,
              style: TextButton.styleFrom(backgroundColor: Colors.red.withValues(alpha: 0.08), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: Colors.red.withValues(alpha: 0.3)))),
              child: Text(tr('עזוב משחק','LEAVE GAME'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w900)))),
          ],
        ],
      ],
    ])))),
  );
}

// ==================== PROFILE ====================
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late Future<List<dynamic>> _future;
  static final _memory = TabMemory<List<dynamic>>();

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null && !user.emailVerified) {
      _refreshVerified(user).then((ok) { if (ok && mounted) setState(() {}); }).catchError((_) {});
    }
    _future = Future.wait([
      FirebaseFirestore.instance.collection('users').doc(user?.uid).get(),
      FirebaseFirestore.instance.collection('bookings').where('userId', isEqualTo: user?.uid).get(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final init = (user?.displayName ?? user?.email ?? 'P').substring(0, 1).toUpperCase();

    return Scaffold(
      backgroundColor: bgColor,
      appBar: PlayerAppBar(title: tr('פרופיל', 'PROFILE')),
      body: FutureBuilder<List<dynamic>>(
        future: _future,
        builder: (ctx, snap) {
          if (snap.hasData) _memory.save(snap.data!);
          final waiting = snap.connectionState == ConnectionState.waiting;
          final results = snap.hasData ? snap.data : (waiting ? _memory.value : null);
          if (waiting && results == null) {
            return Center(child: CircularProgressIndicator(color: accentGreen));
          }
          final userDoc = results?[0] as DocumentSnapshot<Map<String, dynamic>>?;
          final bookingsSnap = results?[1] as QuerySnapshot<Map<String, dynamic>>?;
          final data = userDoc?.data() ?? <String, dynamic>{};
          final total = bookingsSnap?.docs.length ?? 0;

          final name = (data['name'] as String?) ?? user?.displayName ?? '';
          final email = (data['email'] as String?) ?? user?.email ?? '';
          final phone = (data['phone'] as String?) ?? '';
          final dob = (data['dob'] as String?) ?? '';
          final gender = (data['gender'] as String?) ?? '';
          final city = (data['city'] as String?) ?? '';

          return RefreshIndicator(
            color: accentGreen,
            backgroundColor: cardColor,
            onRefresh: () async => setState(_refresh),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // PROFILE CARD
                Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: cardColor,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: borderColor),
                  ),
                  child: Column(
                    children: [
                      Container(
                        width: 80, height: 80,
                        decoration: BoxDecoration(
                          color: accentGreen.withValues(alpha: 0.15),
                          shape: BoxShape.circle,
                          border: Border.all(color: accentGreen.withValues(alpha: 0.4), width: 2),
                        ),
                        child: Center(
                          child: Text(
                            init,
                            style: TextStyle(color: accentGreen, fontSize: 34, fontWeight: FontWeight.w900),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        name.isNotEmpty ? name : tr('שחקן', 'Player'),
                        style: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900),
                      ),
                      const SizedBox(height: 4),
                      if (user?.emailVerified == false)
                        Container(
                          margin: const EdgeInsets.only(top: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: colorWarning.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: colorWarning.withValues(alpha: 0.3)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.warning_amber_rounded, color: colorWarning, size: 12),
                              const SizedBox(width: 4),
                              Text(
                                tr('אימייל לא אומת', 'Email not verified'),
                                style: TextStyle(color: colorWarning, fontSize: 10, fontWeight: FontWeight.w800),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),

                const SizedBox(height: 20),
                _secTitle(tr('פרטים אישיים', 'PERSONAL DETAILS')),
                const SizedBox(height: 12),
                _infoRow(Icons.email_outlined, tr('אימייל', 'Email'), email),
                if (phone.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _infoRow(Icons.phone_outlined, tr('טלפון', 'Phone'), phone),
                ],
                if (dob.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _infoRow(Icons.cake_outlined, tr('תאריך לידה', 'Date of Birth'), dob),
                ],
                if (gender.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _infoRow(Icons.person_outline, tr('מין', 'Gender'), _genderLabel(gender)),
                ],
                if (city.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _infoRow(Icons.location_city_outlined, tr('עיר', 'City'), city),
                ],

                const SizedBox(height: 20),
                _secTitle(tr('סטטיסטיקות', 'STATS')),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _statCard(tr('הזמנות', 'BOOKINGS'), '$total', Icons.calendar_month, accentGreen),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _statCard(tr('מגרשים ששיחקת בהם', 'COURTS PLAYED'),
                        '${{for (final d in bookingsSnap?.docs ?? const []) (d.data() as Map<String, dynamic>)['stadiumName']}.length}',
                        Icons.sports_soccer, Colors.blue),
                    ),
                  ],
                ),

                const SizedBox(height: 24),
                _secTitle(tr('חשבון', 'ACCOUNT')),
                const SizedBox(height: 12),
                _menuItem(Icons.edit_outlined, tr('ערוך פרטים', 'Edit Details'), accentGreen, () async {
                  final changed = await Navigator.push<bool>(
                    context,
                    MaterialPageRoute(builder: (_) => EditProfileScreen(initial: data)),
                  );
                  if (changed == true && mounted) setState(_refresh);
                }),
                const SizedBox(height: 10),
                _menuItem(Icons.calendar_month_outlined, tr('ההזמנות שלי', 'My Bookings'), accentGreen,
                    () => openPlayerTab(context, 1)),
                if (venues.any((v) => v['hasTraining'] == true)) ...[
                  const SizedBox(height: 10),
                  _menuItem(Icons.school_outlined, tr('הילדים והרישומים שלי', 'My kids & sign-ups'), colorInfo,
                      () => navigateTo(context, const MySchoolScreen())),
                ],
                const SizedBox(height: 10),
                _menuItem(Icons.notifications_active_outlined, tr('התראות', 'Notifications'), accentAmber,
                    () => openPushSettings(context)),
                const SizedBox(height: 10),
                _menuItem(Icons.contact_support_outlined, tr('צור קשר', 'Contact Us'), accentAmber,
                    () => navigateTo(context, const ContactScreen())),
                const SizedBox(height: 10),
                _menuItem(Icons.logout, tr('יציאה', 'Sign Out'), Colors.red, () => _signOut(context)),
                const SizedBox(height: spaceLg),
                Center(child: privacyLink(context)),
                Center(child: Semantics(
                  identifier: 'profile_delete_account',
                  button: true,
                  container: true,
                  child: TextButton.icon(
                    onPressed: () => deleteMyAccount(context),
                    icon: Icon(Icons.delete_forever_outlined, size: 18, color: colorError.withValues(alpha: 0.8)),
                    label: Text(tr('מחק את החשבון שלי', 'Delete my account'),
                      style: TextStyle(color: colorError.withValues(alpha: 0.8), fontSize: 13, fontWeight: FontWeight.w700)),
                  ),
                )),
              ],
            ),
          );
        },
      ),
    );
  }

  String _genderLabel(String code) {
    switch (code) {
      case 'male':   return tr('זכר', 'Male');
      case 'female': return tr('נקבה', 'Female');
      case 'other':  return tr('אחר', 'Other');
      default:       return code;
    }
  }

  Widget _infoRow(IconData icon, String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          Container(
            width: 36, height: 36,
            decoration: BoxDecoration(
              color: accentGreen.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: accentGreen, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: isHebrew ? 0 : 1),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _menuItem(IconData icon, String label, Color color, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
      child: Row(children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: 14),
        Text(label, style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
        const Spacer(),
        const Icon(Icons.arrow_forward_ios, color: Color(0xFF444444), size: 12),
      ]),
    ),
  );
}

// ==================== EDIT PROFILE ====================
class EditProfileScreen extends StatefulWidget {
  final Map<String, dynamic> initial;
  /// After a sign-in that gave no phone number (Google): same form, with a
  /// title asking the player to complete their details.
  final bool completing;
  const EditProfileScreen({super.key, required this.initial, this.completing = false});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _dobCtrl;
  late final TextEditingController _cityCtrl;
  String? _gender;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl  = TextEditingController(text: (widget.initial['name'] as String?) ?? '');
    _phoneCtrl = TextEditingController(text: (widget.initial['phone'] as String?) ?? '');
    _dobCtrl   = TextEditingController(text: (widget.initial['dob'] as String?) ?? '');
    _cityCtrl  = TextEditingController(text: (widget.initial['city'] as String?) ?? '');
    _gender    = (widget.initial['gender'] as String?);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _dobCtrl.dispose();
    _cityCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDob() async {
    final now = DateTime.now();
    DateTime initial = DateTime(now.year - 20, now.month, now.day);
    if (_dobCtrl.text.isNotEmpty) {
      try {
        final p = _dobCtrl.text.split('/');
        if (p.length == 3) {
          initial = DateTime(int.parse(p[2]), int.parse(p[1]), int.parse(p[0]));
        }
      } catch (_) {}
    }
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1920),
      lastDate: DateTime(now.year - 5),
      // Start on the year list: picking 2000 is one tap, not 25 years of months.
      initialDatePickerMode: DatePickerMode.year,
      builder: (ctx, child) => Theme(
        data: appThemeData(),
        child: child!,
      ),
    );
    if (picked != null) {
      _dobCtrl.text = '${picked.day.toString().padLeft(2, '0')}/${picked.month.toString().padLeft(2, '0')}/${picked.year}';
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final user = FirebaseAuth.instance.currentUser;
      final name = cleanPersonName(_nameCtrl.text);
      await user?.updateDisplayName(name);
      await FirebaseFirestore.instance.collection('users').doc(user!.uid).set({
        'name':  name,
        'phone': _phoneCtrl.text.trim(),
        'dob':   _dobCtrl.text.trim(),
        'gender': _gender ?? '',
        'city':  _cityCtrl.text.trim(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      await user.reload();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('הפרטים נשמרו ✓', 'Details saved ✓')),
        backgroundColor: accentGreen,
        duration: const Duration(seconds: 2),
      ));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('שגיאה בשמירה', 'Error saving')),
        backgroundColor: colorError,
      ));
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
      appBar: PlayerAppBar(title: widget.completing ? tr('השלמת פרטים', 'Complete your details') : tr('ערוך פרטים', 'Edit Details')),
      body: SafeArea(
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(spaceLg),
                      decoration: BoxDecoration(
                        color: cardColor,
                        borderRadius: BorderRadius.circular(radiusXl),
                        border: Border.all(color: borderColor),
                      ),
                      child: Column(children: [
                        appTextField(
                          controller: _nameCtrl,
                          label: tr('שם מלא', 'Full Name'),
                          icon: Icons.person_outline,
                          validator: (v) => (v == null || v.isEmpty) ? tr('שדה חובה', 'Required') : null,
                        ),
                        const SizedBox(height: spaceMd),
                        appTextField(
                          controller: _phoneCtrl,
                          label: tr('טלפון', 'Phone'),
                          icon: Icons.phone_outlined,
                          keyboardType: TextInputType.phone,
                          validator: (v) => (v == null || v.trim().isEmpty) ? tr('שדה חובה', 'Required') : null,
                        ),
                        const SizedBox(height: spaceMd),
                        // Finishing sign-up asks only what booking needs.
                        if (!widget.completing) ...[
                          appTextField(
                            controller: _dobCtrl,
                            label: tr('תאריך לידה (לא חובה)', 'Date of birth (optional)'),
                            icon: Icons.cake_outlined,
                            readOnly: true,
                            onTap: _pickDob,
                          ),
                          const SizedBox(height: spaceMd),
                          _genderDropdown(),
                          const SizedBox(height: spaceMd),
                        ],
                        CityField(
                          controller: _cityCtrl,
                          label: tr('עיר', 'City'),
                          identifier: 'profile_city',
                        ),
                        const SizedBox(height: spaceLg),
                        appPrimaryButton(
                          label: _saving ? tr('שומר...', 'Saving...') : tr('שמור', 'Save'),
                          icon: _saving ? null : Icons.save_outlined,
                          onPressed: _saving ? null : _save,
                        ),
                      ]),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _genderDropdown() {
    return DropdownButtonFormField<String>(
      value: _gender == null || _gender!.isEmpty ? null : _gender,
      dropdownColor: cardColor,
      style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w500),
      decoration: InputDecoration(
        labelText: tr('מין', 'Gender'),
        prefixIcon: Icon(Icons.wc_outlined, color: textSecondary, size: 20),
        labelStyle: TextStyle(color: textSecondary, fontSize: 13),
        filled: true,
        fillColor: cardColor,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: accentGreen, width: 2)),
      ),
      items: [
        DropdownMenuItem(value: 'male',   child: Text(tr('זכר',  'Male'))),
        DropdownMenuItem(value: 'female', child: Text(tr('נקבה', 'Female'))),
        DropdownMenuItem(value: 'other',  child: Text(tr('אחר',  'Other'))),
      ],
      onChanged: (v) => setState(() => _gender = v),
    );
  }
}

// ==================== MY BOOKINGS ====================
class MyBookingsScreen extends StatefulWidget {
  const MyBookingsScreen({super.key});
  @override State<MyBookingsScreen> createState() => _MyBookingsScreenState();
}
class _MyBookingsScreenState extends State<MyBookingsScreen> with SingleTickerProviderStateMixin {
  static final _memory = TabMemory<List<QuerySnapshot>>();
  late TabController _tab;
  late Future<List<QuerySnapshot>> _future;

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 2, vsync: this);
    _refresh();
  }

  void _refresh() {
    final user = FirebaseAuth.instance.currentUser;
    final myName = user?.displayName ?? user?.email ?? '';
    final col = FirebaseFirestore.instance.collection('bookings');
    _future = Future.wait([
      col.where('userId', isEqualTo: user?.uid).get(),
      if (myName.isNotEmpty) col.where('players', arrayContains: myName).get(),
      if (user != null) col.where('playerIds', arrayContains: user.uid).get(),
    ]).timeout(const Duration(seconds: 20));
  }

  Future<void> _cancelBooking(String docId) async {
    try {
      await FirebaseFirestore.instance.collection('bookings').doc(docId).delete();
      if (!mounted) return;
      setState(_refresh);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('ההזמנה בוטלה ✓', 'Booking cancelled ✓')),
        backgroundColor: accentGreen,
        duration: const Duration(seconds: 2),
      ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('שגיאה בביטול', 'Error cancelling')),
        backgroundColor: colorError,
      ));
    }
  }

  Future<void> _leaveGame(String docId, String myName) async {
    try {
      await FirebaseFirestore.instance.collection('bookings').doc(docId).update({
        'players': FieldValue.arrayRemove([myName]),
        'playerIds': FieldValue.arrayRemove([FirebaseAuth.instance.currentUser?.uid ?? '']),
      });
      if (!mounted) return;
      setState(_refresh);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('עזבת את המשחק ✓', 'Left the game ✓')),
        backgroundColor: colorWarning,
        duration: const Duration(seconds: 2),
      ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('שגיאה בעזיבה', 'Error leaving')),
        backgroundColor: colorError,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final myName = user?.displayName ?? user?.email ?? '';
    return Scaffold(backgroundColor: bgColor,
      appBar: PlayerAppBar(
        title: tr('ההזמנות שלי','MY BOOKINGS'),
        bottom: TabBar(
          controller: _tab,
          indicatorColor: accentGreen,
          labelColor: accentGreen,
          unselectedLabelColor: textSecondary,
          tabs: [Tab(text: tr('עתידיות 📅','Upcoming 📅')), Tab(text: tr('היסטוריה 📖','History 📖'))],
        ),
      ),
      body: RefreshIndicator(
        color: accentGreen,
        backgroundColor: cardColor,
        onRefresh: () async => setState(_refresh),
        child: FutureBuilder(
          future: _future,
          builder: (ctx, AsyncSnapshot<List<QuerySnapshot>> snap) {
          if (snap.hasData) _memory.save(snap.data!);
          final waiting = snap.connectionState == ConnectionState.waiting;
          final results = snap.hasData ? snap.data : (waiting ? _memory.value : null);
          if (waiting && results == null) return Center(child: CircularProgressIndicator(color: accentGreen));
          if (results == null) return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.wifi_off_rounded, color: mutedIcon, size: 56),
            const SizedBox(height: 12),
            Text(tr('לא הצלחנו לטעון את ההזמנות', "Couldn't load your bookings"), style: TextStyle(color: textSecondary, fontSize: 15)),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              onPressed: () => setState(_refresh),
              style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: onAccent, iconColor: onAccent),
              icon: const Icon(Icons.refresh_rounded),
              label: Text(tr('נסה שוב', 'Try again')),
            ),
          ]));
          final Map<String, QueryDocumentSnapshot> map = {};
          for (final q in results) { for (final d in q.docs) map[d.id] = d; }
          final docs = map.values.toList();
          final now = DateTime.now();
          final upcoming = <QueryDocumentSnapshot>[];
          final past = <QueryDocumentSnapshot>[];
          for (final doc in docs) {
            final b = doc.data() as Map<String,dynamic>;
            try {
              final parts = (b['date'] as String).split('/');
              final h = int.parse((b['time'] as String).split(':')[0]);
              final bookingDate = DateTime(now.year, int.parse(parts[1]), int.parse(parts[0]), h);
              if (bookingDate.isAfter(now)) { upcoming.add(doc); } else { past.add(doc); }
            } catch(_) { upcoming.add(doc); }
          }
          return TabBarView(controller: _tab, children: [
            Column(children: [
              const MyFixedSlotsCard(),
              Expanded(child: _buildList(context, upcoming, myName, user, tr('אין הזמנות עתידיות','No upcoming bookings'))),
            ]),
            _buildList(context, past, myName, user, tr('אין היסטוריה','No booking history'), isPast: true),
          ]);
        },
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context, List<QueryDocumentSnapshot> docs, String myName, User? user, String emptyMsg, {bool isPast = false}) {
    if (docs.isEmpty) return Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      Icon(isPast ? Icons.history : Icons.calendar_today_outlined, color: mutedIcon, size: 64),
      const SizedBox(height: 16),
      Text(emptyMsg, style: TextStyle(color: textSecondary, fontSize: 16))]));

    return ListView.builder(padding: const EdgeInsets.all(16), itemCount: docs.length, addAutomaticKeepAlives: false, addRepaintBoundaries: true, itemBuilder: (ctx, i) {
      final doc = docs[i]; final b = doc.data() as Map<String,dynamic>;
      final players = (b['players'] as List?)??[]; final isOrg = b['userId']==user?.uid;
      bool canCancel = !isPast;
      if (!isPast) {
        try { final parts=(b['date'] as String).split('/'); final h=int.parse((b['time'] as String).split(':')[0]); final now=DateTime.now(); canCancel=DateTime(now.year,int.parse(parts[1]),int.parse(parts[0]),h).difference(now).inHours>=3; } catch(_) {}
      }
      return Container(margin: const EdgeInsets.only(bottom: 14), decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(16),
        border: Border.all(color: isPast ? borderColor : isOrg?accentGreen.withValues(alpha: 0.3):Colors.blue.withValues(alpha: 0.2))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(color: isPast ? bgMuted : isOrg?accentGreen.withValues(alpha: 0.08):Colors.blue.withValues(alpha: 0.06), borderRadius: const BorderRadius.vertical(top: Radius.circular(16))),
            child: Row(children: [
              Icon(isPast ? Icons.history : (isOrg?Icons.star_outline:Icons.sports_soccer), color: isPast ? textSecondary : (isOrg?accentAmber:Colors.blue), size: 14),
              const SizedBox(width: 6),
              Text(isPast ? tr('הסתיים','COMPLETED') : (isOrg?tr('מארגן','ORGANIZER'):tr('שחקן','PLAYER')),
                style: TextStyle(color: isPast ? textSecondary : (isOrg?accentAmber:Colors.blue), fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 2)),
              const Spacer(),
              if (isOrg) Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(6)), child: Text(b['bookingCode']??'', style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900, letterSpacing: 3, fontSize: 13))),
              if (isOrg && !isPast) ...[
                const SizedBox(width: 8),
                Semantics(
                  identifier: 'booking_share',
                  button: true,
                  container: true,
                  child: GestureDetector(
                    onTap: () => showDialog(context: context, builder: (dialogContext) => AlertDialog(
                      scrollable: true,
                      backgroundColor: cardColor,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                      content: BookingSharePanel(bookingId: doc.id, code: (b['bookingCode'] ?? '').toString(), summary: '${b['stadiumName'] ?? ''} • ${b['day'] ?? ''} ${b['date'] ?? ''} • ${b['time'] ?? ''}'),
                      actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(tr('סגור', 'Close'), style: TextStyle(color: textSecondary)))],
                    )),
                    child: Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(6), border: Border.all(color: accentGreen.withValues(alpha: 0.3))),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.share_outlined, color: accentGreen, size: 12), const SizedBox(width: 4), Text(tr('שתף','Share'), style: TextStyle(color: accentGreen, fontSize: 11, fontWeight: FontWeight.bold))])),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              GestureDetector(
                onTap: () => showBookingDetails(context, b),
                child: Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), decoration: BoxDecoration(color: Colors.blue.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(6), border: Border.all(color: Colors.blue.withValues(alpha: 0.3))),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.info_outline, color: Colors.blue, size: 12), const SizedBox(width: 4), Text(tr('פרטים','Details'), style: const TextStyle(color: Colors.blue, fontSize: 11, fontWeight: FontWeight.bold))])),
              ),
            ])),
          Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(b['stadiumName']??'', style: TextStyle(color: isPast ? textSecondary : textPrimary, fontWeight: FontWeight.w900, fontSize: 16)),
            const SizedBox(height: 6),
            Row(children: [Icon(Icons.calendar_today_outlined,color:textSecondary,size:13),const SizedBox(width:4),Text('${b['day']} ${b['date']}',style:TextStyle(color:textSecondary,fontSize:12)),const SizedBox(width:12),Icon(Icons.access_time_outlined,color:textSecondary,size:13),const SizedBox(width:4),Text(b['time']??'', textDirection: TextDirection.ltr,style:TextStyle(color:textSecondary,fontSize:12))]),
            const SizedBox(height: 4),
            // "₪200 · שעתיים" rather than the stored "₪200/2h".
            Text(b['durationMinutes'] is int
                    ? '₪${bookingAmount(b)} · ${slotLengthLabel(b['durationMinutes'] as int)}'
                    : (b['price'] ?? '').toString(),
              style: TextStyle(color: isPast ? textSecondary : accentGreen, fontSize: 13, fontWeight: FontWeight.bold)),
            if (!isPast && bookingStart(b) != null) ...[
              const SizedBox(height: 6),
              GameCountdown(start: bookingStart(b)!, durationMinutes: (b['durationMinutes'] as int?) ?? 60),
            ],
            if (players.isNotEmpty) ...[const SizedBox(height:8),Text('${tr('שחקנים','Players')}: ${players.length}/${b['maxPlayers'] ?? 15}', style: TextStyle(color: textSecondary, fontSize: 12))],
            if (isOrg && b['payMethod'] != null) ...[
              const SizedBox(height: 8),
              if (bookingPaid(b))
                Text(tr('שולם ✓', 'Paid ✓'), style: TextStyle(color: accentGreen, fontSize: 13, fontWeight: FontWeight.w900))
              else ...[
                if (bookingPayState(b) == 'partial')
                  Text(tr('שילמת ₪${bookingPaidAmount(b)} · נשאר ₪${bookingMissingAmount(b)}',
                          'You paid ₪${bookingPaidAmount(b)} · ₪${bookingMissingAmount(b)} left'),
                    style: TextStyle(color: colorWarning, fontSize: 13, fontWeight: FontWeight.w900)),
                if (b['payMethod'] == 'paybox')
                  Padding(padding: const EdgeInsets.only(top: 4), child: Text(
                    tr('בהערה בתשלום כתוב: ${b['bookingCode'] ?? ''}', 'In the payment note write: ${b['bookingCode'] ?? ''}'),
                    style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w700))),
              ],
              if (bookingPaid(b))
                const SizedBox.shrink()
              else if (b['payMethod'] == 'paybox' && !isPast)
                Semantics(identifier: 'my_booking_pay_${doc.id}', button: true, container: true, child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () => openPaybox(context, stadiumById((b['stadiumId'] as String?) ?? '')),
                    icon: const Icon(Icons.phone_iphone, size: 18),
                    label: Text(bookingPayState(b) == 'partial'
                        ? tr('שלם את היתרה ₪${bookingMissingAmount(b)} ב-PayBox', 'Pay the ₪${bookingMissingAmount(b)} left with PayBox')
                        : tr('שלם ₪${bookingAmount(b)} ב-PayBox', 'Pay ₪${bookingAmount(b)} with PayBox'),
                      style: const TextStyle(fontWeight: FontWeight.w900)),
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF00A3E0), foregroundColor: Colors.white, iconColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                  ),
                ))
              else if (bookingPayState(b) != 'partial')
                Text(tr('לתשלום ₪${bookingAmount(b)} · ${payMethodLabel(b['payMethod'] as String?)}',
                        'To pay ₪${bookingAmount(b)} · ${payMethodLabel(b['payMethod'] as String?)}'),
                  style: TextStyle(color: colorWarning, fontSize: 12, fontWeight: FontWeight.w800)),
            ],
            if (!isPast) ...[
              const SizedBox(height: 12),
              if (isOrg) SizedBox(width: double.infinity, child: TextButton(onPressed: canCancel?() async {
                final ok=await showDialog<bool>(context:context,builder:(_)=>AlertDialog(backgroundColor:cardColor,
                  title:Text(tr('ביטול הזמנה?','Cancel Booking?'),style:TextStyle(color:textPrimary,fontWeight:FontWeight.bold)),
                  content:Text(tr('זה יבטל את ההזמנה לכל השחקנים.','This cancels for all players.'),style:TextStyle(color:textSecondary)),
                  actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:Text(tr('השאר','KEEP'),style:TextStyle(color:textSecondary))),TextButton(onPressed:()=>Navigator.pop(context,true),child:Text(tr('בטל','CANCEL'),style:const TextStyle(color:Colors.red,fontWeight:FontWeight.bold)))]));
                if (ok==true) await _cancelBooking(doc.id);
              }:null,
                style:TextButton.styleFrom(backgroundColor:canCancel?Colors.red.withValues(alpha:0.08):bgMuted,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(8),side:BorderSide(color:canCancel?Colors.red.withValues(alpha:0.3):borderColor))),
                child:Text(canCancel?tr('בטל הזמנה','CANCEL BOOKING'):tr('לא ניתן לבטל (פחות מ-3 שעות)','CANNOT CANCEL (< 3 HRS)'),style:TextStyle(color:canCancel?Colors.red:const Color(0xFF444444),fontSize:12,fontWeight:FontWeight.w900))))
              else SizedBox(width:double.infinity,child:TextButton(onPressed:canCancel?()async{await _leaveGame(doc.id, myName);}:null,
                style:TextButton.styleFrom(backgroundColor:canCancel?colorWarning.withValues(alpha:0.08):bgMuted,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(8),side:BorderSide(color:canCancel?colorWarning.withValues(alpha:0.3):borderColor))),
                child:Text(canCancel?tr('עזוב משחק','LEAVE GAME'):tr('לא ניתן לעזוב (פחות מ-3 שעות)','CANNOT LEAVE (< 3 HRS)'),style:TextStyle(color:canCancel?colorWarning:const Color(0xFF444444),fontSize:12,fontWeight:FontWeight.w900)))),
            ],
          ])),
        ]));
    });
  }
}

// ==================== NOTIFICATIONS ====================
class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return Scaffold(backgroundColor: bgColor, appBar: PlayerAppBar(title: tr('התראות','NOTIFICATIONS')),
      body: StreamBuilder(
        stream: FirebaseFirestore.instance.collection('notifications').where('userId', isEqualTo: uid).orderBy('createdAt', descending: true).snapshots(),
        builder: (ctx, snap) {
          if (!snap.hasData) return Center(child: CircularProgressIndicator(color: accentGreen));
          final docs = snap.data!.docs;
          if (docs.isEmpty) return Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.notifications_none, color: mutedIcon, size: 64), const SizedBox(height: 16),
            Text(tr('אין התראות','No notifications'), style: TextStyle(color: textSecondary, fontSize: 16)),
          ]));
          return ListView.builder(padding: const EdgeInsets.all(16), itemCount: docs.length, addAutomaticKeepAlives: false, addRepaintBoundaries: true, itemBuilder: (ctx, i) {
            final n = docs[i].data(); final isRead = n['read'] == true;
            return GestureDetector(
              onTap: () => FirebaseFirestore.instance.collection('notifications').doc(docs[i].id).update({'read': true}),
              child: Container(margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: isRead ? cardColor : accentGreen.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(12), border: Border.all(color: isRead ? borderColor : accentGreen.withValues(alpha: 0.3))),
                child: Row(children: [
                  Container(width: 36, height: 36, decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.1), shape: BoxShape.circle), child: Icon(Icons.notifications_outlined, color: accentGreen, size: 18)),
                  const SizedBox(width: 12),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(n['title'] ?? '', style: TextStyle(color: isRead ? textSecondary : textPrimary, fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 2),
                    Text(n['body'] ?? '', style: TextStyle(color: textSecondary, fontSize: 12)),
                  ])),
                  if (!isRead) Container(width: 8, height: 8, decoration: BoxDecoration(color: accentGreen, shape: BoxShape.circle)),
                ]),
              ),
            );
          });
        },
      ),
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
          _dialogTf(nameCtrl,   tr('שם (עברית)',  'Name (Hebrew)'),  Icons.label_outline),
          const SizedBox(height: 10),
          _dialogTf(nameEnCtrl, tr('שם (אנגלית)', 'Name (English)'), Icons.label_outline),
          const SizedBox(height: 10),
          _dialogTf(priceCtrl,  tr('מחיר', 'Price'), Icons.attach_money, type: TextInputType.number),
          const SizedBox(height: 14),
          Text(tr('אייקון', 'Icon'), style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: icons.map((ic) {
            final isSel = selIcon == ic;
            return GestureDetector(
              onTap: () => setS(() => selIcon = ic),
              child: Container(padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: isSel ? accentGreen.withValues(alpha: 0.15) : bgColor, borderRadius: BorderRadius.circular(8), border: Border.all(color: isSel ? accentGreen : borderColor)),
                child: Icon(_iconForType(ic), color: isSel ? accentGreen : textSecondary, size: 22)),
            );
          }).toList()),
          const SizedBox(height: 14),
          Text(tr('צבע', 'Color'), style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: colors.map((c) {
            final isSel = selColor == c;
            final col = _colorForType(c);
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
      actions: [IconButton(icon: Icon(Icons.add_circle_outline, color: accentGreen), onPressed: () => _showTypeDialog()), _langButton(context)],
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
          _secTitle(tr('סוגי הזמנות', 'BOOKING TYPES')), const SizedBox(height: 12),
          ...docs.map((doc) {
            final t = doc.data();
            final col = _colorForType(t['color'] as String?);
            return ClipRRect(borderRadius: BorderRadius.circular(12), child: Container(
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(color: cardColor, border: Border.all(color: borderColor)),
              child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Container(width: 3, color: col),
                Expanded(child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  leading: Container(width: 40, height: 40, decoration: BoxDecoration(color: col.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)), child: Icon(_iconForType(t['icon'] as String?), color: col, size: 20)),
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

// ==================== TRAINING REGISTRATIONS (ADMIN) ====================
class TrainingRegistrationsScreen extends StatefulWidget {
  final String groupId, groupName;
  /// Court admins may only list their own courts' registrations (rules).
  final String? stadiumId;
  const TrainingRegistrationsScreen({super.key, required this.groupId, required this.groupName, this.stadiumId});
  @override State<TrainingRegistrationsScreen> createState() => _TrainingRegistrationsScreenState();
}

class _TrainingRegistrationsScreenState extends State<TrainingRegistrationsScreen> {

  Future<void> _confirmPayment(BuildContext ctx, String docId, Map<String, dynamic> r, {bool addMode = false}) async {
    final amountCtrl = TextEditingController(text: '${r['amount'] ?? ''}');
    final noteCtrl   = TextEditingController();
    String method = 'bank';
    bool saving = false;

    await showDialog(
      context: ctx,
      builder: (_) => StatefulBuilder(builder: (dCtx, setS) => Dialog(
        backgroundColor: cardColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: SingleChildScrollView(padding: const EdgeInsets.all(20), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(addMode ? tr('הוסף תשלום', 'Add Payment') : tr('אישור תשלום', 'Confirm Payment'),
            style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 4),
          Text(r['childName'] ?? '', style: const TextStyle(color: Colors.teal, fontSize: 13)),
          const SizedBox(height: 16),
          _dialogTf(amountCtrl, tr('סכום (₪)', 'Amount (₪)'), Icons.attach_money, type: TextInputType.number),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(color: bgColor, borderRadius: BorderRadius.circular(10), border: Border.all(color: borderColor)),
            child: DropdownButton<String>(
              value: method, isExpanded: true, dropdownColor: cardColor, underline: const SizedBox(),
              items: [
                DropdownMenuItem(value: 'bank', child: Text(tr('העברה בנקאית', 'Bank Transfer'), style: TextStyle(color: textPrimary))),
                DropdownMenuItem(value: 'visa', child: Text(tr('ויזה / כרטיס', 'Visa / Card'),   style: TextStyle(color: textPrimary))),
                DropdownMenuItem(value: 'cash', child: Text(tr('מזומן', 'Cash'),                 style: TextStyle(color: textPrimary))),
              ],
              onChanged: (v) => setS(() => method = v!),
            ),
          ),
          const SizedBox(height: 10),
          _dialogTf(noteCtrl, tr('הערה (אופציונלי)', 'Note (optional)'), Icons.notes_outlined),
          const SizedBox(height: 20),
          Row(children: [
            Expanded(child: TextButton(onPressed: () => Navigator.pop(dCtx), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary)))),
            const SizedBox(width: 10),
            Expanded(child: ElevatedButton(
              onPressed: saving ? null : () async {
                setS(() => saving = true);
                final now = DateTime.now().toIso8601String();
                try {
                  final update = <String, dynamic>{
                    'paymentHistory': FieldValue.arrayUnion([{
                      'date': now, 'amount': int.tryParse(amountCtrl.text.trim()) ?? r['amount'],
                      'method': method, 'note': noteCtrl.text.trim(),
                    }]),
                  };
                  if (!addMode) {
                    update['status'] = 'paid'; update['paidAt'] = now; update['paymentMethod'] = method;
                  }
                  await FirebaseFirestore.instance.collection('training_registrations').doc(docId).update(update);
                  if (!addMode && (r['parentUserId'] as String?)?.isNotEmpty == true) {
                    await FirebaseFirestore.instance.collection('notifications').add({
                      'userId': r['parentUserId'],
                      'title':  tr('תשלום התקבל ✅', 'Payment Received ✅'),
                      'body':   tr('הרישום של ${r['childName']} פעיל!', 'Registration for ${r['childName']} is now active!'),
                      'read': false, 'createdAt': now,
                    });
                  }
                  if (dCtx.mounted) Navigator.pop(dCtx);
                } catch (e) {
                  setS(() => saving = false);
                  if (dCtx.mounted) ScaffoldMessenger.of(dCtx).showSnackBar(SnackBar(content: Text('$e'), backgroundColor: Colors.red));
                }
              },
              style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor),
              child: saving
                ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: bgColor, strokeWidth: 2))
                : Text(addMode ? tr('שמור', 'SAVE') : tr('אשר', 'CONFIRM'), style: const TextStyle(fontWeight: FontWeight.w900)),
            )),
          ]),
        ])),
      )),
    );
  }

  Future<void> _cancelReg(BuildContext ctx, String docId, String groupId, String childName) async {
    final ok = await showDialog<bool>(context: ctx, builder: (_) => AlertDialog(
      backgroundColor: cardColor,
      title: Text(tr('בטל רישום?', 'Cancel Registration?'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(childName, style: const TextStyle(color: Colors.teal, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Text(tr('הסטטוס ישתנה ל-מבוטל', 'Status will change to cancelled'), style: TextStyle(color: textSecondary, fontSize: 13)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('חזור', 'Back'), style: TextStyle(color: textSecondary))),
        TextButton(onPressed: () => Navigator.pop(ctx, true),  child: Text(tr('בטל', 'Cancel'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold))),
      ],
    ));
    if (ok != true) return;
    final batch = FirebaseFirestore.instance.batch();
    batch.update(FirebaseFirestore.instance.collection('training_registrations').doc(docId), {'status': 'cancelled'});
    if (groupId.isNotEmpty) batch.delete(groupSeats(groupId).doc(docId));
    await batch.commit();
    if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(tr('הרישום בוטל', 'Cancelled')), backgroundColor: Colors.red));
  }

  Widget _regCard(BuildContext ctx, dynamic doc) {
    final r      = doc.data() as Map<String, dynamic>;
    final status = r['status'] as String? ?? 'pending';
    final Color  statusColor = status == 'paid' ? Colors.green : status == 'cancelled' ? Colors.red : colorWarning;
    final String statusLabel = status == 'paid' ? tr('שולם', 'PAID') : status == 'cancelled' ? tr('מבוטל', 'CANCELLED') : tr('ממתין', 'PENDING');
    final payHistory = (r['paymentHistory'] as List? ?? []);
    final initial = (r['childName'] as String? ?? 'x').isNotEmpty ? (r['childName'] as String)[0].toUpperCase() : '?';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(14), border: Border.all(color: borderColor)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(color: statusColor.withValues(alpha: 0.07), borderRadius: const BorderRadius.vertical(top: Radius.circular(14))),
          child: Row(children: [
            Container(width: 34, height: 34, decoration: BoxDecoration(color: statusColor.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(8)),
              child: Center(child: Text(initial, style: TextStyle(color: statusColor, fontWeight: FontWeight.w900, fontSize: 16)))),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(r['childName'] ?? '', style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 13)),
              Text('${tr('גיל', 'Age')} ${r['childAge'] ?? ''}', style: TextStyle(color: textSecondary, fontSize: 11)),
            ])),
            Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: statusColor.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(6), border: Border.all(color: statusColor.withValues(alpha: 0.4))),
              child: Text(statusLabel, style: TextStyle(color: statusColor, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 1))),
          ]),
        ),
        Padding(padding: const EdgeInsets.fromLTRB(14, 10, 14, 4), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _groupInfoRow(Icons.person_outline, r['parentName'] ?? ''),
          const SizedBox(height: 4),
          GestureDetector(
            onTap: () {
              Clipboard.setData(ClipboardData(text: r['parentPhone'] ?? ''));
              ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(tr('הטלפון הועתק', 'Phone copied')), duration: const Duration(seconds: 2), backgroundColor: Colors.teal));
            },
            child: Row(children: [
              const Icon(Icons.phone, color: Colors.blue, size: 13), const SizedBox(width: 6),
              Text(r['parentPhone'] ?? '', style: const TextStyle(color: Colors.blue, fontSize: 12, decoration: TextDecoration.underline)),
              const SizedBox(width: 4),
              const Icon(Icons.copy_outlined, color: Colors.blue, size: 11),
            ]),
          ),
          if ((r['registeredAt'] as String? ?? '').length >= 10) ...[
            const SizedBox(height: 4),
            _groupInfoRow(Icons.schedule, (r['registeredAt'] as String).substring(0, 10)),
          ],
          if (payHistory.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: Colors.green.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.green.withValues(alpha: 0.2))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('היסטוריית תשלומים:', 'Payment History:'), style: const TextStyle(color: Colors.green, fontSize: 11, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                ...payHistory.map((ph) {
                  final pm   = ph as Map<String, dynamic>;
                  final date = (pm['date'] as String? ?? '').length >= 10 ? (pm['date'] as String).substring(0, 10) : '';
                  return Padding(padding: const EdgeInsets.only(top: 3),
                    child: Row(children: [
                      const Icon(Icons.check_circle, color: Colors.green, size: 11), const SizedBox(width: 4),
                      Text('₪${pm['amount']} • ${pm['method'] ?? ''} • $date', style: TextStyle(color: textSecondary, fontSize: 11)),
                    ]));
                }),
              ])),
          ],
        ])),
        Padding(padding: const EdgeInsets.fromLTRB(10, 4, 10, 10), child: Wrap(spacing: 6, runSpacing: 6, children: [
          if (status == 'pending')
            TextButton.icon(
              onPressed: () => _confirmPayment(ctx, doc.id as String, r),
              icon: Icon(Icons.check_circle_outline, size: 14, color: accentGreen),
              label: Text(tr('אשר תשלום', 'Confirm Payment'), style: TextStyle(color: accentGreen, fontSize: 11)),
              style: TextButton.styleFrom(backgroundColor: accentGreen.withValues(alpha: 0.08), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
            ),
          if (status == 'paid')
            TextButton.icon(
              onPressed: () => _confirmPayment(ctx, doc.id as String, r, addMode: true),
              icon: const Icon(Icons.add_circle_outline, size: 14, color: Colors.blue),
              label: Text(tr('הוסף תשלום', 'Add Payment'), style: const TextStyle(color: Colors.blue, fontSize: 11)),
              style: TextButton.styleFrom(backgroundColor: Colors.blue.withValues(alpha: 0.07), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
            ),
          if (status != 'cancelled')
            TextButton.icon(
              onPressed: () => _cancelReg(ctx, doc.id as String, (r['groupId'] as String?) ?? '', r['childName'] ?? ''),
              icon: const Icon(Icons.remove_circle_outline, size: 14, color: Colors.red),
              label: Text(tr('בטל', 'Cancel'), style: const TextStyle(color: Colors.red, fontSize: 11)),
              style: TextButton.styleFrom(backgroundColor: Colors.red.withValues(alpha: 0.07), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
            ),
        ])),
      ]),
    );
  }

  Widget _regList(BuildContext ctx, List<dynamic> docs, String emptyMsg) {
    if (docs.isEmpty) return Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      Icon(Icons.inbox, color: textSecondary, size: 48), const SizedBox(height: 12),
      Text(emptyMsg, style: TextStyle(color: textSecondary)),
    ]));
    return ListView(padding: const EdgeInsets.all(14), children: [
      ...docs.map((doc) => _regCard(ctx, doc)),
      const SizedBox(height: 60),
    ]);
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    child: Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: bgColor, elevation: 0,
        iconTheme: IconThemeData(color: textSecondary),
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(tr('נרשמים', 'REGISTRATIONS'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, fontSize: 14, letterSpacing: isHebrew ? 0 : 2)),
          Text(widget.groupName, style: const TextStyle(color: Colors.teal, fontSize: 12)),
        ]),
        actions: [_langButton(context)],
        bottom: TabBar(
          indicatorColor: accentGreen, labelColor: accentGreen, unselectedLabelColor: textSecondary,
          tabs: [Tab(text: 'ממתינים'), Tab(text: 'פעילים'), Tab(text: 'בוטלו')],
        ),
      ),
      body: StreamBuilder(
        stream: (widget.stadiumId == null
                ? FirebaseFirestore.instance.collection('training_registrations').where('groupId', isEqualTo: widget.groupId)
                : FirebaseFirestore.instance.collection('training_registrations').where('groupId', isEqualTo: widget.groupId).where('stadiumId', isEqualTo: widget.stadiumId))
            .snapshots(),
        builder: (ctx, snap) {
          if (!snap.hasData) return Center(child: CircularProgressIndicator(color: accentGreen));
          final docs      = snap.data!.docs;
          final pending   = docs.where((d) { final s = d.data()['status'] as String?; return s == null || s == 'pending'; }).toList();
          final paid      = docs.where((d) => d.data()['status'] == 'paid').toList();
          final cancelled = docs.where((d) => d.data()['status'] == 'cancelled').toList();
          return TabBarView(children: [
            _regList(ctx, pending,   tr('אין רישומים ממתינים', 'No pending registrations')),
            _regList(ctx, paid,      tr('אין רישומים פעילים',  'No active registrations')),
            _regList(ctx, cancelled, tr('אין רישומים מבוטלים', 'No cancelled registrations')),
          ]);
        },
      ),
    ),
  );
}

// ==================== TRAINING GROUPS ADMIN ====================
class TrainingGroupsAdminScreen extends StatelessWidget {
  final String stadiumId, stadiumName;
  const TrainingGroupsAdminScreen({super.key, required this.stadiumId, required this.stadiumName});

  Future<void> _showGroupDialog(BuildContext context, {Map<String, dynamic>? group, String? docId}) async {
    final nameCtrl     = TextEditingController(text: group?['name']          ?? '');
    final nameEnCtrl   = TextEditingController(text: group?['nameEn']        ?? '');
    final ageCtrl      = TextEditingController(text: group?['ageGroup']      ?? '');
    final coachCtrl    = TextEditingController(text: group?['coach']         ?? '');
    final priceCtrl    = TextEditingController(text: '${group?['price']     ?? ''}');
    final descCtrl     = TextEditingController(text: group?['description']   ?? '');
    final capacityCtrl = TextEditingController(text: '${group?['capacity']  ?? ''}');
    final bankCtrl     = TextEditingController(text: group?['bankDetails']   ?? '');
    final officeCtrl   = TextEditingController(text: group?['officeAddress'] ?? '');

    String priceType      = group?['priceType'] ?? 'monthly';
    Set<int> selectedDays = Set<int>.from((group?['days'] as List? ?? []).map((d) => d as int));
    String startTime      = group?['startTime'] ?? '16:00';
    String endTime        = group?['endTime']   ?? '18:00';
    bool saving = false;

    await showDialog(
      context: context,
      builder: (_) => StatefulBuilder(builder: (ctx, setS) => Dialog(
        backgroundColor: cardColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: SingleChildScrollView(padding: const EdgeInsets.all(20), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(docId == null ? tr('הוסף קבוצה', 'Add Group') : tr('ערוך קבוצה', 'Edit Group'),
            style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 16),
          _dialogTf(nameCtrl,   tr('שם קבוצה (עברית)',   'Group Name (Hebrew)'),   Icons.groups_outlined),
          const SizedBox(height: 10),
          _dialogTf(nameEnCtrl, tr('שם קבוצה (אנגלית)',  'Group Name (English)'),  Icons.groups_outlined),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: _dialogTf(ageCtrl,   tr('גיל (למשל 8-10)', 'Age (e.g. 8-10)'), Icons.cake_outlined)),
            const SizedBox(width: 10),
            Expanded(child: _dialogTf(coachCtrl, tr('מאמן', 'Coach'),               Icons.person_outline)),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: _dialogTf(priceCtrl,    tr('מחיר', 'Price'),    Icons.attach_money,      type: TextInputType.number)),
            const SizedBox(width: 10),
            Expanded(child: _dialogTf(capacityCtrl, tr('קיבולת', 'Capacity'), Icons.people_outline,  type: TextInputType.number)),
          ]),
          const SizedBox(height: 12),
          Text(tr('סוג תשלום', 'Payment Type'), style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(child: GestureDetector(
              onTap: () => setS(() => priceType = 'monthly'),
              child: Container(padding: const EdgeInsets.symmetric(vertical: 10), alignment: Alignment.center,
                decoration: BoxDecoration(color: priceType == 'monthly' ? accentGreen : bgColor, borderRadius: BorderRadius.circular(8), border: Border.all(color: priceType == 'monthly' ? accentGreen : borderColor)),
                child: Text(tr('חודשי', 'Monthly'), style: TextStyle(color: priceType == 'monthly' ? bgColor : textSecondary, fontWeight: FontWeight.bold, fontSize: 12))),
            )),
            const SizedBox(width: 8),
            Expanded(child: GestureDetector(
              onTap: () => setS(() => priceType = 'season'),
              child: Container(padding: const EdgeInsets.symmetric(vertical: 10), alignment: Alignment.center,
                decoration: BoxDecoration(color: priceType == 'season' ? accentGreen : bgColor, borderRadius: BorderRadius.circular(8), border: Border.all(color: priceType == 'season' ? accentGreen : borderColor)),
                child: Text(tr('לעונה', 'Per Season'), style: TextStyle(color: priceType == 'season' ? bgColor : textSecondary, fontWeight: FontWeight.bold, fontSize: 12))),
            )),
          ]),
          const SizedBox(height: 12),
          Text(tr('ימי אימון', 'Training Days'), style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: List.generate(7, (i) {
            final isSel = selectedDays.contains(i);
            return GestureDetector(
              onTap: () => setS(() { if (isSel) { selectedDays.remove(i); } else { selectedDays.add(i); } }),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: isSel ? accentGreen.withValues(alpha: 0.15) : bgColor, borderRadius: BorderRadius.circular(20), border: Border.all(color: isSel ? accentGreen : borderColor)),
                child: Text(isHebrew ? trainingDayNames[i] : trainingDayNamesEn[i],
                  style: TextStyle(color: isSel ? accentGreen : textSecondary, fontSize: 12, fontWeight: isSel ? FontWeight.bold : FontWeight.normal)),
              ),
            );
          })),
          const SizedBox(height: 12),
          Text(tr('שעות אימון', 'Training Hours'), style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('התחלה', 'Start'), style: TextStyle(color: textSecondary, fontSize: 11)),
              const SizedBox(height: 4),
              DropdownButton<String>(value: startTime, isExpanded: true, dropdownColor: cardColor,
                items: allStartTimes.map((t) => DropdownMenuItem(value: t, child: Text(t, style: TextStyle(color: textPrimary, fontSize: 13)))).toList(),
                onChanged: (v) => setS(() => startTime = v!)),
            ])),
            Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: Text('—', style: TextStyle(color: textSecondary, fontSize: 18))),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('סיום', 'End'), style: TextStyle(color: textSecondary, fontSize: 11)),
              const SizedBox(height: 4),
              DropdownButton<String>(value: endTime, isExpanded: true, dropdownColor: cardColor,
                items: allStartTimes.map((t) => DropdownMenuItem(value: t, child: Text(t, style: TextStyle(color: textPrimary, fontSize: 13)))).toList(),
                onChanged: (v) => setS(() => endTime = v!)),
            ])),
          ]),
          const SizedBox(height: 10),
          TextField(controller: descCtrl, maxLines: 3, style: TextStyle(color: textPrimary, fontSize: 13),
            decoration: InputDecoration(hintText: tr('תיאור הקבוצה...', 'Group description...'), hintStyle: TextStyle(color: textSecondary),
              prefixIcon: Icon(Icons.description_outlined, color: textSecondary, size: 18),
              filled: true, fillColor: bgColor,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: borderColor)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: borderColor)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: accentGreen, width: 1.5)))),
          const SizedBox(height: 10),
          TextField(controller: bankCtrl, maxLines: 2, style: TextStyle(color: textPrimary, fontSize: 13),
            decoration: InputDecoration(hintText: tr('פרטי בנק...', 'Bank details...'), hintStyle: TextStyle(color: textSecondary),
              prefixIcon: Icon(Icons.account_balance_outlined, color: textSecondary, size: 18),
              filled: true, fillColor: bgColor,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: borderColor)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: borderColor)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: accentGreen, width: 1.5)))),
          const SizedBox(height: 10),
          _dialogTf(officeCtrl, tr('כתובת משרד', 'Office Address'), Icons.location_on_outlined),
          const SizedBox(height: 20),
          Row(children: [
            Expanded(child: TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary)))),
            const SizedBox(width: 8),
            Expanded(child: ElevatedButton(
              onPressed: saving ? null : () async {
                if (nameCtrl.text.trim().isEmpty) return;
                setS(() => saving = true);
                final now = DateTime.now().toIso8601String();
                final data = <String, dynamic>{
                  'stadiumId':     stadiumId,
                  'venueId':       venueForStadium(stadiumId)?['id']   ?? '',
                  'venueName':     venueForStadium(stadiumId)?['name'] ?? '',
                  'name':          nameCtrl.text.trim(),
                  'nameEn':        nameEnCtrl.text.trim(),
                  'ageGroup':      ageCtrl.text.trim(),
                  'coach':         coachCtrl.text.trim(),
                  'price':         int.tryParse(priceCtrl.text.trim()) ?? 0,
                  'priceType':     priceType,
                  'days':          (selectedDays.toList()..sort()),
                  'startTime':     startTime,
                  'endTime':       endTime,
                  'capacity':      int.tryParse(capacityCtrl.text.trim()) ?? 0,
                  'description':   descCtrl.text.trim(),
                  'bankDetails':   bankCtrl.text.trim(),
                  'officeAddress': officeCtrl.text.trim(),
                  'updatedAt':     now,
                };
                if (docId == null) {
                  await FirebaseFirestore.instance.collection('training_groups').add({...data, 'createdAt': now});
                } else {
                  await FirebaseFirestore.instance.collection('training_groups').doc(docId).update(data);
                }
                setS(() => saving = false);
                if (ctx.mounted) Navigator.pop(ctx);
              },
              style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor),
              child: saving
                ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: bgColor, strokeWidth: 2))
                : Text(tr('שמור', 'SAVE'), style: const TextStyle(fontWeight: FontWeight.w900)),
            )),
          ]),
        ])),
      )),
    );
  }

  Future<void> _deleteGroup(BuildContext context, String docId, String name) async {
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      backgroundColor: cardColor,
      title: Text(tr('מחק קבוצה?', 'Delete Group?'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(name, style: const TextStyle(color: Colors.teal, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Text(tr('האם למחוק את הקבוצה? כל הרישומים יימחקו גם הם.', 'Delete group? All registrations will be deleted too.'), style: TextStyle(color: textSecondary)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
        TextButton(onPressed: () => Navigator.pop(context, true),  child: Text(tr('מחק',  'Delete'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold))),
      ],
    ));
    if (ok != true) return;
    final regs = await FirebaseFirestore.instance.collection('training_registrations').where('groupId', isEqualTo: docId).where('stadiumId', isEqualTo: stadiumId).get();
    final seats = await groupSeats(docId).get();
    final batch = FirebaseFirestore.instance.batch();
    for (final d in regs.docs) batch.delete(d.reference);
    for (final d in seats.docs) batch.delete(d.reference);
    batch.delete(FirebaseFirestore.instance.collection('training_groups').doc(docId));
    await batch.commit();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: bgColor,
    appBar: _appBar('${tr('קבוצות אימון', 'TRAINING GROUPS')} — $stadiumName', context),
    floatingActionButton: FloatingActionButton(
      backgroundColor: accentGreen, foregroundColor: bgColor,
      onPressed: () => _showGroupDialog(context),
      child: const Icon(Icons.add),
    ),
    body: StreamBuilder(
      stream: FirebaseFirestore.instance.collection('training_groups').where('stadiumId', isEqualTo: stadiumId).snapshots(),
      builder: (ctx, snap) {
        if (!snap.hasData) return Center(child: CircularProgressIndicator(color: accentGreen));
        final docs = snap.data!.docs;
        if (docs.isEmpty) return Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.groups_outlined, color: textSecondary, size: 56), const SizedBox(height: 16),
          Text(tr('אין קבוצות אימון', 'No training groups'), style: TextStyle(color: textSecondary, fontSize: 15)),
          const SizedBox(height: 6),
          Text(tr('לחץ + להוסיף', 'Tap + to add'), style: TextStyle(color: textSecondary, fontSize: 12)),
        ]));
        return ListView(padding: const EdgeInsets.all(16), children: [
          _secTitle(tr('קבוצות אימון', 'TRAINING GROUPS')), const SizedBox(height: 12),
          ...docs.map((doc) {
            final g = doc.data();
            final dayList = (g['days'] as List? ?? []).map((d) => isHebrew ? trainingDayNames[d as int] : trainingDayNamesEn[d as int]).join(', ');
            final priceLabel = g['priceType'] == 'season' ? tr('לעונה', '/ season') : tr('/ חודש', '/ month');
            final groupDisplayName = isHebrew ? (g['name'] ?? '') : (g['nameEn'] ?? g['name'] ?? '');
            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(14), border: Border.all(color: borderColor)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(color: Colors.teal.withValues(alpha: 0.08), borderRadius: const BorderRadius.vertical(top: Radius.circular(14))),
                  child: Row(children: [
                    Container(width: 36, height: 36, decoration: BoxDecoration(color: Colors.teal.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(8)),
                      child: const Icon(Icons.groups, color: Colors.teal, size: 20)),
                    const SizedBox(width: 10),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(groupDisplayName, style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 14)),
                      if ((g['ageGroup'] as String? ?? '').isNotEmpty)
                        Text(tr('גיל: ${g['ageGroup']}', 'Age: ${g['ageGroup']}'), style: TextStyle(color: textSecondary, fontSize: 11)),
                    ])),
                    Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text('₪${g['price']} $priceLabel', style: const TextStyle(color: Colors.teal, fontWeight: FontWeight.bold, fontSize: 13)),
                      StreamBuilder(
                        stream: FirebaseFirestore.instance.collection('training_registrations').where('groupId', isEqualTo: doc.id).where('stadiumId', isEqualTo: stadiumId).snapshots(),
                        builder: (_, rs) {
                          final count = rs.data?.docs.length ?? 0;
                          final cap   = g['capacity'] as int? ?? 0;
                          return Text('$count${cap > 0 ? '/$cap' : ''} ${tr('נרשמים', 'reg.')}', style: TextStyle(color: textSecondary, fontSize: 11));
                        },
                      ),
                    ]),
                  ]),
                ),
                Padding(padding: const EdgeInsets.fromLTRB(14, 10, 14, 4), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (dayList.isNotEmpty) Row(children: [Icon(Icons.calendar_today_outlined, color: textSecondary, size: 13), const SizedBox(width: 6), Expanded(child: Text(dayList, style: TextStyle(color: textSecondary, fontSize: 12)))]),
                  if ((g['startTime'] as String? ?? '').isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Row(children: [Icon(Icons.access_time_outlined, color: textSecondary, size: 13), const SizedBox(width: 6), Text('${g['startTime']} — ${g['endTime']}', style: TextStyle(color: textSecondary, fontSize: 12))]),
                  ],
                  if ((g['coach'] as String? ?? '').isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Row(children: [Icon(Icons.person_outline, color: textSecondary, size: 13), const SizedBox(width: 6), Text(g['coach'], style: TextStyle(color: textSecondary, fontSize: 12))]),
                  ],
                ])),
                Padding(padding: const EdgeInsets.fromLTRB(10, 4, 10, 10), child: Row(children: [
                  Expanded(child: TextButton.icon(
                    onPressed: () => navigateTo(context, TrainingRegistrationsScreen(groupId: doc.id, groupName: groupDisplayName, stadiumId: stadiumId)),
                    icon: const Icon(Icons.people_outline, size: 15, color: Colors.blue),
                    label: Text(tr('נרשמים', 'Reg.'), style: const TextStyle(color: Colors.blue, fontSize: 11)),
                    style: TextButton.styleFrom(backgroundColor: Colors.blue.withValues(alpha: 0.07), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
                  )),
                  const SizedBox(width: 6),
                  Expanded(child: TextButton.icon(
                    onPressed: () => _showGroupDialog(context, group: g, docId: doc.id),
                    icon: Icon(Icons.edit_outlined, size: 15, color: textSecondary),
                    label: Text(tr('ערוך', 'Edit'), style: TextStyle(color: textSecondary, fontSize: 11)),
                    style: TextButton.styleFrom(backgroundColor: borderColor.withValues(alpha: 0.3), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
                  )),
                  const SizedBox(width: 6),
                  Expanded(child: TextButton.icon(
                    onPressed: () => _deleteGroup(context, doc.id, groupDisplayName),
                    icon: const Icon(Icons.delete_outline, size: 15, color: Colors.red),
                    label: Text(tr('מחק', 'Delete'), style: const TextStyle(color: Colors.red, fontSize: 11)),
                    style: TextButton.styleFrom(backgroundColor: Colors.red.withValues(alpha: 0.07), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
                  )),
                ])),
              ]),
            );
          }),
          const SizedBox(height: 80),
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
        content: Text(tr('התמונה הועלתה! 🎨', 'Image uploaded! 🎨')), backgroundColor: accentGreen)); }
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
    appBar: _appBar('${tr('תמונת רקע', 'IMAGE')} — ${widget.stadiumName}', context),
    body: _loading
      ? Center(child: CircularProgressIndicator(color: accentGreen))
      : ListView(padding: const EdgeInsets.all(16), children: [
          _secTitle(tr('תצוגה מקדימה', 'PREVIEW')), const SizedBox(height: 10),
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
                tr('💡 התמונה תוצג במסך הבית של האפליקציה על כרטיס המגרש', '💡 The image will appear on the stadium card in the home screen'),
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
        content: Text(tr('התמונה נשמרה! 🎨', 'Image saved! 🎨')),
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
          _secTitle(tr('תצוגה מקדימה', 'PREVIEW')), const SizedBox(height: 10),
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
                  tr('💡 התמונה תוצג בכרטיס המתחם במסך הבית', '💡 The image will appear on the venue card in the home screen'),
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

// ==================== TRAINING GROUPS LIST (USER) ====================
class TrainingGroupsListScreen extends StatefulWidget {
  final String venueId, venueName;
  const TrainingGroupsListScreen({super.key, required this.venueId, required this.venueName});
  @override State<TrainingGroupsListScreen> createState() => _TrainingGroupsListScreenState();
}

class _TrainingGroupsListScreenState extends State<TrainingGroupsListScreen> {
  String _ageFilter = 'all';
  static const List<String> _ageFilters = ['all', '5-7', '8-10', '11-13', '14+'];

  bool _matchesAge(String? ageGroup) {
    if (_ageFilter == 'all') return true;
    if (ageGroup == null || ageGroup.isEmpty) return false;
    return ageGroup.contains(_ageFilter);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: bgColor,
    appBar: PlayerAppBar(title: '${tr('אימונים', 'TRAINING')} — ${widget.venueName}'),
    body: StreamBuilder(
      stream: FirebaseFirestore.instance.collection('training_groups').where('venueId', isEqualTo: widget.venueId).snapshots(),
      builder: (ctx, snap) {
        if (!snap.hasData) return Center(child: CircularProgressIndicator(color: accentGreen));
        final filtered = snap.data!.docs.where((d) => _matchesAge(d.data()['ageGroup'] as String?)).toList();
        return Column(children: [
          SizedBox(height: 52,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              children: _ageFilters.map((f) {
                final isSel = _ageFilter == f;
                final label = f == 'all' ? tr('הכל', 'All') : tr('גיל $f', 'Age $f');
                return GestureDetector(
                  onTap: () => setState(() => _ageFilter = f),
                  child: Container(
                    margin: const EdgeInsets.only(left: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      color: isSel ? Colors.teal : cardColor,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: isSel ? Colors.teal : borderColor),
                    ),
                    child: Text(label, style: TextStyle(color: isSel ? Colors.white : textSecondary, fontSize: 13, fontWeight: isSel ? FontWeight.bold : FontWeight.normal)),
                  ),
                );
              }).toList(),
            ),
          ),
          Expanded(
            child: filtered.isEmpty
              ? Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(Icons.groups_outlined, color: textSecondary, size: 56), const SizedBox(height: 12),
                  Text(tr('לא נמצאו קבוצות', 'No groups found'), style: TextStyle(color: textSecondary, fontSize: 15)),
                ]))
              : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: filtered.map((doc) {
                  final g = doc.data();
                  final groupName  = isHebrew ? (g['name'] ?? '') : (g['nameEn'] ?? g['name'] ?? '');
                  final dayList    = (g['days'] as List? ?? []).map((d) => isHebrew ? trainingDayNames[d as int] : trainingDayNamesEn[d as int]).join(', ');
                  final priceLabel = g['priceType'] == 'season' ? tr('לעונה', '/ season') : tr('/ חודש', '/ month');
                  return GestureDetector(
                    onTap: () => navigateTo(context, TrainingGroupDetailScreen(group: g, groupId: doc.id)),
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(14), border: Border.all(color: borderColor)),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(color: Colors.teal.withValues(alpha: 0.08), borderRadius: const BorderRadius.vertical(top: Radius.circular(14))),
                          child: Row(children: [
                            Container(width: 40, height: 40, decoration: BoxDecoration(color: Colors.teal.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
                              child: const Icon(Icons.groups, color: Colors.teal, size: 22)),
                            const SizedBox(width: 10),
                            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(groupName, style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 14)),
                              if ((g['ageGroup'] as String? ?? '').isNotEmpty)
                                Text(tr('גיל: ${g['ageGroup']}', 'Age: ${g['ageGroup']}'), style: TextStyle(color: textSecondary, fontSize: 11)),
                            ])),
                            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                              Text('₪${g['price']} $priceLabel', style: const TextStyle(color: Colors.teal, fontWeight: FontWeight.bold, fontSize: 13)),
                              StreamBuilder(
                                stream: groupSeats(doc.id).snapshots(),
                                builder: (_, rs) {
                                  final count = rs.data?.docs.length ?? 0;
                                  final cap   = g['capacity'] as int? ?? 0;
                                  return Text('$count${cap > 0 ? '/$cap' : ''} ${tr('נרשמים', 'reg.')}', style: TextStyle(color: textSecondary, fontSize: 11));
                                },
                              ),
                            ]),
                          ]),
                        ),
                        Padding(padding: const EdgeInsets.fromLTRB(14, 10, 14, 12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          if (dayList.isNotEmpty) _groupInfoRow(Icons.calendar_today_outlined, dayList),
                          if ((g['startTime'] as String? ?? '').isNotEmpty) ...[const SizedBox(height: 4), _groupInfoRow(Icons.access_time_outlined, '${g['startTime']} — ${g['endTime']}')],
                          if ((g['coach'] as String? ?? '').isNotEmpty) ...[const SizedBox(height: 4), _groupInfoRow(Icons.person_outline, g['coach'])],
                          if ((g['stadiumName'] as String? ?? '').isNotEmpty) ...[const SizedBox(height: 4), _groupInfoRow(Icons.place, g['stadiumName'])],
                          const SizedBox(height: 8),
                          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                            Text(tr('לפרטים ולהרשמה ←', 'Details & Register →'), style: const TextStyle(color: Colors.teal, fontSize: 12, fontWeight: FontWeight.bold)),
                          ]),
                        ])),
                      ]),
                    ),
                  );
                }).toList()),
          ),
        ]);
      },
    ),
  );
}

/// One doc per taken spot: training_groups/{groupId}/seats/{registrationId}.
/// It holds no child or parent details, so every parent can count the spots
/// (the registrations themselves are private).
CollectionReference<Map<String, dynamic>> groupSeats(String groupId) =>
    FirebaseFirestore.instance.collection('training_groups').doc(groupId).collection('seats');

// ==================== TRAINING GROUP DETAIL ====================
class TrainingGroupDetailScreen extends StatefulWidget {
  final Map<String, dynamic> group;
  final String groupId;
  const TrainingGroupDetailScreen({super.key, required this.group, required this.groupId});
  @override State<TrainingGroupDetailScreen> createState() => _TrainingGroupDetailScreenState();
}

class _TrainingGroupDetailScreenState extends State<TrainingGroupDetailScreen> {

  Future<void> _register(BuildContext ctx) async {
    if (!await requireAccount(ctx) || !ctx.mounted) return;
    final user = FirebaseAuth.instance.currentUser!;
    final childNameCtrl   = TextEditingController();
    final childAgeCtrl    = TextEditingController();
    final parentNameCtrl  = TextEditingController(text: user.displayName ?? '');
    final parentPhoneCtrl = TextEditingController();
    bool saving = false;

    await showDialog(
      context: ctx,
      builder: (_) => StatefulBuilder(builder: (dCtx, setS) => Dialog(
        backgroundColor: cardColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: SingleChildScrollView(padding: const EdgeInsets.all(20), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('הרשמה לקבוצה', 'Register to Group'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 4),
          Text(isHebrew ? (widget.group['name'] ?? '') : (widget.group['nameEn'] ?? widget.group['name'] ?? ''),
            style: const TextStyle(color: Colors.teal, fontSize: 13)),
          const SizedBox(height: 16),
          _dialogTf(childNameCtrl,   tr('שם הילד/ה', 'Child Name'),  Icons.child_care),
          const SizedBox(height: 10),
          _dialogTf(childAgeCtrl,    tr('גיל הילד/ה', 'Child Age'),  Icons.cake_outlined, type: TextInputType.number),
          const SizedBox(height: 10),
          _dialogTf(parentNameCtrl,  tr('שם ההורה',   'Parent Name'), Icons.person_outline),
          const SizedBox(height: 10),
          _dialogTf(parentPhoneCtrl, tr('טלפון',      'Phone'),      Icons.phone,         type: TextInputType.phone),
          const SizedBox(height: 20),
          Row(children: [
            Expanded(child: TextButton(
              onPressed: () => Navigator.pop(dCtx),
              style: TextButton.styleFrom(foregroundColor: textSecondary),
              child: Text(tr('ביטול', 'Cancel')),
            )),
            const SizedBox(width: 10),
            Expanded(child: ElevatedButton(
              onPressed: saving ? null : () async {
                if (childNameCtrl.text.trim().isEmpty || parentPhoneCtrl.text.trim().isEmpty) return;
                setS(() => saving = true);
                try {
                  final regRef = FirebaseFirestore.instance.collection('training_registrations').doc();
                  final batch = FirebaseFirestore.instance.batch();
                  batch.set(groupSeats(widget.groupId).doc(regRef.id), {
                    'parentUserId': user.uid,
                    'createdAt':    DateTime.now().toIso8601String(),
                  });
                  batch.set(regRef, {
                    'groupId':        widget.groupId,
                    'groupName':      widget.group['name'] ?? '',
                    'stadiumId':      widget.group['stadiumId'] ?? '',
                    'stadiumName':    widget.group['stadiumName'] ?? '',
                    'childName':      childNameCtrl.text.trim(),
                    'childAge':       childAgeCtrl.text.trim(),
                    'parentName':     parentNameCtrl.text.trim(),
                    'parentPhone':    parentPhoneCtrl.text.trim(),
                    'parentUserId':   user.uid,
                    'status':         'pending',
                    'amount':         widget.group['price'],
                    'paymentMethod':  null,
                    'registeredAt':   DateTime.now().toIso8601String(),
                    'paidAt':         null,
                    'paymentHistory': [],
                  });
                  await batch.commit();
                  await FirebaseFirestore.instance.collection('notifications').add({
                    'userId':    user.uid,
                    'title':     tr('נרשמת בהצלחה!', 'Registration Successful!'),
                    'body':      tr('ההרשמה לקבוצה ${widget.group['name']} התקבלה.', 'Registration for ${widget.group['nameEn'] ?? widget.group['name']} received.'),
                    'read':      false,
                    'createdAt': DateTime.now().toIso8601String(),
                  });
                  if (dCtx.mounted) Navigator.pop(dCtx);
                  if (ctx.mounted) _showSuccessDialog(ctx);
                } catch (e) {
                  setS(() => saving = false);
                  if (dCtx.mounted) ScaffoldMessenger.of(dCtx).showSnackBar(SnackBar(content: Text(tr('שגיאה: $e', 'Error: $e')), backgroundColor: Colors.red));
                }
              },
              style: ElevatedButton.styleFrom(backgroundColor: Colors.teal, foregroundColor: Colors.white),
              child: saving
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                : Text(tr('הירשם', 'REGISTER'), style: const TextStyle(fontWeight: FontWeight.w900)),
            )),
          ]),
        ])),
      )),
    );
  }

  void _showSuccessDialog(BuildContext ctx) {
    final bank = (widget.group['bankDetails'] as String? ?? '').trim();
    showDialog(
      context: ctx,
      builder: (_) => AlertDialog(
        backgroundColor: cardColor,
        title: Row(children: [
          const Icon(Icons.check_circle_outline, color: Colors.teal, size: 26), const SizedBox(width: 10),
          Expanded(child: Text(tr('נרשמת בהצלחה!', 'Registered!'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold))),
        ]),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('ההרשמה התקבלה. הסטטוס יעודכן לאחר האישור.', 'Registration received. Status will be updated after approval.'),
            style: TextStyle(color: textSecondary, fontSize: 13)),
          if (bank.isNotEmpty) ...[
            const SizedBox(height: 14),
            Container(padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.teal.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.teal.withValues(alpha: 0.2))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('פרטי תשלום:', 'Payment Details:'), style: const TextStyle(color: Colors.teal, fontWeight: FontWeight.bold, fontSize: 12)),
                const SizedBox(height: 6),
                Text(bank, style: TextStyle(color: textPrimary, fontSize: 13)),
                const SizedBox(height: 8),
                SizedBox(width: double.infinity, child: TextButton.icon(
                  onPressed: () => Clipboard.setData(ClipboardData(text: bank)),
                  icon: const Icon(Icons.copy_outlined, size: 14, color: Colors.teal),
                  label: Text(tr('העתק פרטים', 'Copy Details'), style: const TextStyle(color: Colors.teal, fontSize: 12)),
                  style: TextButton.styleFrom(backgroundColor: Colors.teal.withValues(alpha: 0.08), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
                )),
              ])),
          ],
        ]),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.teal, foregroundColor: Colors.white),
            child: Text(tr('סגור', 'Close'), style: const TextStyle(fontWeight: FontWeight.w900)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final g          = widget.group;
    final groupName  = isHebrew ? (g['name'] ?? '') : (g['nameEn'] ?? g['name'] ?? '');
    final dayList    = (g['days'] as List? ?? []).map((d) => isHebrew ? trainingDayNames[d as int] : trainingDayNamesEn[d as int]).join(', ');
    final priceLabel = g['priceType'] == 'season' ? tr('לעונה', '/ season') : tr('/ חודש', '/ month');
    final user       = FirebaseAuth.instance.currentUser;

    return Scaffold(
      backgroundColor: bgColor,
      appBar: PlayerAppBar(title: tr('פרטי קבוצה', 'GROUP DETAILS')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
              colors: [Colors.teal.withValues(alpha: 0.25), Colors.teal.withValues(alpha: 0.05)]),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.teal.withValues(alpha: 0.3)),
          ),
          child: Row(children: [
            Container(width: 56, height: 56, decoration: BoxDecoration(color: Colors.teal.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(14)),
              child: const Icon(Icons.groups, color: Colors.teal, size: 32)),
            const SizedBox(width: 14),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(groupName, style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 18)),
              if ((g['ageGroup'] as String? ?? '').isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(tr('גיל: ${g['ageGroup']}', 'Age: ${g['ageGroup']}'), style: TextStyle(color: textSecondary, fontSize: 13)),
              ],
              const SizedBox(height: 4),
              Text('₪${g['price']} $priceLabel', style: const TextStyle(color: Colors.teal, fontWeight: FontWeight.w900, fontSize: 16)),
            ])),
          ]),
        ),
        const SizedBox(height: 16),
        Container(padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(14), border: Border.all(color: borderColor)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('פרטי קבוצה', 'Group Info'), style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 2)),
            const SizedBox(height: 12),
            if (dayList.isNotEmpty) _groupInfoRow(Icons.calendar_today_outlined, dayList),
            if ((g['startTime'] as String? ?? '').isNotEmpty) ...[const SizedBox(height: 8), _groupInfoRow(Icons.access_time_outlined, '${g['startTime']} — ${g['endTime']}')],
            if ((g['coach'] as String? ?? '').isNotEmpty) ...[const SizedBox(height: 8), _groupInfoRow(Icons.person_outline, g['coach'])],
            if ((g['stadiumName'] as String? ?? '').isNotEmpty) ...[const SizedBox(height: 8), _groupInfoRow(Icons.place, g['stadiumName'])],
            if ((g['officeAddress'] as String? ?? '').isNotEmpty) ...[const SizedBox(height: 8), _groupInfoRow(Icons.location_on_outlined, g['officeAddress'])],
          ])),
        const SizedBox(height: 12),
        if ((g['description'] as String? ?? '').isNotEmpty) ...[
          Container(padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(14), border: Border.all(color: borderColor)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('תיאור', 'Description'), style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 2)),
              const SizedBox(height: 8),
              Text(g['description'], style: TextStyle(color: textPrimary, fontSize: 13, height: 1.5)),
            ])),
          const SizedBox(height: 12),
        ],
        StreamBuilder(
          stream: groupSeats(widget.groupId).snapshots(),
          builder: (ctx, snap) {
            final count      = snap.data?.docs.length ?? 0;
            final cap        = g['capacity'] as int? ?? 0;
            final full       = cap > 0 && count >= cap;
            final progress   = cap > 0 ? (count / cap).clamp(0.0, 1.0) : 0.0;
            final alreadyReg = snap.data?.docs.any((d) => (d.data()['parentUserId'] as String?) == user?.uid) ?? false;

            return Column(children: [
              Container(padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(14), border: Border.all(color: borderColor)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    Text(tr('מקומות', 'Spots'), style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 2)),
                    Text(cap > 0 ? '$count / $cap' : '$count', style: TextStyle(color: full ? Colors.red : Colors.teal, fontWeight: FontWeight.bold, fontSize: 13)),
                  ]),
                  if (cap > 0) ...[
                    const SizedBox(height: 8),
                    ClipRRect(borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: progress,
                        backgroundColor: borderColor,
                        valueColor: AlwaysStoppedAnimation<Color>(full ? Colors.red : Colors.teal),
                        minHeight: 6,
                      )),
                  ],
                ])),
              const SizedBox(height: 16),
              if (alreadyReg)
                Container(width: double.infinity, padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: Colors.teal.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.teal.withValues(alpha: 0.3))),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    const Icon(Icons.check_circle_outline, color: Colors.teal, size: 18), const SizedBox(width: 8),
                    Text(tr('כבר נרשמת לקבוצה זו', 'You are already registered'), style: const TextStyle(color: Colors.teal, fontWeight: FontWeight.bold)),
                  ]))
              else if (full)
                Container(width: double.infinity, padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: Colors.red.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.red.withValues(alpha: 0.3))),
                  child: Center(child: Text(tr('הקבוצה מלאה', 'Group is full'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold))))
              else
                SizedBox(width: double.infinity, height: 54,
                  child: ElevatedButton.icon(
                    onPressed: () => _register(context),
                    icon: const Icon(Icons.how_to_reg),
                    label: Text(tr('הירשם לקבוצה', 'REGISTER'), style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 1)),
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.teal, foregroundColor: Colors.white, iconColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                  )),
              const SizedBox(height: 24),
            ]);
          },
        ),
      ]),
    );
  }
}

// ==================== MY TRAINING REGISTRATIONS ====================
class MyTrainingRegistrationsScreen extends StatelessWidget {
  const MyTrainingRegistrationsScreen({super.key});

  Future<void> _showPaymentDetails(BuildContext ctx, String groupId) async {
    final doc = await FirebaseFirestore.instance.collection('training_groups').doc(groupId).get();
    if (!ctx.mounted) return;
    final bank = (doc.data()?['bankDetails'] as String? ?? '').trim();
    showDialog(
      context: ctx,
      builder: (_) => AlertDialog(
        backgroundColor: cardColor,
        title: Text(tr('פרטי תשלום', 'Payment Details'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
        content: bank.isEmpty
          ? Text(tr('לא הוזנו פרטי תשלום', 'No payment details provided'), style: TextStyle(color: textSecondary))
          : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(bank, style: TextStyle(color: textPrimary, fontSize: 13, height: 1.5)),
              const SizedBox(height: 10),
              TextButton.icon(
                onPressed: () => Clipboard.setData(ClipboardData(text: bank)),
                icon: const Icon(Icons.copy_outlined, size: 14, color: Colors.teal),
                label: Text(tr('העתק', 'Copy'), style: const TextStyle(color: Colors.teal)),
                style: TextButton.styleFrom(backgroundColor: Colors.teal.withValues(alpha: 0.08), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
              ),
            ]),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('סגור', 'Close'), style: TextStyle(color: textSecondary)))],
      ),
    );
  }

  Future<void> _cancelRegistration(BuildContext ctx, String docId, String groupId, String groupName) async {
    final ok = await showDialog<bool>(context: ctx, builder: (_) => AlertDialog(
      backgroundColor: cardColor,
      title: Text(tr('בטל רישום?', 'Cancel Registration?'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(groupName, style: const TextStyle(color: Colors.teal, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Text(tr('האם אתה בטוח שרצית לבטל את הרישום?', 'Are you sure you want to cancel?'), style: TextStyle(color: textSecondary)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('חזור', 'Back'), style: TextStyle(color: textSecondary))),
        TextButton(onPressed: () => Navigator.pop(ctx, true),  child: Text(tr('בטל רישום', 'Cancel'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold))),
      ],
    ));
    if (ok != true) return;
    final batch = FirebaseFirestore.instance.batch();
    batch.delete(FirebaseFirestore.instance.collection('training_registrations').doc(docId));
    if (groupId.isNotEmpty) batch.delete(groupSeats(groupId).doc(docId));
    await batch.commit();
    if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(tr('הרישום בוטל', 'Registration cancelled')), backgroundColor: Colors.red));
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    return Scaffold(
      backgroundColor: bgColor,
      appBar: PlayerAppBar(title: tr('הרישומים שלי', 'MY REGISTRATIONS')),
      body: StreamBuilder(
        stream: FirebaseFirestore.instance.collection('training_registrations').where('parentUserId', isEqualTo: uid).snapshots(),
        builder: (ctx, snap) {
          if (!snap.hasData) return Center(child: CircularProgressIndicator(color: accentGreen));
          final docs = snap.data!.docs;
          if (docs.isEmpty) return Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.assignment, color: textSecondary, size: 56), const SizedBox(height: 12),
            Text(tr('אין רישומים עדיין', 'No registrations yet'), style: TextStyle(color: textSecondary, fontSize: 15)),
            const SizedBox(height: 6),
            Text(tr('חפש קבוצת אימון מהמסך הראשי', 'Find a training group from home screen'), style: TextStyle(color: textSecondary, fontSize: 12)),
          ]));
          return ListView(padding: const EdgeInsets.all(16), children: [
            _secTitle(tr('הרישומים שלי', 'MY REGISTRATIONS')), const SizedBox(height: 12),
            ...docs.map((doc) {
              final r = doc.data();
              final status = r['status'] as String? ?? 'pending';
              final Color statusColor  = status == 'paid' ? Colors.green : status == 'cancelled' ? Colors.red : colorWarning;
              final String statusLabel = status == 'paid' ? tr('שולם', 'PAID') : status == 'cancelled' ? tr('מבוטל', 'CANCELLED') : tr('ממתין', 'PENDING');
              return Container(
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(14), border: Border.all(color: borderColor)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(color: Colors.teal.withValues(alpha: 0.06), borderRadius: const BorderRadius.vertical(top: Radius.circular(14))),
                    child: Row(children: [
                      const Icon(Icons.groups, color: Colors.teal, size: 20), const SizedBox(width: 8),
                      Expanded(child: Text(r['groupName'] ?? '', style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 13))),
                      Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(color: statusColor.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(6), border: Border.all(color: statusColor.withValues(alpha: 0.4))),
                        child: Text(statusLabel, style: TextStyle(color: statusColor, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 1))),
                    ]),
                  ),
                  Padding(padding: const EdgeInsets.fromLTRB(14, 10, 14, 4), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    _groupInfoRow(Icons.child_care, '${r['childName']} • ${tr('גיל', 'Age')} ${r['childAge']}'),
                    const SizedBox(height: 4),
                    _groupInfoRow(Icons.place, r['stadiumName'] ?? ''),
                    const SizedBox(height: 4),
                    _groupInfoRow(Icons.attach_money, '₪${r['amount']}'),
                    if ((r['registeredAt'] as String? ?? '').isNotEmpty) ...[
                      const SizedBox(height: 4),
                      _groupInfoRow(Icons.schedule, r['registeredAt'].toString().substring(0, 10)),
                    ],
                    if (status == 'paid') ...() {
                      final ph = (r['paymentHistory'] as List? ?? []);
                      if (ph.isEmpty) return <Widget>[];
                      return [
                        const SizedBox(height: 8),
                        Container(padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(color: Colors.green.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.green.withValues(alpha: 0.2))),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(tr('היסטוריית תשלומים:', 'Payment History:'), style: const TextStyle(color: Colors.green, fontSize: 11, fontWeight: FontWeight.bold)),
                            const SizedBox(height: 4),
                            ...ph.map((p) {
                              final pm   = p as Map<String, dynamic>;
                              final date = (pm['date'] as String? ?? '').length >= 10 ? (pm['date'] as String).substring(0, 10) : '';
                              return Padding(padding: const EdgeInsets.only(top: 3),
                                child: Row(children: [
                                  const Icon(Icons.check_circle, color: Colors.green, size: 11), const SizedBox(width: 4),
                                  Text('₪${pm['amount']} • ${pm['method'] ?? ''} • $date', style: TextStyle(color: textSecondary, fontSize: 11)),
                                ]));
                            }),
                          ])),
                      ];
                    }(),
                  ])),
                  Padding(padding: const EdgeInsets.fromLTRB(10, 4, 10, 10), child: Row(children: [
                    Expanded(child: TextButton.icon(
                      onPressed: () => _showPaymentDetails(context, r['groupId'] ?? ''),
                      icon: const Icon(Icons.payment, size: 15, color: Colors.teal),
                      label: Text(tr('פרטי תשלום', 'Payment'), style: const TextStyle(color: Colors.teal, fontSize: 11)),
                      style: TextButton.styleFrom(backgroundColor: Colors.teal.withValues(alpha: 0.07), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
                    )),
                    if (status != 'cancelled') ...[
                      const SizedBox(width: 6),
                      Expanded(child: TextButton.icon(
                        onPressed: () => _cancelRegistration(context, doc.id, (r['groupId'] as String?) ?? '', r['groupName'] ?? ''),
                        icon: const Icon(Icons.remove_circle_outline, size: 15, color: Colors.red),
                        label: Text(tr('בטל רישום', 'Cancel'), style: const TextStyle(color: Colors.red, fontSize: 11)),
                        style: TextButton.styleFrom(backgroundColor: Colors.red.withValues(alpha: 0.07), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
                      )),
                    ],
                  ])),
                ]),
              );
            }),
          ]);
        },
      ),
    );
  }
}

// ==================== CONTACT (USER) ====================
class ContactScreen extends StatelessWidget {
  const ContactScreen({super.key});

  Future<void> _copyToClipboard(BuildContext context, String value, String label) async {
    if (value.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: value));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr('$label הועתק 📋', '$label copied 📋')),
      backgroundColor: accentGreen,
      duration: const Duration(seconds: 2),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      appBar: PlayerAppBar(title: tr('צור קשר', 'CONTACT US')),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('app_config').doc('contact').snapshots(),
        builder: (ctx, snap) {
          // Show the loader only while the very first snapshot is in flight.
          // If permissions are denied or the doc is missing, fall through to
          // the default contact card with the hard-coded email — never hang.
          if (snap.connectionState == ConnectionState.waiting && !snap.hasError) {
            return Center(child: CircularProgressIndicator(color: accentGreen));
          }
          final hasDoc = snap.hasData && snap.data!.exists;
          final data = hasDoc ? (snap.data!.data() ?? <String, dynamic>{}) : <String, dynamic>{};
          final name  = (data['name']  as String?) ?? '';
          var   email = (data['email'] as String?)?.trim() ?? '';
          final phone = (data['phone'] as String?) ?? '';
          final note  = (data['note']  as String?) ?? '';
          // Always show at least the default email so the user has a way to
          // reach support, even if the doc is unset / unreadable.
          if (email.isEmpty) email = kDefaultContactEmail;
          return ListView(padding: const EdgeInsets.all(spaceMd), children: [
            Container(
              padding: const EdgeInsets.all(spaceLg),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [accentAmber.withValues(alpha: 0.18), accentAmber.withValues(alpha: 0.04)],
                  begin: Alignment.topLeft, end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(radiusXl),
                border: Border.all(color: accentAmber.withValues(alpha: 0.25)),
              ),
              child: Row(children: [
                Container(
                  width: 56, height: 56,
                  decoration: BoxDecoration(color: accentAmber.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(14)),
                  child: Icon(Icons.support_agent_rounded, color: accentAmber, size: 28),
                ),
                const SizedBox(width: spaceMd),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr('צור קשר', 'CONTACT'), style: TextStyle(color: accentAmber, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: isHebrew ? 0 : 2)),
                  const SizedBox(height: 4),
                  Text(tr('פרטי הקשר שלנו', 'Our contact details'), style: TextStyle(color: textPrimary, fontSize: 18, fontWeight: FontWeight.w900)),
                ])),
              ]),
            ),
            const SizedBox(height: spaceMd),
            if (name.isNotEmpty) ...[
              appListTile(icon: Icons.person_outline, title: tr('שם', 'Name'), subtitle: name, iconColor: accentGreen),
              const SizedBox(height: spaceSm),
            ],
            if (email.isNotEmpty) ...[
              appListTile(
                icon: Icons.email_outlined,
                title: tr('אימייל', 'Email'),
                subtitle: email,
                iconColor: Colors.blue,
                trailing: const Icon(Icons.copy_outlined, color: Colors.blue, size: 16),
                onTap: () => _copyToClipboard(context, email, tr('האימייל', 'Email')),
              ),
              const SizedBox(height: spaceSm),
            ],
            if (phone.isNotEmpty) ...[
              appListTile(
                icon: Icons.phone_outlined,
                title: tr('טלפון', 'Phone'),
                subtitle: phone,
                iconColor: Colors.green,
                trailing: const Icon(Icons.copy_outlined, color: Colors.green, size: 16),
                onTap: () => _copyToClipboard(context, phone, tr('הטלפון', 'Phone')),
              ),
              const SizedBox(height: spaceSm),
            ],
            if (note.isNotEmpty)
              Container(
                padding: const EdgeInsets.all(spaceMd),
                decoration: BoxDecoration(
                  color: cardColor,
                  borderRadius: BorderRadius.circular(radiusLg),
                  border: Border.all(color: borderColor),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr('הערה', 'Note'), style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: isHebrew ? 0 : 1.5)),
                  const SizedBox(height: 6),
                  Text(note, style: TextStyle(color: textPrimary, fontSize: 13, height: 1.5)),
                ]),
              ),
          ]);
        },
      ),
    );
  }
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

// ==================== HELPERS ====================
AppBar _appBar(String t, BuildContext context) => AppBar(
  backgroundColor: bgColor, elevation: 0, iconTheme: IconThemeData(color: textSecondary),
  title: Text(t, style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 2, fontSize: 16)),
  actions: [_langButton(context)],
);

// ==================== PLAYER APP BAR ====================
class PlayerAppBar extends StatefulWidget implements PreferredSizeWidget {
  final String? title;
  final PreferredSizeWidget? bottom;

  const PlayerAppBar({super.key, this.title, this.bottom});

  @override
  Size get preferredSize => Size.fromHeight(
    kToolbarHeight + (bottom?.preferredSize.height ?? 0),
  );

  @override
  State<PlayerAppBar> createState() => _PlayerAppBarState();
}

class _PlayerAppBarState extends State<PlayerAppBar> {
  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    return AppBar(
      backgroundColor: bgColor,
      elevation: 0,
      iconTheme: IconThemeData(color: textSecondary),
      title: widget.title != null
          ? Text(
              widget.title!,
              style: TextStyle(
                color: textPrimary,
                fontWeight: FontWeight.w900,
                letterSpacing: isHebrew ? 0 : 2,
                fontSize: 16,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            )
          : null,
      bottom: widget.bottom,
      actions: [
        // Notifications bell with unread badge
        StreamBuilder<QuerySnapshot>(
          stream: user != null
              ? FirebaseFirestore.instance
                  .collection('notifications')
                  .where('userId', isEqualTo: user.uid)
                  .where('read', isEqualTo: false)
                  .snapshots()
              : null,
          builder: (ctx, snap) {
            final count = snap.data?.docs.length ?? 0;
            return Stack(
              alignment: Alignment.center,
              children: [
                IconButton(
                  icon: Icon(Icons.notifications_outlined, color: textSecondary),
                  tooltip: tr('התראות', 'Notifications'),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const NotificationsScreen()),
                  ),
                ),
                if (count > 0)
                  Positioned(
                    right: 6, top: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                      constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                      decoration: BoxDecoration(color: accentGreen, shape: BoxShape.circle),
                      child: Center(
                        child: Text(
                          '$count',
                          style: TextStyle(color: bgColor, fontSize: 9, fontWeight: FontWeight.w900),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        // Hamburger menu (matches VenueSelectionScreen header)
        PopupMenuButton<String>(
          tooltip: tr('תפריט', 'Menu'),
          icon: Icon(Icons.menu, color: textSecondary, size: 22),
          color: cardColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusLg),
            side: BorderSide(color: borderColor),
          ),
          offset: const Offset(0, 48),
          itemBuilder: (ctx) => [
            PopupMenuItem<String>(
              value: 'contact',
              child: _menuRow(Icons.contact_support_outlined, tr('צור קשר', 'Contact'), accentAmber),
            ),
            PopupMenuItem<String>(
              value: 'theme',
              child: _menuRow(isLightMode ? Icons.dark_mode_outlined : Icons.light_mode_outlined, isLightMode ? tr('מצב כהה', 'Dark mode') : tr('מצב בהיר', 'Light mode'), textPrimary),
            ),
            PopupMenuItem<String>(
              value: 'language',
              child: _menuRow(Icons.language, isHebrew ? 'English' : 'עברית', textPrimary),
            ),
            const PopupMenuDivider(),
            PopupMenuItem<String>(
              value: 'logout',
              child: _menuRow(Icons.logout, tr('יציאה', 'Sign Out'), Colors.red),
            ),
          ],
          onSelected: (value) async {
            switch (value) {
              case 'contact':
                navigateTo(context, const ContactScreen());
                break;
              case 'theme':
                toggleAppTheme();
                break;
              case 'language':
                toggleAppLanguage(context);
                break;
              case 'logout':
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (_) => AlertDialog(
                    backgroundColor: cardColor,
                    title: Text(
                      tr('יציאה?', 'Sign Out?'),
                      style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold),
                    ),
                    content: Text(
                      tr('האם אתה בטוח שברצונך לצאת?', 'Are you sure you want to sign out?'),
                      style: TextStyle(color: textSecondary),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary)),
                      ),
                      ElevatedButton(
                        onPressed: () => Navigator.pop(context, true),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.red,
                          foregroundColor: Colors.white, iconColor: Colors.white,
                        ),
                        child: Text(tr('יציאה', 'Sign Out'), style: const TextStyle(fontWeight: FontWeight.w900)),
                      ),
                    ],
                  ),
                );
                if (ok == true && context.mounted) await _signOut(context);
                break;
            }
          },
        ),
      ],
    );
  }

  Widget _menuRow(IconData icon, String label, Color iconColor) {
    return Row(
      children: [
        Icon(icon, color: iconColor, size: 18),
        const SizedBox(width: spaceSm),
        Text(
          label,
          style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

// ==================== ADMIN APP BAR ====================
/// Admin-flavored AppBar — same hamburger menu style as `PlayerAppBar` but
/// without the notifications bell. Items: My Profile, Language, Sign Out.
class AdminAppBar extends StatefulWidget implements PreferredSizeWidget {
  final Widget? title;
  final PreferredSizeWidget? bottom;

  const AdminAppBar({super.key, this.title, this.bottom});

  @override
  Size get preferredSize => Size.fromHeight(
    kToolbarHeight + (bottom?.preferredSize.height ?? 0),
  );

  @override
  State<AdminAppBar> createState() => _AdminAppBarState();
}

class _AdminAppBarState extends State<AdminAppBar> {
  @override
  Widget build(BuildContext context) {
    return AppBar(
      backgroundColor: bgColor,
      elevation: 0,
      scrolledUnderElevation: 0,
      shape: Border(bottom: BorderSide(color: borderColor)),
      iconTheme: IconThemeData(color: textSecondary),
      titleSpacing: 12,
      title: Row(mainAxisSize: MainAxisSize.min, children: [
        const AppLogo(size: 34, radius: 9),
        if (widget.title != null) ...[
          const SizedBox(width: 10),
          Flexible(child: widget.title!),
        ],
      ]),
      bottom: widget.bottom,
      actions: [
        PopupMenuButton<String>(
          tooltip: tr('תפריט', 'Menu'),
          icon: Icon(Icons.menu, color: textSecondary, size: 22),
          color: cardColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusLg),
            side: BorderSide(color: borderColor),
          ),
          offset: const Offset(0, 48),
          itemBuilder: (ctx) {
            final isSuperAdmin = isOwnerEmail(FirebaseAuth.instance.currentUser?.email);
            return [
              PopupMenuItem<String>(
                value: 'profile',
                child: _adminMenuRow(Icons.person_outline, tr('הפרופיל שלי', 'My Profile'), accentGreen),
              ),
              const PopupMenuDivider(),
              PopupMenuItem<String>(
                value: 'contact',
                child: _adminMenuRow(Icons.contact_support_outlined, tr('צור קשר', 'Contact'), accentAmber),
              ),
              if (isSuperAdmin)
                PopupMenuItem<String>(
                  value: 'edit_contact',
                  child: _adminMenuRow(Icons.edit_note_outlined, tr('ערוך פרטי קשר', 'Edit Contact Info'), Colors.purple),
                ),
              PopupMenuItem<String>(
                value: 'push',
                child: _adminMenuRow(Icons.notifications_active_outlined, tr('התראות על הזמנות', 'Booking notifications'), accentAmber),
              ),
              PopupMenuItem<String>(
                value: 'theme',
                child: _adminMenuRow(isLightMode ? Icons.dark_mode_outlined : Icons.light_mode_outlined, isLightMode ? tr('מצב כהה', 'Dark mode') : tr('מצב בהיר', 'Light mode'), textPrimary),
              ),
              PopupMenuItem<String>(
                value: 'language',
                child: _adminMenuRow(Icons.language, isHebrew ? 'English' : 'עברית', textPrimary),
              ),
              const PopupMenuDivider(),
              PopupMenuItem<String>(
                value: 'logout',
                child: _adminMenuRow(Icons.logout, tr('יציאה', 'Sign Out'), Colors.red),
              ),
            ];
          },
          onSelected: (value) async {
            switch (value) {
              case 'profile':
                navigateTo(context, const ProfileScreen());
                break;
              case 'contact':
                navigateTo(context, const ContactScreen());
                break;
              case 'edit_contact':
                navigateTo(context, const AppContactConfigScreen());
                break;
              case 'push':
                await openPushSettings(context);
                break;
              case 'theme':
                toggleAppTheme();
                break;
              case 'language':
                toggleAppLanguage(context);
                break;
              case 'logout':
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (_) => AlertDialog(
                    backgroundColor: cardColor,
                    title: Text(
                      tr('יציאה?', 'Sign Out?'),
                      style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold),
                    ),
                    content: Text(
                      tr('האם אתה בטוח שברצונך לצאת?', 'Are you sure you want to sign out?'),
                      style: TextStyle(color: textSecondary),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary)),
                      ),
                      ElevatedButton(
                        onPressed: () => Navigator.pop(context, true),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.red,
                          foregroundColor: Colors.white, iconColor: Colors.white,
                        ),
                        child: Text(tr('יציאה', 'Sign Out'), style: const TextStyle(fontWeight: FontWeight.w900)),
                      ),
                    ],
                  ),
                );
                if (ok == true && context.mounted) await _signOut(context);
                break;
            }
          },
        ),
      ],
    );
  }

  Widget _adminMenuRow(IconData icon, String label, Color iconColor) {
    return Row(
      children: [
        Icon(icon, color: iconColor, size: 18),
        const SizedBox(width: spaceSm),
        Text(
          label,
          style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

Widget _secTitle(String t) => Text(t, style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 3));

Widget _groupInfoRow(IconData icon, String text) => Row(children: [
  Icon(icon, color: textSecondary, size: 13), const SizedBox(width: 6),
  Expanded(child: Text(text, style: TextStyle(color: textSecondary, fontSize: 12))),
]);

Widget _statCard(String label, String value, IconData icon, Color color) => Container(
  padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: color.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12), border: Border.all(color: color.withValues(alpha: 0.2))),
  child: Row(children: [
    Icon(icon, color: color, size: 22),
    const SizedBox(width: 10),
    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: TextStyle(color: textSecondary, fontSize: 10, letterSpacing: isHebrew ? 0 : 1), maxLines: 1, overflow: TextOverflow.ellipsis),
      Text(value, style: TextStyle(color: color, fontSize: 18, fontWeight: FontWeight.w900), maxLines: 1, overflow: TextOverflow.ellipsis),
    ])),
  ]));

Widget _bookCard(Map<String,dynamic> b, {BuildContext? context}) {
  final players=(b['players'] as List?)??[];
  return GestureDetector(
    onTap: context != null ? () => showBookingDetails(context, b) : null,
    child: Container(margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(b['stadiumName']??'', style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900, fontSize: 14), maxLines: 1, overflow: TextOverflow.ellipsis)),
          Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), decoration: BoxDecoration(color: accentAmber.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(6), border: Border.all(color: accentAmber.withValues(alpha: 0.3))), child: Text(b['bookingCode']??'', style: TextStyle(color: accentAmber, fontWeight: FontWeight.w900, letterSpacing: 2, fontSize: 12))),
          if (context != null) ...[const SizedBox(width: 8), const Icon(Icons.info_outline, color: Colors.blue, size: 16)],
        ]),
        const SizedBox(height: 6),
        Text('${b['userName']??''} • ${b['day']} ${b['date']} • ${b['time']}', style: TextStyle(color: textSecondary, fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 4),
        Text('${players.length}/${b['maxPlayers'] ?? 15} ${tr('שחקנים','players')}${players.isNotEmpty?': ${players.join(', ')}':''}', style: TextStyle(color: textSecondary, fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
      ])),
  );
}

Widget _errBox(String msg) => Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: Colors.red.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.red.withValues(alpha: 0.3))),
  child: Row(children: [const Icon(Icons.error_outline, color: Colors.red, size: 16), const SizedBox(width: 8), Expanded(child: Text(msg, style: const TextStyle(color: Colors.red, fontSize: 13)))]));