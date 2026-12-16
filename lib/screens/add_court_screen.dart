import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../israel_cities.dart';
import '../games/games_logic.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/catalog.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/roles.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/app_bars.dart';
import '../widgets/city_field.dart';
import '../widgets/design_widgets.dart';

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
  String _clubId = _newClub;
  String _sport = kSportFootball;
  bool _saving = false;
  String _error = '';

  @override
  void dispose() {
    for (final c in [_clubNameCtrl, _cityHeCtrl, _cityEnCtrl, _courtNameCtrl, _adminCtrl]) {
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

  Widget _dropdown<T>(String label, String id, T value, List<DropdownMenuItem<T>> items, ValueChanged<T> onChanged) {
    return Semantics(
      identifier: id,
      container: true,
      child: DropdownButtonFormField<T>(
        value: value,
        items: items,
        isExpanded: true,
        dropdownColor: cardColor,
        style: TextStyle(color: textPrimary, fontSize: 14),
        decoration: InputDecoration(labelText: label, labelStyle: TextStyle(color: textSecondary)),
        onChanged: (v) { if (v != null) onChanged(v); },
      ),
    );
  }

  String? _required(String? v) => (v ?? '').trim().isEmpty ? tr('שדה חובה', 'Required') : null;

  Future<void> _save() async {
    setState(() => _error = '');
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final name = _courtNameCtrl.text.trim();
      // Availability is looked up by court name, so names must stay unique,
      // including removed courts whose bookings still exist.
      await loadCatalog();
      final taken = [...allStadiums, ...hiddenCourts]
          .any((c) => (c['name'] as String).toLowerCase() == name.toLowerCase());
      if (taken) {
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
        final same = venues.where((v) =>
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
        'openTime': '08:00',
        'closeTime': '23:00',
        'slotMinutes': sportDefaults[_sport]!['defaultSlotMinutes'] as int,
        // Trial period: until real use, a booking doesn't block others.
        'openBooking': true,
        'active': true,
        'createdAt': DateTime.now().toIso8601String(),
      });
      batch.set(
        db.collection('court_admins').doc(_adminCtrl.text.trim().toLowerCase()),
        {'stadiumIds': FieldValue.arrayUnion([courtRef.id])},
        SetOptions(merge: true),
      );
      await batch.commit().timeout(const Duration(seconds: 15));
      await loadCatalog();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('$name נוסף ✓', '$name added ✓')),
        backgroundColor: accentGreen,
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
    return Scaffold(
      backgroundColor: bgColor,
      appBar: AdminAppBar(title: Semantics(
        identifier: 'add_court_screen',
        container: true,
        child: Text(tr('הוספת מגרש', 'ADD COURT'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
      )),
      body: Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Form(key: _formKey, child: ListView(padding: const EdgeInsets.all(spaceMd), children: [
          _dropdown<String>(tr('מועדון', 'Club'), 'add_court_club', _clubId, [
            DropdownMenuItem(value: _newClub, child: Text(tr('מועדון חדש', 'New club'))),
            for (final v in venues) DropdownMenuItem(value: v['id'] as String, child: Text(v['name'] as String)),
          ], _onClubChanged),
          const SizedBox(height: spaceSm),
          if (_clubId == _newClub) ...[
            appTextField(controller: _clubNameCtrl, label: tr('שם המועדון', 'Club name'), icon: Icons.storefront_outlined, validator: _required),
            const SizedBox(height: spaceSm),
            // Picking a city fills both the Hebrew and English names.
            CityField(controller: _cityHeCtrl, label: tr('עיר (עברית)', 'City (Hebrew)'), validator: _required,
              onPicked: (c) => _cityEnCtrl.text = c.$2),
            const SizedBox(height: spaceSm),
            CityField(controller: _cityEnCtrl, label: tr('עיר (אנגלית)', 'City (English)'), validator: _required, english: true,
              onPicked: (c) => _cityHeCtrl.text = c.$1),
            const SizedBox(height: spaceSm),
          ],
          appTextField(controller: _courtNameCtrl, label: tr('שם המגרש (ייחודי, לא ניתן לשינוי)', 'Court name (unique, cannot be changed)'), icon: Icons.label_outline, validator: _required),
          const SizedBox(height: spaceSm),
          choiceLabel(tr('איזה ספורט?', 'Which sport?')),
          Semantics(identifier: 'add_court_sport', container: true, child: choiceRow<String>(
            [
              (kSportFootball, sportLabel(kSportFootball)),
              (kSportPadel, sportLabel(kSportPadel)),
              (kSportTennis, sportLabel(kSportTennis)),
            ],
            _sport,
            (sp) => setState(() => _sport = sp),
          )),
          const SizedBox(height: spaceMd),
          appTextField(
            controller: _adminCtrl,
            label: tr('מייל האדמין של המגרש', 'Court admin email'),
            icon: Icons.alternate_email,
            keyboardType: TextInputType.emailAddress,
            validator: validateAdminEmail,
          ),
          const SizedBox(height: 6),
          Text(
            tr('מנהל המגרש נכנס עם המייל הזה וקובע בעצמו מחיר, שעות פתיחה ואורך הזמנה. עד אז השחקנים לא רואים את המגרש.',
               'The court admin signs in with this email and sets the price, hours and booking length. Players see the court only after that.'),
            style: TextStyle(color: textSecondary, fontSize: 12),
          ),
          if (_error.isNotEmpty) ...[
            const SizedBox(height: spaceSm),
            Semantics(identifier: 'add_court_error', container: true, child: errBox(_error)),
          ],
          const SizedBox(height: spaceMd),
          appPrimaryButton(
            label: _saving ? tr('שומר...', 'Saving...') : tr('שמור מגרש', 'Save Court'),
            icon: Icons.check_circle_outline,
            identifier: 'add_court_save',
            onPressed: _saving ? null : _save,
          ),
        ])),
      )),
    );
  }
}
