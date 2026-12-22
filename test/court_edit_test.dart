// Editing a court from the owner's screen: the name stays unique, a save
// only sends `name` when it really changed, and a renamed court keeps its
// bookings (they are found by stadiumId, the name is only a fallback).
import 'package:flutter_test/flutter_test.dart';
import 'package:stadium_app/services/catalog.dart';

void main() {
  setUp(() => applyCatalog(
        [{'id': 'v1', 'name': 'Arena'}],
        [
          {'id': 'c1', 'name': 'מגרש מרכזי', 'venueId': 'v1'},
          {'id': 'c2', 'name': 'Court 2', 'venueId': 'v1'},
          {'id': 'c3', 'name': 'מגרש ישן', 'venueId': 'v1', 'active': false},
        ],
      ));
  tearDown(() => applyCatalog(const [], const []));

  group('courtNameTaken', () {
    test("another court's name is taken, case and outer spaces ignored", () {
      expect(courtNameTaken('  court 2 '), isTrue);
      expect(courtNameTaken('מגרש מרכזי'), isTrue);
    });

    test("a removed court's name stays reserved", () {
      expect(hiddenCourts.map((c) => c['id']), ['c3']);
      expect(courtNameTaken('מגרש ישן'), isTrue);
    });

    test('renaming: keeping its own name is fine, taking another one is not', () {
      expect(courtNameTaken('מגרש מרכזי', exceptId: 'c1'), isFalse);
      expect(courtNameTaken('Court 2', exceptId: 'c1'), isTrue);
      expect(courtNameTaken('מגרש ישן', exceptId: 'c1'), isTrue);
    });

    test('a new name is free', () {
      expect(courtNameTaken('מגרש צפוני'), isFalse);
      expect(courtNameTaken('מגרש צפוני', exceptId: 'c1'), isFalse);
    });
  });

  group('courtRenamed', () {
    final court = {'id': 'c1', 'name': 'מגרש מרכזי'};

    test('the same name, also with spaces around it, is no rename', () {
      expect(courtRenamed(court, 'מגרש מרכזי', canEditName: true), isFalse);
      expect(courtRenamed(court, '  מגרש מרכזי ', canEditName: true), isFalse);
    });

    test('a new name is a rename for whoever may edit it', () {
      expect(courtRenamed(court, 'מגרש A', canEditName: true), isTrue);
    });

    test("without the name field (the court's admin) the save never sends a name", () {
      expect(courtRenamed(court, 'מגרש A', canEditName: false), isFalse);
    });

    test('an empty name is never saved', () {
      expect(courtRenamed(court, '   ', canEditName: true), isFalse);
    });
  });

  group('a renamed court keeps its bookings', () {
    test('bookingCourtId: stadiumId first, the name only for bookings without one', () {
      final idByName = courtIdsByName();
      expect(idByName['Court 2'], 'c2');
      expect(idByName['מגרש ישן'], 'c3');
      // Booked before c1 was renamed: still c1's.
      expect(bookingCourtId({'stadiumId': 'c1', 'stadiumName': 'שם קודם'}, idByName), 'c1');
      // Even when its old name now belongs to another court.
      expect(bookingCourtId({'stadiumId': 'c1', 'stadiumName': 'Court 2'}, idByName), 'c1');
      expect(bookingCourtId({'stadiumName': 'Court 2'}, idByName), 'c2');
      expect(bookingCourtId({'stadiumId': '', 'stadiumName': 'Court 2'}, idByName), 'c2');
      expect(bookingCourtId({'stadiumName': 'nowhere'}, idByName), isNull);
    });

    test('courtBookings: each booking once; by name only those without a stadiumId', () {
      final byId = {
        'b1': {'stadiumId': 'c2', 'stadiumName': 'Court 2', 'date': '1/1'},
        'b2': {'stadiumId': 'c2', 'stadiumName': 'שם קודם', 'date': '2/1'},
      };
      final byName = {
        'b1': {'stadiumId': 'c2', 'stadiumName': 'Court 2', 'date': '1/1'},
        'b3': {'stadiumName': 'Court 2', 'date': '3/1'},
        'b4': {'stadiumId': '', 'stadiumName': 'Court 2', 'date': '4/1'},
        // c1 was called "Court 2" before; its booking is not c2's.
        'b5': {'stadiumId': 'c1', 'stadiumName': 'Court 2', 'date': '5/1'},
      };
      expect(courtBookings(byId, byName).map((b) => b['date']), ['1/1', '2/1', '3/1', '4/1']);
    });
  });
}
