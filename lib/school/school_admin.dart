part of '../main.dart';

// ==================== KIDS SCHOOL: VENUE ADMIN ====================
// Turning the school on/off, coaches and plans. Data model: school_logic.dart.

final _db = FirebaseFirestore.instance;

/// Coach photo: picked, shrunk to 800px and uploaded to
/// school/{venueId}/coaches/. Returns its download URL.
Future<String?> pickSchoolPhoto(String venueId) async {
  final picked = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 90);
  if (picked == null) return null;
  final decoded = img.decodeImage(await picked.readAsBytes());
  if (decoded == null) throw Exception(tr('לא הצלחנו לקרוא את התמונה', "Couldn't read that image"));
  final resized = decoded.width > 800 ? img.copyResize(decoded, width: 800) : decoded;
  final bytes = Uint8List.fromList(img.encodeJpg(resized, quality: 80));
  final ref = FirebaseStorage.instanceFor(bucket: kPhotoBucket)
      .ref('school/$venueId/coaches/${DateTime.now().millisecondsSinceEpoch}.jpg');
  await ref.putData(bytes, SettableMetadata(contentType: 'image/jpeg', cacheControl: 'public, max-age=31536000'))
      .timeout(const Duration(seconds: 60));
  return ref.getDownloadURL();
}

Future<bool> _schoolConfirm(BuildContext context, String title, String body, String yes) async {
  final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
    backgroundColor: cardColor,
    title: Text(title, style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
    content: Text(body, style: TextStyle(color: textSecondary, height: 1.4)),
    actions: [
      TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ביטול', 'Cancel'))),
      TextButton(onPressed: () => Navigator.pop(ctx, true),
        child: Text(yes, style: TextStyle(color: colorError, fontWeight: FontWeight.w900))),
    ],
  ));
  return ok == true;
}

void _schoolSaved(BuildContext context) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('נשמר ✓', 'Saved ✓')), backgroundColor: accentGreen));
}

AppBar _schoolAppBar(String title, String id) => AppBar(
  backgroundColor: bgColor,
  foregroundColor: textPrimary,
  title: Semantics(identifier: id, container: true,
    child: Text(title, style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900))),
);

/// A multi-line text box in the app's style (appTextField is one line).
Widget _schoolMultiline(TextEditingController c, String label, String id) => Semantics(
  identifier: id,
  container: true,
  child: TextFormField(
    controller: c,
    minLines: 3,
    maxLines: 6,
    style: TextStyle(color: textPrimary, fontSize: 14),
    decoration: InputDecoration(
      labelText: label,
      alignLabelWithHint: true,
      labelStyle: TextStyle(color: textSecondary),
      filled: true,
      fillColor: cardColor,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
    ),
  ),
);

Widget _schoolSwitch(String id, bool value, ValueChanged<bool> onChanged, String title, String subtitle) => Semantics(
  identifier: id,
  container: true,
  child: Container(
    decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusMd), border: Border.all(color: borderColor)),
    child: SwitchListTile(
      value: value,
      activeColor: accentGreen,
      onChanged: onChanged,
      title: Text(title, style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
      subtitle: Text(subtitle, style: TextStyle(color: textSecondary, fontSize: 12)),
    ),
  ),
);

/// A tappable row that opens a school page (coaches, plans, groups).
Widget schoolMenuTile(BuildContext context, {
  required String id,
  required IconData icon,
  required String title,
  required String subtitle,
  required VoidCallback onTap,
}) => Semantics(
  identifier: id,
  button: true,
  container: true,
  child: Material(
    color: cardColor,
    borderRadius: BorderRadius.circular(radiusXl),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(radiusXl),
      child: Container(
        padding: const EdgeInsets.all(spaceMd),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(radiusXl), border: Border.all(color: borderColor)),
        child: Row(children: [
          Icon(icon, color: accentGreen, size: 30),
          const SizedBox(width: spaceSm),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w900)),
            const SizedBox(height: 2),
            Text(subtitle, style: TextStyle(color: textSecondary, fontSize: 12)),
          ])),
          Icon(isHebrew ? Icons.chevron_left : Icons.chevron_right, color: textSecondary),
        ]),
      ),
    ),
  ),
);

