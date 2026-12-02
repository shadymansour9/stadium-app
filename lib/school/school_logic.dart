// Kids school: rules that don't touch Firebase, so they can be unit tested.
//
// Data (all scoped by venueId):
//   school_coaches/{id}        venueId, name, photoUrl, bio, phone, birthYears,
//                              active, email? (an email = the coach can sign in)
//   school_plans/{id}          venueId, type monthly|season|punch, name, price,
//                              sessions (punch cards), active
//   school_groups/{id}         venueId, stadiumId, name, birthYearFrom/To,
//                              coachId, days, startTime, endTime, capacity,
//                              seatCount, seasonStart, seasonEnd, active
//   children/{id}              parentUserId, name, birthDate (yyyy-MM-dd)
//   school_registrations/{id}  venueId, groupId, childId, parent…, planId,
//                              planType, price, status, holdsSeat,
//                              sessionsLeft, paymentStatus, amountPaid
//     /private/medical         notes (parent, venue admin, the group's coach)
//     /payments/{id}           amount, method, provider, recordedBy, at
//   school_sessions/{groupId_yyyy-MM-dd}  attendance {registrationId: bool}
//   school_messages/{id}       updates from the admin/coach to a group's parents

/// Registration states.
const String kRegPending = 'pending';
const String kRegApproved = 'approved';
const String kRegRejected = 'rejected';
const String kRegWaitlisted = 'waitlisted';
const String kRegCancelled = 'cancelled';

/// Plan types.
const String kPlanMonthly = 'monthly';
const String kPlanSeason = 'season';
const String kPlanPunch = 'punch';

/// Payment states.
const String kPayUnpaid = 'unpaid';
const String kPayPartial = 'partial';
const String kPayPaid = 'paid';

/// Birth year from "yyyy-MM-dd" (or any string starting with the year).
int? birthYearOf(String? birthDate) {
  if (birthDate == null || birthDate.length < 4) return null;
  return int.tryParse(birthDate.substring(0, 4));
}

/// A group takes children born in [from]..[to] (either order; a missing bound
/// means open on that side).
bool birthYearFits(int? birthYear, int? from, int? to) {
  if (birthYear == null) return false;
  if (from != null && to != null && from > to) {
    final t = from;
    from = to;
    to = t;
  }
  if (from != null && birthYear < from) return false;
  if (to != null && birthYear > to) return false;
  return true;
}

/// "2016–2017" / "2016" / "" for a group's birth years.
String birthYearsLabel(int? from, int? to) {
  if (from == null && to == null) return '';
  if (from == null || to == null || from == to) return '${from ?? to}';
  return from < to ? '$from–$to' : '$to–$from';
}

/// Punch card after attendance changes for one session: marking present uses
/// a session, un-marking gives it back. Never below zero. Other plans: null.
int? sessionsLeftAfter({
  required String planType,
  required int? sessionsLeft,
  required bool wasPresent,
  required bool nowPresent,
}) {
  if (planType != kPlanPunch) return sessionsLeft;
  final left = sessionsLeft ?? 0;
  if (wasPresent == nowPresent) return left;
  if (nowPresent) return left > 0 ? left - 1 : 0;
  return left + 1;
}

/// Payment state from what was paid against the price.
String paymentStatusFor(num price, num paid) {
  if (paid <= 0) return price <= 0 ? kPayPaid : kPayUnpaid;
  if (paid >= price) return kPayPaid;
  return kPayPartial;
}

/// Whether a registration still holds a seat in its group.
bool holdsSeat(String status) => status == kRegPending || status == kRegApproved;

/// Result of trying to register into a group with [seatCount] of [capacity]
/// taken: a seat (pending) or the waitlist.
({String status, bool holdsSeat, int seatCount}) registerInto({
  required int seatCount,
  required int capacity,
}) {
  if (capacity > 0 && seatCount < capacity) {
    return (status: kRegPending, holdsSeat: true, seatCount: seatCount + 1);
  }
  return (status: kRegWaitlisted, holdsSeat: false, seatCount: seatCount);
}

/// Session doc id for a group on a day.
String sessionId(String groupId, DateTime day) =>
    '${groupId}_${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

/// Group training days are DateTime weekdays (1 = Monday … 7 = Sunday),
/// shown Sunday first like an Israeli week.
const List<int> kWeekOrderIL = [
  DateTime.sunday, DateTime.monday, DateTime.tuesday, DateTime.wednesday,
  DateTime.thursday, DateTime.friday, DateTime.saturday,
];

