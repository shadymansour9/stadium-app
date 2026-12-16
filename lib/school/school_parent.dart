import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'school_logic.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/auth_service.dart';
import '../services/catalog.dart';
import '../services/contact_share.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/app_bars.dart';
import '../widgets/design_widgets.dart';
import 'school_admin.dart';
import 'school_payments.dart';

// ==================== KIDS SCHOOL: PARENTS ====================
// A parent adds their children, browses a venue's coaches and the groups that
// fit a child's birth year, and signs up with a plan: a seat while there is
// room (pending until the school approves), else the waitlist.

String? get currentUid => FirebaseAuth.instance.currentUser?.uid;

Stream<QuerySnapshot<Map<String, dynamic>>> _myChildren() =>
    schoolDb.collection('children').where('parentUserId', isEqualTo: currentUid).snapshots();

Stream<QuerySnapshot<Map<String, dynamic>>> _myRegistrations() =>
    schoolDb.collection('school_registrations').where('parentUserId', isEqualTo: currentUid).snapshots();

bool _regActive(Map<String, dynamic> r) {
  final s = r['status'] as String? ?? '';
  return s == kRegPending || s == kRegApproved || s == kRegWaitlisted;
}

(String, Color) regStatusLabel(String status) => switch (status) {
  kRegPending => (tr('ממתין לאישור', 'Waiting for approval'), accentAmber),
  kRegApproved => (tr('מאושר ✓', 'Approved ✓'), accentGreen),
  kRegWaitlisted => (tr('ברשימת המתנה', 'On the waitlist'), colorInfo),
  kRegRejected => (tr('לא אושר', 'Not approved'), colorError),
  _ => (tr('בוטל', 'Cancelled'), textSecondary),
};

(String, Color) payStatusLabel(String status) => switch (status) {
  kPayPaid => (tr('שולם', 'Paid'), accentGreen),
  kPayPartial => (tr('שולם חלקית', 'Partly paid'), accentAmber),
  _ => (tr('לא שולם', 'Not paid'), colorError),
};

String childYearLabel(Map<String, dynamic> c) {
  final y = birthYearOf(c['birthDate'] as String?);
  return y == null ? '' : tr('שנתון $y', 'Born $y');
}

/// Signs [child] up to a group with [plan]: a seat while there is room, else
/// the waitlist. Returns the new status. Tried again when a parallel sign-up
/// made our read stale (Firestore may report that as permission-denied).
Future<String> registerChild({
  required String venueId,
  required String groupId,
  required String childId,
  required Map<String, dynamic> child,
  required String planId,
  required Map<String, dynamic> plan,
}) async {
  final user = FirebaseAuth.instance.currentUser!;
  final profile = (await schoolDb.collection('users').doc(user.uid).get()).data() ?? {};
  final regRef = schoolDb.collection('school_registrations').doc();
  final gRef = schoolDb.collection('school_groups').doc(groupId);
  final type = plan['type'] as String? ?? kPlanMonthly;
  final base = <String, dynamic>{
    'venueId': venueId,
    'groupId': groupId,
    'childId': childId,
    'childName': child['name'] ?? '',
    'childBirthDate': child['birthDate'] ?? '',
    'parentUserId': user.uid,
    'parentName': (profile['name'] as String?) ?? user.displayName ?? '',
    'parentPhone': (profile['phone'] as String?) ?? '',
    'parentEmail': user.email ?? '',
    'planId': planId,
    'planType': type,
    'planName': planName(plan),
    'price': plan['price'],
    'sessionsLeft': (plan['sessions'] as num?) ?? 0,
    'sessionsUsed': 0,
    'paymentStatus': kPayUnpaid,
    'amountPaid': 0,
    'createdAt': FieldValue.serverTimestamp(),
  };
  for (var i = 0; ; i++) {
    try {
      final status = await schoolDb.runTransaction<String>((tx) async {
        final g = (await tx.get(gRef)).data() ?? const {};
        final r = registerInto(
          seatCount: (g['seatCount'] as num?)?.toInt() ?? 0,
          capacity: (g['capacity'] as num?)?.toInt() ?? 0,
        );
        tx.set(regRef, {...base, 'status': r.status, 'holdsSeat': r.holdsSeat});
        if (r.holdsSeat) tx.update(gRef, {'seatCount': r.seatCount, 'lastSeatReg': regRef.id});
        return r.status;
      }).timeout(const Duration(seconds: 20));
      final notes = ((child['medicalNotes'] as String?) ?? '').trim();
      if (notes.isNotEmpty) {
        await regRef.collection('private').doc('medical').set({'notes': notes}).catchError((_) {});
      }
      return status;
    } on FirebaseException catch (e) {
      if (!isRetryableRegError(e.code) || i >= 7) {
        // A try that went through but still answered with an error.
        try {
          final done = await regRef.get();
          if (done.exists) return done.data()!['status'] as String;
        } catch (_) {/* it wasn't saved */}
        rethrow;
      }
      await Future<void>.delayed(Duration(milliseconds: 60 + DateTime.now().microsecond % 240));
    }
  }
}

/// The parent cancels: the registration is marked cancelled and its seat (if
/// it held one) goes back to the group.
Future<void> cancelRegistration(String regId) async {
  final regRef = schoolDb.collection('school_registrations').doc(regId);
  for (var i = 0; ; i++) {
    try {
      await schoolDb.runTransaction((tx) async {
        final r = (await tx.get(regRef)).data() ?? const {};
        final update = {'status': kRegCancelled, 'holdsSeat': false, 'cancelledAt': FieldValue.serverTimestamp()};
        if (r['holdsSeat'] == true) {
          final gRef = schoolDb.collection('school_groups').doc(r['groupId'] as String);
          final g = (await tx.get(gRef)).data() ?? const {};
          final seats = (g['seatCount'] as num?)?.toInt() ?? 0;
          tx.update(regRef, update);
          if (seats > 0) tx.update(gRef, {'seatCount': seats - 1, 'lastSeatReg': regId});
        } else {
          tx.update(regRef, update);
        }
      }).timeout(const Duration(seconds: 20));
      return;
    } on FirebaseException catch (e) {
      if (!isRetryableRegError(e.code) || i >= 5) rethrow;
      await Future<void>.delayed(Duration(milliseconds: 60 + DateTime.now().microsecond % 240));
    }
  }
}

