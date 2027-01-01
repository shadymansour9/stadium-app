// The owner's "מוסתר" switch: a hidden venue (venues/{id}.active == false)
// is nowhere for players, and nothing of it is lost.
import 'package:flutter_test/flutter_test.dart';
import 'package:stadium_app/games/organize_game_screen.dart';
import 'package:stadium_app/screens/courts_admin_tab.dart';
import 'package:stadium_app/services/catalog.dart';

void load({required bool hidden, bool connected = false}) => applyCatalog([
  {'id': 'a', 'name': 'Shown', 'active': true},
  {'id': 'b', 'name': 'Secret', 'active': !hidden, 'connected': connected},
], [
  {'id': 'a1', 'name': 'A1', 'venueId': 'a', 'active': true},
  {'id': 'b1', 'name': 'B1', 'venueId': 'b', 'active': true, 'price': 200},
  {'id': 'b2', 'name': 'B2', 'venueId': 'b', 'active': false},
]);

void main() {
  tearDown(() => applyCatalog(const [], const []));

  test('hidden: not listed, no direct link, no game can be organized there', () {
    for (final connected in [false, true]) {
      load(hidden: true, connected: connected);
      expect(venues.map((v) => v['id']), ['a']);
      expect(hiddenVenues.map((v) => v['id']), ['b']);
      expect(courtShown(stadiumById('b1')!), isFalse);
      expect(courtShown(stadiumById('a1')!), isTrue);
      expect(organizeCourts().map((c) => c['id']), ['a1']);
      expect(bookingOn, isFalse);
    }
  });

  test('its admins still manage it, and old bookings keep their label', () {
    load(hidden: true);
    expect(venueOfCourt('b1')?['id'], 'b');
    expect(managedVenueById('b')?['stadiumIds'], ['b1']);
    expect(venueById('b'), isNull);
    expect(bookingNotWithCourt({'stadiumId': 'b1', 'price': '₪200'}), isTrue);
  });

  test('shown again: everything is back, a court removed on its own stays removed', () {
    load(hidden: true);
    load(hidden: false);
    expect(venues.map((v) => v['id']), ['a', 'b']);
    expect(hiddenVenues, isEmpty);
    expect(courtShown(stadiumById('b1')!), isTrue);
    expect(hiddenCourts.map((c) => c['id']), ['b2']);
  });

  test('hiding says what is still booked there', () {
    expect(hiddenVenueWarning(0, 0), '');
    expect(hiddenVenueWarning(1, 0), contains('משחק עתידי אחד'));
    expect(hiddenVenueWarning(3, 1), contains('3 משחקים עתידיים ועוד שעה קבועה אחת'));
  });
}