List<int> sortedDays(Iterable<int> days) =>
    kWeekOrderIL.where(days.toSet().contains).toList();

/// "yyyy-MM-dd".
String ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime? parseYmd(String? s) {
  if (s == null || s.length != 10) return null;
  final y = int.tryParse(s.substring(0, 4)), m = int.tryParse(s.substring(5, 7)), d = int.tryParse(s.substring(8, 10));
  if (y == null || m == null || d == null) return null;
  return DateTime(y, m, d);
}

/// The next [count] training days of a group from [from] (inclusive), inside
/// its season when it has one.
List<DateTime> upcomingSessions({
  required Iterable<int> days,
  required DateTime from,
  int count = 4,
  DateTime? seasonStart,
  DateTime? seasonEnd,
}) {
  final want = days.toSet();
  if (want.isEmpty || count <= 0) return const [];
  var d = DateTime(from.year, from.month, from.day);
  if (seasonStart != null && d.isBefore(seasonStart)) d = DateTime(seasonStart.year, seasonStart.month, seasonStart.day);
  final out = <DateTime>[];
  for (var i = 0; i < 400 && out.length < count; i++) {
    if (seasonEnd != null && d.isAfter(seasonEnd)) break;
    if (want.contains(d.weekday)) out.add(d);
    d = DateTime(d.year, d.month, d.day + 1);
  }
  return out;
}

/// Firestore error codes after which a sign-up / cancel transaction is tried
/// again: a parallel sign-up changed the seat count under us (the rules may
/// then say permission-denied rather than a conflict).
bool isRetryableRegError(String code) =>
    code == 'permission-denied' || code == 'aborted' || code == 'failed-precondition' || code == 'unavailable';

/// Punch card when a child is marked for one session. A session is charged
/// only when there was one left, and un-marking gives back only a charged
/// one, so marking with an empty card and undoing it can't add a session.
({int left, bool charged}) punchAfterMark({required int left, required bool charged, required bool present}) {
  if (present && !charged) return left > 0 ? (left: left - 1, charged: true) : (left: 0, charged: false);
  if (!present && charged) return (left: left + 1, charged: false);
  return (left: left, charged: charged);
}

/// Training days of a group up to [today] (newest first), within the season.
List<DateTime> recentSessions({
  required Iterable<int> days,
  required DateTime today,
  int count = 6,
  DateTime? seasonStart,
}) {
  final want = days.toSet();
  if (want.isEmpty) return const [];
  final out = <DateTime>[];
  var d = DateTime(today.year, today.month, today.day);
  for (var i = 0; i < 120 && out.length < count; i++) {
    if (seasonStart != null && d.isBefore(seasonStart)) break;
    if (want.contains(d.weekday)) out.add(d);
    d = DateTime(d.year, d.month, d.day - 1);
  }
  return out;
}

/// Payment methods the school records by hand.
const String kPayCash = 'cash';
const String kPayPaybox = 'paybox';
const String kPayTransfer = 'transfer';
const String kPayOther = 'other';

/// "yyyy-MM".
String monthKey(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';

/// What a registration owes now. Monthly plans: this month's payments
/// (registrations.paidMonths {"yyyy-MM": amount}); season and punch card:
/// everything paid (amountPaid).
({String status, num paid, num due}) paymentState(Map<String, dynamic> reg, DateTime now) {
  final price = (reg['price'] as num?) ?? 0;
  final num paid = reg['planType'] == kPlanMonthly
      ? (((reg['paidMonths'] as Map?) ?? const {})[monthKey(now)] as num? ?? 0)
      : ((reg['amountPaid'] as num?) ?? 0);
  final due = price - paid;
  return (status: paymentStatusFor(price, paid), paid: paid, due: due > 0 ? due : 0);
}

/// Whether the school expects money from this registration now.
bool owesMoney(Map<String, dynamic> reg, DateTime now) {
  final s = reg['status'] as String? ?? '';
  if (s != kRegApproved && s != kRegPending) return false;
  return paymentState(reg, now).status != kPayPaid;
}

/// Children marked present per session, on average; null when no session
/// was marked (attendance is optional).
double? averagePresent(Iterable<Map> attendances) {
  final marked = attendances.where((a) => a.isNotEmpty).toList();
  if (marked.isEmpty) return null;
  final total = marked.fold<int>(0, (n, a) => n + a.values.where((v) => v == true).length);
  return total / marked.length;
}