// ---------------- children ----------------

class ChildEditScreen extends StatefulWidget {
  final String? id;
  final Map<String, dynamic>? data;
  const ChildEditScreen({super.key, this.id, this.data});
  @override State<ChildEditScreen> createState() => _ChildEditScreenState();
}

class _ChildEditScreenState extends State<ChildEditScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name, _notes;
  DateTime? _birth;
  bool _busy = false;
  String _error = '';

  bool get _isNew => widget.id == null;

  @override
  void initState() {
    super.initState();
    final d = widget.data ?? const {};
    _name = TextEditingController(text: (d['name'] as String?) ?? '');
    _notes = TextEditingController(text: (d['medicalNotes'] as String?) ?? '');
    _birth = parseYmd(d['birthDate'] as String?);
  }

  @override
  void dispose() {
    _name.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickBirth() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _birth ?? DateTime(now.year - 8, 1, 1),
      firstDate: DateTime(now.year - 20),
      lastDate: now,
      initialDatePickerMode: DatePickerMode.year,
      builder: (_, child) => Theme(data: appThemeData(), child: child!),
    );
    if (picked != null) setState(() => _birth = picked);
  }

  Future<void> _save() async {
    setState(() => _error = '');
    if (!_formKey.currentState!.validate()) return;
    if (_birth == null) {
      setState(() => _error = tr('בחר תאריך לידה', 'Choose the date of birth'));
      return;
    }
    setState(() => _busy = true);
    final notes = _notes.text.trim();
    final data = <String, dynamic>{
      'parentUserId': currentUid,
      'name': _name.text.trim(),
      'birthDate': ymd(_birth!),
      'medicalNotes': notes,
      'updatedAt': FieldValue.serverTimestamp(),
    };
    try {
      if (_isNew) {
        await schoolDb.collection('children').add({...data, 'createdAt': FieldValue.serverTimestamp()}).timeout(const Duration(seconds: 15));
      } else {
        await schoolDb.collection('children').doc(widget.id).update(data).timeout(const Duration(seconds: 15));
        // The school and the coach read the notes from each sign-up.
        if (notes != ((widget.data?['medicalNotes'] as String?) ?? '').trim()) {
          final regs = await schoolDb.collection('school_registrations')
              .where('parentUserId', isEqualTo: currentUid).where('childId', isEqualTo: widget.id).get();
          for (final r in regs.docs.where((r) => _regActive(r.data()))) {
            await r.reference.collection('private').doc('medical').set({'notes': notes}).catchError((_) {});
          }
        }
      }
      if (!mounted) return;
      schoolSaved(context);
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppError(context, e);
    }
  }

  Future<void> _delete() async {
    setState(() => _busy = true);
    try {
      final regs = await schoolDb.collection('school_registrations')
          .where('parentUserId', isEqualTo: currentUid).where('childId', isEqualTo: widget.id).get();
      if (!mounted) return;
      setState(() => _busy = false);
      if (regs.docs.any((r) => _regActive(r.data()))) {
        showDialog(context: context, builder: (ctx) => AlertDialog(
          backgroundColor: cardColor,
          title: Text(tr('הילד רשום לקבוצה', 'Signed up to a group'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
          content: Text(tr('בטל קודם את ההרשמה שלו, ואז אפשר למחוק.', 'Cancel their sign-up first, then you can delete.'),
            style: TextStyle(color: textSecondary)),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('הבנתי', 'OK')))],
        ));
        return;
      }
      if (!await schoolConfirm(context, tr('למחוק את הילד?', 'Remove this child?'),
          tr('${_name.text.trim()} יימחק מהרשימה שלך.', '${_name.text.trim()} will be removed from your list.'), tr('מחק', 'Delete'))) {
        return;
      }
      setState(() => _busy = true);
      await schoolDb.collection('children').doc(widget.id).delete().timeout(const Duration(seconds: 15));
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      appBar: schoolAppBar(_isNew ? tr('הוספת ילד', 'Add a child') : tr('פרטי הילד', "Child's details"), 'child_edit_screen'),
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: Form(
        key: _formKey,
        child: ListView(padding: const EdgeInsets.all(spaceMd), children: [
          appTextField(
            controller: _name,
            label: tr('שם הילד', "Child's name"),
            icon: Icons.child_care_rounded,
            identifier: 'child_name',
            validator: (v) => (v ?? '').trim().isEmpty ? tr('כתוב שם', 'Enter a name') : null,
          ),
          const SizedBox(height: spaceSm),
          Semantics(identifier: 'child_birth', button: true, container: true, child: InkWell(
            borderRadius: BorderRadius.circular(radiusMd),
            onTap: _pickBirth,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: spaceSm, vertical: 16),
              decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusMd), border: Border.all(color: borderColor)),
              child: Row(children: [
                Icon(Icons.cake_outlined, size: 20, color: textSecondary),
                const SizedBox(width: spaceSm),
                Expanded(child: Text(_birth == null ? tr('תאריך לידה', 'Date of birth') : schoolDmy(_birth!),
                  style: TextStyle(color: _birth == null ? textSecondary : textPrimary, fontSize: 14, fontWeight: FontWeight.w600))),
                if (_birth != null) Text(tr('שנתון ${_birth!.year}', 'Born ${_birth!.year}'),
                  style: TextStyle(color: accentGreen, fontSize: 13, fontWeight: FontWeight.w800)),
              ]),
            ),
          )),
          const SizedBox(height: spaceLg),
          choiceLabel(tr('משהו שהמאמן צריך לדעת? (לא חובה)', 'Anything the coach should know? (optional)')),
          schoolMultiline(_notes, tr('למשל: אסתמה, אלרגיה, תרופות', 'e.g. asthma, allergies, medication'), 'child_medical'),
          const SizedBox(height: 4),
          Row(children: [
            Icon(Icons.lock_outline, size: 14, color: textSecondary),
            const SizedBox(width: 4),
            Expanded(child: Text(tr('רק מנהל בית הספר והמאמן של הקבוצה יראו את זה.', 'Only the school admin and the group\'s coach will see this.'),
              style: TextStyle(color: textSecondary, fontSize: 12))),
          ]),
          if (_error.isNotEmpty) ...[
            const SizedBox(height: spaceSm),
            Text(_error, style: TextStyle(color: colorError, fontWeight: FontWeight.w700)),
          ],
          const SizedBox(height: spaceLg),
          appPrimaryButton(
            label: _busy ? tr('שומר...', 'Saving...') : tr('שמור', 'Save'),
            icon: _busy ? null : Icons.check_rounded,
            onPressed: _busy ? null : _save,
            identifier: 'child_save',
          ),
          if (!_isNew) ...[
            const SizedBox(height: spaceSm),
            Semantics(identifier: 'child_delete', button: true, container: true, child: TextButton.icon(
              onPressed: _busy ? null : _delete,
              icon: Icon(Icons.delete_outline, color: colorError),
              label: Text(tr('מחק', 'Delete'), style: TextStyle(color: colorError, fontWeight: FontWeight.w800)),
            )),
          ],
          const SizedBox(height: spaceXl),
        ]),
      ))),
    );
  }
}

