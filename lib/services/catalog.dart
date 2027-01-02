import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../excel_report.dart';
import '../israel_cities.dart';
import 'booking_logic.dart';
import 'contact_share.dart';
import 'lang.dart';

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

// ==================== CONNECTED TO STADIUM ====================
// A venue is connected once its owner agreed to take bookings through the
// app. Only the app's owner turns it on (venues/{id}.connected); missing
// means not connected. A venue that isn't connected is still listed, but
// only as a place: name, city, address and navigation. No price, free hours
// or booking; players organize their own game there (place_screen).
bool venueConnected(Map<String, dynamic>? venue) => venue?['connected'] == true;

/// The venue of a court, removed courts and hidden venues included.
Map<String, dynamic>? venueOfCourt(String courtId) {
  final v = venueForStadium(courtId);
  if (v != null) return v;
  for (final h in hiddenVenues) {
    if ((h['stadiumIds'] as List).contains(courtId)) return h;
  }
  for (final c in hiddenCourts) {
    if (c['id'] == courtId) return venueById('${c['venueId'] ?? ''}');
  }
  return null;
}

bool courtConnected(Map<String, dynamic>? court) => venueConnected(venueOfCourt('${court?['id'] ?? ''}'));

/// The court a booking is at: the one that was booked, or the place the
/// organizer picked for their own game ([isOwnGame]).
String bookingPlaceId(Map<String, dynamic> b) {
  final id = '${b['stadiumId'] ?? ''}';
  return id.isNotEmpty ? id : '${b['placeId'] ?? ''}';
}

Map<String, dynamic>? bookingCourt(Map<String, dynamic> b) => stadiumById(bookingPlaceId(b));

/// A game a player organized at a court that isn't connected: it's theirs,
/// the court doesn't know about it.
bool isOwnGame(Map<String, dynamic> b) => b['ownGame'] == true;

/// What goes next to the court's name: its venue. Empty when there's none,
/// or it's the same as the name.
String bookingVenueName(Map<String, dynamic> b) {
  final venue = '${venueForStadium(bookingPlaceId(b))?['name'] ?? ''}'.trim();
  return venue == '${b['stadiumName'] ?? ''}'.trim() ? '' : venue;
}

/// Nobody booked this court through the venue: the player's own game, or an
/// older booking / fixed slot at a venue that isn't connected.
bool bookingNotWithCourt(Map<String, dynamic> b) {
  if (isOwnGame(b)) return true;
  final venue = venueOfCourt(bookingPlaceId(b));
  return venue != null && !venueConnected(venue);
}

/// The price to show with a booking: none when it isn't with the court.
int shownAmount(Map<String, dynamic> b) => bookingNotWithCourt(b) ? 0 : bookingAmount(b);

String get notConnectedNote => tr('המגרש לא מחובר ל-STADIUM. את המגרש סוגרים מול המגרש עצמו.',
    "This court isn't connected to STADIUM. Book the court with the court itself.");
String get notConnectedTag => tr('לא מחובר', 'Not connected');
String get notBookedLabel => tr('לא הוזמן מול המגרש', 'Not booked with the court');

/// Players can book here: a connected venue, and the court has a price.
bool courtBookable(Map<String, dynamic> court) => courtConnected(court) && courtIsReady(court);

/// Some court here can be booked in the app. Until then nothing on Home
/// promises booking; it's about organizing your own game.
bool get bookingOn => venues.any(venueConnected) && allStadiums.any(courtBookable);

/// The owner hid the court's venue (venues/{id}.active == false).
bool courtVenueHidden(Map<String, dynamic>? court) => hiddenVenues.any((v) => (v['stadiumIds'] as List).contains(court?['id']));

/// Players see the court: bookable, or listed as a place only. Never one
/// whose venue is hidden, also not from its direct link.
bool courtShown(Map<String, dynamic> court) => !courtVenueHidden(court) && (!courtConnected(court) || courtIsReady(court));

/// A court whose admin hasn't set a price yet can't be booked.
bool courtIsReady(Map<String, dynamic> court) => court['pricePerHour'] is num || court['price'] is num;

/// A court in its trial period (the owner's switch, 2026-12-14): a booking
/// doesn't take the time from others, so a test booking nobody cancels
/// blocks no one. Several groups may book the same time; the admin sees all.
bool courtOpenBooking(Map<String, dynamic>? court) => court?['openBooking'] == true;

/// Venues players can see: at least one court to show (see [courtShown]).
bool venueIsReady(Map<String, dynamic> venue) {
  final ids = (venue['stadiumIds'] as List? ?? const []).cast<String>();
  return allStadiums.any((s) => ids.contains(s['id']) && courtShown(s));
}

Map<String, dynamic>? venueById(String id) {
  try { return venues.firstWhere((v) => v['id'] == id); } catch (_) { return null; }
}

