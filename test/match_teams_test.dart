// Match room teams: the draw, the bench and its waiting list, changing the
// team size, "maybe", the player limit, and where someone who just joined
// stands.

import 'dart:math';
import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/home/attendance.dart';
import 'package:stadium_app/home/match_teams.dart';

/// A booking with [answers] in sign-up order ("y", "m", "n", "-").
Map<String, dynamic> game(String answers, {int? size, Map<String, String>? teams, int max = 30}) => {
  'maxPlayers': max,
  'playerIds': [for (var i = 0; i < answers.length; i++) 'p$i'],
  'players': [for (var i = 0; i < answers.length; i++) 'Player $i'],
  'attending': {
    for (var i = 0; i < answers.length; i++)
      if (answers[i] != '-') 'p$i': {'y': 'yes', 'm': 'maybe', 'n': 'no'}[answers[i]],
  },
  if (size != null) 'teamSize': size,
  if (teams != null) 'teams': teams,
};

List<String> ids(int from, int to) => [for (var i = from; i < to; i++) 'p$i'];
int count(Map<String, String> teams, String t) => teams.values.where((v) => v == t).length;
String shape(Map<String, String> t) => '${count(t, 'A')}/${count(t, 'B')}/${count(t, 'C')}';

void main() {
  group('draw', () {
    test('two full teams, the rest on the bench', () {
      expect(shape(drawTeams(ids(0, 14), 5)), '5/5/4');
      expect(shape(drawTeams(ids(0, 15), 5)), '5/5/5');
      expect(shape(drawTeams(ids(0, 18), 6)), '6/6/6');
      expect(shape(drawTeams(ids(0, 21), 7)), '7/7/7');
      expect(shape(drawTeams(ids(0, 10), 5)), '5/5/0');
    });

    test('fewer than two full teams: split evenly, no bench', () {
      expect(shape(drawTeams(ids(0, 8), 5)), '4/4/0');
      expect(shape(drawTeams(ids(0, 9), 5)), '5/4/0');
      expect(shape(drawTeams(ids(0, 11), 6)), '6/5/0');
      expect(shape(drawTeams(ids(0, 2), 5)), '1/1/0');
    });

    test('past three full teams: the last sign-ups wait on the bench, in order', () {
      for (var seed = 0; seed < 20; seed++) {
        final coming = ids(0, 18);
        final teams = drawTeams(coming, 5, rng: Random(seed));
        expect(shape(teams), '5/5/8');
        final l = lineupOf(game('y' * 18, size: 5, teams: teams));
        expect(l.waiting, ['p15', 'p16', 'p17']);
        expect(l.bench.length, 5);
        expect({...l.a, ...l.b, ...l.bench}, ids(0, 15).toSet());
      }
    });

    test('it is random, and everyone is placed once', () {
      final seen = {for (var s = 0; s < 10; s++) drawTeams(ids(0, 14), 5, rng: Random(s)).toString()};
      expect(seen.length, greaterThan(1));
      expect(drawTeams(ids(0, 14), 5).keys.toSet(), ids(0, 14).toSet());
    });
  });

  group('changing the team size', () {
    Lineup drawn(int n, int size) => lineupOf(game('y' * n, size: size, teams: drawTeams(ids(0, n), size, rng: Random(1))));

    test('growing takes from the bench; nobody else moves', () {
      final before = drawn(14, 5);
      final after = resizeTeams(before, 6);
      expect(shape(after), '6/6/2');
      expect(before.a.every((id) => after[id] == 'A'), isTrue);
      expect(before.b.every((id) => after[id] == 'B'), isTrue);
      // The earliest sign-ups on the bench get in.
      expect([for (final id in before.bench) if (after[id] == 'C') id], before.bench.sublist(2));
    });

    test('shrinking sends the latest sign-ups to the bench', () {
      final before = drawn(14, 6);
      final after = resizeTeams(before, 5);
      expect(shape(after), '5/5/4');
      expect(after[before.a.last], 'C');
      expect(after[before.b.last], 'C');
      expect(before.bench.every((id) => after[id] == 'C'), isTrue);
    });

    test('to a size with fewer than two full teams: even, no bench', () {
      final after = resizeTeams(drawn(12, 5), 7);
      expect(shape(after), '6/6/0');
    });

    test('the new teams read back as they were saved', () {
      final teams = resizeTeams(drawn(17, 5), 6);
      final l = lineupOf(game('y' * 17, size: 6, teams: teams));
      expect((l.a.length, l.b.length, l.bench.length, l.waiting.length), (6, 6, 5, 0));
      expect(l.toTeams(), teams);
    });
  });

  group('lineup', () {
    final teams = {for (final id in ids(0, 5)) id: 'A', for (final id in ids(5, 10)) id: 'B', for (final id in ids(10, 14)) id: 'C'};

    test('maybe and no are off the pitch and the bench, in their own lists', () {
      final l = lineupOf(game('ymyyyyyyyynyyym-', size: 5, teams: teams));
      expect(l.maybe, ['p1', 'p14']);
      expect(l.out, ['p10']);
      expect(l.noAnswer, ['p15']);
      final placed = {...l.a, ...l.b, ...l.bench, ...l.waiting};
      expect(placed.contains('p1') || placed.contains('p14') || placed.contains('p10'), isFalse);
      expect(l.teamOf('p1'), isNull);
    });

    test('maybe does not count as coming, and is never drawn', () {
      final l = lineupOf(game('yymmm-n'));
      expect(l.coming, ['p0', 'p1']);
      expect(l.drawn, isFalse);
      expect(attendanceOf(game('yymmm-n'), 'p2').coming.length, 2);
      expect(attendanceOf(game('yymmm-n'), 'p2').mine, kAttendMaybe);
    });

    test('saying "I\'m in" after the draw: a free place first, else the bench', () {
      // p2 can't come any more: A has a free place.
      expect(lineupOf(game('yynyyyyyyyyyyyy', size: 5, teams: teams)).a, contains('p14'));
      expect(lineupOf(game('y' * 15, size: 5, teams: teams)).bench, ids(10, 15));
      expect(lineupOf(game('y' * 16, size: 5, teams: teams)).waiting, ['p15']);
    });

    test('unknown or odd team values are ignored; players who left are gone', () {
      final l = lineupOf(game('yy', size: 5, teams: {'p0': 'A', 'p1': 'X', 'gone': 'B'}));
      expect(l.a, ['p0']);
      expect(l.b, ['p1']); // coming, without a team: the free place
      expect(l.placedCount, 2);
    });

    test('moving and swapping players', () {
      final l = lineupOf(game('y' * 14, size: 5, teams: teams));
      final swapped = l.moved('p10', 'A', swapWith: 'p0');
      expect(swapped['p10'], 'A');
      expect(swapped['p0'], 'C');
      expect(shape(swapped), '5/5/4');
      expect(shape(l.moved('p0', 'C')), '4/5/5');
    });
  });

  group('team size and the limit', () {
    test('a saved size wins; else the one that fits the limit', () {
      expect(teamSizeOf(game('yy', size: 7, max: 15)), 7);
      expect(teamSizeOf(game('yy', max: 15)), 5);
      expect(teamSizeOf(game('yy', max: 18)), 6);
      expect(teamSizeOf(game('yy', max: 21)), 7);
      expect(teamSizeOf(game('yy', max: 30)), 7);
      expect(teamSizeOf(game('yy', size: 9, max: 15)), 5);
    });

    test('teams drawn before sizes existed keep their size', () {
      final old = {for (final id in ids(0, 7)) id: 'A', for (final id in ids(7, 14)) id: 'B'};
      final l = lineupOf(game('y' * 14, max: 15, teams: old));
      expect((l.size, l.a.length, l.b.length, l.bench.length), (7, 7, 7, 0));
    });

    test('three teams past the player limit', () {
      expect(teamsPastLimit(game('y', max: 15), 5), isFalse);
      expect(teamsPastLimit(game('y', max: 15), 6), isTrue);
      expect(teamsPastLimit(game('y', max: 18), 6), isFalse);
      expect(teamsPastLimit(game('y', max: 18), 7), isTrue);
    });
  });

  test('formations: a keeper, everyone on their own half, nobody on top of another', () {
    for (var n = 1; n <= 11; n++) {
      final f = formation(n);
      expect(f.length, n);
      expect(f.first, (x: 0.075, y: 0.5));
      expect(f.every((p) => p.x > 0 && p.x < 0.5 && p.y > 0.1 && p.y < 0.9), isTrue, reason: '$n');
      expect(f.toSet().length, n);
    }
    int at(int n, double x) => formation(n).where((p) => p.x == x).length;
    expect([at(5, 0.21), at(5, 0.4)], [2, 2]);
    expect([at(6, 0.2), at(6, 0.32), at(6, 0.43)], [2, 1, 2]);
    expect([at(7, 0.2), at(7, 0.32), at(7, 0.435)], [3, 2, 1]);
  });

  test('short names: first name, a letter more when two share it', () {
    expect(shortNames({'a': 'מוחמד עלי', 'b': 'מוחמד חדד', 'c': 'Dana Levi', 'd': 'Avi'}),
      {'a': 'מוחמד ע', 'b': 'מוחמד ח', 'c': 'Dana', 'd': 'Avi'});
  });

  group('just joined: where you stand', () {
    test('coming: your place on the list of the limit', () {
      expect(joinedNote(game('yyymy-y', max: 15), 'p6'), const JoinedNote(JoinedKind.listed, place: 7, of: 15));
      expect(joinedNote(game('y', max: 15), 'p0'), const JoinedNote(JoinedKind.listed, place: 1, of: 15));
    });

    test('coming after the draw: and your team', () {
      final b = game('yyyyy', size: 5, teams: {'p0': 'A', 'p1': 'B', 'p2': 'A', 'p3': 'B'}, max: 15);
      expect(joinedNote(b, 'p4'), const JoinedNote(JoinedKind.listed, place: 5, of: 15, team: 'A'));
      final full = game('y' * 11, size: 5, teams: {for (var i = 0; i < 10; i++) 'p$i': i < 5 ? 'A' : 'B'}, max: 15);
      expect(joinedNote(full, 'p10'), const JoinedNote(JoinedKind.listed, place: 11, of: 15, team: 'C'));
    });

    test('past three full teams: waiting, and your number in line', () {
      // Drawn: 5, 5 and a full bench; two more joined after the draw.
      final b = game('y' * 17, size: 5, teams: {for (var i = 0; i < 15; i++) 'p$i': i < 5 ? 'A' : i < 10 ? 'B' : 'C'}, max: 21);
      expect(joinedNote(b, 'p15'), const JoinedNote(JoinedKind.waiting, place: 1));
      expect(joinedNote(b, 'p16'), const JoinedNote(JoinedKind.waiting, place: 2));
      // Not drawn yet: the draw takes three teams in sign-up order.
      final open = game('${'y' * 15}my', size: 5, max: 21);
      expect(joinedNote(open, 'p14'), const JoinedNote(JoinedKind.listed, place: 15, of: 21));
      expect(joinedNote(open, 'p16'), const JoinedNote(JoinedKind.waiting, place: 1));
    });

    test('padel and tennis: nobody waits', () {
      expect(joinedNote(game('y' * 17, size: 5, max: 21), 'p16', racket: true)!.kind, JoinedKind.listed);
    });

    test('maybe; and nothing for not coming, no answer or not in the game', () {
      expect(joinedNote(game('ym'), 'p1'), const JoinedNote(JoinedKind.maybe));
      expect(joinedNote(game('yn'), 'p1'), isNull);
      expect(joinedNote(game('y-'), 'p1'), isNull);
      expect(joinedNote(game('yy'), 'stranger'), isNull);
    });
  });
}
