// CRM rules that don't touch Firebase (segments, WhatsApp links), so they
// can be unit tested. Customer cards come from venue_customers (built by
// functions/crm.js).

const String kSegRegular = 'regular';
const String kSegInactive = 'inactive';
const String kSegDebtor = 'debtor';
const String kSegNew = 'new';
const List<String> kSegments = [kSegRegular, kSegInactive, kSegDebtor, kSegNew];

String _ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// The automatic groups a customer is in on [today]:
///   regular  - 3+ visits in the last 30 days
///   inactive - booked before, but nothing in the last 30 days (or ahead)
///   debtor   - owes money
///   new      - first booking in the last 14 days
Set<String> segmentsOf(Map<String, dynamic> card, DateTime today) {
  final t = _ymd(today);
  final d30 = _ymd(today.subtract(const Duration(days: 30)));
  final d14 = _ymd(today.subtract(const Duration(days: 14)));
  final visits = ((card['visits'] as List?) ?? const []).cast<String>();
  final first = (card['firstVisit'] as String?) ?? '';
  final out = <String>{};
  if (visits.where((v) => v.compareTo(d30) >= 0 && v.compareTo(t) <= 0).length >= 3) out.add(kSegRegular);
  if (visits.isNotEmpty && !visits.any((v) => v.compareTo(d30) >= 0)) out.add(kSegInactive);
  if (((card['debt'] as num?) ?? 0) > 0) out.add(kSegDebtor);
  if (first.isNotEmpty && first.compareTo(d14) >= 0) out.add(kSegNew);
  return out;
}

/// Israeli number to WhatsApp's international form: 0501234567 -> 972501234567.
String waNumber(String phone) {
  var d = phone.replaceAll(RegExp(r'\D'), '');
  if (d.startsWith('0')) d = '972${d.substring(1)}';
  return d;
}

/// wa.me link with the message, {name} replaced by the customer's first name.
Uri waLink(String phone, String message, {String name = ''}) {
  final first = name.trim().split(RegExp(r'\s+')).first;
  final text = message.replaceAll('{name}', first);
  return Uri.parse('https://wa.me/${waNumber(phone)}?text=${Uri.encodeComponent(text)}');
}

/// Search by name or phone (digits in any format).
bool customerMatches(Map<String, dynamic> card, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  final name = ((card['name'] as String?) ?? '').toLowerCase();
  final digits = q.replaceAll(RegExp(r'\D'), '');
  final phone = ((card['phone'] as String?) ?? '');
  return name.contains(q) || (digits.length >= 3 && phone.contains(digits));
}