/// Turns the venue's school on or off (venues/{id}.hasTraining). Off: parents
/// don't see it; coaches, plans and groups stay as they are.
Future<bool> setSchoolOn(BuildContext context, String venueId, bool on) async {
  if (!on && !await _schoolConfirm(context,
      tr('לכבות את בית הספר?', 'Turn the school off?'),
      tr('ההורים לא יראו את בית הספר ולא יוכלו להירשם. המאמנים, המנויים והקבוצות נשמרים, ואפשר להדליק שוב מתי שתרצה.',
         "Parents won't see the school or be able to sign up. Coaches, plans and groups are kept, and you can turn it back on any time."),
      tr('כבה', 'Turn off'))) {
    return false;
  }
  try {
    await _db.collection('venues').doc(venueId).update({'hasTraining': on}).timeout(const Duration(seconds: 15));
    await loadCatalog();
    return true;
  } catch (e) {
    if (context.mounted) showAppError(context, e);
    return false;
  }
}

/// The school tab while the school is off: what it is and a button to start.
class SchoolOffView extends StatefulWidget {
  final Map<String, dynamic> venue;
  final VoidCallback onChanged;
  const SchoolOffView({super.key, required this.venue, required this.onChanged});
  @override State<SchoolOffView> createState() => _SchoolOffViewState();
}

class _SchoolOffViewState extends State<SchoolOffView> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    Widget point(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(bottom: spaceXs),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: accentGreen, size: 20),
        const SizedBox(width: spaceXs),
        Expanded(child: Text(text, style: TextStyle(color: textPrimary, fontSize: 14, height: 1.4))),
      ]),
    );
    return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: ListView(
      padding: const EdgeInsets.all(spaceMd),
      children: [
        const SizedBox(height: spaceMd),
        Icon(Icons.school_rounded, color: accentGreen, size: 64),
        const SizedBox(height: spaceSm),
        Text(tr('בית ספר לכדורגל לילדים', 'Kids football school'), textAlign: TextAlign.center,
          style: TextStyle(color: textPrimary, fontSize: 22, fontWeight: FontWeight.w900)),
        const SizedBox(height: spaceLg),
        point(Icons.person_rounded, tr('מאמנים עם תמונה וכמה מילים עליהם', 'Coaches with a photo and a few words')),
        point(Icons.groups_rounded, tr('קבוצות לפי שנתון לידה, ימים ושעות', 'Groups by birth year, days and times')),
        point(Icons.card_membership_rounded, tr('מנויים: חודשי, עונתי או כרטיסייה', 'Plans: monthly, season or punch card')),
        point(Icons.how_to_reg_rounded, tr('הורים רושמים את הילדים, ואתה מאשר', 'Parents sign their kids up and you approve')),
        point(Icons.fact_check_rounded, tr('נוכחות ותשלומים במקום אחד', 'Attendance and payments in one place')),
        const SizedBox(height: spaceLg),
        appPrimaryButton(
          label: _busy ? tr('מפעיל...', 'Turning on...') : tr('הפעל את בית הספר', 'Turn the school on'),
          icon: _busy ? null : Icons.power_settings_new_rounded,
          identifier: 'school_turn_on',
          onPressed: _busy ? null : () async {
            setState(() => _busy = true);
            final ok = await setSchoolOn(context, widget.venue['id'] as String, true);
            if (!mounted) return;
            setState(() => _busy = false);
            if (ok) widget.onChanged();
          },
        ),
        const SizedBox(height: spaceSm),
        _adminHint(tr('ההורים יראו את בית הספר רק אחרי שתוסיף לפחות קבוצה אחת.',
            'Parents only see the school once you add at least one group.')),
      ],
    )));
  }
}

// ---------------- coaches ----------------

