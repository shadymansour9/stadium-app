import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/israel_cities.dart';
import 'package:stadium_app/services/lang.dart';

void main() {
  group('cleanPersonName', () {
    test('a name typed twice is kept once', () {
      expect(cleanPersonName('שפיק נזאר שפיק שחאדה שפיק נזאר שפיק שחאדה'), 'שפיק נזאר שפיק שחאדה');
      expect(cleanPersonName('Dana Dana'), 'Dana');
    });
    test('extra spaces are removed, real names stay', () {
      expect(cleanPersonName('  Dana   Levi '), 'Dana Levi');
      expect(cleanPersonName('Levi Levi Cohen'), 'Levi Levi Cohen');
      expect(cleanPersonName('Dana'), 'Dana');
    });
  });

  group('exactCity', () {
    test('Hebrew or English name from the list', () {
      expect(exactCity('נצרת'), ('נצרת', 'Nazareth'));
      expect(exactCity('  nazareth '), ('נצרת', 'Nazareth'));
    });
    test('free text is not a city', () {
      expect(exactCity('kika nazareth'), isNull);
      expect(exactCity('עשעשעש'), isNull);
      expect(exactCity(''), isNull);
    });
  });

  group('keepTimeRanges', () {
    test('a range is kept in reading order, the rest is untouched', () {
      expect(keepTimeRanges('ההזמנה ב-20:00 - 21:30 אושרה'), 'ההזמנה ב-\u206620:00 - 21:30\u2069 אושרה');
      expect(keepTimeRanges('9:00-10:30, 20:00–21:30'), '\u20669:00-10:30\u2069, \u206620:00–21:30\u2069');
      expect(keepTimeRanges('המשחק מתחיל ב-20:00'), 'המשחק מתחיל ב-20:00');
      expect(keepTimeRanges(''), '');
    });
    test('a saved text keeps its own direction; an empty one stays empty', () {
      expect(savedText('ב-20:00 - 21:30'), '\u2068ב-\u206620:00 - 21:30\u2069\u2069');
      expect(savedText(''), '');
    });
    test('a range that is already protected is not wrapped again', () {
      expect(keepTimeRanges('\u206620:00 - 21:30\u2069'), '\u206620:00 - 21:30\u2069');
    });
  });
}
