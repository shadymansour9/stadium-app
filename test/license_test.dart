import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter_test/flutter_test.dart';
import 'package:stadium_app/modules/license.dart';

void main() {
  final now = DateTime(2026, 12, 2, 12);
  Map<String, dynamic> venue(Map<String, dynamic> license, [String id = 'v']) => {'id': id, 'license': license};

  group('module access', () {
    test('off when the module was not bought, or no license at all', () {
      expect(moduleAccess({'id': 'v'}, kModCrm, now), ModuleAccess.off);
      expect(moduleAccess(venue({'modules': {kModStore: true}, 'status': kLicActive}), kModCrm, now), ModuleAccess.off);
      expect(moduleAccess(null, kModCrm, now), ModuleAccess.off);
    });
    test('full when active, or in a trial that has not ended', () {
      expect(moduleAccess(venue({'modules': {kModCrm: true}, 'status': kLicActive}), kModCrm, now), ModuleAccess.full);
      expect(moduleAccess(venue({'modules': {kModCrm: true}, 'status': kLicTrial,
        'trialEnds': Timestamp.fromDate(now.add(const Duration(days: 1)))}), kModCrm, now), ModuleAccess.full);
      expect(moduleAccess(venue({'modules': {kModCrm: true}, 'status': kLicTrial}), kModCrm, now), ModuleAccess.full);
    });
    test('read-only when the trial is over or the venue is suspended', () {
      expect(moduleAccess(venue({'modules': {kModCrm: true}, 'status': kLicTrial,
        'trialEnds': Timestamp.fromDate(now.subtract(const Duration(minutes: 1)))}), kModCrm, now), ModuleAccess.readOnly);
      expect(moduleAccess(venue({'modules': {kModCrm: true}, 'status': kLicSuspended}), kModCrm, now), ModuleAccess.readOnly);
    });
  });

  test('owner dashboard: venues per plan, trials ending in 7 days, monthly revenue', () {
    final venues = [
      venue({'status': kLicActive}, 'a'),
      venue({'status': kLicActive}, 'b'),
      venue({'status': kLicTrial, 'trialEnds': Timestamp.fromDate(now.add(const Duration(days: 3)))}, 'c'),
      venue({'status': kLicTrial, 'trialEnds': Timestamp.fromDate(now.add(const Duration(days: 30)))}, 'd'),
      venue({'status': kLicSuspended}, 'e'),
      {'id': 'f'},
    ];
    final s = licenseSummary(venues: venues, now: now, licenses: {
      'a': {'plan': 'Pro', 'monthlyPrice': 99},
      'b': {'plan': 'Pro', 'monthlyPrice': 79},
      'c': {'plan': 'Pro', 'monthlyPrice': 99},
      'e': {'plan': 'Basic', 'monthlyPrice': 49},
    });
    expect(s.monthlyRevenue, 178);
    expect(s.trialsEnding, ['c']);
    expect(s.perPlan, {'Pro': 3, '': 2, 'Basic': 1});
  });
}