/// For the venue's own admins, who keep managing it while it's hidden.
Map<String, dynamic>? managedVenueById(String id) {
  for (final v in [...venues, ...hiddenVenues]) {
    if (v['id'] == id) return v;
  }
  return null;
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

/// The public court ("מגרש ציבורי"), for any regular game: its venue has this
/// for a city. It shows in every city and adds none to the filters, and so do
/// the open games there.
const String kEveryCity = 'All cities';
bool everyCityVenue(Map<String, dynamic>? venue) => venue?['regionEn'] == kEveryCity;

/// The venue's name in the current language.
String venueDisplayName(Map<String, dynamic> venue) =>
    '${isHebrew ? venue['name'] ?? '' : venue['nameEn'] ?? venue['name'] ?? ''}';

/// Display name of a city key in the current language.
String cityLabel(String key) {
  if (key == kEveryCity) return tr('כל הערים', kEveryCity);
  for (final v in venues) {
    if (venueCityKey(v) == key) {
      return isHebrew ? ((v['region'] as String?) ?? key) : key;
    }
  }
  // No court there now (an open game at a hidden venue): from the list of cities.
  return isHebrew ? (exactCity(key)?.$1 ?? key) : key;
}

IconData sportIcon(String sport) =>
    sport == kSportFootball ? Icons.sports_soccer_rounded : Icons.sports_tennis_rounded;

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
  var cursor = minutesOfTime(open);
  var end = minutesOfTime(close);
  if (end <= cursor) end += 24 * 60;
  while (cursor + durationMinutes <= end) {
    final m = cursor % (24 * 60);
    final start = '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
    slots.add({'start': start, 'end': addMinutes(start, durationMinutes)});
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

/// The code-defined venues/courts, captured once so reloads start clean.
List<Map<String, dynamic>>? _baseStadiums;
List<Map<String, dynamic>>? _baseVenues;

/// Courts the owner removed. Kept so they can be restored, and so their names
/// stay reserved (see [courtNameTaken]).
final List<Map<String, dynamic>> hiddenCourts = [];

/// Venues the owner hid with the "מוסתר" switch. Players don't see them;
/// their courts, admins and bookings stay as they are.
final List<Map<String, dynamic>> hiddenVenues = [];

/// True when another court, a removed one included, already has [name]
/// (case and outer spaces ignored). Names stay unique: players, bookings
/// and reports tell courts apart by name. [exceptId] is the court being
/// renamed, so keeping its own name is fine.
bool courtNameTaken(String name, {String? exceptId}) {
  final n = name.trim().toLowerCase();
  return [...allStadiums, ...hiddenCourts]
      .any((c) => c['id'] != exceptId && '${c['name'] ?? ''}'.trim().toLowerCase() == n);
}

/// Whether saving [name] renames [court]: only when the name may be edited
/// and differs from the saved one (outer spaces ignored). Otherwise the save
/// leaves `name` out, so a court admin's save stays within their rules.
bool courtRenamed(Map<String, dynamic> court, String name, {required bool canEditName}) =>
    canEditName && name.trim().isNotEmpty && name.trim() != '${court['name'] ?? ''}'.trim();

/// Court ids by today's names, removed courts included.
Map<String, String> courtIdsByName() => {
  for (final c in [...allStadiums, ...hiddenCourts]) '${c['name'] ?? ''}': c['id'] as String,
};

/// The court a booking belongs to: its stadiumId, or for very old bookings
/// without one, the court that has its name today.
String? bookingCourtId(Map<String, dynamic> b, Map<String, String> idByName) {
  final id = '${b['stadiumId'] ?? ''}';
  // A player's own game isn't the court's booking.
  if (isOwnGame(b)) return null;
  return id.isNotEmpty ? id : idByName['${b['stadiumName'] ?? ''}'];
}

/// A court's bookings from two lookups (doc id → data): by stadiumId and by
/// name, each booking once. One found by name counts only when it has no
/// stadiumId, because a renamed court's old name may belong to another
/// court now.
List<Map<String, dynamic>> courtBookings(
    Map<String, Map<String, dynamic>> byId, Map<String, Map<String, dynamic>> byName) => [
  ...byId.values,
  for (final e in byName.entries)
    if (!byId.containsKey(e.key) && !isOwnGame(e.value) && '${e.value['stadiumId'] ?? ''}'.isEmpty) e.value,
];

/// Merges the `venues` and `stadiums` collections over the code-defined lists.
/// A doc with the same id as a code-defined entry overrides it (active:false
/// hides it). On any failure the current lists stay as they are, so the
/// football venues keep working.
Future<void> loadCatalog() {
  final load = _loadCatalog();
  _loadingCatalog = load;
  return load.whenComplete(() { if (identical(_loadingCatalog, load)) _loadingCatalog = null; });
}

Future<void>? _loadingCatalog;

/// Waits until there are venues to look at, joining a load that already
/// runs instead of starting a second one.
Future<void> ensureCatalog() async {
  if (venues.isEmpty) await (_loadingCatalog ?? loadCatalog());
}

Future<void> _loadCatalog() async {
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
  hiddenVenues
    ..clear()
    ..addAll(clubs.values.where((v) => v['active'] == false && (v['stadiumIds'] as List).isNotEmpty));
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