// ---------------- a venue's school ----------------

/// The venue's school for parents: pick a child, see the coaches and the
/// groups that fit the child's birth year.
class SchoolVenueScreen extends StatefulWidget {
  final String venueId;
  const SchoolVenueScreen({super.key, required this.venueId});
  @override State<SchoolVenueScreen> createState() => _SchoolVenueScreenState();
}

class _SchoolVenueScreenState extends State<SchoolVenueScreen> {
  String? _childId;

  Future<void> _addChild() async {
    if (!await requireAccount(context) || !mounted) return;
    navigateTo(context, const ChildEditScreen());
  }

  void _showCoach(Map<String, dynamic> c, List<String> groups) {
    showModalBottomSheet(
      context: context,
      backgroundColor: cardColor,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(child: Padding(
        padding: const EdgeInsets.all(spaceLg),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          coachAvatar(c['photoUrl'] as String?, (c['name'] as String?) ?? '', size: 110),
          const SizedBox(height: spaceSm),
          Text((c['name'] as String?) ?? '', style: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900)),
          if (groups.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(groups.join(' · '), textAlign: TextAlign.center, style: TextStyle(color: accentGreen, fontSize: 13, fontWeight: FontWeight.w700)),
          ],
          if (((c['bio'] as String?) ?? '').isNotEmpty) ...[
            const SizedBox(height: spaceMd),
            Flexible(child: SingleChildScrollView(child: Text(c['bio'] as String,
              style: TextStyle(color: textPrimary, fontSize: 14, height: 1.5)))),
          ],
          const SizedBox(height: spaceMd),
        ]),
      )),
    );
  }

  @override
  Widget build(BuildContext context) {
    final venue = venueById(widget.venueId);
    final venueName = isHebrew ? (venue?['name'] as String? ?? '') : (venue?['nameEn'] as String? ?? venue?['name'] as String? ?? '');
    final member = !isGuestUser;
    return Scaffold(
      backgroundColor: bgColor,
      appBar: PlayerAppBar(title: venueName.isEmpty ? tr('בית ספר', 'SCHOOL') : venueName),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: member ? _myChildren() : const Stream.empty(),
        builder: (context, kidsSnap) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: member ? _myRegistrations() : const Stream.empty(),
          builder: (context, regSnap) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: venueCoaches(widget.venueId),
            builder: (context, coachSnap) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: schoolDb.collection('school_groups').where('venueId', isEqualTo: widget.venueId).snapshots(),
              builder: (context, groupSnap) {
                if (groupSnap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
                if (!groupSnap.hasData) return appLoading();
                final kids = (kidsSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]).toList()
                  ..sort((a, b) => ((a.data()['birthDate'] as String?) ?? '').compareTo((b.data()['birthDate'] as String?) ?? ''));
                if (_childId != null && !kids.any((k) => k.id == _childId)) _childId = null;
                if (_childId == null && kids.length == 1) _childId = kids.first.id;
                final child = _childId == null ? null : kids.firstWhere((k) => k.id == _childId).data();
                final childYear = birthYearOf(child?['birthDate'] as String?);
                final coaches = {
                  for (final d in coachSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[])
                    if (d.data()['active'] != false) d.id: d.data(),
                };
                final groups = groupSnap.data!.docs.where((g) => g.data()['active'] != false).toList()
                  ..sort((a, b) => ((b.data()['birthYearFrom'] as int?) ?? 0).compareTo((a.data()['birthYearFrom'] as int?) ?? 0));
                final shown = childYear == null ? groups
                    : groups.where((g) => birthYearFits(childYear, g.data()['birthYearFrom'] as int?, g.data()['birthYearTo'] as int?)).toList();
                final groupsOfCoach = <String, List<String>>{};
                for (final g in groups) {
                  groupsOfCoach.putIfAbsent((g.data()['coachId'] as String?) ?? '', () => []).add(groupTitle(g.data()));
                }
                final regs = regSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[];
                String? regStatus(String groupId) {
                  if (_childId == null) return null;
                  for (final r in regs) {
                    if (r.data()['groupId'] == groupId && r.data()['childId'] == _childId && _regActive(r.data())) {
                      return r.data()['status'] as String?;
                    }
                  }
                  return null;
                }

                return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 900), child: ListView(
                  padding: const EdgeInsets.all(spaceMd),
                  children: [
                    // Who is it for?
                    choiceLabel(tr('בשביל מי?', 'Who is it for?')),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final k in kids)
                        Semantics(identifier: 'school_child_${k.id}', button: true, selected: k.id == _childId, container: true,
                          child: ChoiceChip(
                            selected: k.id == _childId,
                            onSelected: (_) => setState(() => _childId = k.id == _childId ? null : k.id),
                            avatar: Icon(Icons.child_care_rounded, size: 16, color: k.id == _childId ? onAccent : accentGreen),
                            label: Text('${k.data()['name'] ?? ''}  ${birthYearOf(k.data()['birthDate'] as String?) ?? ''}'),
                            showCheckmark: false,
                            selectedColor: accentGreen,
                            backgroundColor: cardColor,
                            labelStyle: TextStyle(color: k.id == _childId ? onAccent : textPrimary, fontWeight: FontWeight.w800),
                            side: BorderSide(color: k.id == _childId ? accentGreen : borderColor),
                          )),
                      Semantics(identifier: 'school_child_add', button: true, container: true, child: ActionChip(
                        onPressed: _addChild,
                        avatar: Icon(Icons.add_rounded, size: 18, color: accentGreen),
                        label: Text(tr('הוסף ילד', 'Add a child')),
                        backgroundColor: cardColor,
                        labelStyle: TextStyle(color: accentGreen, fontWeight: FontWeight.w800),
                        side: BorderSide(color: accentGreen.withValues(alpha: 0.6)),
                      )),
                    ]),
                    if (kids.isEmpty) ...[
                      const SizedBox(height: 6),
                      Text(tr('הוסף את הילד עם תאריך הלידה, ונראה לך רק את הקבוצות שמתאימות לו.',
                          "Add your child with their date of birth and we'll show only the groups that fit."),
                        style: TextStyle(color: textSecondary, fontSize: 12)),
                    ],
                    if (coaches.isNotEmpty) ...[
                      const SizedBox(height: spaceLg),
                      choiceLabel(tr('המאמנים', 'The coaches')),
                      SizedBox(height: 112, child: ListView(scrollDirection: Axis.horizontal, children: [
                        for (final e in coaches.entries)
                          Semantics(identifier: 'school_coach_card_${e.key}', button: true, container: true, child: InkWell(
                            borderRadius: BorderRadius.circular(radiusLg),
                            onTap: () => _showCoach(e.value, groupsOfCoach[e.key] ?? const []),
                            child: SizedBox(width: 92, child: Column(children: [
                              coachAvatar(e.value['photoUrl'] as String?, (e.value['name'] as String?) ?? '', size: 68),
                              const SizedBox(height: 6),
                              Text((e.value['name'] as String?) ?? '', maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: textPrimary, fontSize: 12, fontWeight: FontWeight.w800)),
                            ])),
                          )),
                      ])),
                    ],
                    const SizedBox(height: spaceLg),
                    choiceLabel(child == null ? tr('הקבוצות', 'Groups')
                        : tr('קבוצות ל${child['name'] ?? ''} (${childYearLabel(child)})', 'Groups for ${child['name'] ?? ''} (${childYearLabel(child)})')),
                    if (shown.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: spaceLg),
                        child: appEmptyState(
                          icon: Icons.groups_outlined,
                          title: child == null ? tr('אין כרגע קבוצות', 'No groups right now')
                              : tr('אין כרגע קבוצה לשנתון $childYear', 'No group for kids born $childYear yet'),
                          subtitle: tr('אפשר לפנות לבית הספר בטלפון.', 'You can call the school.'),
                        ),
                      )
                    else
                      AdaptiveGrid(children: [
                        for (final g in shown)
                          _ParentGroupCard(
                            id: g.id,
                            data: g.data(),
                            coach: coaches[g.data()['coachId']],
                            myStatus: regStatus(g.id),
                            onTap: () => navigateTo(context, SchoolGroupScreen(venueId: widget.venueId, groupId: g.id, childId: _childId)),
                          ),
                      ]),
                    const SizedBox(height: spaceXl),
                  ],
                )));
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// "3 places left" / "Full: waitlist".
(String, Color) placesLabel(Map<String, dynamic> g) {
  final cap = (g['capacity'] as num?)?.toInt() ?? 0;
  final left = cap - ((g['seatCount'] as num?)?.toInt() ?? 0);
  if (left <= 0) return (tr('מלאה · רשימת המתנה', 'Full · waitlist'), colorWarning);
  if (left <= 3) return (tr(left == 1 ? 'נשאר מקום אחד' : 'נשארו $left מקומות', left == 1 ? '1 place left' : '$left places left'), accentAmber);
  return (tr('יש מקום', 'Places available'), accentGreen);
}

