// Open games, the app's side: the same answers as the server for the cases
// in test/fixtures/open_games_cases.json (functions/open_logic.test.js
// checks them too), the link's secret, who may open, what Discover lists,
// the request message and card, and that the public slot never carries
// the code or the token.

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:stadium_app/excel_report.dart' show reportBookingStart;
import 'package:stadium_app/games/open_games.dart';
import 'package:stadium_app/home/player_stats.dart';
import 'package:stadium_app/services/app_links.dart';
import 'package:stadium_app/services/booking_logic.dart';
import 'package:stadium_app/services/catalog.dart' show kEveryCity;
import 'package:stadium_app/services/lang.dart';

final _cases = jsonDecode(File('test/fixtures/open_games_cases.json').readAsStringSync()) as Map<String, dynamic>;

Map<String, dynamic> game([Map<String, dynamic> more = const {}]) => {
  'userId': 'dana', 'userName': 'Dana Levi', 'stadiumId': 's1', 'stadiumName': 'Court 1', 'date': '26/12', 'time': '18:00 - 20:00',
  'maxPlayers': 14, 'playerIds': ['dana', 'avi', 'moshe'], 'attending': {'avi': 'yes'}, ...more,
};

OpenGameCard card(String id, DateTime start, {String city = 'Haifa', String sport = 'football', String organizer = 'dana',
    int missing = 3, String status = 'open'}) =>
  OpenGameCard(id: id, startAt: start, city: city, sport: sport, organizerId: organizer, missing: missing, status: status);