/// The venue's coaches, newest edits live.
class SchoolCoachesScreen extends StatelessWidget {
  final String venueId;
  const SchoolCoachesScreen({super.key, required this.venueId});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      appBar: _schoolAppBar(tr('מאמנים', 'Coaches'), 'school_coaches_screen'),
      floatingActionButton: Semantics(identifier: 'school_coach_add', button: true, container: true,
        child: FloatingActionButton.extended(
          backgroundColor: accentGreen,
          foregroundColor: onAccent,
          onPressed: () => navigateTo(context, SchoolCoachEditScreen(venueId: venueId)),
          icon: const Icon(Icons.person_add_alt_1_rounded),
          label: Text(tr('מאמן חדש', 'New coach'), style: const TextStyle(fontWeight: FontWeight.w900)),
        )),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _db.collection('school_coaches').where('venueId', isEqualTo: venueId).snapshots(),
        builder: (context, snap) {
          if (snap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
          if (!snap.hasData) return appLoading();
          final docs = snap.data!.docs.toList()
            ..sort((a, b) {
              final act = ((b.data()['active'] != false) ? 1 : 0) - ((a.data()['active'] != false) ? 1 : 0);
              return act != 0 ? act : ((a.data()['name'] as String?) ?? '').compareTo((b.data()['name'] as String?) ?? '');
            });
          if (docs.isEmpty) {
            return appEmptyState(
              icon: Icons.sports_rounded,
              title: tr('עוד אין מאמנים', 'No coaches yet'),
              subtitle: tr('הוסף מאמן עם תמונה, טלפון וכמה מילים עליו. ההורים יראו אותו כשהם בוחרים קבוצה.',
                  'Add a coach with a photo, phone and a few words. Parents see them when choosing a group.'),
            );
          }
          return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: kAdminMaxWidth), child: ListView(
            padding: const EdgeInsets.fromLTRB(spaceMd, spaceMd, spaceMd, 96),
            children: [
              AdaptiveGrid(children: [for (final d in docs) _CoachCard(venueId: venueId, id: d.id, data: d.data())]),
            ],
          )));
        },
      ),
    );
  }
}

Widget coachAvatar(String? url, String name, {double size = 52}) {
  final has = (url ?? '').isNotEmpty;
  return ClipOval(child: SizedBox(width: size, height: size, child: has
      ? courtPhoto(url!)
      : Container(
          color: accentGreen.withValues(alpha: 0.15),
          alignment: Alignment.center,
          child: Text(name.trim().isEmpty ? '?' : name.trim().characters.first,
            style: TextStyle(color: accentGreen, fontSize: size * 0.42, fontWeight: FontWeight.w900)),
        )));
}

class _CoachCard extends StatelessWidget {
  final String venueId;
  final String id;
  final Map<String, dynamic> data;
  const _CoachCard({required this.venueId, required this.id, required this.data});

  @override
  Widget build(BuildContext context) {
    final name = (data['name'] as String?) ?? '';
    final phone = (data['phone'] as String?) ?? '';
    final email = (data['email'] as String?) ?? '';
    final active = data['active'] != false;
    return Semantics(
      identifier: 'school_coach_$id',
      button: true,
      container: true,
      child: Material(
        color: cardColor,
        borderRadius: BorderRadius.circular(radiusXl),
        child: InkWell(
          borderRadius: BorderRadius.circular(radiusXl),
          onTap: () => navigateTo(context, SchoolCoachEditScreen(venueId: venueId, id: id, data: data)),
          child: Opacity(
            opacity: active ? 1 : 0.55,
            child: Container(
              padding: const EdgeInsets.all(spaceSm),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(radiusXl), border: Border.all(color: borderColor)),
              child: Row(children: [
                coachAvatar(data['photoUrl'] as String?, name),
                const SizedBox(width: spaceSm),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w900)),
                  if (phone.isNotEmpty)
                    Text(phone, textDirection: TextDirection.ltr, style: TextStyle(color: textSecondary, fontSize: 12)),
                  const SizedBox(height: 4),
                  Wrap(spacing: 6, runSpacing: 4, children: [
                    if (!active) _tag(tr('לא פעיל', 'Inactive'), textSecondary),
                    if (email.isNotEmpty) _tag(tr('נכנס לאפליקציה', 'Has a login'), colorInfo),
                  ]),
                ])),
                Icon(Icons.edit_outlined, color: textSecondary, size: 20),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

Widget _tag(String text, Color color) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
  decoration: BoxDecoration(
    color: color.withValues(alpha: 0.10),
    borderRadius: BorderRadius.circular(20),
    border: Border.all(color: color.withValues(alpha: 0.45)),
  ),
  child: Text(text, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w800)),
);

/// Add or edit a coach. An email lets the coach sign in (later: their groups
/// and attendance); without one the coach is just a name on the groups.
class SchoolCoachEditScreen extends StatefulWidget {
  final String venueId;
  final String? id;
  final Map<String, dynamic>? data;
  const SchoolCoachEditScreen({super.key, required this.venueId, this.id, this.data});
  @override State<SchoolCoachEditScreen> createState() => _SchoolCoachEditScreenState();
}

class _SchoolCoachEditScreenState extends State<SchoolCoachEditScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name, _phone, _email, _bio;
  late bool _active;
  String _photoUrl = '';
  final List<String> _uploaded = [];
  bool _busy = false;
  bool _uploading = false;

