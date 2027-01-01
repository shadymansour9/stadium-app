import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../school/school_logic.dart';
import '../excel_report.dart' show reportBookingStart;
import '../theme/app_colors.dart' show TeamColors;
import '../theme/colors.dart';
import 'errors.dart';
import 'lang.dart';
import '../school/school_admin.dart';

String _firstName(dynamic n) {
  final parts = (n ?? '').toString().trim().split(RegExp(r'\s+'));
  return parts.isEmpty ? '' : parts.first;
}

/// The public face of a booking (booking_slots/{id}): enough to show the
/// time is taken and who's playing. No phone, first names only, and never
/// the 4-digit code or the link's token (with those anyone could join; the
/// rules refuse them here). Same fields as functions/slots.js: [listed] is
/// who holds a spot (not "not coming"), [waitIds] the full game's waiting list.
Map<String, dynamic> bookingSlotOf(Map<String, dynamic> b) => {
  'stadiumId': b['stadiumId'] ?? '',
  'stadiumName': b['stadiumName'] ?? '',
  'placeId': b['placeId'] ?? '',
  'ownGame': b['ownGame'] == true,
  if ('${b['placeCity'] ?? ''}'.isNotEmpty) 'placeCity': b['placeCity'],
  'day': b['day'] ?? '',
  'date': b['date'] ?? '',
  'time': b['time'] ?? '',
  'players': [for (final p in (b['players'] as List?) ?? const []) _firstName(p)],
  'playerIds': (b['playerIds'] as List?) ?? const [],
  'listed': {for (final id in (b['playerIds'] as List?) ?? const []) '$id'}
      .where((id) => id.isNotEmpty && ((b['attending'] as Map?) ?? const {})[id] != 'no').length,
  'waitIds': (b['waitIds'] as List?) ?? const [],
  'userId': b['userId'] ?? '',
  'userName': _firstName(b['userName']),
  'sport': b['sport'] ?? '',
  'format': b['format'] ?? '',
  'isDemo': b['isDemo'] == true,
  'bookingType': b['bookingType'] ?? '',
  'bookingTypeEn': b['bookingTypeEn'] ?? '',
  'bookingTypeIcon': b['bookingTypeIcon'] ?? '',
  'bookingTypeColor': b['bookingTypeColor'] ?? '',
  if (b['maxPlayers'] is num) 'maxPlayers': b['maxPlayers'],
};

bool _slotsFilled = false;

/// The owner's app fills booking_slots for upcoming bookings once per run,
/// so the public times are right from the first day (the server keeps them
/// in step afterwards).
Future<void> fillBookingSlots() async {
  if (_slotsFilled) return;
  _slotsFilled = true;
  try {
    final db = FirebaseFirestore.instance;
    final now = DateTime.now();
    final all = await db.collection('bookings').get();
    final upcoming = all.docs.where((d) => bookingDateIsUpcoming(d.data()['date'] as String?, now)).toList();
    for (var i = 0; i < upcoming.length; i += 400) {
      final batch = db.batch();
      for (final d in upcoming.skip(i).take(400)) {
        batch.set(db.collection('booking_slots').doc(d.id), bookingSlotOf(d.data()));
      }
      await batch.commit();
    }
  } catch (_) {
    _slotsFilled = false;
  }
  // Venues whose customer cards (CRM) were never built: a touch makes the
  // server build them now instead of at night.
  try {
    final db = FirebaseFirestore.instance;
    for (final v in (await db.collection('venues').get()).docs) {
      if (v.data()['crmBuiltAt'] == null) await v.reference.update({'crmRequestedAt': FieldValue.serverTimestamp()});
    }
  } catch (_) {/* the nightly rebuild covers it */}
}

/// Links the booking's document, not its 4-digit code: codes can repeat.
/// Always the website, so it opens on any phone without the app installed.
/// [token]: the game's secret (the booking's joinToken), without which the
/// server lets nobody new in; a link without it only opens the match room
/// for players already in. [focus]: 'open' or 'requests' in the room.
String bookingJoinLink(String bookingId, {String? token, String? focus}) {
  final origin = kIsWeb ? Uri.base.origin : 'https://stadium-d5b5f.web.app';
  return '$origin/?${Uri(queryParameters: {
    'join': bookingId,
    if (token != null && token.isNotEmpty) 'k': token,
    if (focus != null && focus.isNotEmpty) 'focus': focus,
  }).query}';
}

/// The link friends join with: the booking's own secret in it.
String bookingInviteLink(String bookingId, Map<String, dynamic> b) =>
    bookingJoinLink(bookingId, token: '${b['joinToken'] ?? ''}');