class _ParentGroupCard extends StatelessWidget {
  final String id;
  final Map<String, dynamic> data;
  final Map<String, dynamic>? coach;
  final String? myStatus;
  final VoidCallback onTap;
  const _ParentGroupCard({required this.id, required this.data, required this.coach, required this.myStatus, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final years = birthYearsLabel(data['birthYearFrom'] as int?, data['birthYearTo'] as int?);
    final places = placesLabel(data);
    final court = courtName(data['stadiumId'] as String?);
    return Semantics(
      identifier: 'school_parent_group_$id',
      button: true,
      container: true,
      child: Material(
        color: cardColor,
        borderRadius: BorderRadius.circular(radiusXl),
        child: InkWell(
          borderRadius: BorderRadius.circular(radiusXl),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(spaceMd),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(radiusXl), border: Border.all(color: borderColor)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(groupTitle(data), maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w900))),
                if (myStatus != null) schoolTag(regStatusLabel(myStatus!).$1, regStatusLabel(myStatus!).$2)
                else schoolTag(places.$1, places.$2),
              ]),
              const SizedBox(height: 6),
              if (((data['name'] as String?) ?? '').trim().isNotEmpty && years.isNotEmpty)
                Text(tr('שנתון $years', 'Born $years'), style: TextStyle(color: textSecondary, fontSize: 13)),
              Text(groupWhenLabel(data), style: TextStyle(color: textSecondary, fontSize: 13)),
              if (court.isNotEmpty) Text(court, style: TextStyle(color: textSecondary, fontSize: 13)),
              if (coach != null) ...[
                const SizedBox(height: spaceXs),
                Row(children: [
                  coachAvatar(coach!['photoUrl'] as String?, (coach!['name'] as String?) ?? '', size: 28),
                  const SizedBox(width: 8),
                  Expanded(child: Text(tr('מאמן: ${coach!['name'] ?? ''}', 'Coach: ${coach!['name'] ?? ''}'),
                    style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w700))),
                ]),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

// ---------------- one group: sign up ----------------

class SchoolGroupScreen extends StatefulWidget {
  final String venueId;
  final String groupId;
  final String? childId;
  const SchoolGroupScreen({super.key, required this.venueId, required this.groupId, this.childId});
  @override State<SchoolGroupScreen> createState() => _SchoolGroupScreenState();
}

class _SchoolGroupScreenState extends State<SchoolGroupScreen> {
  String? _childId;
  String? _planId;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _childId = widget.childId;
  }

  Future<void> _register(Map<String, dynamic> group, Map<String, dynamic> child, Map<String, dynamic> plan, bool full) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: cardColor,
      title: Text(full ? tr('להיכנס לרשימת המתנה?', 'Join the waitlist?') : tr('לאשר הרשמה?', 'Confirm sign-up?'),
        style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
      content: Text(
        '${child['name'] ?? ''} → ${groupTitle(group)}\n${planName(plan)}: ${planPriceLabel(plan)}\n\n'
        '${full ? tr('הקבוצה מלאה. נודיע לך כשמתפנה מקום.', "The group is full. We'll let you know when a place opens.")
               : tr('המקום נשמר לך. בית הספר יאשר את ההרשמה ויגיד איך משלמים.', 'The place is held for you. The school will approve and tell you how to pay.')}',
        style: TextStyle(color: textSecondary, height: 1.5)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ביטול', 'Cancel'))),
        TextButton(onPressed: () => Navigator.pop(ctx, true),
          child: Text(full ? tr('הכנס לרשימה', 'Join the list') : tr('הירשם', 'Sign up'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900))),
      ],
    ));
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final status = await registerChild(
        venueId: widget.venueId, groupId: widget.groupId,
        childId: _childId!, child: child, planId: _planId!, plan: plan,
      );
      if (!mounted) return;
      setState(() => _busy = false);
      await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
        backgroundColor: cardColor,
        title: Text(status == kRegWaitlisted ? tr('נכנסת לרשימת המתנה', "You're on the waitlist") : tr('נרשמת!', 'Signed up!'),
          style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
        content: Text(status == kRegWaitlisted
            ? tr('הקבוצה התמלאה. כשיתפנה מקום נודיע לך.', "The group filled up. We'll let you know when a place opens.")
            : tr('המקום של ${child['name'] ?? ''} שמור. בית הספר יאשר בקרוב. אפשר לראות הכול ב"הרישומים שלי".',
                 "${child['name'] ?? ''}'s place is held. The school will approve soon. See everything under \"My registrations\"."),
          style: TextStyle(color: textSecondary, height: 1.5)),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('מעולה', 'Great')))],
      ));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final member = !isGuestUser;
    return Scaffold(
      backgroundColor: bgColor,
      appBar: schoolAppBar(tr('הרשמה לקבוצה', 'Sign up'), 'school_group_signup_screen'),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: schoolDb.collection('school_groups').doc(widget.groupId).snapshots(),
        builder: (context, gSnap) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: schoolDb.collection('school_plans').where('venueId', isEqualTo: widget.venueId).snapshots(),
          builder: (context, pSnap) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: member ? _myChildren() : const Stream.empty(),
            builder: (context, kSnap) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: member ? _myRegistrations() : const Stream.empty(),
              builder: (context, rSnap) {
                if (gSnap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
                if (!gSnap.hasData) return appLoading();
                final g = gSnap.data!.data();
                if (g == null || g['active'] == false) {
                  return appEmptyState(icon: Icons.groups_outlined, title: tr('הקבוצה לא פתוחה להרשמה', 'This group is not open for sign-up'));
                }
                final cap = (g['capacity'] as num?)?.toInt() ?? 0;
                final full = ((g['seatCount'] as num?)?.toInt() ?? 0) >= cap;
                final places = placesLabel(g);
                final plans = (pSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[])
                    .where((p) => p.data()['active'] != false).toList()
                  ..sort((a, b) => ((a.data()['price'] as num?) ?? 0).compareTo((b.data()['price'] as num?) ?? 0));
                if (_planId != null && !plans.any((p) => p.id == _planId)) _planId = null;
                if (_planId == null && plans.length == 1) _planId = plans.first.id;
                final kids = kSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[];
                bool fits(Map<String, dynamic> k) =>
                    birthYearFits(birthYearOf(k['birthDate'] as String?), g['birthYearFrom'] as int?, g['birthYearTo'] as int?);
                final regs = rSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[];
                String? statusOf(String childId) {
                  for (final r in regs) {
                    if (r.data()['groupId'] == widget.groupId && r.data()['childId'] == childId && _regActive(r.data())) {
                      return r.data()['status'] as String?;
                    }
                  }
                  return null;
                }
                final fitting = kids.where((k) => fits(k.data()) && statusOf(k.id) == null).toList();
                if (_childId != null && !fitting.any((k) => k.id == _childId)) _childId = null;
                if (_childId == null && fitting.length == 1) _childId = fitting.first.id;
                final sessions = upcomingSessions(
                  days: ((g['days'] as List?) ?? const []).cast<int>(),
                  from: DateTime.now(),
                  count: 3,
                  seasonStart: parseYmd(g['seasonStart'] as String?),
                  seasonEnd: parseYmd(g['seasonEnd'] as String?),
                );
                final season = seasonLabel(g);
                final court = courtName(g['stadiumId'] as String?);
                final coachId = (g['coachId'] as String?) ?? '';

                Widget info(IconData icon, String text) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(children: [
                    Icon(icon, size: 18, color: accentGreen),
                    const SizedBox(width: 8),
                    Expanded(child: Text(text, style: TextStyle(color: textPrimary, fontSize: 14))),
                  ]),
                );

                return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 600), child: ListView(
                  padding: const EdgeInsets.all(spaceMd),
                  children: [
                    Row(children: [
                      Expanded(child: Text(groupTitle(g), style: TextStyle(color: textPrimary, fontSize: 22, fontWeight: FontWeight.w900))),
                      schoolTag(places.$1, places.$2),
                    ]),
                    const SizedBox(height: spaceSm),
                    info(Icons.cake_outlined, tr('שנתון ${birthYearsLabel(g['birthYearFrom'] as int?, g['birthYearTo'] as int?)}',
                        'Born ${birthYearsLabel(g['birthYearFrom'] as int?, g['birthYearTo'] as int?)}')),
                    info(Icons.schedule_rounded, groupWhenLabel(g)),
                    if (court.isNotEmpty) info(Icons.stadium_outlined, court),
                    if (season.isNotEmpty) info(Icons.date_range_rounded, tr('עונה: $season', 'Season: $season')),
                    if (sessions.isNotEmpty)
                      info(Icons.event_rounded, tr('האימונים הבאים: ', 'Next sessions: ') + sessions.map((d) => '${dayShort(d.weekday)} ${d.day}/${d.month}').join(' · ')),
                    if (coachId.isNotEmpty)
                      StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                        stream: schoolDb.collection('school_coaches').doc(coachId).snapshots(),
                        builder: (context, cs) {
                          final c = cs.data?.data();
                          if (c == null || c['active'] == false) return const SizedBox.shrink();
                          return Container(
                            margin: const EdgeInsets.only(top: spaceSm),
                            padding: const EdgeInsets.all(spaceSm),
                            decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusLg), border: Border.all(color: borderColor)),
                            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              coachAvatar(c['photoUrl'] as String?, (c['name'] as String?) ?? '', size: 56),
                              const SizedBox(width: spaceSm),
                              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(tr('המאמן', 'Coach'), style: TextStyle(color: textSecondary, fontSize: 12)),
                                Text((c['name'] as String?) ?? '', style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w900)),
                                if (((c['bio'] as String?) ?? '').isNotEmpty)
                                  Text(c['bio'] as String, style: TextStyle(color: textSecondary, fontSize: 13, height: 1.4)),
                              ])),
                            ]),
                          );
                        },
                      ),
                    const SizedBox(height: spaceLg),

                    if (!member) ...[
                      appPrimaryButton(
                        label: tr('התחבר כדי להירשם', 'Sign in to sign up'),
                        icon: Icons.login_rounded,
                        identifier: 'school_signup_login',
                        onPressed: () => requireAccount(context),
                      ),
                    ] else if (plans.isEmpty) ...[
                      adminHint(tr('ההרשמה לקבוצה הזו עוד לא נפתחה. נסה שוב בקרוב או התקשר לבית הספר.',
                          "Sign-up for this group isn't open yet. Try again soon or call the school.")),
                    ] else ...[
                      choiceLabel(tr('מי נרשם?', 'Who is signing up?')),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        for (final k in kids)
                          Builder(builder: (_) {
                            final st = statusOf(k.id);
                            final ok = fits(k.data()) && st == null;
                            final sel = k.id == _childId;
                            return Semantics(identifier: 'school_signup_child_${k.id}', button: true, selected: sel, container: true,
                              child: ChoiceChip(
                                selected: sel,
                                onSelected: ok ? (_) => setState(() => _childId = k.id) : null,
                                label: Text(st != null ? '${k.data()['name'] ?? ''} · ${regStatusLabel(st).$1}'
                                    : ok ? '${k.data()['name'] ?? ''}' : '${k.data()['name'] ?? ''} · ${tr('לא בשנתון', 'other age')}'),
                                showCheckmark: false,
                                selectedColor: accentGreen,
                                backgroundColor: cardColor,
                                disabledColor: bgSecondary,
                                labelStyle: TextStyle(color: sel ? onAccent : ok ? textPrimary : textTertiary, fontWeight: FontWeight.w800),
                                side: BorderSide(color: sel ? accentGreen : borderColor),
                              ));
                          }),
                        Semantics(identifier: 'school_signup_child_add', button: true, container: true, child: ActionChip(
                          onPressed: () => navigateTo(context, const ChildEditScreen()),
                          avatar: Icon(Icons.add_rounded, size: 18, color: accentGreen),
                          label: Text(tr('הוסף ילד', 'Add a child')),
                          backgroundColor: cardColor,
                          labelStyle: TextStyle(color: accentGreen, fontWeight: FontWeight.w800),
                          side: BorderSide(color: accentGreen.withValues(alpha: 0.6)),
                        )),
                      ]),
                      const SizedBox(height: spaceLg),
                      choiceLabel(tr('איזה מנוי?', 'Which plan?')),
                      for (final p in plans)
                        Padding(
                          padding: const EdgeInsets.only(bottom: spaceXs),
                          child: Semantics(identifier: 'school_signup_plan_${p.id}', button: true, selected: p.id == _planId, container: true,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(radiusMd),
                              onTap: () => setState(() => _planId = p.id),
                              child: Container(
                                padding: const EdgeInsets.all(spaceSm),
                                decoration: BoxDecoration(
                                  color: p.id == _planId ? accentGreen.withValues(alpha: 0.12) : cardColor,
                                  borderRadius: BorderRadius.circular(radiusMd),
                                  border: Border.all(color: p.id == _planId ? accentGreen : borderColor, width: p.id == _planId ? 2 : 1),
                                ),
                                child: Row(children: [
                                  Icon(p.id == _planId ? Icons.radio_button_checked : Icons.radio_button_off,
                                    color: p.id == _planId ? accentGreen : textSecondary),
                                  const SizedBox(width: spaceSm),
                                  Expanded(child: Text(planName(p.data()), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800))),
                                  Text(planPriceLabel(p.data()), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900)),
                                ]),
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(height: spaceLg),
                      appPrimaryButton(
                        label: _busy ? tr('רושם...', 'Signing up...')
                            : full ? tr('הכנס לרשימת המתנה', 'Join the waitlist') : tr('הירשם', 'Sign up'),
                        icon: _busy ? null : full ? Icons.hourglass_top_rounded : Icons.how_to_reg_rounded,
                        identifier: 'school_signup_submit',
                        onPressed: _busy || _childId == null || _planId == null ? null : () {
                          final child = kids.firstWhere((k) => k.id == _childId).data();
                          final plan = plans.firstWhere((p) => p.id == _planId).data();
                          _register(g, child, plan, full);
                        },
                      ),
                      if (_childId == null && kids.isNotEmpty && fitting.isEmpty) ...[
                        const SizedBox(height: spaceXs),
                        Text(tr('אין ילד שמתאים לשנתון של הקבוצה, או שכולם כבר רשומים אליה.',
                            'No child fits this group, or they are all signed up already.'),
                          style: TextStyle(color: textSecondary, fontSize: 12)),
                      ],
                    ],
                    const SizedBox(height: spaceXl),
                  ],
                )));
              },
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------- my kids and sign-ups ----------------

