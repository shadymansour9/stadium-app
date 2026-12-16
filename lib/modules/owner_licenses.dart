import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'license.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/catalog.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/design_widgets.dart';
import '../school/school_admin.dart';
import 'crm_screens.dart';

// ==================== OWNER: PLANS & PAID MODULES ====================
// The app owner sells CRM / Store / Kids school per venue: switches, plan
// name, monthly price, trial end, status and private notes; a dashboard with
// venues per plan, trials ending this week and the expected monthly revenue.

String moduleLabel(String m) => switch (m) {
  kModCrm => tr('לקוחות (CRM)', 'Customers (CRM)'),
  kModStore => tr('חנות', 'Store'),
  _ => tr('בית ספר לילדים', 'Kids school'),
};

IconData moduleIcon(String m) => switch (m) {
  kModCrm => Icons.people_alt_rounded,
  kModStore => Icons.storefront_rounded,
  _ => Icons.school_rounded,
};

(String, Color) licenseStatusLabel(Map<String, dynamic> lic, DateTime now) {
  final status = lic['status'] as String? ?? '';
  if (status == kLicActive) return (tr('פעיל', 'Active'), accentGreen);
  if (status == kLicSuspended) return (tr('מושהה', 'Suspended'), colorError);
  if (status == kLicTrial) {
    final ends = lic['trialEnds'] is Timestamp ? (lic['trialEnds'] as Timestamp).toDate() : null;
    if (ends != null && !now.isBefore(ends)) return (tr('הניסיון נגמר', 'Trial over'), colorWarning);
    return (ends == null ? tr('ניסיון', 'Trial') : tr('ניסיון עד ${ends.day}/${ends.month}', 'Trial to ${ends.day}/${ends.month}'), colorInfo);
  }
  return (tr('בסיס', 'Basic'), textSecondary);
}

class OwnerLicensesView extends StatefulWidget {
  const OwnerLicensesView({super.key});
  @override State<OwnerLicensesView> createState() => _OwnerLicensesViewState();
}

class _OwnerLicensesViewState extends State<OwnerLicensesView> {
  final _venues = schoolDb.collection('venues').snapshots();
  final _licenses = schoolDb.collection('venue_licenses').snapshots();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _venues,
      builder: (context, vSnap) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _licenses,
        builder: (context, lSnap) {
          if (vSnap.hasError || lSnap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
          if (!vSnap.hasData || !lSnap.hasData) return appLoading();
          final now = DateTime.now();
          final venuesList = [for (final d in vSnap.data!.docs) {...d.data(), 'id': d.id}]
            ..sort((a, b) => ((a['name'] as String?) ?? '').compareTo((b['name'] as String?) ?? ''));
          final licenses = {for (final d in lSnap.data!.docs) d.id: d.data()};
          final sum = licenseSummary(venues: venuesList, licenses: licenses, now: now);
          final byId = {for (final v in venuesList) v['id'] as String: v};
          return ListView(padding: const EdgeInsets.all(spaceMd), children: [
            AdaptiveGrid(children: [
              adminStatTile('₪${sum.monthlyRevenue.round()}', tr('הכנסה צפויה לחודש (פעילים)', 'Expected monthly revenue (active)'), Icons.payments_rounded, accentGreen),
              adminStatTile('${venuesList.where((v) => licenseOf(v)['status'] == kLicActive).length}', tr('מקומות משלמים', 'Paying venues'), Icons.verified_rounded, accentTeal),
              adminStatTile('${venuesList.where((v) => licenseOf(v)['status'] == kLicTrial).length}', tr('בתקופת ניסיון', 'On a trial'), Icons.hourglass_top_rounded, colorInfo),
              adminStatTile('${sum.trialsEnding.length}', tr('ניסיון נגמר בשבוע הקרוב', 'Trials ending this week'), Icons.alarm_rounded, colorWarning),
            ]),
            if (sum.trialsEnding.isNotEmpty) ...[
              const SizedBox(height: spaceSm),
              adminHint(tr('כדאי להתקשר: ${sum.trialsEnding.map((id) => byId[id]?['name'] ?? id).join(', ')}',
                  'Worth a call: ${sum.trialsEnding.map((id) => byId[id]?['name'] ?? id).join(', ')}')),
            ],
            const SizedBox(height: spaceSm),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final e in sum.perPlan.entries)
                schoolTag('${e.key.isEmpty ? tr('ללא חבילה', 'No plan') : e.key}: ${e.value}', textSecondary),
            ]),
            const SizedBox(height: spaceLg),
            choiceLabel(tr('המקומות', 'Venues')),
            AdaptiveGrid(children: [
              for (final v in venuesList) _VenueLicenseCard(venue: v, paid: licenses[v['id']] ?? const {}),
            ]),
            const SizedBox(height: spaceXl),
          ]);
        },
      ),
    );
  }
}

