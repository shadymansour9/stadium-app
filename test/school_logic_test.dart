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

  test('session id', () {
    expect(sessionId('g1', DateTime(2026, 3, 7)), 'g1_2026-03-07');
  });
}
