import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:image/image.dart' as img;
import 'school_logic.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/court_photos.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/court_info.dart';
import '../widgets/design_widgets.dart';
import '../screens/school_admin_view.dart';

// ==================== KIDS SCHOOL: VENUE ADMIN ====================
// Turning the school on/off, coaches and plans. Data model: school_logic.dart.

final schoolDb = FirebaseFirestore.instance;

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

Future<bool> schoolConfirm(BuildContext context, String title, String body, String yes) async {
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

void schoolSaved(BuildContext context) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('נשמר ✓', 'Saved ✓')), backgroundColor: accentGreen));
}

AppBar schoolAppBar(String title, String id) => AppBar(
  backgroundColor: bgColor,
  foregroundColor: textPrimary,
  title: Semantics(identifier: id, container: true,
    child: Text(title, style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900))),
);

/// A multi-line text box in the app's style (appTextField is one line).
Widget schoolMultiline(TextEditingController c, String label, String id) => Semantics(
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

Widget schoolSwitch(String id, bool value, ValueChanged<bool> onChanged, String title, String subtitle) => Semantics(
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
  if (!on && !await schoolConfirm(context,
      tr('לכבות את בית הספר?', 'Turn the school off?'),
      tr('ההורים לא יראו את בית הספר ולא יוכלו להירשם. המאמנים, המנויים והקבוצות נשמרים, ואפשר להדליק שוב מתי שתרצה.',
         "Parents won't see the school or be able to sign up. Coaches, plans and groups are kept, and you can turn it back on any time."),
      tr('כבה', 'Turn off'))) {
    return false;
  }
  try {
    await schoolDb.collection('venues').doc(venueId).update({'hasTraining': on}).timeout(const Duration(seconds: 15));
    await loadCatalog();
    return true;
  } on FirebaseException catch (e) {
    if (!context.mounted) return false;
    if (e.code == 'permission-denied') {
      // The account isn't linked to this venue yet (the server links it).
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('החשבון שלך עוד לא מקושר למקום הזה. נסה שוב בעוד כמה דקות, ואם זה לא עובר פנה לבעל המערכת.',
            "Your account isn't linked to this venue yet. Try again in a few minutes; if it still fails, contact the app owner.")),
        backgroundColor: colorWarning,
        duration: const Duration(seconds: 6),
      ));
    } else {
      showAppError(context, e);
    }
    return false;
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
        adminHint(tr('ההורים יראו את בית הספר רק אחרי שתוסיף לפחות קבוצה אחת.',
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
      appBar: schoolAppBar(tr('מאמנים', 'Coaches'), 'school_coaches_screen'),
      floatingActionButton: Semantics(identifier: 'school_coach_add', button: true, container: true,
        child: FloatingActionButton.extended(
          backgroundColor: accentGreen,
          foregroundColor: onAccent,
          onPressed: () => navigateTo(context, SchoolCoachEditScreen(venueId: venueId)),
          icon: const Icon(Icons.person_add_alt_1_rounded),
          label: Text(tr('מאמן חדש', 'New coach'), style: const TextStyle(fontWeight: FontWeight.w900)),
        )),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: schoolDb.collection('school_groups').where('venueId', isEqualTo: venueId).snapshots(),
        builder: (context, groupSnap) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: schoolDb.collection('school_coaches').where('venueId', isEqualTo: venueId).snapshots(),
        builder: (context, snap) {
          if (snap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
          if (!snap.hasData) return appLoading();
          final groupsOf = <String, List<String>>{};
          for (final g in groupSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) {
            if (g.data()['active'] == false) continue;
            groupsOf.putIfAbsent((g.data()['coachId'] as String?) ?? '', () => []).add(groupTitle(g.data()));
          }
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
              AdaptiveGrid(children: [
                for (final d in docs) _CoachCard(venueId: venueId, id: d.id, data: d.data(), groups: groupsOf[d.id] ?? const []),
              ]),
            ],
          )));
        },
      )),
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
  final List<String> groups;
  const _CoachCard({required this.venueId, required this.id, required this.data, this.groups = const []});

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
                  if (groups.isNotEmpty)
                    Text(groups.join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: accentGreen, fontSize: 12, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Wrap(spacing: 6, runSpacing: 4, children: [
                    if (!active) schoolTag(tr('לא פעיל', 'Inactive'), textSecondary),
                    if (email.isNotEmpty) schoolTag(tr('נכנס לאפליקציה', 'Has a login'), colorInfo),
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

Widget schoolTag(String text, Color color) => Container(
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
        await schoolDb.collection('school_coaches').add({...data, 'createdAt': FieldValue.serverTimestamp()})
            .timeout(const Duration(seconds: 15));
      } else {
        await schoolDb.collection('school_coaches').doc(widget.id).update(data).timeout(const Duration(seconds: 15));
      }
      _saved = true;
      // Photos replaced along the way are no longer used.
      deleteCourtPhotoFiles([oldPhoto, ..._uploaded].where((u) => u.isNotEmpty && u != _photoUrl));
      if (!mounted) return;
      schoolSaved(context);
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppError(context, e);
    }
  }

  Future<void> _delete() async {
    final groups = await schoolDb.collection('school_groups')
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
    if (!await schoolConfirm(context, tr('למחוק את המאמן?', 'Delete this coach?'),
        tr('${_name.text.trim()} יימחק מבית הספר.', '${_name.text.trim()} will be removed from the school.'), tr('מחק', 'Delete'))) {
      return;
    }
    setState(() => _busy = true);
    try {
      await schoolDb.collection('school_coaches').doc(widget.id).delete().timeout(const Duration(seconds: 15));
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
      appBar: schoolAppBar(_isNew ? tr('מאמן חדש', 'New coach') : tr('עריכת מאמן', 'Edit coach'), 'school_coach_edit_screen'),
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
          schoolMultiline(_bio, tr('כמה מילים על המאמן (ניסיון, תעודות...)', 'A few words (experience, licences...)'), 'school_coach_bio'),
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
          schoolSwitch('school_coach_active', _active, (v) => setState(() => _active = v),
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
      appBar: schoolAppBar(tr('מנויים ומחירים', 'Plans & prices'), 'school_plans_screen'),
      floatingActionButton: Semantics(identifier: 'school_plan_add', button: true, container: true,
        child: FloatingActionButton.extended(
          backgroundColor: accentGreen,
          foregroundColor: onAccent,
          onPressed: () => navigateTo(context, SchoolPlanEditScreen(venueId: venueId)),
          icon: const Icon(Icons.add_rounded),
          label: Text(tr('מנוי חדש', 'New plan'), style: const TextStyle(fontWeight: FontWeight.w900)),
        )),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: schoolDb.collection('school_plans').where('venueId', isEqualTo: venueId).snapshots(),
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
              adminHint(tr('מנוי = איך ההורה משלם. אפשר כמה מנויים, וההורה בוחר אחד בהרשמה. תמיד אפשר לשנות מחיר — זה לא משנה הרשמות שכבר נעשו.',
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
                  if (!active) ...[const SizedBox(height: 4), schoolTag(tr('לא פעיל', 'Inactive'), textSecondary)],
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
        await schoolDb.collection('school_plans').add({...data, 'createdAt': FieldValue.serverTimestamp()}).timeout(const Duration(seconds: 15));
      } else {
        await schoolDb.collection('school_plans').doc(widget.id).update(data).timeout(const Duration(seconds: 15));
      }
      if (!mounted) return;
      schoolSaved(context);
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppError(context, e);
    }
  }

  Future<void> _delete() async {
    if (!await schoolConfirm(context, tr('למחוק את המנוי?', 'Delete this plan?'),
        tr('הורים לא יוכלו לבחור בו יותר. מי שכבר נרשם איתו נשאר עם המחיר שלו.',
           "Parents can't pick it any more. Anyone already signed up with it keeps their price."),
        tr('מחק', 'Delete'))) {
      return;
    }
    setState(() => _busy = true);
    try {
      await schoolDb.collection('school_plans').doc(widget.id).delete().timeout(const Duration(seconds: 15));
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
      appBar: schoolAppBar(_isNew ? tr('מנוי חדש', 'New plan') : tr('עריכת מנוי', 'Edit plan'), 'school_plan_edit_screen'),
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
          schoolSwitch('school_plan_active', _active, (v) => setState(() => _active = v),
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

// ---------------- groups ----------------

/// Short day name for a DateTime weekday: א׳ … ש׳ / Sun … Sat.
String dayShort(int weekday) {
  const he = ['ב׳', 'ג׳', 'ד׳', 'ה׳', 'ו׳', 'ש׳', 'א׳'];
  const en = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  return (isHebrew ? he : en)[(weekday - 1) % 7];
}

/// "א׳, ד׳ · 17:00–18:30".
String groupWhenLabel(Map<String, dynamic> g) {
  final days = sortedDays(((g['days'] as List?) ?? const []).cast<int>()).map(dayShort).join(', ');
  final time = '${g['startTime'] ?? ''}–${g['endTime'] ?? ''}';
  return days.isEmpty ? time : '$days · $time';
}

/// The group's name, else "שנתון 2016–2017".
String groupTitle(Map<String, dynamic> g) {
  final n = ((g['name'] as String?) ?? '').trim();
  if (n.isNotEmpty) return n;
  final years = birthYearsLabel(g['birthYearFrom'] as int?, g['birthYearTo'] as int?);
  return years.isEmpty ? tr('קבוצה', 'Group') : tr('שנתון $years', 'Born $years');
}

String schoolDmy(DateTime d) => '${d.day}/${d.month}/${d.year}';

/// "1/9/2026 – 30/6/2027", or '' without a season.
String seasonLabel(Map<String, dynamic> g) {
  final a = parseYmd(g['seasonStart'] as String?), b = parseYmd(g['seasonEnd'] as String?);
  if (a == null && b == null) return '';
  return '${a == null ? '' : schoolDmy(a)} – ${b == null ? '' : schoolDmy(b)}';
}

String courtName(String? id) {
  for (final s in allStadiums) {
    if (s['id'] == id) return (s['name'] as String?) ?? '';
  }
  return '';
}

Stream<QuerySnapshot<Map<String, dynamic>>> venueCoaches(String venueId) =>
    schoolDb.collection('school_coaches').where('venueId', isEqualTo: venueId).snapshots();

class SchoolGroupsScreen extends StatelessWidget {
  final String venueId;
  final String? defaultCourtId;
  const SchoolGroupsScreen({super.key, required this.venueId, this.defaultCourtId});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      appBar: schoolAppBar(tr('קבוצות', 'Groups'), 'school_groups_screen'),
      floatingActionButton: Semantics(identifier: 'school_group_add', button: true, container: true,
        child: FloatingActionButton.extended(
          backgroundColor: accentGreen,
          foregroundColor: onAccent,
          onPressed: () => navigateTo(context, SchoolGroupEditScreen(venueId: venueId, defaultCourtId: defaultCourtId)),
          icon: const Icon(Icons.group_add_rounded),
          label: Text(tr('קבוצה חדשה', 'New group'), style: const TextStyle(fontWeight: FontWeight.w900)),
        )),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: venueCoaches(venueId),
        builder: (context, coachSnap) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: schoolDb.collection('school_groups').where('venueId', isEqualTo: venueId).snapshots(),
          builder: (context, snap) {
            if (snap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
            if (!snap.hasData) return appLoading();
            final coaches = {for (final d in coachSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) d.id: d.data()};
            final docs = snap.data!.docs.toList()
              ..sort((a, b) {
                final act = ((b.data()['active'] != false) ? 1 : 0) - ((a.data()['active'] != false) ? 1 : 0);
                if (act != 0) return act;
                return ((b.data()['birthYearFrom'] as int?) ?? 0).compareTo((a.data()['birthYearFrom'] as int?) ?? 0);
              });
            if (docs.isEmpty) {
              return appEmptyState(
                icon: Icons.groups_rounded,
                title: tr('עוד אין קבוצות', 'No groups yet'),
                subtitle: tr('פתח קבוצה לפי שנתון לידה, בחר מאמן, ימים, שעות וכמה ילדים נכנסים.',
                    'Open a group by birth year, pick a coach, days, times and how many kids fit.'),
              );
            }
            return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: kAdminMaxWidth), child: ListView(
              padding: const EdgeInsets.fromLTRB(spaceMd, spaceMd, spaceMd, 96),
              children: [
                AdaptiveGrid(children: [
                  for (final d in docs)
                    _GroupCard(venueId: venueId, id: d.id, data: d.data(), coach: coaches[d.data()['coachId']]),
                ]),
              ],
            )));
          },
        ),
      ),
    );
  }
}