class _VenueLicenseCard extends StatelessWidget {
  final Map<String, dynamic> venue;
  final Map<String, dynamic> paid;
  const _VenueLicenseCard({required this.venue, required this.paid});

  @override
  Widget build(BuildContext context) {
    final lic = licenseOf(venue);
    final st = licenseStatusLabel(lic, DateTime.now());
    final mods = (lic['modules'] as Map?) ?? const {};
    final price = (paid['monthlyPrice'] as num?)?.round();
    final plan = ((paid['plan'] as String?) ?? '').trim();
    return Semantics(
      identifier: 'owner_license_${venue['id']}',
      button: true,
      container: true,
      child: Material(
        color: cardColor,
        borderRadius: BorderRadius.circular(radiusXl),
        child: InkWell(
          borderRadius: BorderRadius.circular(radiusXl),
          onTap: () => navigateTo(context, OwnerLicenseEditScreen(venue: venue, paid: paid)),
          child: Container(
            padding: const EdgeInsets.all(spaceMd),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(radiusXl), border: Border.all(color: borderColor)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text((venue['name'] as String?) ?? '', maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w900))),
                schoolTag(st.$1, st.$2),
              ]),
              const SizedBox(height: 4),
              Text([
                if (plan.isNotEmpty) plan,
                if (price != null && price > 0) tr('₪$price לחודש', '₪$price/month'),
                if ((venue['city'] as String?)?.isNotEmpty == true) venue['city'] as String,
              ].join(' · '), style: TextStyle(color: textSecondary, fontSize: 13)),
              const SizedBox(height: spaceXs),
              Row(children: [
                Expanded(child: Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final m in kPaidModules)
                    schoolTag('${mods[m] == true ? '✓' : '✗'} ${moduleLabel(m)}', mods[m] == true ? accentGreen : textTertiary),
                ])),
                // The owner sees any venue's customer cards.
                Semantics(identifier: 'owner_crm_${venue['id']}', button: true, container: true, child: TextButton.icon(
                  onPressed: () => navigateTo(context, Scaffold(
                    backgroundColor: bgColor,
                    appBar: schoolAppBar(tr('לקוחות · ${venue['name'] ?? ''}', 'Customers · ${venue['name'] ?? ''}'), 'owner_crm_screen'),
                    body: CrmHome(venueId: venue['id'] as String),
                  )),
                  icon: Icon(Icons.people_alt_rounded, size: 18, color: colorInfo),
                  label: Text(tr('לקוחות', 'Customers'), style: TextStyle(color: colorInfo, fontWeight: FontWeight.w800)),
                )),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

class OwnerLicenseEditScreen extends StatefulWidget {
  final Map<String, dynamic> venue;
  final Map<String, dynamic> paid;
  const OwnerLicenseEditScreen({super.key, required this.venue, required this.paid});
  @override State<OwnerLicenseEditScreen> createState() => _OwnerLicenseEditScreenState();
}

class _OwnerLicenseEditScreenState extends State<OwnerLicenseEditScreen> {
  late final TextEditingController _plan, _price, _notes;
  late Map<String, bool> _mods;
  late String _status;
  DateTime? _trialEnds;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final lic = licenseOf(widget.venue);
    final mods = (lic['modules'] as Map?) ?? const {};
    _mods = {for (final m in kPaidModules) m: mods[m] == true};
    _status = (lic['status'] as String?) ?? kLicTrial;
    if (![kLicTrial, kLicActive, kLicSuspended].contains(_status)) _status = kLicTrial;
    _trialEnds = lic['trialEnds'] is Timestamp ? (lic['trialEnds'] as Timestamp).toDate() : null;
    _plan = TextEditingController(text: (widget.paid['plan'] as String?) ?? '');
    _price = TextEditingController(text: (widget.paid['monthlyPrice'] as num?)?.round().toString() ?? '');
    _notes = TextEditingController(text: (widget.paid['notes'] as String?) ?? '');
    if (_status == kLicTrial && _trialEnds == null && !_mods.values.any((v) => v)) {
      _trialEnds = DateTime.now().add(const Duration(days: 30));
    }
  }

  @override
  void dispose() {
    for (final c in [_plan, _price, _notes]) { c.dispose(); }
    super.dispose();
  }