void main() {
  setUp(() => isHebrew = true);

  group('the same answers as the server (open_games_cases.json)', () {
    test('missing for two full teams', () {
      final cases = (_cases['missing'] as List).cast<Map<String, dynamic>>();
      expect(cases.length, greaterThanOrEqualTo(8));
      for (final c in cases) {
        expect(missingForTwoTeams(c['booking'] as Map<String, dynamic>), c['missing'], reason: c['name'] as String);
      }
    });

    test('a request card counts like the player card: games, "coming" answers, came', () {
      for (final c in (_cases['stats'] as List).cast<Map<String, dynamic>>()) {
        final games = [for (final g in c['games'] as List) PlayedGame(g as Map<String, dynamic>)];
        final mine = playerStats(c['uid'] as String, games);
        final want = c['expect'] as Map<String, dynamic>;
        expect(mine.games, want['games'], reason: c['name'] as String);
        expect(mine.promised, want['promised'], reason: c['name'] as String);
        expect(mine.came, want['came'], reason: c['name'] as String);
      }
    });
  });

  test("the organizer's \"didn't come\" mark lowers attendance on the player card", () {
    PlayedGame g(int day, {bool missed = false}) => PlayedGame({
      'date': '$day/11', 'time': '20:00 - 21:30', 'userId': 'dan', 'playerIds': ['dan', 'me'], 'attending': {'me': 'yes'},
      if (missed) 'missed': {'me': true},
    });
    expect(playerStats('me', [g(1), g(2), g(3)]).attendance, 100);
    final s = playerStats('me', [g(1), g(2), g(3, missed: true)]);
    expect(s.attendance, 67);
    expect(s.games, 2);
  });

  test("a game's year: a December game seen in January is last month, as on the server", () {
    final jan3 = DateTime(2027, 1, 3, 12);
    expect(reportBookingStart({'date': '28/12', 'time': '18:00 - 20:00'}, jan3), DateTime(2026, 12, 28, 18));
    expect(reportBookingStart({'date': '2/1', 'time': '18:00 - 20:00'}, DateTime(2026, 12, 24)), DateTime(2027, 1, 2, 18));
    expect(reportBookingStart({'date': '2/1', 'time': '18:00 - 20:00', 'createdAt': '2026-12-20T10:00:00.000'}, DateTime(2027, 6, 1)),
      DateTime(2027, 1, 2, 18));
  });

  group("the link's secret", () {
    test('22 url-safe characters, never the same twice', () {
      final seen = <String>{};
      for (var i = 0; i < 300; i++) {
        final t = newJoinToken();
        expect(t, matches(RegExp(r'^[A-Za-z0-9_-]{22}$')));
        expect(joinTokenLooksRight(t), isTrue);
        seen.add(t);
      }
      expect(seen.length, 300);
      expect(newJoinToken(Random(1)), newJoinToken(Random(1)));
    });

    test('a link carries it and opens the room where asked', () {
      final t = newJoinToken();
      expect(parseAppLink(Uri.parse(bookingJoinLink('b1', token: t))), AppLink(LinkKind.join, 'b1', t));
      expect(parseAppLink(Uri.parse(bookingJoinLink('b1', focus: 'open'))), const AppLink(LinkKind.join, 'b1', '', 'open'));
      expect(parseAppLink(Uri.parse(bookingInviteLink('b1', {'joinToken': t}))), AppLink(LinkKind.join, 'b1', t));
      // Without a token (older bookings, links from before): only the id.
      expect(bookingJoinLink('b1'), endsWith('/?join=b1'));
      expect(bookingInviteLink('b1', const {}), endsWith('/?join=b1'));
    });

    test('a broken token or focus is dropped, the link still opens the game', () {
      for (final bad in ['short', 'has space in it 123456', 'x' * 65, 'abc%2Fdef1234567890123']) {
        expect(parseAppLink(Uri.parse('https://stadium-d5b5f.web.app/?join=b1&k=${Uri.encodeQueryComponent(bad)}')),
          const AppLink(LinkKind.join, 'b1'), reason: bad);
      }
      expect(parseAppLink(Uri.parse('https://stadium-d5b5f.web.app/?join=b1&focus=admin')), const AppLink(LinkKind.join, 'b1'));
      // Only join links carry one.
      expect(parseAppLink(Uri.parse('https://stadium-d5b5f.web.app/?court=c1&k=${'A' * 22}')), const AppLink(LinkKind.court, 'c1'));
    });

    test('the public slot never has the code or the token', () {
      final slot = bookingSlotOf({...game(), 'bookingCode': '4821', 'joinToken': 'A' * 22, 'phone': '0501234567'});
      expect(slot.containsKey('bookingCode'), isFalse);
      expect(slot.containsKey('joinToken'), isFalse);
      expect(jsonEncode(slot).contains('0501234567'), isFalse);
      expect(slot['userName'], 'Dana');
    });
  });

  group('opening the game', () {
    final now = DateTime(2026, 12, 24, 12);

    test('the organizer, until two hours before, while there is room', () {
      expect(openBlock(game(), 'dana', now), isNull);
      expect(openBlock(game(), 'avi', now), OpenBlock.notOrganizer);
      expect(openBlock(game(), 'dana', DateTime(2026, 12, 26, 15, 59)), isNull);
      expect(openBlock(game(), 'dana', DateTime(2026, 12, 26, 16)), OpenBlock.tooLate);
      expect(openBlock(game(), 'dana', DateTime(2026, 12, 26, 19)), OpenBlock.tooLate);
      expect(openBlock(game({'maxPlayers': 3}), 'dana', now), OpenBlock.full);
      for (final b in OpenBlock.values) {
        expect(openBlockText(b), isNotEmpty);
      }
    });

    test('the switch starts at the players missing for two teams, 1 to 10 and the room left', () {
      expect(defaultMissing(game()), 7); // 14 -> fives, 3 on the list
      expect(defaultMissing(game({'playerIds': List.generate(11, (i) => 'p$i')})), 1); // two teams there: still 1
      expect(defaultMissing(game({'maxPlayers': 21, 'teamSize': 7})), 10); // 11 missing, 10 at most
      expect(defaultMissing(game({'maxPlayers': 5})), 2); // two places left
      expect(defaultMissing(game({'maxPlayers': 3})), 0); // full
      expect(roomLeft(game()), 11);
    });

    test('open or not, and what was asked', () {
      expect(openOn(game()), isFalse);
      expect(openOn(game({'openGame': {'on': false, 'missing': 2}})), isFalse);
      final b = game({'openGame': {'on': true, 'missing': 2, 'note': 'שוער'}});
      expect(openOn(b), isTrue);
      expect(openSettingsOf(b), (missing: 2, note: 'שוער'));
      expect(openSettingsOf(game()), isNull);
    });
  });

  group('Discover', () {
    final now = DateTime(2026, 12, 24, 12);
    final games = [
      card('later', DateTime(2026, 12, 27, 20)),
      card('soon', DateTime(2026, 12, 24, 18)),
      card('too-soon', DateTime(2026, 12, 24, 13, 59)), // closes two hours before
      card('acre', DateTime(2026, 12, 25, 20), city: 'Acre'),
      card('padel', DateTime(2026, 12, 25, 20), sport: 'padel'),
      card('far', DateTime(2026, 12, 31, 20)), // past the 7 days
      card('mine', DateTime(2026, 12, 25, 21), organizer: 'me'),
      card('blocked', DateTime(2026, 12, 25, 21), organizer: 'rami'),
      card('closed', DateTime(2026, 12, 25, 21), status: 'closed'),
      card('none-missing', DateTime(2026, 12, 25, 21), missing: 0),
    ];
    List<String> ids(List<OpenGameCard> l) => [for (final g in l) g.id];

    test('taking requests, the next 7 days, soonest first, not yours or blocked', () {
      expect(ids(discoverGames(games, now: now, uid: 'me', blocked: {'rami'})), ['soon', 'acre', 'padel', 'later']);
      expect(ids(discoverGames(games, now: now, uid: 'me')), ['soon', 'acre', 'padel', 'blocked', 'later']);
    });

    test('by city, day and sport', () {
      expect(ids(discoverGames(games, now: now, uid: 'me', city: 'Acre')), ['acre']);
      expect(ids(discoverGames(games, now: now, uid: 'me', blocked: {'rami'}, day: DateTime(2026, 12, 25))), ['acre', 'padel']);
      expect(ids(discoverGames(games, now: now, uid: 'me', sport: 'padel')), ['padel']);
      expect(ids(discoverGames(games, now: now, uid: 'me', city: 'Haifa', sport: 'football', day: DateTime(2026, 12, 27))), ['later']);
    });

    test('the cities, yours first', () {
      expect(discoverCities(games, mine: 'Haifa'), ['Haifa', 'Acre']);
      // A game at the public court: in every city's list, and no city of its own.
      final public = card('public', DateTime(2026, 12, 25, 20), city: kEveryCity);
      expect(ids(discoverGames([...games, public], now: now, uid: 'me', city: 'Acre')), containsAll(['acre', 'public']));
      expect(discoverCities([...games, public]), ['Acre', 'Haifa']);
      expect(discoverCities(games, mine: 'Nazareth'), ['Acre', 'Haifa']);
    });

    test('a card from Firestore', () {
      final c = OpenGameCard.fromMap('g1', {'stadiumName': 'Court 1', 'city': 'Haifa', 'missing': 3, 'note': 'שוער',
        'organizerName': 'Dana', 'startAt': DateTime(2026, 12, 26, 18), 'status': 'open', 'players': 7, 'maxPlayers': 14});
      expect(c.takesRequests(now), isTrue);
      expect((c.missing, c.note, c.organizerName, c.players), (3, 'שוער', 'Dana', 7));
      expect(OpenGameCard.fromMap('g2', const {}).takesRequests(now), isFalse);
    });
  });

  group('asking to join', () {
    test('the message: required, 5 to 200 characters', () {
      for (final bad in ['', '   ', 'abcd', '  ab  c ', 'x' * 201]) {
        expect(requestMessageOk(bad), isFalse, reason: bad);
      }
      expect(requestMessageOk('אני שוער, משחק כל שבוע'), isTrue);
      expect(cleanRequestMessage('  אני   שוער \n משחק '), 'אני שוער משחק');
    });

    test('a ban: until when, or none', () {
      final now = DateTime(2026, 12, 24);
      expect(openBanUntil({'openBanUntil': DateTime(2026, 12, 30)}, now), DateTime(2026, 12, 30));
      expect(openBanUntil({'openBanUntil': DateTime(2026, 12, 20)}, now), isNull);
      expect(openBanUntil(null, now), isNull);
    });

    test("every refusal from the server reads as something, in both languages", () {
      // Every reason functions/joins.js and functions/open_games.js can send.
      const codes = ['guest', 'banned', 'closed', 'in', 'refused', 'declined', 'pending', 'too_many', 'overlap', 'message',
        'full', 'past', 'gone', 'bad_link', 'bad_code', 'tries', 'ambiguous', 'not_organizer', 'too_late', 'time',
        'settings', 'answered', 'not_in', 'not_started', 'mark_late', 'not_owner'];
      for (final he in [true, false]) {
        isHebrew = he;
        final fallback = openProblemText('whatever');
        expect(fallback, isNotEmpty);
        for (final c in codes) {
          expect(openProblemText(c), isNot(fallback), reason: c);
        }
      }
      isHebrew = true;
      // Taken out, blocked and declined read the same: nobody learns they were blocked.
      expect(openProblemText('refused'), openProblemText('declined'));
      expect(openProblemText('tries', wait: 12), contains('12'));
      expect(openProblemText('banned', until: DateTime(2027, 1, 7)), contains('7/1'));
    });
  });

  group('the request card', () {
    test('attendance and who they played with', () {
      const s = RequestStats(games: 12, promised: 10, came: 9, noShows: 1, playedWith: 2, playedWithNames: ['דנה', 'אבי']);
      expect(s.attendance, 90);
      expect(s.attendanceLine, 'הגיע ל-9 מתוך 10 · פעם אחת לא הגיע');
      expect(s.playedWithLine, 'שיחק עם 2 מהמגיעים: דנה, אבי');
      expect(const RequestStats(promised: 4, came: 4).attendanceLine, 'הגיע ל-4 מתוך 4');
      expect(const RequestStats(promised: 2, came: 2).attendanceLine, 'חדש באפליקציה');
      expect(const RequestStats().playedWithLine, isNull);
      expect(const RequestStats(playedWith: 1, playedWithNames: ['דנה']).playedWithLine, 'שיחק עם אחד מהמגיעים: דנה');
    });

    test('from the server', () {
      final s = RequestStats.fromMap({'games': 3, 'promised': 4, 'came': 2, 'noShows': 2, 'playedWith': 2, 'playedWithNames': ['Dan', 'Rami']});
      expect((s.games, s.promised, s.came, s.noShows, s.playedWith), (3, 4, 2, 2, 2));
      expect(s.playedWithNames, ['Dan', 'Rami']);
      expect(RequestStats.fromMap(null).games, 0);
    });
  });
}