int weekdayFromDateString(String date) {
  final parts = date.split('/');
  final now = DateTime.now();
  var d = DateTime(now.year, int.parse(parts[1]), int.parse(parts[0]));
  if (now.difference(d).inDays > 180) d = DateTime(now.year + 1, d.month, d.day);
  return d.weekday % 7; // 0=Sun … 6=Sat
}

/// A group that is on and in season on a "d/M" date (no season = always).
bool _trainingOnDate(Map<String, dynamic> g, String dateStr) {
  if (g['active'] == false) return false;
  final parts = dateStr.split('/');
  final now = DateTime.now();
  var d = DateTime(now.year, int.parse(parts[1]), int.parse(parts[0]));
  if (now.difference(d).inDays > 180) d = DateTime(now.year + 1, d.month, d.day);
  final from = parseYmd(g['seasonStart'] as String?);
  final to = parseYmd(g['seasonEnd'] as String?);
  if (from != null && d.isBefore(from)) return false;
  if (to != null && d.isAfter(to)) return false;
  return true;
}

/// School groups in the shape the court-time helpers use: days 0=Sun…6=Sat
/// (groups store DateTime weekdays) and the group's display name.
List<Map<String, dynamic>> schoolGroupsAsTraining(Iterable<QueryDocumentSnapshot<Map<String, dynamic>>> docs) => [
  for (final d in docs)
    {
      ...d.data(),
      'id': d.id,
      'name': groupTitle(d.data()),
      'days': [for (final w in (d.data()['days'] as List? ?? const [])) (w as int) % 7],
    },
];

int minutesOfTime(String hhmm) {
  final p = hhmm.split(':');
  return int.parse(p[0]) * 60 + int.parse(p[1]);
}

bool trainingOverlapForSlot(List<Map<String, dynamic>> groups, String stadiumId, String dateStr, String slotLabel) {
  final wd = weekdayFromDateString(dateStr);
  final parts = slotLabel.split(' - ');
  if (parts.length < 2) return false;
  final sMin = minutesOfTime(parts[0].trim());
  final eMin = minutesOfTime(parts[1].trim());
  for (final g in groups) {
    if ((g['stadiumId'] ?? '') != stadiumId) continue;
    if (!_trainingOnDate(g, dateStr)) continue;
    final days = (g['days'] as List? ?? []);
    if (!days.contains(wd)) continue;
    final gStart = minutesOfTime(g['startTime'] as String? ?? '00:00');
    final gEnd   = minutesOfTime(g['endTime']   as String? ?? '00:00');
    if (sMin < gEnd && eMin > gStart) return true;
  }
  return false;
}

String? trainingNameForSlot(List<Map<String, dynamic>> groups, String stadiumId, String dateStr, String slotLabel) {
  final wd = weekdayFromDateString(dateStr);
  final parts = slotLabel.split(' - ');
  if (parts.length < 2) return null;
  final sMin = minutesOfTime(parts[0].trim());
  final eMin = minutesOfTime(parts[1].trim());
  for (final g in groups) {
    if ((g['stadiumId'] ?? '') != stadiumId) continue;
    if (!_trainingOnDate(g, dateStr)) continue;
    final days = (g['days'] as List? ?? []);
    if (!days.contains(wd)) continue;
    final gStart = minutesOfTime(g['startTime'] as String? ?? '00:00');
    final gEnd   = minutesOfTime(g['endTime']   as String? ?? '00:00');
    if (sMin < gEnd && eMin > gStart) return g['name'] as String? ?? tr('אימון', 'Training');
  }
  return null;
}

// ----- Recurring weekly blocks (admin-defined fixed reservations) -----
// Convention used in this app:
//   - dayOfWeek 0=Sun … 6=Sat (matches weekdayFromDateString output).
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
int endMinutes(String hhmm) {
  final m = minutesOfTime(hhmm);
  return m == 0 ? 24 * 60 : m;
}

/// Start and end minutes of a fixed block: its from-to hours, or the one
/// slot of older blocks.
(int, int)? fixedRange(Map<String, dynamic> b) {
  try {
    final st = b['startTime'] as String?;
    final en = b['endTime'] as String?;
    if (st != null && en != null) return (minutesOfTime(st), endMinutes(en));
    final p = ((b['time'] as String?) ?? '').split(' - ');
    if (p.length < 2) return null;
    return (minutesOfTime(p[0].trim()), endMinutes(p[1].trim()));
  } catch (_) {
    return null;
  }
}

