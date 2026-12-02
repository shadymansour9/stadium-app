// Paid modules per venue (sold by the app owner as add-ons).
//
// venues/{id}.license (owner-written, everyone signed in can read):
//   modules   {crm, store, kids_school: bool}
//   status    trial | active | suspended
//   trialEnds Timestamp (trials only; none = open-ended)
// venue_licenses/{id} (owner only): plan, monthlyPrice, notes.
//
// Same rules as firestore.rules: off -> locked; on and (active, or trial not
// over) -> full; on but suspended / trial over -> read-only, data kept.
import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;

const String kModCrm = 'crm';
const String kModStore = 'store';
const String kModSchool = 'kids_school';
/// Sold per venue by the owner. CRM and the kids school are free.
const List<String> kPaidModules = [kModStore];

const String kLicTrial = 'trial';
const String kLicActive = 'active';
const String kLicSuspended = 'suspended';

enum ModuleAccess { off, readOnly, full }

DateTime? _date(dynamic v) => v is Timestamp ? v.toDate() : v is DateTime ? v : null;

Map<String, dynamic> licenseOf(Map<String, dynamic>? venue) =>
    Map<String, dynamic>.from((venue?['license'] as Map?) ?? const {});

/// Whether a license's paid modules work now (active, or a trial not over).
bool licenseLive(Map<String, dynamic> license, DateTime now) {
  final status = license['status'] as String? ?? '';
  if (status == kLicActive) return true;
  if (status != kLicTrial) return false;
  final ends = _date(license['trialEnds']);
  return ends == null || now.isBefore(ends);
}

ModuleAccess moduleAccess(Map<String, dynamic>? venue, String module, DateTime now) {
  final lic = licenseOf(venue);
  if (((lic['modules'] as Map?) ?? const {})[module] != true) return ModuleAccess.off;
  return licenseLive(lic, now) ? ModuleAccess.full : ModuleAccess.readOnly;
}

/// For the owner's dashboard. [licenses]: venue id -> owner-only license doc
/// (plan, monthlyPrice); [venues]: the venue docs (with their license field).
({Map<String, int> perPlan, List<String> trialsEnding, num monthlyRevenue}) licenseSummary({
  required List<Map<String, dynamic>> venues,
  required Map<String, Map<String, dynamic>> licenses,
  required DateTime now,
}) {
  final perPlan = <String, int>{};
  final ending = <String>[];
  num revenue = 0;
  for (final v in venues) {
    final id = v['id'] as String? ?? '';
    final lic = licenseOf(v);
    final paid = licenses[id] ?? const {};
    final plan = ((paid['plan'] as String?) ?? '').trim();
    perPlan[plan.isEmpty ? '' : plan] = (perPlan[plan.isEmpty ? '' : plan] ?? 0) + 1;
    final status = lic['status'] as String? ?? '';
    if (status == kLicActive) revenue += (paid['monthlyPrice'] as num?) ?? 0;
    final ends = _date(lic['trialEnds']);
    if (status == kLicTrial && ends != null && !ends.isBefore(now) && ends.isBefore(now.add(const Duration(days: 7)))) {
      ending.add(id);
    }
  }
  return (perPlan: perPlan, trialsEnding: ending, monthlyRevenue: revenue);
}
