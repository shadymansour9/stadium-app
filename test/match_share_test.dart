// The match room's WhatsApp texts: who's coming and the lineup, in Hebrew
// (right to left) and English. Names only, the draw exactly as shown.

import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/home/match_share.dart';
import 'package:stadium_app/home/match_teams.dart';
import 'package:stadium_app/screens/match_preview_screen.dart';
import 'package:stadium_app/services/booking_logic.dart' show bookingStart;
import 'package:stadium_app/home/next_game.dart' show gameDayLabel;
import 'package:stadium_app/services/lang.dart';

const link = 'https://stadium-d5b5f.web.app/?join=b1';
const rlm = '\u200F';
const lrm = '\u200E';

/// Five players: two coming (one with a Latin name), one maybe whose name is
/// an email, one not coming, one who hasn't answered (a phone number as name).
Map<String, dynamic> small() => {
  'userId': 'a', 'stadiumId': 'none', 'stadiumName': 'מגרש מרכזי', 'date': '23/12', 'time': '20:00 - 21:30', 'maxPlayers': 15,
  'phone': '0501234567', 'userEmail': 'booker@mail.com',
  'playerIds': ['a', 'b', 'c', 'd', 'e'],
  'roster': {'a': 'יוסי כהן', 'b': 'Dani Levi', 'c': 'dani@mail.com', 'd': 'רמי', 'e': '052-123-4567'},
  'attending': {'a': 'yes', 'b': 'yes', 'c': 'maybe', 'd': 'no'},
};

/// The message's lines without the direction marks.
List<String> plain(String text) => text.split('\n').map((l) => l.replaceAll(rlm, '').replaceAll(lrm, '')).toList();

/// The lines of the block that starts with [title] (up to the empty line).
List<String> block(String text, String title) {
  final lines = plain(text);
  final i = lines.indexOf(title);
  expect(i, greaterThanOrEqualTo(0), reason: 'no "$title" in:\n${lines.join('\n')}');
  final end = lines.indexOf('', i);
  return lines.sublist(i + 1, end < 0 ? lines.length : end);
}

