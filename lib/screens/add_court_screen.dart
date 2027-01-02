import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../israel_cities.dart';
import '../games/games_logic.dart';
import '../services/catalog.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/roles.dart';
import '../widgets/city_field.dart';
import '../school/school_admin.dart' show schoolAppBar;
import '../widgets/design/design.dart';

class AddCourtScreen extends StatefulWidget {
  final Map<String, List<String>> adminsByCourt;
  const AddCourtScreen({super.key, required this.adminsByCourt});
  @override State<AddCourtScreen> createState() => _AddCourtScreenState();
}

class _AddCourtScreenState extends State<AddCourtScreen> {
  static const String _newClub = '__new__';
  final _formKey = GlobalKey<FormState>();
  final _clubNameCtrl = TextEditingController();
  final _cityHeCtrl = TextEditingController();
  final _cityEnCtrl = TextEditingController();
  final _courtNameCtrl = TextEditingController();
  final _adminCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  String _clubId = _newClub;
  String _sport = kSportFootball;
  bool _saving = false;
  String _error = '';

  @override
  void dispose() {
    for (final c in [_clubNameCtrl, _cityHeCtrl, _cityEnCtrl, _courtNameCtrl, _adminCtrl, _addressCtrl]) {
      c.dispose();
    }
    super.dispose();
  }

  /// A new court in an existing club starts with that club's admin filled in.
  void _onClubChanged(String id) {
    setState(() => _clubId = id);
    if (id == _newClub) return;
    final club = venueById(id);
    for (final courtId in ((club?['stadiumIds'] as List?) ?? const []).cast<String>()) {
      final admins = widget.adminsByCourt[courtId];
      if (admins != null && admins.isNotEmpty) {
        _adminCtrl.text = admins.first;
        return;
      }
    }
  }

  /// The admin is needed only where players book: a connected club. A new
  /// club always starts not connected.
  bool get _connected => _clubId != _newClub && venueConnected(venueById(_clubId));

  String? _required(String? v) => (v ?? '').trim().isEmpty ? tr('שדה חובה', 'Required') : null;