class MySchoolScreen extends StatelessWidget {
  const MySchoolScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      appBar: PlayerAppBar(title: tr('הילדים והרישומים שלי', 'MY KIDS & SIGN-UPS')),
      floatingActionButton: Semantics(identifier: 'my_school_add_child', button: true, container: true,
        child: FloatingActionButton.extended(
          backgroundColor: accentGreen,
          foregroundColor: onAccent,
          onPressed: () => navigateTo(context, const ChildEditScreen()),
          icon: const Icon(Icons.add_rounded),
          label: Text(tr('הוסף ילד', 'Add a child'), style: const TextStyle(fontWeight: FontWeight.w900)),
        )),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _myChildren(),
        builder: (context, kSnap) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _myRegistrations(),
          builder: (context, rSnap) {
            if (kSnap.hasError || rSnap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
            if (!kSnap.hasData || !rSnap.hasData) return appLoading();
            final kids = kSnap.data!.docs.toList()
              ..sort((a, b) => ((a.data()['birthDate'] as String?) ?? '').compareTo((b.data()['birthDate'] as String?) ?? ''));
            final regs = rSnap.data!.docs.toList()
              ..sort((a, b) {
                final act = (_regActive(b.data()) ? 1 : 0) - (_regActive(a.data()) ? 1 : 0);
                if (act != 0) return act;
                final ta = a.data()['createdAt'], tb = b.data()['createdAt'];
                return (tb is Timestamp ? tb.millisecondsSinceEpoch : 0).compareTo(ta is Timestamp ? ta.millisecondsSinceEpoch : 0);
              });
            if (kids.isEmpty) {
              return appEmptyState(
                icon: Icons.child_care_rounded,
                title: tr('עוד לא הוספת ילדים', 'No children yet'),
                subtitle: tr('הוסף ילד עם תאריך הלידה, ואז בחר לו קבוצה בבית הספר.', 'Add a child with their date of birth, then pick a group at a school.'),
              );
            }
            return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 700), child: ListView(
              padding: const EdgeInsets.fromLTRB(spaceMd, spaceMd, spaceMd, 96),
              children: [
                for (final k in kids) ...[
                  _ChildHeader(id: k.id, data: k.data()),
                  const SizedBox(height: spaceXs),
                  ...[
                    for (final r in regs.where((r) => r.data()['childId'] == k.id))
                      Padding(padding: const EdgeInsets.only(bottom: spaceXs), child: _MyRegistrationCard(id: r.id, data: r.data())),
                  ],
                  if (!regs.any((r) => r.data()['childId'] == k.id && _regActive(r.data())))
                    Text(tr('עוד לא רשום לקבוצה. בחר בית ספר בלשונית "בית ספר".', 'Not in a group yet. Pick a school in the "School" tab.'),
                      style: TextStyle(color: textSecondary, fontSize: 13)),
                  const SizedBox(height: spaceLg),
                ],
              ],
            )));
          },
        ),
      ),
    );
  }
}

