import 'package:flutter_test/flutter_test.dart';
import 'package:stadium_app/services/booking_logic.dart';

void main() {
  // Sunday 22/11/2026, 18:30. Block: every Sunday (0) 20:00 - 21:00.
  final now = DateTime(2026, 11, 22, 18, 30);
  final block = <String, dynamic>{'id': 'b1', 'stadiumId': 's1', 'dayOfWeek': 0, 'time': '20:00 - 21:00', 'active': true};

  test('next dates include today while the slot is ahead', () {
    final d = nextFixedDates(block, count: 3, now: now).map(fixedDateKey).toList();
    expect(d, ['22/11', '29/11', '6/12']);
    final later = nextFixedDates(block, count: 2, now: DateTime(2026, 11, 22, 20, 30)).map(fixedDateKey).toList();
    expect(later, ['29/11', '6/12']);
  });

  // The court's times read "d/M" dates from today on, so these two tests use
  // the coming weeks: fixed dates broke when the year changed.
  final today = DateTime.now();
  DateTime comingSunday(int week) => DateTime(today.year, today.month, today.day + 7 - today.weekday % 7 + 7 * week);
  String dm(DateTime d, [int plus = 0]) => fixedDateKey(DateTime(d.year, d.month, d.day + plus));

  test('a freed date is free only that week', () {
    final first = dm(comingSunday(0)), next = dm(comingSunday(1));
    final b = {...block, 'skipDates': [first]};
    expect(recurringBlockForSlot([b], 's1', first, '20:00 - 21:00'), isFalse);
    expect(recurringBlockForSlot([b], 's1', next, '20:00 - 21:00'), isTrue);
    expect(freedFixedForSlot([b], 's1', first, '20:00 - 21:00')?['id'], 'b1');
    expect(freedFixedForSlot([b], 's1', next, '20:00 - 21:00'), isNull);
  });

  test('a from-to range on several days closes every slot inside it', () {
    // Sunday + Wednesday 16:00-20:00, until the Sunday after.
    final sun = comingSunday(0), last = comingSunday(1);
    String ymd(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';
    final b = <String, dynamic>{'id': 's', 'stadiumId': 's1', 'days': [0, 3], 'startTime': '16:00', 'endTime': '20:00',
      'until': ymd(last), 'active': true};
    expect(recurringBlockForSlot([b], 's1', dm(sun), '16:00 - 17:00'), isTrue);
    expect(recurringBlockForSlot([b], 's1', dm(sun), '19:00 - 20:00'), isTrue);
    expect(recurringBlockForSlot([b], 's1', dm(sun), '20:00 - 21:00'), isFalse);
    expect(recurringBlockForSlot([b], 's1', dm(sun, 3), '18:00 - 20:00'), isTrue);  // Wednesday
    expect(recurringBlockForSlot([b], 's1', dm(sun, 2), '18:00 - 19:00'), isFalse); // Tuesday
    expect(recurringBlockForSlot([b], 's1', dm(last, 3), '18:00 - 19:00'), isFalse); // after until
    final dates = nextFixedDates({...b, 'until': '2026-12-06'}, count: 10, now: DateTime(2026, 11, 22, 10)).map(fixedDateKey).toList();
    expect(dates, ['22/11', '25/11', '29/11', '2/12', '6/12']);
  });

  test('clash check sees overlapping hours on a shared day', () {
    final b = <String, dynamic>{'days': [1], 'startTime': '12:00', 'endTime': '14:00', 'active': true};
    expect(fixedClash([b], [1, 4], 13 * 60, 15 * 60), isNotNull);
    expect(fixedClash([b], [1], 14 * 60, 15 * 60), isNull);
    expect(fixedClash([b], [2], 12 * 60, 14 * 60), isNull);
    // an older one-slot block
    expect(fixedClash([{'dayOfWeek': 1, 'time': '23:00 - 00:00'}], [1], 23 * 60 + 30, 24 * 60), isNotNull);
  });
}
