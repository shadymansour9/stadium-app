import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:stadium_app/games/games_logic.dart';

void main() {
  test('price per player: rounded up, nothing for no players', () {
    expect(splitPrice(400, 14), 29);
    expect(splitPrice(450, 15), 30);
    expect(splitPrice(400, 0), 0);
    expect(splitPrice(0, 10), 0);
  });

  test('join: a seat, then the waitlist, then full (14 + 4)', () {
    expect(joinDecision(confirmed: 13, max: 14, waiting: 0, waitMax: 4), kGpConfirmed);
    expect(joinDecision(confirmed: 14, max: 14, waiting: 3, waitMax: 4), kGpWaitlisted);
    expect(joinDecision(confirmed: 14, max: 14, waiting: 4, waitMax: 4), 'full');
    expect(joinDecision(confirmed: 14, max: 14, waiting: 0, waitMax: 0), 'full');
  });

  test('price per player', () {
    expect(pricePerPlayer(mode: kPriceTotal, amount: 300, players: 15), 20);
    expect(pricePerPlayer(mode: kPriceTotal, amount: 300, players: 14), 22); // 21.4 -> 22
    expect(pricePerPlayer(mode: kPricePerPlayer, amount: 25, players: 14), 25);
    expect(pricePerPlayer(mode: kPriceTotal, amount: 300, players: 0), 300);
    expect(pricePerPlayer(mode: kPriceTotal, amount: 0, players: 10), 0);
  });

  test('waitlist: first to join is first in line', () {
    final order = waitlistOrder({
      'c': {'status': kGpWaitlisted, 'joinedAt': DateTime(2026, 12, 14, 20, 0, 3)},
      'a': {'status': kGpWaitlisted, 'joinedAt': DateTime(2026, 12, 14, 20, 0, 1)},
      'b': {'status': kGpConfirmed, 'joinedAt': DateTime(2026, 12, 14, 19)},
      'd': {'status': kGpCancelled, 'joinedAt': DateTime(2026, 12, 14, 18)},
      'e': {'status': kGpWaitlisted, 'joinedAt': DateTime(2026, 12, 14, 20, 0, 2)},
    });
    expect(order, ['a', 'e', 'c']);
  });

  group('weekly', () {
    test('next week at the same time', () {
      expect(nextWeekly(DateTime(2026, 12, 17, 18)), DateTime(2026, 12, 24, 18));
      expect(nextWeekly(DateTime(2026, 12, 31, 18)), DateTime(2027, 1, 7, 18));
    });
    test('registration opens on the set day and time before the game', () {
      // Thursday 18:00, opens Sunday 20:00 -> the Sunday before.
      expect(opensAtFor(DateTime(2026, 12, 17, 18), openWeekday: DateTime.sunday, openHour: 20), DateTime(2026, 12, 13, 20));
      // Sunday 21:00, opens Sunday 20:00 -> an hour before.
      expect(opensAtFor(DateTime(2026, 12, 20, 21), openWeekday: DateTime.sunday, openHour: 20), DateTime(2026, 12, 20, 20));
      // Sunday 19:00, opens Sunday 20:00 -> the week before.
      expect(opensAtFor(DateTime(2026, 12, 20, 19), openWeekday: DateTime.sunday, openHour: 20), DateTime(2026, 12, 13, 20));
    });
  });

  test('what a player sees', () {
    final start = DateTime(2026, 12, 17, 18);
    final opens = DateTime(2026, 12, 13, 20);
    GameState at(DateTime now, {String status = kGameOpen, int c = 5, int w = 0}) =>
        gameState(now: now, startAt: start, opensAt: opens, status: status, confirmed: c, max: 14, waiting: w, waitMax: 4);
    expect(at(DateTime(2026, 12, 13, 19)), GameState.notOpenYet);
    expect(at(DateTime(2026, 12, 13, 20)), GameState.open);
    expect(at(DateTime(2026, 12, 14), c: 14, w: 4), GameState.full);
    expect(at(DateTime(2026, 12, 17, 18)), GameState.started);
    expect(at(DateTime(2026, 12, 14), status: kGameCancelled), GameState.cancelled);
  });

  test('random teams are even in size and use everyone once', () {
    final players = [for (var i = 0; i < 15; i++) 'p$i'];
    final teams = splitTeams(players, rng: Random(7));
    expect(teams.map((t) => t.length).toList()..sort(), [7, 8]);
    expect({...teams[0], ...teams[1]}.length, 15);
    expect(splitTeams(const [], rng: Random(1)), [<String>[], <String>[]]);
  });

  test('MVP: most votes win, ties share', () {
    final t = mvpTally({'a': 'x', 'b': 'x', 'c': 'y', 'd': 'z'});
    expect(t.winners, ['x']);
    expect(t.counts.first.value, 2);
    expect(mvpTally({'a': 'x', 'b': 'y'}).winners, ['x', 'y']);
    expect(mvpTally({}).winners, isEmpty);
  });

  group('courts', () {
    test('distance', () {
      expect(distanceMeters(32.7, 35.3, 32.7, 35.3), 0);
      final d = distanceMeters(32.7000, 35.3000, 32.7010, 35.3000); // ~111 m north
      expect(d, inInclusiveRange(105, 118));
    });
    test('did you mean: nearby or the same name', () {
      final venues = [
        {'id': 'a', 'name': 'מגרש בנדקטוס', 'lat': 32.7000, 'lng': 35.3000},
        {'id': 'b', 'name': 'Moans Dabour', 'lat': 32.8, 'lng': 35.4},
        {'id': 'c', 'name': 'Old', 'lat': 32.7001, 'lng': 35.3001, 'mergedInto': 'a'},
      ];
      expect(didYouMean(venues, name: 'Something', lat: 32.7010, lng: 35.3000).map((v) => v['id']), ['a']);
      expect(didYouMean(venues, name: 'בנדקטוס').map((v) => v['id']), ['a']);
      expect(didYouMean(venues, name: 'moans  dabour!').map((v) => v['id']), ['b']);
      expect(didYouMean(venues, name: 'Far away', lat: 31.0, lng: 34.0), isEmpty);
    });
  });

  test('overlap warning: same court, times that cross', () {
    final a = DateTime(2026, 12, 15, 14);
    expect(gamesOverlap(a, 120, DateTime(2026, 12, 15, 15), 60), isTrue);
    expect(gamesOverlap(a, 120, DateTime(2026, 12, 15, 16), 60), isFalse); // starts as ours ends
    expect(gamesOverlap(a, 120, DateTime(2026, 12, 15, 12), 120), isFalse); // ends as ours starts
    expect(gamesOverlap(a, 120, DateTime(2026, 12, 15, 13), 180), isTrue);
  });

  test('location from a Google Maps link', () {
    final p = latLngFromMapsLink('https://www.google.com/maps/place/X/@32.7027,35.2972,17z');
    expect(p?.lat, closeTo(32.7027, 1e-6));
    expect(p?.lng, closeTo(35.2972, 1e-6));
    expect(latLngFromMapsLink('https://maps.google.com/?q=32.71,35.30')?.lng, closeTo(35.30, 1e-6));
    expect(latLngFromMapsLink('https://waze.com/ul?ll=32.70,35.29&navigate=yes')?.lat, closeTo(32.70, 1e-6));
    expect(latLngFromMapsLink('https://maps.app.goo.gl/abc123'), isNull);
  });

  test('payments: paid, says paid, not yet (confirmed players only)', () {
    final s = paymentSummary([
      {'status': kGpConfirmed, 'paid': kPaidYes},
      {'status': kGpConfirmed, 'paid': kPaidYes},
      {'status': kGpConfirmed, 'paid': kPaidClaimed},
      {'status': kGpConfirmed},
      {'status': kGpWaitlisted, 'paid': kPaidYes},
      {'status': kGpCancelled},
    ], 20);
    expect((s.paid, s.claimed, s.unpaid, s.collected, s.expected), (2, 1, 1, 40, 80));
  });

  test('join codes: 6 digits, not starting with 0; told apart from booking codes', () {
    for (var i = 0; i < 200; i++) {
      final c = newGameCode(Random(i));
      expect(RegExp(r'^[1-9][0-9]{5}$').hasMatch(c), isTrue);
      expect(isGameCode(c), isTrue);
    }
    expect(isGameCode('4821'), isFalse); // a booking code
    expect(isGameCode('K7MP2X'), isTrue); // an older game code
    expect(isGameCode('12345'), isFalse);
  });
}