void main() {
  tearDown(() => isHebrew = true);
  final now = DateTime.now();
  List<String> names(Map<String, dynamic> b, List<String> ids) => [for (final id in ids) '${(b['roster'] as Map)[id]}'];

  group('who is coming', () {
    test('Hebrew, word for word: game line, sections, the link last', () {
      final b = small();
      final day = gameDayLabel(bookingStart(b)!);
      expect(attendanceText(b, link: link, venue: 'ארנה צפון'), [
        '$rlm⚽ $day · ${lrm}20:00 - 21:30$lrm · מגרש מרכזי · ארנה צפון',
        '',
        '$rlmמגיעים (2/15)',
        '${rlm}1. יוסי כהן',
        '${rlm}2. Dani Levi',
        '',
        '$rlmאולי',
        '$rlmשחקן',
        '',
        '$rlmעוד לא ענו',
        '$rlmשחקן',
        '',
        '$rlmלא מגיעים',
        '$rlmרמי',
        '',
        '$rlmלהצטרפות ולאישור הגעה:',
        link,
      ].join('\n'));
    });

    test('names only: no phone number or email, not even as a name', () {
      final text = attendanceText(small(), link: link);
      expect(text, isNot(contains('@')));
      expect(text, isNot(contains('050')));
      expect(text, isNot(contains('052')));
      expect(shareName('dani@mail.com'), 'שחקן');
      expect(shareName('+972 52 123 4567'), 'שחקן');
      expect(shareName('  רמי \n חדד '), 'רמי חדד');
      expect(shareName('Team 7 Ali'), 'Team 7 Ali');
      expect(shareName('\u202Eיוסי'), 'יוסי');
    });

    test('every section: coming in sign-up order, maybe, waiting in order, no answer, not coming', () {
      final b = sampleMatch('match-waiting', now); // 17 coming in fives: two waiting; p17 maybe, p18 no, p19 no answer
      final ids = [for (var i = 0; i < 20; i++) 'p$i'];
      final text = attendanceText(b, link: link);
      expect(block(text, 'מגיעים (15/21)'), [for (var i = 0; i < 15; i++) '${i + 1}. ${names(b, ids)[i]}']);
      expect(block(text, 'אולי'), [names(b, ids)[17]]);
      expect(block(text, 'בהמתנה'), ['1. ${names(b, ids)[15]}', '2. ${names(b, ids)[16]}']);
      expect(block(text, 'עוד לא ענו'), [names(b, ids)[19]]);
      expect(block(text, 'לא מגיעים'), [names(b, ids)[18]]);
      // In that order, the link last.
      const order = ['מגיעים (15/21)', 'אולי', 'בהמתנה', 'עוד לא ענו', 'לא מגיעים'];
      expect(plain(text).where(order.contains).toList(), order);
      expect(text.split('\n').last, link);
    });

    test('no answer yet: everyone in the game without an answer, in sign-up order, not numbered', () {
      final b = {
        ...small(),
        'playerIds': ['a', 'b', 'c', 'd', 'e', 'f', 'g'],
        'roster': {...(small()['roster'] as Map), 'f': 'אבי', 'g': 'Omer'},
        // f answered something the app doesn't know: still no answer.
        'attending': {'a': 'yes', 'c': 'maybe', 'd': 'no', 'f': 'later'},
      };
      final text = attendanceText(b, link: link);
      expect(block(text, 'עוד לא ענו'), ['Dani Levi', 'שחקן', 'אבי', 'Omer']);
      expect(block(text, 'מגיעים (1/15)'), ['1. יוסי כהן']);
      // A name, a phone number or an email as name: never the number.
      expect(text, isNot(contains('052')));
      // Somebody who left the game isn't listed, even with an old answer.
      final left = attendanceText({...b, 'playerIds': ['a', 'b', 'c', 'd']}, link: link);
      expect(block(left, 'עוד לא ענו'), ['Dani Levi']);
    });

    test('empty sections are left out', () {
      final only = {...small(), 'playerIds': ['a', 'b'], 'attending': {'a': 'yes', 'b': 'yes'}};
      final text = attendanceText(only, link: link);
      for (final head in ['אולי', 'בהמתנה', 'עוד לא ענו', 'לא מגיעים']) {
        expect(plain(text), isNot(contains(head)));
      }
      expect(block(text, 'מגיעים (2/15)'), ['1. יוסי כהן', '2. Dani Levi']);

      // Everyone answered: no "no answer yet" section.
      final answered = attendanceText({...small(), 'attending': {...(small()['attending'] as Map), 'e': 'no'}}, link: link);
      expect(plain(answered), isNot(contains('עוד לא ענו')));
      expect(block(answered, 'לא מגיעים'), ['רמי', 'שחקן']);

      // Nobody answered yet: the game, everyone under "no answer yet", the link.
      final none = attendanceText({...small(), 'attending': <String, String>{}}, link: link);
      expect(plain(none).where((l) => l.isNotEmpty && !l.contains('·')).toList(),
        ['עוד לא ענו', 'יוסי כהן', 'Dani Levi', 'שחקן', 'רמי', 'שחקן', 'להצטרפות ולאישור הגעה:', link]);

      // Not drawn: nobody is waiting, everyone coming is listed.
      final open = attendanceText(sampleMatch('match-empty', now), link: link);
      expect(plain(open), isNot(contains('בהמתנה')));
      expect(block(open, 'מגיעים (6/15)').length, 6);
    });

    test('every Hebrew line starts right to left; the time and the link left to right', () {
      final text = attendanceText(sampleMatch('match-waiting', now), link: link);
      for (final line in text.split('\n')) {
        if (line.isEmpty) continue;
        expect(line.startsWith(rlm) || line == link, isTrue, reason: line);
      }
      expect(text, contains('${lrm}20:00 - 21:30$lrm'));
      expect(text, isNot(contains('\u2066')));
    });

    test('English', () {
      isHebrew = false;
      final b = small();
      final text = attendanceText(b, link: link, venue: 'Arena North');
      final lines = text.split('\n');
      expect(lines.first, '$lrm⚽ ${gameDayLabel(bookingStart(b)!)} · ${lrm}20:00 - 21:30$lrm · מגרש מרכזי · Arena North');
      expect(block(text, 'Coming (2/15)'), ['1. יוסי כהן', '2. Dani Levi']);
      expect(block(text, 'Maybe'), ['Player']);
      expect(block(text, 'No answer yet'), ['Player']);
      expect(block(text, 'Not coming'), ['רמי']);
      expect(block(text, 'Join and answer here:'), [link]);
      for (final line in lines) {
        if (line.isNotEmpty) expect(line.startsWith(lrm) || line == link, isTrue, reason: line);
      }
    });

    test('the venue is left out when it is the court itself', () {
      final line = plain(attendanceText(small(), link: link, venue: 'מגרש מרכזי')).first;
      expect('מגרש מרכזי'.allMatches(line).length, 1);
    });
  });

  group('the lineup', () {
    test('not before two full teams: not drawn, 4 against 4, or a full team lost a player', () {
      expect(lineupText(sampleMatch('match-empty', now)), isNull);
      expect(lineupText(sampleMatch('match-few', now)), isNull); // 8 in fives
      final fives = sampleMatch('match-fives', now);
      expect(lineupText(fives), isNotNull);
      // p0 (team A) can't come after the draw: A is down to four.
      expect(lineupText({...fives, 'attending': {...(fives['attending'] as Map), 'p0': 'no'}}), isNull);
      // Padel and tennis have no lineup to send.
      expect(lineupText(fives, racket: true), isNull);
    });

    for (final (variant, size, word, bench) in [('match-fives', 5, 'חמישיות', 4), ('match', 6, 'שישיות', 6), ('match-limit', 7, 'שביעיות', 1)]) {
      test('$size a side: A, B and the bench as on the screen', () {
        final b = sampleMatch(variant, now);
        final l = lineupOf(b);
        final text = lineupText(b, venue: 'ארנה צפון')!;
        final lines = plain(text);
        expect(lines[1], 'הרכבים · $word');
        expect(block(text, 'קבוצה א׳'), names(b, l.a));
        expect(block(text, 'קבוצה ב׳'), names(b, l.b));
        expect(l.a.length, size);
        expect(block(text, 'קבוצה ג׳ · על הספסל, עולה נגד המנצחת'), names(b, l.bench));
        expect(l.bench.length, bench);
        expect(lines, isNot(contains('בהמתנה')));
      });
    }

    test('a full bench, then who is waiting, in order', () {
      final b = sampleMatch('match-full', now); // 18 in fives
      final text = lineupText(b)!;
      expect(block(text, 'קבוצה ג׳ · על הספסל, עולה נגד המנצחת').length, 5);
      expect(block(text, 'בהמתנה'), ['1. עידו מור', '2. טל שגב', '3. ניר אלון']);
      expect(plain(text).last, '3. ניר אלון');
    });

    test('exactly the saved draw, never a new one; a late "yes" where the screen puts him', () {
      final b = sampleMatch('match-fives', now);
      // A draw that isn't in sign-up order.
      final teams = {
        for (final id in ['p13', 'p2', 'p7', 'p11', 'p4']) id: kTeamA,
        for (final id in ['p0', 'p9', 'p5', 'p12', 'p1']) id: kTeamB,
        for (final id in ['p3', 'p6', 'p8']) id: kTeamC,
      };
      // p10 said yes after the draw: the bench.
      final drawn = {...b, 'teams': teams};
      final text = lineupText(drawn)!;
      final l = lineupOf(drawn);
      expect(block(text, 'קבוצה א׳'), names(b, l.a));
      expect(l.a.toSet(), {'p13', 'p2', 'p7', 'p11', 'p4'});
      expect(block(text, 'קבוצה ב׳'), names(b, l.b));
      expect(block(text, 'קבוצה ג׳ · על הספסל, עולה נגד המנצחת'), names(b, ['p3', 'p6', 'p8', 'p10']));
      // The same text every time.
      expect(lineupText(drawn), text);
    });

    test('names only, right to left in Hebrew', () {
      final b = sampleMatch('match-full', now);
      final text = lineupText({...b, 'phone': '0501234567'})!;
      expect(text, isNot(contains('050')));
      for (final line in text.split('\n')) {
        if (line.isNotEmpty) expect(line.startsWith(rlm), isTrue, reason: line);
      }
    });

    test('English', () {
      isHebrew = false;
      final b = sampleMatch('match-full', now);
      final text = lineupText(b)!;
      final lines = plain(text);
      expect(lines[1], 'Teams · fives');
      expect(block(text, 'Team A').length, 5);
      expect(block(text, 'Team B').length, 5);
      expect(block(text, 'Team C · on the bench, plays the winners').length, 5);
      expect(block(text, 'Waiting').length, 3);
      for (final line in text.split('\n')) {
        if (line.isNotEmpty) expect(line.startsWith(lrm), isTrue, reason: line);
      }
    });
  });
}