/// Whether a slot label ("HH:mm - HH:mm") overlaps a range.
bool labelOverlaps(String? label, (int, int) r) {
  final p = (label ?? '').split(' - ');
  if (p.length < 2) return false;
  try {
    return minutesOfTime(p[0].trim()) < r.$2 && endMinutes(p[1].trim()) > r.$1;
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
    if (!fixedDays(b).contains(weekdayFromDateString(dateStr))) return false;
    final until = fixedUntil(b);
    if (until != null && _dateOfKey(dateStr).isAfter(until)) return false;
  } catch (_) {
    return false;
  }
  final r = fixedRange(b);
  return r != null && labelOverlaps(slotLabel, r);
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
  return r.isEmpty ? tr('קבוע', 'Fixed') : r;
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

Future<void> saveSkips(BuildContext context, String blockId, Set<String> keep, {bool quiet = false}) async {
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

// Default booking types (used if none defined in Firestore)
final List<Map<String, dynamic>> defaultBookingTypes = [
  {'name': 'כדורגל',      'nameEn': 'Football',   'icon': 'soccer',      'price': 300, 'color': 'green'},
  {'name': 'יום הולדת',   'nameEn': 'Birthday',   'icon': 'cake',        'price': 500, 'color': 'pink'},
  {'name': 'אירוע',       'nameEn': 'Event',      'icon': 'celebration', 'price': 600, 'color': 'purple'},
  {'name': 'אימון קבוצתי','nameEn': 'Training',   'icon': 'groups',      'price': 400, 'color': 'blue'},
];

final List<String> trainingDayNames   = ['ראשון','שני','שלישי','רביעי','חמישי','שישי','שבת'];
final List<String> trainingDayNamesEn = ['Sunday','Monday','Tuesday','Wednesday','Thursday','Friday','Saturday'];

IconData iconForType(String? icon) {
  switch (icon) {
    case 'cake':        return Icons.cake;
    case 'celebration': return Icons.celebration;
    case 'groups':      return Icons.groups;
    case 'party':       return Icons.emoji_events;
    case 'tennis':      return Icons.sports_tennis;
    default:            return Icons.sports_soccer;
  }
}

Color colorForType(String? color) {
  switch (color) {
    case 'pink':   return colorError;
    case 'purple': return TeamColors.c;
    case 'blue':   return colorInfo;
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
/// [slotLengthMinutes] when you need to treat 00:00 as end-of-day.
int _toMinutesStr(String t) {
  final p = t.split(':');
  return int.parse(p[0]) * 60 + int.parse(p[1]);
}

/// Add `durationMinutes` to a "HH:mm" string, wrapping around midnight.
/// 23:30 + 60 → "00:30", 22:00 + 120 → "00:00".
String addMinutes(String start, int durationMinutes) {
  final total = (_toMinutesStr(start) + durationMinutes) % (24 * 60);
  final h = total ~/ 60;
  final m = total % 60;
  return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
}

/// Returns the duration (in minutes) between two "HH:mm" times. Treats
/// "00:00" as end-of-day when it appears as the end time, so 22:00→00:00
/// returns 120 (not -1320).
int slotLengthMinutes(String start, String end) {
  final s = _toMinutesStr(start);
  var e = _toMinutesStr(end);
  if (e <= s) e += 24 * 60;
  return e - s;
}

/// Compute the price for a slot of [durationMinutes] at [pricePerHour].
/// Rounds to the nearest integer shekel.
int priceForSlot(int pricePerHour, int durationMinutes) {
  return (pricePerHour * durationMinutes / 60).round();
}

/// Format a price label like "₪225/1.5h" or "₪300/2h". Whole-hour
/// durations drop the trailing ".0".
String priceLabel(int price, int durationMinutes) {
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
    final end = addMinutes(start, durationMinutes);
    slots.add({'start': start, 'end': end});
    cursor += durationMinutes;
  }
  return slots;
}

/// Backward-compat shim: existing call sites use this for the +2h default.
String addTwoHours(String start) => addMinutes(start, 120);

String slotRangeLabel(Map<String, String> slot) => '${slot['start']} - ${slot['end']}';

/// Bookings store their date as "day/month".
String dateKeyOf(DateTime d) => '${d.day}/${d.month}';

/// A booking's price field is text such as "₪300"; this is the number in it.
int bookingAmount(Map<String, dynamic> b) =>
    int.tryParse((b['price']?.toString() ?? '0').split('/').first.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;

/// Start of a booking ("d/m" + "HH:MM - HH:MM"), or null if it can't be read.
DateTime? bookingStart(Map<String, dynamic> b) => reportBookingStart(b, DateTime.now());

/// 06:00 … 23:30, then 00:00 for closing at midnight.
final List<String> kCourtTimes = [
  for (var m = 6 * 60; m < 24 * 60; m += 30)
    '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}',
  '00:00',
];

String slotLengthLabel(int m) =>
    m == 60 ? tr('שעה', '1 hour') : m == 90 ? tr('שעה וחצי', '1.5 hours') : m == 120 ? tr('שעתיים', '2 hours') : tr('$m דקות', '$m min');

/// True when a booking date ("d/m", no year in the data) is today or later.
bool bookingDateIsUpcoming(String? date, DateTime now) {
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