class _ChildHeader extends StatelessWidget {
  final String id;
  final Map<String, dynamic> data;
  const _ChildHeader({required this.id, required this.data});

  @override
  Widget build(BuildContext context) => Row(children: [
    Icon(Icons.child_care_rounded, color: accentGreen),
    const SizedBox(width: spaceXs),
    Expanded(child: Text('${data['name'] ?? ''}  ·  ${childYearLabel(data)}',
      style: TextStyle(color: textPrimary, fontSize: 17, fontWeight: FontWeight.w900))),
    Semantics(identifier: 'my_child_edit_$id', button: true, container: true, child: TextButton.icon(
      onPressed: () => navigateTo(context, ChildEditScreen(id: id, data: data)),
      icon: Icon(Icons.edit_outlined, size: 16, color: textSecondary),
      label: Text(tr('עריכה', 'Edit'), style: TextStyle(color: textSecondary)),
    )),
  ]);
}

class _MyRegistrationCard extends StatefulWidget {
  final String id;
  final Map<String, dynamic> data;
  const _MyRegistrationCard({required this.id, required this.data});
  @override State<_MyRegistrationCard> createState() => _MyRegistrationCardState();
}

class _MyRegistrationCardState extends State<_MyRegistrationCard> {
  bool _busy = false;