  Future<void> _save() async {
    setState(() => _error = '');
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final name = _courtNameCtrl.text.trim();
      // Names stay unique, removed courts included.
      await loadCatalog();
      if (courtNameTaken(name)) {
        setState(() {
          _saving = false;
          _error = tr('כבר קיים מגרש בשם "$name". בחר שם אחר.', 'A court named "$name" already exists. Choose another name.');
        });
        return;
      }

      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      var venueId = _clubId;
      var cityHe = (venueById(_clubId)?['region'] as String?) ?? '';
      if (_clubId == _newClub) {
        final clubName = _clubNameCtrl.text.trim();
        // One place per real club: no second copy under the same name.
        final same = [...venues, ...hiddenVenues].where((v) =>
            normalizeVenueName((v['name'] as String?) ?? '') == normalizeVenueName(clubName)).toList();
        if (same.isNotEmpty) {
          setState(() {
            _saving = false;
            _error = tr('כבר קיים מקום בשם "${same.first['name']}". בחר אותו ברשימת המקומות במקום ליצור חדש.',
                'A place named "${same.first['name']}" already exists. Pick it from the list instead of creating a new one.');
          });
          return;
        }
        // Both names come from the list entry of the Hebrew city, so the
        // English one can't be a different (or mistyped) place.
        final listed = exactCity(_cityHeCtrl.text) ?? (_cityHeCtrl.text.trim(), _cityEnCtrl.text.trim());
        cityHe = listed.$1;
        final cityEn = listed.$2;
        final ref = db.collection('venues').doc();
        venueId = ref.id;
        const sportHe = {kSportPadel: 'פאדל', kSportTennis: 'טניס', kSportFootball: 'כדורגל'};
        batch.set(ref, {
          'name': clubName, 'nameEn': clubName,
          'region': cityHe, 'regionEn': cityEn,
          'description': 'מועדון ${sportHe[_sport]} ב$cityHe',
          'descriptionEn': '${_sport == kSportFootball ? 'Football' : _sport} club in $cityEn',
          'color': 'green',
          'emoji': isRacketSport(_sport) ? '🎾' : '🏟️',
          'hasTraining': false,
          // Until its owner agrees (the switch in the courts screen).
          'connected': false,
          'active': true,
          'createdAt': DateTime.now().toIso8601String(),
        });
      }
      final courtRef = db.collection('stadiums').doc();
      batch.set(courtRef, {
        'name': name,
        'venueId': venueId,
        'type': _sport,
        // Price, hours and booking length are set by the court admin
        // (court settings). Until a price is set players don't see the court.
        'location': cityHe,
        'address': _addressCtrl.text.trim(),
        'openTime': '08:00',
        'closeTime': '23:00',
        'slotMinutes': sportDefaults[_sport]!['defaultSlotMinutes'] as int,
        // Trial period: until real use, a booking doesn't block others.
        'openBooking': true,
        'active': true,
        'createdAt': DateTime.now().toIso8601String(),
      });
      final admin = _adminCtrl.text.trim().toLowerCase();
      if (admin.isNotEmpty) {
        batch.set(
          db.collection('court_admins').doc(admin),
          {'stadiumIds': FieldValue.arrayUnion([courtRef.id])},
          SetOptions(merge: true),
        );
      }
      await batch.commit().timeout(const Duration(seconds: 15));
      await loadCatalog();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('$name נוסף', '$name added')),
      ));
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: AppSpace.s16);
    return Scaffold(
      appBar: schoolAppBar(tr('הוספת מגרש', 'Add a court'), 'add_court_screen', maxWidth: 560),
      body: Form(key: _formKey, child: PageList(maxWidth: 560, top: AppSpace.s16, children: [
        AppDropdown<String>(
          label: tr('מועדון', 'Club'),
          semanticsId: 'add_court_club',
          value: _clubId,
          options: [
            (_newClub, tr('מועדון חדש', 'New club')),
            for (final v in venues) if (!everyCityVenue(v)) (v['id'] as String, v['name'] as String),
          ],
          onChanged: (v) { if (v != null) _onClubChanged(v); },
        ),
        gap,
        if (_clubId == _newClub) ...[
          AppTextField(controller: _clubNameCtrl, label: tr('שם המועדון', 'Club name'), prefixIcon: Icons.storefront_outlined, validator: _required),
          gap,
          // Picking a city fills both the Hebrew and English names.
          CityField(controller: _cityHeCtrl, label: tr('עיר (עברית)', 'City (Hebrew)'), validator: _required,
            onPicked: (c) => _cityEnCtrl.text = c.$2),
          gap,
          CityField(controller: _cityEnCtrl, label: tr('עיר (אנגלית)', 'City (English)'), validator: _required, english: true,
            onPicked: (c) => _cityHeCtrl.text = c.$1),
          gap,
        ],
        AppTextField(controller: _courtNameCtrl, label: tr('שם המגרש (ייחודי)', 'Court name (unique)'), prefixIcon: Icons.label_outline_rounded, validator: _required),
        gap,
        FieldLabel(tr('איזה ספורט?', 'Which sport?')),
        Semantics(identifier: 'add_court_sport', container: true, child: AppChoice<String>(
          [for (final sp in const [kSportFootball, kSportPadel, kSportTennis]) (sp, sportLabel(sp))],
          _sport,
          (sp) => setState(() => _sport = sp),
        )),
        gap,
        AppTextField(
          controller: _addressCtrl,
          label: tr('כתובת', 'Address'),
          hint: tr('למשל: פאולוס השישי 12, נצרת', 'e.g. 12 Main St, Nazareth'),
          prefixIcon: Icons.place_outlined,
          semanticsId: 'add_court_address',
          validator: _required,
        ),
        gap,
        AppTextField(
          controller: _adminCtrl,
          semanticsId: 'add_court_admin',
          label: _connected ? tr('מייל האדמין של המגרש', "The court admin's email")
              : tr('מייל האדמין של המגרש (לא חובה)', "The court admin's email (optional)"),
          prefixIcon: Icons.alternate_email_rounded,
          keyboardType: TextInputType.emailAddress,
          validator: (v) => !_connected && (v ?? '').trim().isEmpty ? null : validateAdminEmail(v),
        ),
        const SizedBox(height: AppSpace.s8),
        Text(
          !_connected
              ? tr('המגרש יופיע כ"לא מחובר": שם, כתובת וניווט, בלי מחירים ובלי הזמנות. כשבעל המקום מסכים, מחברים אותו במסך המגרשים ומוסיפים מנהל.',
                  'The court shows as "not connected": name, address and navigation, no prices or booking. Once the owner agrees, connect it in the courts screen and add an admin.')
              : tr('מנהל המגרש נכנס עם המייל הזה וקובע בעצמו מחיר, שעות פתיחה ואורך הזמנה. עד אז השחקנים לא רואים את המגרש.',
             'The court admin signs in with this email and sets the price, hours and booking length. Players see the court only after that.'),
          style: context.text.label,
        ),
        const SizedBox(height: AppSpace.s24),
        if (_error.isNotEmpty) ...[
          AppNotice(semanticsId: 'add_court_error', tone: StatusTone.danger, icon: Icons.error_outline_rounded, text: _error),
          gap,
        ],
        PrimaryButton(label: tr('שמור מגרש', 'Save the court'), loading: _saving, semanticsId: 'add_court_save', onPressed: _save),
      ])),
    );
  }
}