  bool get _isNew => widget.id == null;

  @override
  void initState() {
    super.initState();
    final d = widget.data ?? const {};
    _name = TextEditingController(text: (d['name'] as String?) ?? '');
    _phone = TextEditingController(text: (d['phone'] as String?) ?? '');
    _email = TextEditingController(text: (d['email'] as String?) ?? '');
    _bio = TextEditingController(text: (d['bio'] as String?) ?? '');
    _active = d['active'] != false;
    _photoUrl = (d['photoUrl'] as String?) ?? '';
  }

  @override
  void dispose() {
    for (final c in [_name, _phone, _email, _bio]) { c.dispose(); }
    // Photos picked but never saved.
    if (!_saved) deleteCourtPhotoFiles(_uploaded);
    super.dispose();
  }

  bool _saved = false;

  Future<void> _pickPhoto() async {
    setState(() => _uploading = true);
    try {
      final url = await pickSchoolPhoto(widget.venueId);
      if (url != null && mounted) setState(() { _photoUrl = url; _uploaded.add(url); });
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
    if (mounted) setState(() => _uploading = false);
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _busy = true);
    final oldPhoto = (widget.data?['photoUrl'] as String?) ?? '';
    final data = <String, dynamic>{
      'venueId': widget.venueId,
      'name': _name.text.trim(),
      'phone': _phone.text.trim(),
      'email': _email.text.trim().toLowerCase(),
      'bio': _bio.text.trim(),
      'photoUrl': _photoUrl,
      'active': _active,
      'updatedAt': FieldValue.serverTimestamp(),
    };
    try {
      if (_isNew) {
        await _db.collection('school_coaches').add({...data, 'createdAt': FieldValue.serverTimestamp()})
            .timeout(const Duration(seconds: 15));
      } else {
        await _db.collection('school_coaches').doc(widget.id).update(data).timeout(const Duration(seconds: 15));
      }
      _saved = true;
      // Photos replaced along the way are no longer used.
      deleteCourtPhotoFiles([oldPhoto, ..._uploaded].where((u) => u.isNotEmpty && u != _photoUrl));
      if (!mounted) return;
      _schoolSaved(context);
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppError(context, e);
    }
  }