  Future<void> _cancel(String title) async {
    final waiting = widget.data['status'] == kRegWaitlisted;
    if (!await schoolConfirm(context,
        waiting ? tr('לצאת מרשימת ההמתנה?', 'Leave the waitlist?') : tr('לבטל את ההרשמה?', 'Cancel the sign-up?'),
        waiting ? tr('${widget.data['childName'] ?? ''} ייצא מרשימת ההמתנה של $title.', '${widget.data['childName'] ?? ''} leaves the $title waitlist.')
            : tr('המקום של ${widget.data['childName'] ?? ''} ב$title יתפנה לילד אחר. אם כבר שילמת, דבר עם בית הספר.',
                 "${widget.data['childName'] ?? ''}'s place in $title goes to another child. If you already paid, talk to the school."),
        waiting ? tr('צא מהרשימה', 'Leave') : tr('בטל הרשמה', 'Cancel sign-up'))) {
      return;
    }
    setState(() => _busy = true);
    try {
      await cancelRegistration(widget.id);
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.data;
    final status = r['status'] as String? ?? '';
    final active = _regActive(r);
    final st = regStatusLabel(status);
    final pay = paymentStateLabel(r);
    final venue = venueById(r['venueId'] as String? ?? '');
    final venueName = isHebrew ? (venue?['name'] as String? ?? '') : (venue?['nameEn'] as String? ?? venue?['name'] as String? ?? '');
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: schoolDb.collection('school_groups').doc(r['groupId'] as String? ?? '_').snapshots(),
      builder: (context, gSnap) {
        final g = gSnap.data?.data();
        final title = g == null ? tr('קבוצה', 'Group') : groupTitle(g);
        final sessions = g == null || (status != kRegApproved && status != kRegPending) ? const <DateTime>[] : upcomingSessions(
          days: ((g['days'] as List?) ?? const []).cast<int>(),
          from: DateTime.now(),
          count: 3,
          seasonStart: parseYmd(g['seasonStart'] as String?),
          seasonEnd: parseYmd(g['seasonEnd'] as String?),
        );
        return Semantics(
          identifier: 'my_registration_${widget.id}',
          container: true,
          child: Opacity(
            opacity: active ? 1 : 0.6,
            child: Container(
              padding: const EdgeInsets.all(spaceMd),
              decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusXl), border: Border.all(color: borderColor)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(title, style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w900))),
                  schoolTag(st.$1, st.$2),
                ]),
                if (venueName.isNotEmpty) Text(venueName, style: TextStyle(color: textSecondary, fontSize: 13)),
                if (g != null) Text(groupWhenLabel(g), style: TextStyle(color: textSecondary, fontSize: 13)),
                const SizedBox(height: spaceXs),
                Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text('${r['planName'] ?? ''} · ₪${(r['price'] as num?)?.round() ?? 0}',
                    style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w700)),
                  if (active && status != kRegWaitlisted) schoolTag(pay.$1, pay.$2),
                  if (r['planType'] == kPlanPunch && status != kRegWaitlisted)
                    schoolTag(tr('נשארו ${(r['sessionsLeft'] as num?)?.toInt() ?? 0} אימונים', '${(r['sessionsLeft'] as num?)?.toInt() ?? 0} sessions left'), colorInfo),
                ]),
                if (active && status != kRegWaitlisted && owesMoney(r, DateTime.now())) ...[
                  const SizedBox(height: 6),
                  Builder(builder: (_) {
                    final court = g == null ? null : allStadiums.cast<Map<String, dynamic>?>().firstWhere(
                        (c) => c?['id'] == g['stadiumId'], orElse: () => null);
                    final link = court?['payPaybox'] == true ? payboxLinkOf(court) : '';
                    final due = paymentState(r, DateTime.now()).due.round();
                    if (link.isEmpty) {
                      return Text(tr('לתשלום ₪$due: מזומן לבית הספר או לפי מה שבית הספר יגיד.', 'To pay ₪$due: cash to the school or as the school tells you.'),
                        style: TextStyle(color: textSecondary, fontSize: 12));
                    }
                    return Semantics(identifier: 'my_registration_paybox_${widget.id}', button: true, container: true, child: OutlinedButton.icon(
                      onPressed: () => openExternalLink(context, Uri.parse(link.startsWith('http') ? link : 'https://$link')),
                      icon: const Icon(Icons.phone_iphone, color: Color(0xFF00A3E0)),
                      label: Text(tr('לתשלום ₪$due ב-PayBox', 'Pay ₪$due with PayBox'),
                        style: const TextStyle(color: Color(0xFF00A3E0), fontWeight: FontWeight.w800)),
                    ));
                  }),
                ],
                if (sessions.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(tr('האימונים הבאים: ', 'Next: ') + sessions.map((d) => '${dayShort(d.weekday)} ${d.day}/${d.month}').join(' · '),
                    style: TextStyle(color: accentGreen, fontSize: 13, fontWeight: FontWeight.w700)),
                ],
                if (status == kRegPending) ...[
                  const SizedBox(height: 6),
                  Text(tr('המקום שמור. בית הספר יאשר בקרוב.', 'Your place is held. The school will approve soon.'),
                    style: TextStyle(color: textSecondary, fontSize: 12)),
                ],
                if (status == kRegWaitlisted) ...[
                  const SizedBox(height: 6),
                  Text(tr('נודיע לך כשמתפנה מקום.', "We'll let you know when a place opens."),
                    style: TextStyle(color: textSecondary, fontSize: 12)),
                ],
                if (active)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Semantics(identifier: 'my_registration_cancel_${widget.id}', button: true, container: true, child: TextButton(
                      onPressed: _busy ? null : () => _cancel(title),
                      child: Text(_busy ? tr('מבטל...', 'Cancelling...')
                          : status == kRegWaitlisted ? tr('צא מרשימת ההמתנה', 'Leave the waitlist') : tr('ביטול הרשמה', 'Cancel sign-up'),
                        style: TextStyle(color: colorError, fontWeight: FontWeight.w800)),
                    )),
                  ),
              ]),
            ),
          ),
        );
      },
    );
  }
}

/// Account deletion: open sign-ups are cancelled (their seats freed), the
/// medical notes deleted, names and contact details cleared from every
/// sign-up, and the children removed.
Future<void> forgetSchoolData(String uid) async {
  final regs = await schoolDb.collection('school_registrations').where('parentUserId', isEqualTo: uid).get();
  for (final r in regs.docs) {
    try {
      if (_regActive(r.data())) await cancelRegistration(r.id);
      await r.reference.collection('private').doc('medical').delete();
      await r.reference.update({'parentName': '', 'parentPhone': '', 'parentEmail': '', 'childName': '', 'childBirthDate': ''});
    } catch (_) {/* keep going with the rest */}
  }
  for (final c in (await schoolDb.collection('children').where('parentUserId', isEqualTo: uid).get()).docs) {
    await c.reference.delete();
  }
}
