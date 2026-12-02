import 'package:flutter_test/flutter_test.dart';
import 'package:stadium_app/school/school_logic.dart';

void main() {
  group('birth years', () {
    test('reads the year from a birth date', () {
      expect(birthYearOf('2016-04-09'), 2016);
      expect(birthYearOf(''), isNull);
      expect(birthYearOf(null), isNull);
    });
    test('fits a group range, either order, open ends', () {
      expect(birthYearFits(2016, 2016, 2017), isTrue);
      expect(birthYearFits(2017, 2017, 2016), isTrue);
      expect(birthYearFits(2015, 2016, 2017), isFalse);
      expect(birthYearFits(2018, 2016, 2017), isFalse);
      expect(birthYearFits(2010, null, 2012), isTrue);
      expect(birthYearFits(null, 2016, 2017), isFalse);
    });
    test('label', () {
      expect(birthYearsLabel(2016, 2017), '2016–2017');
      expect(birthYearsLabel(2017, 2017), '2017');
      expect(birthYearsLabel(null, null), '');
    });
  });

  group('punch card', () {
    test('present uses a session, undo gives it back', () {
      expect(sessionsLeftAfter(planType: kPlanPunch, sessionsLeft: 10, wasPresent: false, nowPresent: true), 9);
      expect(sessionsLeftAfter(planType: kPlanPunch, sessionsLeft: 9, wasPresent: true, nowPresent: false), 10);
    });
    test('no change when the mark is the same', () {
      expect(sessionsLeftAfter(planType: kPlanPunch, sessionsLeft: 5, wasPresent: true, nowPresent: true), 5);
    });
    test('never below zero', () {
      expect(sessionsLeftAfter(planType: kPlanPunch, sessionsLeft: 0, wasPresent: false, nowPresent: true), 0);
    });
    test('other plans are not counted', () {
      expect(sessionsLeftAfter(planType: kPlanMonthly, sessionsLeft: null, wasPresent: false, nowPresent: true), isNull);
    });
  });

  test('payment status', () {
    expect(paymentStatusFor(300, 0), kPayUnpaid);
    expect(paymentStatusFor(300, 100), kPayPartial);
    expect(paymentStatusFor(300, 300), kPayPaid);
    expect(paymentStatusFor(300, 350), kPayPaid);
    expect(paymentStatusFor(0, 0), kPayPaid);
  });

  test('a seat while there is room, else the waitlist', () {
    final a = registerInto(seatCount: 4, capacity: 5);
    expect(a.status, kRegPending);
    expect(a.holdsSeat, isTrue);
    expect(a.seatCount, 5);
    final b = registerInto(seatCount: 5, capacity: 5);
    expect(b.status, kRegWaitlisted);
    expect(b.holdsSeat, isFalse);
    expect(b.seatCount, 5);
    expect(registerInto(seatCount: 0, capacity: 0).status, kRegWaitlisted);
  });

  group('days and sessions', () {
    test('days sort Sunday first', () {
      expect(sortedDays([DateTime.monday, DateTime.sunday, DateTime.thursday]),
          [DateTime.sunday, DateTime.monday, DateTime.thursday]);
    });
    test('dates round-trip', () {
      expect(ymd(DateTime(2026, 9, 1)), '2026-09-01');
      expect(parseYmd('2026-09-01'), DateTime(2026, 9, 1));
      expect(parseYmd(''), isNull);
    });
    test('next sessions follow the days and the season', () {
      // 2026-12-02 is a Wednesday.
      final s = upcomingSessions(days: [DateTime.sunday, DateTime.wednesday], from: DateTime(2026, 12, 2, 18), count: 3);
      expect(s, [DateTime(2026, 12, 2), DateTime(2026, 12, 6), DateTime(2026, 12, 9)]);
      final late = upcomingSessions(days: [DateTime.sunday], from: DateTime(2026, 12, 2), seasonStart: DateTime(2027, 1, 1));
      expect(late.first, DateTime(2027, 1, 3));
      final ended = upcomingSessions(days: [DateTime.sunday], from: DateTime(2026, 12, 2), seasonEnd: DateTime(2026, 12, 7));
      expect(ended, [DateTime(2026, 12, 6)]);
      expect(upcomingSessions(days: const [], from: DateTime(2026, 12, 2)), isEmpty);
    });
  });

  test('sign-up retries on a seat race, not on other errors', () {
    expect(isRetryableRegError('permission-denied'), isTrue);
    expect(isRetryableRegError('aborted'), isTrue);
    expect(isRetryableRegError('not-found'), isFalse);
    expect(isRetryableRegError('invalid-argument'), isFalse);
  });

  group('attendance', () {
    test('punch card: charge once, give back only what was charged', () {
      var p = punchAfterMark(left: 2, charged: false, present: true);
      expect((p.left, p.charged), (1, true));
      p = punchAfterMark(left: p.left, charged: p.charged, present: false);
      expect((p.left, p.charged), (2, false));
      final empty = punchAfterMark(left: 0, charged: false, present: true);
      expect((empty.left, empty.charged), (0, false));
      final undo = punchAfterMark(left: 0, charged: false, present: false);
      expect(undo.left, 0);
    });
    test('recent training days, newest first, not before the season', () {
      // 2026-12-02 is a Wednesday.
      final r = recentSessions(days: [DateTime.sunday, DateTime.wednesday], today: DateTime(2026, 12, 2, 20), count: 3);
      expect(r, [DateTime(2026, 12, 2), DateTime(2026, 11, 29), DateTime(2026, 11, 25)]);
      final s = recentSessions(days: [DateTime.sunday], today: DateTime(2026, 12, 2), seasonStart: DateTime(2026, 11, 25));
      expect(s, [DateTime(2026, 11, 29)]);
    });
  });

  group('payments', () {
    final dec = DateTime(2026, 12, 15);
    test('monthly: only this month counts', () {
      final reg = {'planType': kPlanMonthly, 'price': 200, 'status': kRegApproved, 'amountPaid': 400,
        'paidMonths': {'2026-11': 200, '2026-12': 50}};
      final s = paymentState(reg, dec);
      expect((s.status, s.paid, s.due), (kPayPartial, 50, 150));
      expect(paymentState(reg, DateTime(2026, 11, 3)).status, kPayPaid);
      expect(paymentState(reg, DateTime(2027, 1, 1)).status, kPayUnpaid);
      expect(monthKey(dec), '2026-12');
    });
    test('season and punch card: the total paid', () {
      final reg = {'planType': kPlanPunch, 'price': 500, 'status': kRegApproved, 'amountPaid': 500};
      expect(paymentState(reg, dec).status, kPayPaid);
      expect(owesMoney(reg, dec), isFalse);
      expect(owesMoney({...reg, 'amountPaid': 100}, dec), isTrue);
    });
    test('only approved or pending sign-ups owe money', () {
      final reg = {'planType': kPlanSeason, 'price': 900, 'amountPaid': 0};
      expect(owesMoney({...reg, 'status': kRegWaitlisted}, dec), isFalse);
      expect(owesMoney({...reg, 'status': kRegCancelled}, dec), isFalse);
      expect(owesMoney({...reg, 'status': kRegPending}, dec), isTrue);
    });
  });

  test('average present per marked session', () {
    expect(averagePresent([]), isNull);
    expect(averagePresent([{}]), isNull);
    expect(averagePresent([{'a': true, 'b': true, 'c': false}, {'a': true}]), 1.5);
  });

  test('session id', () {
    expect(sessionId('g1', DateTime(2026, 3, 7)), 'g1_2026-03-07');
  });
}