  Future<void> _delete() async {
    final groups = await _db.collection('school_groups')
        .where('venueId', isEqualTo: widget.venueId).where('coachId', isEqualTo: widget.id).limit(1).get();
    if (!mounted) return;
    if (groups.docs.isNotEmpty) {
      showDialog(context: context, builder: (ctx) => AlertDialog(
        backgroundColor: cardColor,
        title: Text(tr('למאמן יש קבוצות', 'This coach has groups'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
        content: Text(tr('העבר את הקבוצות שלו למאמן אחר קודם. אפשר גם לסמן אותו "לא פעיל".',
            'Move their groups to another coach first. You can also mark them inactive.'),
          style: TextStyle(color: textSecondary)),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('הבנתי', 'OK')))],
      ));
      return;
    }
    if (!await _schoolConfirm(context, tr('למחוק את המאמן?', 'Delete this coach?'),
        tr('${_name.text.trim()} יימחק מבית הספר.', '${_name.text.trim()} will be removed from the school.'), tr('מחק', 'Delete'))) {
      return;
    }
    setState(() => _busy = true);
    try {
      await _db.collection('school_coaches').doc(widget.id).delete().timeout(const Duration(seconds: 15));
      _saved = true;
      deleteCourtPhotoFiles([(widget.data?['photoUrl'] as String?) ?? '', ..._uploaded]);
      if (mounted) Navigator.pop(context);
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
      appBar: _schoolAppBar(_isNew ? tr('מאמן חדש', 'New coach') : tr('עריכת מאמן', 'Edit coach'), 'school_coach_edit_screen'),
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: Form(
        key: _formKey,
        child: ListView(padding: const EdgeInsets.all(spaceMd), children: [
          Center(child: Semantics(identifier: 'school_coach_photo', button: true, container: true, child: InkWell(
            customBorder: const CircleBorder(),
            onTap: _uploading ? null : _pickPhoto,
            child: Stack(alignment: Alignment.bottomRight, children: [
              coachAvatar(_photoUrl, _name.text, size: 110),
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(color: accentGreen, shape: BoxShape.circle),
                child: _uploading
                    ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: onAccent))
                    : Icon(Icons.photo_camera_rounded, size: 18, color: onAccent),
              ),
            ]),
          ))),
          if (_photoUrl.isNotEmpty)
            Center(child: TextButton(
              onPressed: () => setState(() => _photoUrl = ''),
              child: Text(tr('הסר תמונה', 'Remove photo'), style: TextStyle(color: textSecondary)),
            )),
          const SizedBox(height: spaceMd),
          appTextField(
            controller: _name,
            label: tr('שם המאמן', "Coach's name"),
            icon: Icons.person_outline,
            identifier: 'school_coach_name',
            validator: (v) => (v ?? '').trim().isEmpty ? tr('כתוב שם', 'Enter a name') : null,
          ),
          const SizedBox(height: spaceSm),
          appTextField(
            controller: _phone,
            label: tr('טלפון', 'Phone'),
            icon: Icons.phone_outlined,
            keyboardType: TextInputType.phone,
            identifier: 'school_coach_phone',
          ),
          const SizedBox(height: spaceSm),
          _schoolMultiline(_bio, tr('כמה מילים על המאמן (ניסיון, תעודות...)', 'A few words (experience, licences...)'), 'school_coach_bio'),
          const SizedBox(height: spaceLg),
          choiceLabel(tr('כניסה לאפליקציה (לא חובה)', 'App login (optional)')),
          appTextField(
            controller: _email,
            label: tr('המייל של המאמן', "Coach's email"),
            icon: Icons.alternate_email,
            keyboardType: TextInputType.emailAddress,
            identifier: 'school_coach_email',
            validator: (v) {
              final e = (v ?? '').trim();
              if (e.isEmpty) return null;
              return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(e) ? null : tr('כתובת מייל לא תקינה', 'Invalid email address');
            },
          ),
          const SizedBox(height: 4),
          Text(tr('עם מייל, המאמן נכנס לאפליקציה, רואה רק את הקבוצות שלו, מסמן נוכחות ושולח עדכונים להורים. בלי מייל הוא רק שם על הקבוצה.',
              'With an email the coach signs in, sees only their groups, marks attendance and sends updates to parents. Without one they are just a name on the group.'),
            style: TextStyle(color: textSecondary, fontSize: 12, height: 1.4)),
          const SizedBox(height: spaceLg),
          _schoolSwitch('school_coach_active', _active, (v) => setState(() => _active = v),
            tr('פעיל', 'Active'),
            tr('מאמן לא פעיל לא מופיע להורים ולא יכול להיכנס', "An inactive coach isn't shown to parents and can't sign in")),
          const SizedBox(height: spaceLg),
          appPrimaryButton(
            label: _busy ? tr('שומר...', 'Saving...') : tr('שמור', 'Save'),
            icon: _busy ? null : Icons.check_rounded,
            onPressed: _busy || _uploading ? null : _save,
            identifier: 'school_coach_save',
          ),
          if (!_isNew) ...[
            const SizedBox(height: spaceSm),
            Semantics(identifier: 'school_coach_delete', button: true, container: true, child: TextButton.icon(
              onPressed: _busy ? null : _delete,
              icon: Icon(Icons.delete_outline, color: colorError),
              label: Text(tr('מחק מאמן', 'Delete coach'), style: TextStyle(color: colorError, fontWeight: FontWeight.w800)),
            )),
          ],
          const SizedBox(height: spaceXl),
        ]),
      ))),
    );
  }
}