class _GroupCard extends StatelessWidget {
  final String venueId;
  final String id;
  final Map<String, dynamic> data;
  final Map<String, dynamic>? coach;
  const _GroupCard({required this.venueId, required this.id, required this.data, this.coach});

  @override
  Widget build(BuildContext context) {
    final active = data['active'] != false;
    final cap = (data['capacity'] as num?)?.toInt() ?? 0;
    final seats = (data['seatCount'] as num?)?.toInt() ?? 0;
    final full = cap > 0 && seats >= cap;
    final years = birthYearsLabel(data['birthYearFrom'] as int?, data['birthYearTo'] as int?);
    final hasName = ((data['name'] as String?) ?? '').trim().isNotEmpty;
    final court = courtName(data['stadiumId'] as String?);
    final season = seasonLabel(data);
    Widget line(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(children: [
        Icon(icon, size: 15, color: textSecondary),
        const SizedBox(width: 6),
        Expanded(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textSecondary, fontSize: 13))),
      ]),
    );
    return Semantics(
      identifier: 'school_group_$id',
      button: true,
      container: true,
      child: Material(
        color: cardColor,
        borderRadius: BorderRadius.circular(radiusXl),
        child: InkWell(
          borderRadius: BorderRadius.circular(radiusXl),
          onTap: () => navigateTo(context, SchoolGroupEditScreen(venueId: venueId, id: id, data: data)),
          child: Opacity(
            opacity: active ? 1 : 0.55,
            child: Container(
              padding: const EdgeInsets.all(spaceMd),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(radiusXl), border: Border.all(color: borderColor)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(groupTitle(data), maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w900))),
                  if (!active) schoolTag(tr('לא פעילה', 'Inactive'), textSecondary)
                  else if (full) schoolTag(tr('מלאה', 'Full'), colorWarning),
                  const SizedBox(width: 4),
                  Icon(Icons.edit_outlined, color: textSecondary, size: 18),
                ]),
                if (hasName && years.isNotEmpty) line(Icons.cake_outlined, tr('שנתון $years', 'Born $years')),
                line(Icons.schedule_rounded, groupWhenLabel(data)),
                line(Icons.sports_rounded, coach == null ? tr('בלי מאמן עדיין', 'No coach yet') : (coach!['name'] as String? ?? '')),
                if (court.isNotEmpty) line(Icons.stadium_outlined, court),
                if (season.isNotEmpty) line(Icons.date_range_rounded, season),
                const SizedBox(height: spaceSm),
                Row(children: [
                  Expanded(child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: cap > 0 ? (seats / cap).clamp(0.0, 1.0) : 0,
                      minHeight: 8,
                      backgroundColor: borderColor,
                      color: full ? colorWarning : accentGreen,
                    ),
                  )),
                  const SizedBox(width: spaceSm),
                  Text(tr('$seats/$cap ילדים', '$seats/$cap kids'),
                    style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w800)),
                ]),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Add or edit a group. Never writes seatCount (registrations move it), so an
