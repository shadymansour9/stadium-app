import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'license.dart';
import '../theme/colors.dart';
import '../services/catalog.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/adaptive_grid.dart';
import '../school/school_admin.dart';
import 'crm_screens.dart';
import '../widgets/design/design.dart';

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
  kModCrm => Icons.people_alt_outlined,
  kModStore => Icons.storefront_outlined,
  _ => Icons.school_outlined,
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
          if (vSnap.hasError || lSnap.hasError) return EmptyState(icon: Icons.error_outline_rounded, title: tr('שגיאה בטעינה', "Couldn't load"));
          if (!vSnap.hasData || !lSnap.hasData) return const SkeletonList();
          final now = DateTime.now();
          final venuesList = [for (final d in vSnap.data!.docs) {...d.data(), 'id': d.id}]
            ..sort((a, b) => ((a['name'] as String?) ?? '').compareTo((b['name'] as String?) ?? ''));
          final licenses = {for (final d in lSnap.data!.docs) d.id: d.data()};
          final sum = licenseSummary(venues: venuesList, licenses: licenses, now: now);
          final byId = {for (final v in venuesList) v['id'] as String: v};
          int count(String status) => venuesList.where((v) => licenseOf(v)['status'] == status).length;
          return PageList(maxWidth: AppSize.wide, top: AppSpace.s12, children: [
            AdaptiveGrid(equalHeights: true, minItemWidth: 160, maxColumns: 4, children: [
              for (final (value, label, warn) in [
                ('₪${sum.monthlyRevenue.round()}', tr('הכנסה צפויה לחודש', 'Expected this month'), false),
                ('${count(kLicActive)}', tr('מקומות משלמים', 'Paying venues'), false),
                ('${count(kLicTrial)}', tr('בתקופת ניסיון', 'On a trial'), false),
                ('${sum.trialsEnding.length}', tr('ניסיון נגמר השבוע', 'Trials ending soon'), sum.trialsEnding.isNotEmpty),
              ])
                StatTile(value: value, label: label, tone: warn ? StatusTone.warning : StatusTone.neutral),
            ]),
            const SizedBox(height: AppSpace.item),
            if (sum.trialsEnding.isNotEmpty) ...[
              AppNotice(text: tr('כדאי להתקשר: ${sum.trialsEnding.map((id) => byId[id]?['name'] ?? id).join(', ')}',
                  'Worth a call: ${sum.trialsEnding.map((id) => byId[id]?['name'] ?? id).join(', ')}')),
              const SizedBox(height: AppSpace.item),
            ],
            Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
              for (final e in sum.perPlan.entries)
                StatusBadge(label: '${e.key.isEmpty ? tr('ללא חבילה', 'No plan') : e.key}: ${e.value}', tone: StatusTone.neutral),
            ]),
            const SizedBox(height: AppSpace.section),
            SectionHeader(title: tr('המקומות', 'Venues')),
            const SizedBox(height: AppSpace.item),
            AdaptiveGrid(children: [
              for (final v in venuesList) _VenueLicenseCard(venue: v, paid: licenses[v['id']] ?? const {}),
            ]),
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
    final t = context.text;
    final lic = licenseOf(venue);
    final st = licenseStatusLabel(lic, DateTime.now());
    final mods = (lic['modules'] as Map?) ?? const {};
    final price = (paid['monthlyPrice'] as num?)?.round();
    final plan = ((paid['plan'] as String?) ?? '').trim();
    final line = [
      if (plan.isNotEmpty) plan,
      if (price != null && price > 0) tr('₪$price לחודש', '₪$price a month'),
      if ((venue['city'] as String?)?.isNotEmpty == true) venue['city'] as String,
    ].join(' · ');
    return StadiumCard(
      semanticsId: 'owner_license_${venue['id']}',
      onTap: () => navigateTo(context, OwnerLicenseEditScreen(venue: venue, paid: paid)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text((venue['name'] as String?) ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.h2)),
          schoolTag(st.$1, st.$2),
        ]),
        if (line.isNotEmpty) Text(line, style: t.label.tabular),
        const SizedBox(height: AppSpace.s12),
        Row(children: [
          Expanded(child: Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
            for (final m in kPaidModules) StatusBadge(
              label: moduleLabel(m),
              tone: mods[m] == true ? StatusTone.accent : StatusTone.neutral,
              icon: mods[m] == true ? Icons.check_rounded : Icons.lock_outline_rounded,
            ),
          ])),
          // The owner sees any venue's customer cards.
          CompactButton(
            semanticsId: 'owner_crm_${venue['id']}',
            icon: Icons.people_alt_outlined,
            label: tr('לקוחות', 'Customers'),
            onPressed: () => navigateTo(context, Scaffold(
              appBar: schoolAppBar(tr('לקוחות · ${venue['name'] ?? ''}', 'Customers · ${venue['name'] ?? ''}'), 'owner_crm_screen'),
              body: CrmHome(venueId: venue['id'] as String),
            )),
          ),
        ]),
      ]),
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
      appBar: schoolAppBar((widget.venue['name'] as String?) ?? '', 'owner_license_edit_screen', maxWidth: 560),
      body: PageList(maxWidth: 560, top: AppSpace.s16, children: [
        FieldLabel(tr('מה המקום קנה', 'What the venue bought')),
        RowGroup(children: [
          for (final m in kPaidModules) SwitchRow(
            semanticsId: 'owner_license_mod_$m',
            icon: moduleIcon(m),
            value: _mods[m]!,
            onChanged: (v) => setState(() => _mods[m] = v),
            title: moduleLabel(m),
            subtitle: _mods[m]! ? (live ? tr('פתוח למנהל המגרש', 'Open to the venue admin') : tr('קריאה בלבד (מושהה או שהניסיון נגמר)', 'Read-only (suspended or trial over)'))
                : tr('נעול: המנהל רואה "זמין בחבילת Pro"', 'Locked: the admin sees "Available in Pro"'),
          ),
        ]),
        const SizedBox(height: AppSpace.s24),
        FieldLabel(tr('מצב', 'Status')),
        Semantics(identifier: 'owner_license_status', container: true, child: AppChoice<String>(
          [(kLicTrial, tr('ניסיון', 'Trial')), (kLicActive, tr('פעיל', 'Active')), (kLicSuspended, tr('מושהה', 'Suspended'))],
          _status,
          (s) => setState(() => _status = s),
        )),
        if (_status == kLicTrial) ...[
          const SizedBox(height: AppSpace.item),
          RowGroup(children: [AppRow(
            semanticsId: 'owner_license_trial_end',
            icon: Icons.event_outlined,
            title: _trialEnds == null ? tr('הניסיון נגמר ב... (בחר תאריך)', 'Trial ends on... (pick a date)')
                : tr('הניסיון נגמר ב-${_trialEnds!.day}/${_trialEnds!.month}/${_trialEnds!.year}', 'Trial ends ${_trialEnds!.day}/${_trialEnds!.month}/${_trialEnds!.year}'),
            onTap: _pickTrialEnd,
          )]),
        ],
        const SizedBox(height: AppSpace.s8),
        Text(tr('כשהניסיון נגמר או שהמקום מושהה, שום דבר לא נמחק: המנהל רואה את הנתונים אבל לא יכול לשנות.',
            "When the trial ends or the venue is suspended nothing is deleted: the admin sees the data but can't change it."),
          style: context.text.label),
        const SizedBox(height: AppSpace.section),
        SectionHeader(title: tr('חבילה ומחיר', 'Plan and price'), subtitle: tr('רק אתה רואה', 'Only you see this')),
        const SizedBox(height: AppSpace.item),
        AppTextField(controller: _plan, label: tr('שם החבילה, למשל Pro', 'Plan name, e.g. Pro'), prefixIcon: Icons.workspace_premium_outlined, semanticsId: 'owner_license_plan'),
        const SizedBox(height: AppSpace.s16),
        AppTextField(controller: _price, label: tr('מחיר לחודש (₪)', 'Monthly price (₪)'), prefixIcon: Icons.payments_outlined,
          keyboardType: TextInputType.number, semanticsId: 'owner_license_price'),
        const SizedBox(height: AppSpace.s16),
        schoolMultiline(_notes, tr('הערות פנימיות', 'Internal notes'), 'owner_license_notes'),
        const SizedBox(height: AppSpace.s24),
        PrimaryButton(label: tr('שמור', 'Save'), loading: _busy, onPressed: _save, semanticsId: 'owner_license_save'),
      ]),
    );
  }
}