// ---------------- plans ----------------

String planTypeLabel(String type) => switch (type) {
  kPlanSeason => tr('עונתי', 'Season'),
  kPlanPunch => tr('כרטיסייה', 'Punch card'),
  _ => tr('חודשי', 'Monthly'),
};

/// "₪200 לחודש" / "₪1,500 לעונה" / "₪500 ל-10 אימונים".
String planPriceLabel(Map<String, dynamic> p) {
  final price = (p['price'] as num?)?.round() ?? 0;
  final sessions = (p['sessions'] as num?)?.toInt() ?? 0;
  return switch (p['type'] as String? ?? kPlanMonthly) {
    kPlanSeason => tr('₪$price לעונה', '₪$price per season'),
    kPlanPunch => tr('₪$price ל-$sessions אימונים', '₪$price for $sessions sessions'),
    _ => tr('₪$price לחודש', '₪$price per month'),
  };
}

String planName(Map<String, dynamic> p) {
  final n = ((p['name'] as String?) ?? '').trim();
  return n.isNotEmpty ? n : planTypeLabel(p['type'] as String? ?? kPlanMonthly);
}

class SchoolPlansScreen extends StatelessWidget {
  final String venueId;
  const SchoolPlansScreen({super.key, required this.venueId});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      appBar: _schoolAppBar(tr('מנויים ומחירים', 'Plans & prices'), 'school_plans_screen'),
      floatingActionButton: Semantics(identifier: 'school_plan_add', button: true, container: true,
        child: FloatingActionButton.extended(
          backgroundColor: accentGreen,
          foregroundColor: onAccent,
          onPressed: () => navigateTo(context, SchoolPlanEditScreen(venueId: venueId)),
          icon: const Icon(Icons.add_rounded),
          label: Text(tr('מנוי חדש', 'New plan'), style: const TextStyle(fontWeight: FontWeight.w900)),
        )),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _db.collection('school_plans').where('venueId', isEqualTo: venueId).snapshots(),
        builder: (context, snap) {
          if (snap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
          if (!snap.hasData) return appLoading();
          const order = [kPlanMonthly, kPlanSeason, kPlanPunch];
          final docs = snap.data!.docs.toList()
            ..sort((a, b) {
              final t = order.indexOf(a.data()['type'] as String? ?? '') - order.indexOf(b.data()['type'] as String? ?? '');
              return t != 0 ? t : ((a.data()['price'] as num?) ?? 0).compareTo((b.data()['price'] as num?) ?? 0);
            });
          return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: kAdminMaxWidth), child: ListView(
            padding: const EdgeInsets.fromLTRB(spaceMd, spaceMd, spaceMd, 96),
            children: [
              _adminHint(tr('מנוי = איך ההורה משלם. אפשר כמה מנויים, וההורה בוחר אחד בהרשמה. תמיד אפשר לשנות מחיר — זה לא משנה הרשמות שכבר נעשו.',
                  'A plan is how a parent pays. You can have several; the parent picks one when signing up. You can change a price any time; existing sign-ups keep theirs.')),
              const SizedBox(height: spaceMd),
              if (docs.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: spaceLg),
                  child: appEmptyState(
                    icon: Icons.card_membership_rounded,
                    title: tr('עוד אין מנויים', 'No plans yet'),
                    subtitle: tr('למשל: חודשי ₪200, או כרטיסייה של 10 אימונים ב-₪500.', 'For example: monthly ₪200, or a 10-session punch card for ₪500.'),
                  ),
                )
              else
                AdaptiveGrid(children: [
                  for (final d in docs) _PlanCard(venueId: venueId, id: d.id, data: d.data()),
                ]),
            ],
          )));
        },
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  final String venueId;
  final String id;
  final Map<String, dynamic> data;
  const _PlanCard({required this.venueId, required this.id, required this.data});

  @override
  Widget build(BuildContext context) {
    final active = data['active'] != false;
    final type = data['type'] as String? ?? kPlanMonthly;
    final icon = type == kPlanPunch ? Icons.confirmation_number_outlined
        : type == kPlanSeason ? Icons.event_available_rounded : Icons.calendar_month_rounded;
    return Semantics(
      identifier: 'school_plan_$id',
      button: true,
      container: true,
      child: Material(
        color: cardColor,
        borderRadius: BorderRadius.circular(radiusXl),
        child: InkWell(
          borderRadius: BorderRadius.circular(radiusXl),
          onTap: () => navigateTo(context, SchoolPlanEditScreen(venueId: venueId, id: id, data: data)),
          child: Opacity(
            opacity: active ? 1 : 0.55,
            child: Container(
              padding: const EdgeInsets.all(spaceMd),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(radiusXl), border: Border.all(color: borderColor)),
              child: Row(children: [
                Icon(icon, color: accentGreen, size: 30),
                const SizedBox(width: spaceSm),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(planName(data), style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 2),
                  Text(planPriceLabel(data), style: TextStyle(color: accentGreen, fontSize: 14, fontWeight: FontWeight.w800)),
                  if (!active) ...[const SizedBox(height: 4), _tag(tr('לא פעיל', 'Inactive'), textSecondary)],
                ])),
                Icon(Icons.edit_outlined, color: textSecondary, size: 20),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class SchoolPlanEditScreen extends StatefulWidget {
  final String venueId;
  final String? id;
  final Map<String, dynamic>? data;
  const SchoolPlanEditScreen({super.key, required this.venueId, this.id, this.data});
  @override State<SchoolPlanEditScreen> createState() => _SchoolPlanEditScreenState();
}

class _SchoolPlanEditScreenState extends State<SchoolPlanEditScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name, _price, _sessions;
  late String _type;
  late bool _active;
  bool _busy = false;

  bool get _isNew => widget.id == null;

  @override
  void initState() {
    super.initState();
    final d = widget.data ?? const {};
    _type = (d['type'] as String?) ?? kPlanMonthly;
    _name = TextEditingController(text: (d['name'] as String?) ?? '');
    _price = TextEditingController(text: (d['price'] as num?)?.round().toString() ?? '');
    _sessions = TextEditingController(text: (d['sessions'] as num?) != null && (d['sessions'] as num) > 0 ? '${(d['sessions'] as num).toInt()}' : '10');
    _active = d['active'] != false;
  }

  @override
  void dispose() {
    for (final c in [_name, _price, _sessions]) { c.dispose(); }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _busy = true);
    final data = <String, dynamic>{
      'venueId': widget.venueId,
      'type': _type,
      'name': _name.text.trim(),
      'price': int.parse(_price.text.trim()),
      'sessions': _type == kPlanPunch ? int.parse(_sessions.text.trim()) : 0,
      'active': _active,
      'updatedAt': FieldValue.serverTimestamp(),
    };
    try {
      if (_isNew) {
        await _db.collection('school_plans').add({...data, 'createdAt': FieldValue.serverTimestamp()}).timeout(const Duration(seconds: 15));
      } else {
        await _db.collection('school_plans').doc(widget.id).update(data).timeout(const Duration(seconds: 15));
      }
      if (!mounted) return;
      _schoolSaved(context);
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppError(context, e);
    }
  }

  Future<void> _delete() async {
    if (!await _schoolConfirm(context, tr('למחוק את המנוי?', 'Delete this plan?'),
        tr('הורים לא יוכלו לבחור בו יותר. מי שכבר נרשם איתו נשאר עם המחיר שלו.',
           "Parents can't pick it any more. Anyone already signed up with it keeps their price."),
        tr('מחק', 'Delete'))) {
      return;
    }
    setState(() => _busy = true);
    try {
      await _db.collection('school_plans').doc(widget.id).delete().timeout(const Duration(seconds: 15));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final explain = switch (_type) {
      kPlanSeason => tr('תשלום אחד על כל העונה.', 'One payment for the whole season.'),
      kPlanPunch => tr('ההורה קונה מספר אימונים. בכל אימון שהילד מגיע אליו יורד אחד, וההורה רואה כמה נשארו.',
          'The parent buys a number of sessions. Each session the child attends uses one, and the parent sees how many are left.'),
      _ => tr('ההורה משלם כל חודש.', 'The parent pays every month.'),
    };
    return Scaffold(
      backgroundColor: bgColor,
      appBar: _schoolAppBar(_isNew ? tr('מנוי חדש', 'New plan') : tr('עריכת מנוי', 'Edit plan'), 'school_plan_edit_screen'),
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: Form(
        key: _formKey,
        child: ListView(padding: const EdgeInsets.all(spaceMd), children: [
          choiceLabel(tr('סוג המנוי', 'Plan type')),
          Semantics(identifier: 'school_plan_type', container: true, child: choiceRow<String>(
            [(kPlanMonthly, planTypeLabel(kPlanMonthly)), (kPlanSeason, planTypeLabel(kPlanSeason)), (kPlanPunch, planTypeLabel(kPlanPunch))],
            _type,
            (t) => setState(() => _type = t),
          )),
          const SizedBox(height: 6),
          Text(explain, style: TextStyle(color: textSecondary, fontSize: 12, height: 1.4)),
          const SizedBox(height: spaceLg),
          appTextField(
            controller: _price,
            label: _type == kPlanMonthly ? tr('מחיר לחודש (₪)', 'Price per month (₪)')
                : _type == kPlanSeason ? tr('מחיר לעונה (₪)', 'Price per season (₪)') : tr('מחיר הכרטיסייה (₪)', 'Punch card price (₪)'),
            icon: Icons.payments_outlined,
            keyboardType: TextInputType.number,
            identifier: 'school_plan_price',
            validator: (v) {
              final n = int.tryParse((v ?? '').trim());
              return (n == null || n < 0) ? tr('כתוב מחיר במספרים, למשל 200', 'Enter a number, e.g. 200') : null;
            },
          ),
          if (_type == kPlanPunch) ...[
            const SizedBox(height: spaceSm),
            appTextField(
              controller: _sessions,
              label: tr('כמה אימונים בכרטיסייה', 'Sessions on the card'),
              icon: Icons.confirmation_number_outlined,
              keyboardType: TextInputType.number,
              identifier: 'school_plan_sessions',
              validator: (v) {
                final n = int.tryParse((v ?? '').trim());
                return (n == null || n < 1 || n > 200) ? tr('מספר בין 1 ל-200', 'A number from 1 to 200') : null;
              },
            ),
          ],
          const SizedBox(height: spaceSm),
          appTextField(
            controller: _name,
            label: tr('שם (לא חובה), למשל "מנוי אחים"', 'Name (optional), e.g. "Siblings"'),
            icon: Icons.label_outline,
            identifier: 'school_plan_name',
          ),
          const SizedBox(height: spaceLg),
          _schoolSwitch('school_plan_active', _active, (v) => setState(() => _active = v),
            tr('פעיל', 'Active'), tr('מנוי לא פעיל לא מוצג להורים בהרשמה', "Parents don't see an inactive plan when signing up")),
          const SizedBox(height: spaceLg),
          appPrimaryButton(
            label: _busy ? tr('שומר...', 'Saving...') : tr('שמור', 'Save'),
            icon: _busy ? null : Icons.check_rounded,
            onPressed: _busy ? null : _save,
            identifier: 'school_plan_save',
          ),
          if (!_isNew) ...[
            const SizedBox(height: spaceSm),
            Semantics(identifier: 'school_plan_delete', button: true, container: true, child: TextButton.icon(
              onPressed: _busy ? null : _delete,
              icon: Icon(Icons.delete_outline, color: colorError),
              label: Text(tr('מחק מנוי', 'Delete plan'), style: TextStyle(color: colorError, fontWeight: FontWeight.w800)),
            )),
          ],
          const SizedBox(height: spaceXl),
        ]),
      ))),
    );
  }
}