/// edit can't clash with a parent signing up at the same moment.
class SchoolGroupEditScreen extends StatefulWidget {
  final String venueId;
  final String? id;
  final Map<String, dynamic>? data;
  final String? defaultCourtId;
  const SchoolGroupEditScreen({super.key, required this.venueId, this.id, this.data, this.defaultCourtId});
  @override State<SchoolGroupEditScreen> createState() => _SchoolGroupEditScreenState();
}

class _SchoolGroupEditScreenState extends State<SchoolGroupEditScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name, _capacity;
  int? _yearFrom, _yearTo;
  String? _coachId;
  late Set<int> _days;
  late String _start, _end;
  String? _courtId;
  DateTime? _seasonStart, _seasonEnd;
  late bool _active;
  bool _busy = false;
  String _error = '';

  bool get _isNew => widget.id == null;

  List<Map<String, dynamic>> get _courts {
    final ids = ((venueById(widget.venueId)?['stadiumIds'] as List?) ?? const []).cast<String>();
    return allStadiums.where((s) => ids.contains(s['id'])).toList();
  }

  @override
  void initState() {
    super.initState();
    final d = widget.data ?? const {};
    _name = TextEditingController(text: (d['name'] as String?) ?? '');
    _capacity = TextEditingController(text: '${(d['capacity'] as num?)?.toInt() ?? 15}');
    _yearFrom = d['birthYearFrom'] as int?;
    _yearTo = d['birthYearTo'] as int?;
    final coach = (d['coachId'] as String?) ?? '';
    _coachId = coach.isEmpty ? null : coach;
    _days = ((d['days'] as List?) ?? const []).cast<int>().toSet();
    _start = kCourtTimes.contains(d['startTime']) ? d['startTime'] as String : '17:00';
    _end = kCourtTimes.contains(d['endTime']) ? d['endTime'] as String : '18:30';
    final courts = _courts;
    final wanted = (d['stadiumId'] as String?) ?? widget.defaultCourtId;
    _courtId = courts.any((c) => c['id'] == wanted) ? wanted : (courts.isEmpty ? null : courts.first['id'] as String);
    _seasonStart = parseYmd(d['seasonStart'] as String?);
    _seasonEnd = parseYmd(d['seasonEnd'] as String?);
    _active = d['active'] != false;
  }

  @override
  void dispose() {
    _name.dispose();
    _capacity.dispose();
    super.dispose();
  }

  Widget _dropdown<T>(String id, String label, T? value, List<(T, String)> items, ValueChanged<T?> onChanged) => Semantics(
    identifier: id,
    container: true,
    child: DropdownButtonFormField<T>(
      value: items.any((i) => i.$1 == value) ? value : null,
      items: [for (final i in items) DropdownMenuItem<T>(value: i.$1, child: Text(i.$2, overflow: TextOverflow.ellipsis))],
      isExpanded: true,
      dropdownColor: cardColor,
      style: TextStyle(color: textPrimary, fontSize: 15, fontWeight: FontWeight.w700),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: textSecondary),
        filled: true,
        fillColor: cardColor,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
      ),
      onChanged: onChanged,
    ),
  );

  Future<void> _pickDate(bool start) async {
    final now = DateTime.now();
    final current = start ? _seasonStart : _seasonEnd;
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? (start ? now : (_seasonStart ?? now).add(const Duration(days: 300))),
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 3),
      builder: (_, child) => Theme(data: appThemeData(), child: child!),
    );
    if (picked == null) return;
    setState(() {
      if (start) {
        _seasonStart = picked;
      } else {
        _seasonEnd = picked;
      }
    });
  }

  Widget _dateButton(String id, String label, DateTime? value, bool start) => Expanded(child: Semantics(
    identifier: id,
    button: true,
    container: true,
    child: InkWell(
      borderRadius: BorderRadius.circular(radiusMd),
      onTap: () => _pickDate(start),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: spaceSm, vertical: 14),
        decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusMd), border: Border.all(color: borderColor)),
        child: Row(children: [
          Icon(Icons.event_rounded, size: 18, color: textSecondary),
          const SizedBox(width: 6),
          Expanded(child: Text(value == null ? label : schoolDmy(value),
            style: TextStyle(color: value == null ? textSecondary : textPrimary, fontWeight: FontWeight.w700))),
          if (value != null)
            InkWell(
              onTap: () => setState(() {
                if (start) {
                  _seasonStart = null;
                } else {
                  _seasonEnd = null;
                }
              }),
              child: Icon(Icons.close_rounded, size: 18, color: textSecondary),
            ),
        ]),
      ),
    ),
  ));

  int _minutes(String t) => t == '00:00' ? 24 * 60 : int.parse(t.substring(0, 2)) * 60 + int.parse(t.substring(3));

  Future<void> _save() async {
    setState(() => _error = '');
    if (!_formKey.currentState!.validate()) return;
    String? err;
    if (_yearFrom == null || _yearTo == null) {
      err = tr('בחר שנתון', 'Choose the birth years');
    } else if (_days.isEmpty) {
      err = tr('בחר לפחות יום אימון אחד', 'Choose at least one training day');
    } else if (_minutes(_end) <= _minutes(_start)) {
      err = tr('שעת הסיום צריכה להיות אחרי שעת ההתחלה', 'The end time must be after the start time');
    } else if (_seasonStart != null && _seasonEnd != null && !_seasonEnd!.isAfter(_seasonStart!)) {
      err = tr('סוף העונה צריך להיות אחרי ההתחלה', 'The season must end after it starts');
    }
    if (err != null) {
      setState(() => _error = err!);
      return;
    }
    final capacity = int.parse(_capacity.text.trim());
    setState(() => _busy = true);
    try {
      if (!_isNew) {
        // Never below the kids already in the group.
        final fresh = await schoolDb.collection('school_groups').doc(widget.id).get();
        final seats = (fresh.data()?['seatCount'] as num?)?.toInt() ?? 0;
        if (capacity < seats) {
          if (!mounted) return;
          setState(() {
            _busy = false;
            _error = tr('כבר רשומים $seats ילדים. אי אפשר פחות מקומות מזה.', "$seats kids are already in. Capacity can't be lower.");
          });
          return;
        }
      }
      final from = _yearFrom! <= _yearTo! ? _yearFrom! : _yearTo!;
      final to = _yearFrom! <= _yearTo! ? _yearTo! : _yearFrom!;
      final data = <String, dynamic>{
        'venueId': widget.venueId,
        'name': _name.text.trim(),
        'birthYearFrom': from,
        'birthYearTo': to,
        'coachId': _coachId ?? '',
        'days': sortedDays(_days),
        'startTime': _start,
        'endTime': _end,
        'stadiumId': _courtId ?? '',
        'capacity': capacity,
        'seasonStart': _seasonStart == null ? '' : ymd(_seasonStart!),
        'seasonEnd': _seasonEnd == null ? '' : ymd(_seasonEnd!),
        'active': _active,
        'updatedAt': FieldValue.serverTimestamp(),
      };
      if (_isNew) {
        await schoolDb.collection('school_groups').add({...data, 'seatCount': 0, 'createdAt': FieldValue.serverTimestamp()})
            .timeout(const Duration(seconds: 15));
      } else {
        await schoolDb.collection('school_groups').doc(widget.id).update(data).timeout(const Duration(seconds: 15));
      }
      if (!mounted) return;
      schoolSaved(context);
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppError(context, e);
    }
  }

  Future<void> _delete() async {
    setState(() => _busy = true);
    try {
      final fresh = await schoolDb.collection('school_groups').doc(widget.id).get();
      final seats = (fresh.data()?['seatCount'] as num?)?.toInt() ?? 0;
      final waiting = await schoolDb.collection('school_registrations')
          .where('venueId', isEqualTo: widget.venueId)
          .where('groupId', isEqualTo: widget.id)
          .where('status', isEqualTo: kRegWaitlisted).limit(1).get();
      if (!mounted) return;
      setState(() => _busy = false);
      if (seats > 0 || waiting.docs.isNotEmpty) {
        showDialog(context: context, builder: (ctx) => AlertDialog(
          backgroundColor: cardColor,
          title: Text(tr('יש ילדים בקבוצה', 'The group has kids'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
          content: Text(tr('אי אפשר למחוק קבוצה שיש בה ילדים רשומים או ממתינים. אפשר לסמן אותה "לא פעילה", ואז הורים חדשים לא יראו אותה.',
              "A group with kids signed up or waiting can't be deleted. Mark it inactive instead so new parents don't see it."),
            style: TextStyle(color: textSecondary, height: 1.4)),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('הבנתי', 'OK')))],
        ));
        return;
      }
      final title = groupTitle(widget.data ?? const {});
      if (!await schoolConfirm(context, tr('למחוק את הקבוצה?', 'Delete this group?'),
          tr('$title תימחק.', '$title will be deleted.'), tr('מחק', 'Delete'))) {
        return;
      }
      setState(() => _busy = true);
      await schoolDb.collection('school_groups').doc(widget.id).delete().timeout(const Duration(seconds: 15));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final thisYear = DateTime.now().year;
    final years = [for (var y = thisYear - 3; y >= thisYear - 19; y--) (y, '$y')];
    final courts = _courts;
    return Scaffold(
      backgroundColor: bgColor,
      appBar: schoolAppBar(_isNew ? tr('קבוצה חדשה', 'New group') : tr('עריכת קבוצה', 'Edit group'), 'school_group_edit_screen'),
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: Form(
        key: _formKey,
        child: ListView(padding: const EdgeInsets.all(spaceMd), children: [
          choiceLabel(tr('שנתון לידה', 'Birth years')),
          Row(children: [
            Expanded(child: _dropdown<int>('school_group_year_from', tr('משנת', 'From'), _yearFrom, years,
              (v) => setState(() { _yearFrom = v; _yearTo ??= v; }))),
            const SizedBox(width: spaceSm),
            Expanded(child: _dropdown<int>('school_group_year_to', tr('עד שנת', 'To'), _yearTo, years,
              (v) => setState(() => _yearTo = v))),
          ]),
          const SizedBox(height: 4),
          Text(tr('שנתון אחד? בחר את אותה שנה בשניהם. הורים יראו רק קבוצות שמתאימות לשנת הלידה של הילד.',
              "One year? Pick the same year in both. Parents only see groups that fit their child's birth year."),
            style: TextStyle(color: textSecondary, fontSize: 12, height: 1.4)),
          const SizedBox(height: spaceLg),
          choiceLabel(tr('מאמן', 'Coach')),
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: venueCoaches(widget.venueId),
            builder: (context, snap) {
              final list = [
                for (final d in snap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[])
                  if (d.data()['active'] != false || d.id == _coachId) (d.id, (d.data()['name'] as String?) ?? ''),
              ];
              return _dropdown<String>('school_group_coach', tr('בחר מאמן', 'Pick a coach'), _coachId ?? '',
                [('', tr('בלי מאמן עדיין', 'No coach yet')), ...list],
                (v) => setState(() => _coachId = (v ?? '').isEmpty ? null : v));
            },
          ),
          const SizedBox(height: spaceLg),
          choiceLabel(tr('ימי אימון', 'Training days')),
          Semantics(identifier: 'school_group_days', container: true, child: Wrap(spacing: 6, runSpacing: 6, children: [
            for (final d in kWeekOrderIL)
              FilterChip(
                selected: _days.contains(d),
                onSelected: (v) => setState(() => v ? _days.add(d) : _days.remove(d)),
                label: Text(dayShort(d)),
                showCheckmark: false,
                selectedColor: accentGreen,
                backgroundColor: cardColor,
                labelStyle: TextStyle(color: _days.contains(d) ? onAccent : textPrimary, fontWeight: FontWeight.w800),
                side: BorderSide(color: _days.contains(d) ? accentGreen : borderColor),
              ),
          ])),
          const SizedBox(height: spaceSm),
          Row(children: [
            Expanded(child: _dropdown<String>('school_group_start', tr('מתחיל ב-', 'Starts'), _start,
              [for (final t in kCourtTimes.where((t) => t != '00:00')) (t, t)], (v) => setState(() => _start = v ?? _start))),
            const SizedBox(width: spaceSm),
            Expanded(child: _dropdown<String>('school_group_end', tr('נגמר ב-', 'Ends'), _end,
              [for (final t in kCourtTimes) (t, t)], (v) => setState(() => _end = v ?? _end))),
          ]),
          const SizedBox(height: spaceLg),
          if (courts.length > 1) ...[
            choiceLabel(tr('מגרש', 'Court')),
            _dropdown<String>('school_group_court', tr('איפה מתאמנים', 'Where they train'), _courtId,
              [for (final c in courts) (c['id'] as String, (c['name'] as String?) ?? '')], (v) => setState(() => _courtId = v)),
            const SizedBox(height: spaceLg),
          ],
          choiceLabel(tr('כמה ילדים בקבוצה', 'How many kids fit')),
          appTextField(
            controller: _capacity,
            label: tr('מספר מקומות', 'Places'),
            icon: Icons.people_outline,
            keyboardType: TextInputType.number,
            identifier: 'school_group_capacity',
            validator: (v) {
              final n = int.tryParse((v ?? '').trim());
              return (n == null || n < 1 || n > 100) ? tr('מספר בין 1 ל-100', 'A number from 1 to 100') : null;
            },
          ),
          const SizedBox(height: 4),
          Text(tr('כשהקבוצה מלאה, הורים נכנסים לרשימת המתנה.', 'When the group is full, parents join a waitlist.'),
            style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: spaceLg),
          choiceLabel(tr('עונה (לא חובה)', 'Season (optional)')),
          Row(children: [
            _dateButton('school_group_season_start', tr('התחלה', 'Starts'), _seasonStart, true),
            const SizedBox(width: spaceSm),
            _dateButton('school_group_season_end', tr('סוף', 'Ends'), _seasonEnd, false),
          ]),
          const SizedBox(height: spaceLg),
          appTextField(
            controller: _name,
            label: tr('שם הקבוצה (לא חובה), למשל "טרום א׳"', 'Group name (optional)'),
            icon: Icons.label_outline,
            identifier: 'school_group_name',
          ),
          const SizedBox(height: spaceLg),
          schoolSwitch('school_group_active', _active, (v) => setState(() => _active = v),
            tr('פעילה', 'Active'), tr('הורים חדשים לא רואים קבוצה לא פעילה', "New parents don't see an inactive group")),
          if (_error.isNotEmpty) ...[
            const SizedBox(height: spaceSm),
            Text(_error, style: TextStyle(color: colorError, fontWeight: FontWeight.w700)),
          ],
          const SizedBox(height: spaceLg),
          appPrimaryButton(
            label: _busy ? tr('שומר...', 'Saving...') : tr('שמור', 'Save'),
            icon: _busy ? null : Icons.check_rounded,
            onPressed: _busy ? null : _save,
            identifier: 'school_group_save',
          ),
          if (!_isNew) ...[
            const SizedBox(height: spaceSm),
            Semantics(identifier: 'school_group_delete', button: true, container: true, child: TextButton.icon(
              onPressed: _busy ? null : _delete,
              icon: Icon(Icons.delete_outline, color: colorError),
              label: Text(tr('מחק קבוצה', 'Delete group'), style: TextStyle(color: colorError, fontWeight: FontWeight.w800)),
            )),
          ],
          const SizedBox(height: spaceXl),
        ]),
      ))),
    );
  }
}

/// The app owner opens a venue's school from a court's tools.
class OwnerSchoolScreen extends StatefulWidget {
  final String courtId;
  const OwnerSchoolScreen({super.key, required this.courtId});
  @override State<OwnerSchoolScreen> createState() => _OwnerSchoolScreenState();
}

class _OwnerSchoolScreenState extends State<OwnerSchoolScreen> {
  @override
  Widget build(BuildContext context) {
    final court = stadiumById(widget.courtId);
    final venue = venueForStadium(widget.courtId);
    void refresh() { if (mounted) setState(() {}); }
    return Scaffold(
      backgroundColor: bgColor,
      appBar: schoolAppBar(tr('בית ספר', 'School'), 'owner_school_screen'),
      body: court == null || venue == null
          ? appEmptyState(icon: Icons.school_outlined, title: tr('המגרש לא שייך למקום', 'This court has no venue'))
          : venue['hasTraining'] == true
              ? SchoolAdminView(court: court, venue: venue, onChanged: refresh)
              : SchoolOffView(venue: venue, onChanged: refresh),
    );
  }
}
