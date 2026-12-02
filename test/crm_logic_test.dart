import 'package:flutter_test/flutter_test.dart';
import 'package:stadium_app/modules/crm_logic.dart';

void main() {
  final today = DateTime(2026, 12, 2);

  group('segments', () {
    test('regular: 3 or more visits in the last 30 days', () {
      expect(segmentsOf({'visits': ['2026-12-01', '2026-11-20', '2026-11-10']}, today), contains(kSegRegular));
      expect(segmentsOf({'visits': ['2026-12-01', '2026-11-20', '2026-10-01']}, today), isNot(contains(kSegRegular)));
      // A booking ahead isn't a visit yet.
      expect(segmentsOf({'visits': ['2026-12-20', '2026-12-01', '2026-11-20']}, today), isNot(contains(kSegRegular)));
    });
    test('inactive: booked before, nothing in 30 days or ahead', () {
      expect(segmentsOf({'visits': ['2026-10-15']}, today), contains(kSegInactive));
      expect(segmentsOf({'visits': ['2026-12-20', '2026-10-15']}, today), isNot(contains(kSegInactive)));
      expect(segmentsOf({'visits': <String>[]}, today), isNot(contains(kSegInactive)));
    });
    test('debtor and new', () {
      expect(segmentsOf({'debt': 150}, today), contains(kSegDebtor));
      expect(segmentsOf({'debt': 0}, today), isNot(contains(kSegDebtor)));
      expect(segmentsOf({'firstVisit': '2026-11-25'}, today), contains(kSegNew));
      expect(segmentsOf({'firstVisit': '2026-11-01'}, today), isNot(contains(kSegNew)));
    });
  });

  test('WhatsApp links', () {
    expect(waNumber('050-123 4567'), '972501234567');
    final uri = waLink('0501234567', 'היי {name}, מתגעגעים!', name: 'Dana Levi');
    expect(uri.host, 'wa.me');
    expect(uri.path, '/972501234567');
    expect(uri.queryParameters['text'], 'היי Dana, מתגעגעים!');
  });

  test('search by name or phone', () {
    final c = {'name': 'Dana Levi', 'phone': '0501234567'};
    expect(customerMatches(c, 'dana'), isTrue);
    expect(customerMatches(c, '050-123'), isTrue);
    expect(customerMatches(c, 'avi'), isFalse);
    expect(customerMatches(c, ''), isTrue);
  });
}