  Future<void> _pickTrialEnd() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _trialEnds ?? now.add(const Duration(days: 30)),
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 2),
      builder: (_, child) => Theme(data: appThemeData(), child: child!),
    );
    if (picked != null) setState(() => _trialEnds = DateTime(picked.year, picked.month, picked.day, 23, 59));
  }

  Future<void> _save() async {
    final price = num.tryParse(_price.text.trim()) ?? 0;
    setState(() => _busy = true);
    final id = widget.venue['id'] as String;
    try {
      final batch = schoolDb.batch();
      batch.update(schoolDb.collection('venues').doc(id), {
        'license': {
          'modules': _mods,
          'status': _status,
          'trialEnds': _status == kLicTrial && _trialEnds != null ? Timestamp.fromDate(_trialEnds!) : null,
        },
      });
      batch.set(schoolDb.collection('venue_licenses').doc(id), {
        'plan': _plan.text.trim(),
        'monthlyPrice': price,
        'notes': _notes.text.trim(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      await batch.commit().timeout(const Duration(seconds: 15));
      await loadCatalog();
      if (!mounted) return;
      schoolSaved(context);
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final previewLic = {'modules': _mods, 'status': _status, if (_trialEnds != null) 'trialEnds': Timestamp.fromDate(_trialEnds!)};
    final live = licenseLive(previewLic, now);
    return Scaffold(
      backgroundColor: bgColor,
      appBar: schoolAppBar((widget.venue['name'] as String?) ?? '', 'owner_license_edit_screen'),
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: ListView(
        padding: const EdgeInsets.all(spaceMd),
        children: [
          choiceLabel(tr('מה המקום קנה', 'What the venue bought')),
          for (final m in kPaidModules) ...[
            schoolSwitch('owner_license_mod_$m', _mods[m]!, (v) => setState(() => _mods[m] = v),
              moduleLabel(m),
              _mods[m]! ? (live ? tr('פתוח למנהל המגרש', 'Open to the venue admin') : tr('קריאה בלבד (מושהה / הניסיון נגמר)', 'Read-only (suspended / trial over)'))
                  : tr('נעול: המנהל רואה "זמין בחבילת Pro"', 'Locked: the admin sees "Available in Pro"')),
            const SizedBox(height: spaceXs),
          ],
          const SizedBox(height: spaceMd),
          choiceLabel(tr('מצב', 'Status')),
          Semantics(identifier: 'owner_license_status', container: true, child: choiceRow<String>(
            [(kLicTrial, tr('ניסיון', 'Trial')), (kLicActive, tr('פעיל', 'Active')), (kLicSuspended, tr('מושהה', 'Suspended'))],
            _status,
            (s) => setState(() => _status = s),
          )),
          if (_status == kLicTrial) ...[
            const SizedBox(height: spaceSm),
            Semantics(identifier: 'owner_license_trial_end', button: true, container: true, child: InkWell(
              borderRadius: BorderRadius.circular(radiusMd),
              onTap: _pickTrialEnd,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: spaceSm, vertical: 14),
                decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusMd), border: Border.all(color: borderColor)),
                child: Row(children: [
                  Icon(Icons.event_rounded, size: 18, color: textSecondary),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_trialEnds == null ? tr('הניסיון נגמר ב... (בחר תאריך)', 'Trial ends on... (pick a date)')
                      : tr('הניסיון נגמר ב-${_trialEnds!.day}/${_trialEnds!.month}/${_trialEnds!.year}', 'Trial ends ${_trialEnds!.day}/${_trialEnds!.month}/${_trialEnds!.year}'),
                    style: TextStyle(color: textPrimary, fontWeight: FontWeight.w700))),
                ]),
              ),
            )),
          ],
          const SizedBox(height: 4),
          Text(tr('כשהניסיון נגמר או שהמקום מושהה, שום דבר לא נמחק: המנהל רואה את הנתונים אבל לא יכול לשנות.',
              "When the trial ends or the venue is suspended nothing is deleted: the admin sees the data but can't change it."),
            style: TextStyle(color: textSecondary, fontSize: 12, height: 1.4)),
          const SizedBox(height: spaceLg),
          choiceLabel(tr('חבילה ומחיר (רק אתה רואה)', 'Plan and price (only you see this)')),
          appTextField(controller: _plan, label: tr('שם החבילה, למשל Pro', 'Plan name, e.g. Pro'), icon: Icons.workspace_premium_outlined, identifier: 'owner_license_plan'),
          const SizedBox(height: spaceSm),
          appTextField(controller: _price, label: tr('מחיר לחודש (₪)', 'Monthly price (₪)'), icon: Icons.payments_outlined,
            keyboardType: TextInputType.number, identifier: 'owner_license_price'),
          const SizedBox(height: spaceSm),
          schoolMultiline(_notes, tr('הערות פנימיות', 'Internal notes'), 'owner_license_notes'),
          const SizedBox(height: spaceLg),
          appPrimaryButton(
            label: _busy ? tr('שומר...', 'Saving...') : tr('שמור', 'Save'),
            icon: _busy ? null : Icons.check_rounded,
            onPressed: _busy ? null : _save,
            identifier: 'owner_license_save',
          ),
          const SizedBox(height: spaceXl),
        ],
      ))),
    );
  }
}
