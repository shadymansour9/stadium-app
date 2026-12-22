// The lineup pushes name the team the match room shows: the server has its
// own copy of lineupOf() (functions/notify.js). Both are checked against the
// same cases, test/fixtures/lineup_cases.json (this test and
// functions/notify.test.js).

import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:stadium_app/home/match_teams.dart';

void main() {
  final cases = (jsonDecode(File('test/fixtures/lineup_cases.json').readAsStringSync()) as List).cast<Map<String, dynamic>>();

  test('there are cases', () => expect(cases.length, greaterThan(10)));

  for (final c in cases) {
    test('${c['name']}', () {
      final l = lineupOf(c['booking'] as Map<String, dynamic>);
      final want = c['lineup'] as Map<String, dynamic>;
      List<String> ids(String k) => (want[k] as List).cast<String>();
      expect(l.size, want['size']);
      expect(l.a, ids('a'));
      expect(l.b, ids('b'));
      expect(l.bench, ids('bench'));
      expect(l.waiting, ids('waiting'));
      expect(l.coming, ids('coming'));
      expect(l.maybe, ids('maybe'));
      expect(l.out, ids('out'));
      expect(l.noAnswer, ids('noAnswer'));
      expect(l.drawn, want['drawn']);
    });
  }
}
