import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/court_photos.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/court_info.dart';
import '../widgets/design_widgets.dart';

/// Court settings: add / remove photos (saved right away).
class CourtPhotosEditor extends StatefulWidget {
  final String courtId;
  const CourtPhotosEditor({super.key, required this.courtId});
  @override State<CourtPhotosEditor> createState() => _CourtPhotosEditorState();
}

class _CourtPhotosEditorState extends State<CourtPhotosEditor> {
  List<String> _photos = [];
  List<String> _thumbs = [];
  bool _loading = true;
  bool _busy = false;

  DocumentReference<Map<String, dynamic>> get _doc =>
      FirebaseFirestore.instance.collection('court_photos').doc(widget.courtId);

  @override
  void initState() {
    super.initState();
    _doc.get().then((d) {
      if (!mounted) return;
      setState(() {
        final lists = courtPhotoLists(d.data());
        _photos = lists.$1;
        _thumbs = lists.$2;
        _loading = false;
      });
    }).catchError((_) { if (mounted) setState(() => _loading = false); });
  }

  Future<void> _save(List<String> photos, List<String> thumbs) async {
    final batch = FirebaseFirestore.instance.batch()
      ..set(_doc, {'urls': photos, 'thumbUrls': thumbs, 'updatedAt': DateTime.now().toIso8601String()})
      ..update(FirebaseFirestore.instance.collection('stadiums').doc(widget.courtId),
          {'thumbUrl': thumbs.isEmpty ? FieldValue.delete() : thumbs.first, 'thumb': FieldValue.delete()});
    await batch.commit().timeout(const Duration(seconds: 30));
    final court = stadiumById(widget.courtId);
    if (court != null) {
      court.remove('thumb');
      if (thumbs.isEmpty) { court.remove('thumbUrl'); } else { court['thumbUrl'] = thumbs.first; }
    }
    if (mounted) setState(() { _photos = photos; _thumbs = thumbs; });
  }

  Future<void> _add() async {
    setState(() => _busy = true);
    try {
      final p = await pickCourtPhoto(widget.courtId);
      if (p != null) await _save([..._photos, p.$1], [..._thumbs, p.$2]);
    } catch (e) {
      if (mounted) showAppError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(int i) async {
    setState(() => _busy = true);
    try {
      final gone = [_photos[i], _thumbs[i]];
      await _save([..._photos]..removeAt(i), [..._thumbs]..removeAt(i));
      await deleteCourtPhotoFiles(gone);
    } catch (e) {
      if (mounted) showAppError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _makeFirst(int i) async {
    if (i == 0) return;
    setState(() => _busy = true);
    try {
      final p = [..._photos], t = [..._thumbs];
      p.insert(0, p.removeAt(i));
      t.insert(0, t.removeAt(i));
      await _save(p, t);
    } catch (e) {
      if (mounted) showAppError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Padding(padding: EdgeInsets.all(spaceMd), child: Center(child: CircularProgressIndicator()));
    final canAdd = _thumbs.length < kMaxCourtPhotos && !_busy;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: spaceSm,
        crossAxisSpacing: spaceSm,
        childAspectRatio: 4 / 3,
        children: [
          for (var i = 0; i < _thumbs.length; i++)
            Semantics(identifier: 'court_photo_$i', container: true, child: ClipRRect(
              borderRadius: BorderRadius.circular(radiusMd),
              child: Stack(fit: StackFit.expand, children: [
                courtPhoto(_thumbs[i]),
                if (i == 0)
                  PositionedDirectional(top: 6, start: 6, child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: accentGreen, borderRadius: BorderRadius.circular(10)),
                    child: Text(tr('תמונה ראשית', 'Cover'), style: TextStyle(color: onAccent, fontSize: 11, fontWeight: FontWeight.w800)),
                  ))
                else
                  PositionedDirectional(top: 4, start: 4, child: Material(
                    color: Colors.black54, shape: const StadiumBorder(),
                    child: InkWell(
                      customBorder: const StadiumBorder(),
                      onTap: _busy ? null : () => _makeFirst(i),
                      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        child: Text(tr('הפוך לראשית', 'Make cover'), style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700))),
                    ),
                  )),
                PositionedDirectional(top: 4, end: 4, child: Material(
                  color: Colors.black54, shape: const CircleBorder(),
                  child: IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: _busy ? null : () => _remove(i),
                    icon: const Icon(Icons.close_rounded, color: Colors.white, size: 18),
                  ),
                )),
              ]),
            )),
          if (_thumbs.length < kMaxCourtPhotos)
            Semantics(identifier: 'court_photo_add', button: true, container: true, child: InkWell(
              borderRadius: BorderRadius.circular(radiusMd),
              onTap: canAdd ? _add : null,
              child: Container(
                decoration: BoxDecoration(
                  color: accentGreen.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(radiusMd),
                  border: Border.all(color: accentGreen.withValues(alpha: 0.5)),
                ),
                child: Center(child: _busy
                    ? const CircularProgressIndicator()
                    : Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.add_a_photo_outlined, color: accentGreen, size: 30),
                        const SizedBox(height: 6),
                        Text(tr('הוסף תמונה', 'Add photo'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
                      ])),
              ),
            )),
        ],
      ),
      const SizedBox(height: 6),
      Text(tr('עד $kMaxCourtPhotos תמונות. הראשונה מופיעה בכרטיס המגרש בדף הבית. התמונות נשמרות מיד.',
              'Up to $kMaxCourtPhotos photos. The first shows on the Home card. Photos save right away.'),
        style: TextStyle(color: textSecondary, fontSize: 12)),
    ]);
  }
}

/// Court admin sets the hourly price, opening hours and booking length.
class CourtSettingsScreen extends StatefulWidget {
  final Map<String, dynamic> court;
  const CourtSettingsScreen({super.key, required this.court});
  @override State<CourtSettingsScreen> createState() => _CourtSettingsScreenState();
}

class _CourtSettingsScreenState extends State<CourtSettingsScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _priceCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _addressCtrl;
  late final TextEditingController _mapsCtrl;
  late Set<String> _amenities;
  late int _slotMinutes;
  late int _maxPlayers;
  late bool _payCash;
  late bool _payPaybox;
  late final TextEditingController _payboxCtrl;
  late String _open;
  late String _close;
  bool _saving = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    final c = widget.court;
    _maxPlayers = courtMaxPlayers(c);
    _payCash = c['payCash'] != false;
    _payPaybox = c['payPaybox'] == true;
    _payboxCtrl = TextEditingController(text: payboxLinkOf(c));
    final p = (c['pricePerHour'] as num?)?.round();
    _priceCtrl = TextEditingController(text: p?.toString() ?? '');
    _phoneCtrl = TextEditingController(text: (c['contactPhone'] as String?) ?? '');
    _addressCtrl = TextEditingController(text: courtAddress(c));
    _mapsCtrl = TextEditingController(text: courtMapsLink(c));
    _amenities = courtAmenities(c).toSet();
    final options = (sportDefaults[sportOf(c)]!['slotOptions'] as List).cast<int>();
    final m = (c['slotMinutes'] as int?) ?? (sportDefaults[sportOf(c)]!['defaultSlotMinutes'] as int);
    _slotMinutes = options.contains(m) ? m : options.first;
    _open = kCourtTimes.contains(c['openTime']) ? c['openTime'] as String : '08:00';
    _close = kCourtTimes.contains(c['closeTime']) ? c['closeTime'] as String : '23:00';
  }

  @override
  void dispose() {
    _priceCtrl.dispose();
    _phoneCtrl.dispose();
    _addressCtrl.dispose();
    _mapsCtrl.dispose();
    _payboxCtrl.dispose();
    super.dispose();
  }

  Widget _timeDropdown(String label, String id, String value, List<String> items, ValueChanged<String> onChanged) =>
      Semantics(
        identifier: id,
        container: true,
        child: DropdownButtonFormField<String>(
          value: value,
          items: [for (final t in items) DropdownMenuItem(value: t, child: Text(t, textDirection: TextDirection.ltr))],
          isExpanded: true,
          dropdownColor: cardColor,
          style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w700),
          decoration: InputDecoration(
            labelText: label,
            labelStyle: TextStyle(color: textSecondary),
            filled: true,
            fillColor: cardColor,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
          ),
          onChanged: (v) { if (v != null) onChanged(v); },
        ),
      );

  Future<void> _save() async {
    setState(() => _error = '');
    if (!_formKey.currentState!.validate()) return;
    if (buildSlotsBetween(_open, _close, _slotMinutes).isEmpty) {
      setState(() => _error = tr('בין שעת הפתיחה לסגירה אין מספיק זמן להזמנה אחת', 'The opening hours are too short for one booking'));
      return;
    }
    if (!_payCash && !_payPaybox) {
      setState(() => _error = tr('בחר לפחות דרך תשלום אחת', 'Choose at least one way to pay'));
      return;
    }
    if (_payPaybox && _payboxCtrl.text.trim().isEmpty) {
      setState(() => _error = tr('הדבק את קישור התשלום שלך מ-PayBox', 'Paste your PayBox payment link'));
      return;
    }
    final pricePerHour = int.parse(_priceCtrl.text.trim());
    setState(() => _saving = true);
    try {
      await FirebaseFirestore.instance.collection('stadiums').doc(widget.court['id'] as String).update({
        'pricePerHour': pricePerHour,
        'price': priceForSlot(pricePerHour, _slotMinutes),
        'openTime': _open,
        'closeTime': _close,
        'slotMinutes': _slotMinutes,
        'maxPlayers': _maxPlayers,
        'contactPhone': _phoneCtrl.text.trim(),
        'address': _addressCtrl.text.trim(),
        'mapsLink': _mapsCtrl.text.trim(),
        'amenities': kAmenities.keys.where(_amenities.contains).toList(),
        'payCash': _payCash,
        'payPaybox': _payPaybox,
        'payboxLink': _payboxCtrl.text.trim(),
      }).timeout(const Duration(seconds: 15));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('נשמר ✓', 'Saved ✓')),
        backgroundColor: accentGreen,
      ));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final options = (sportDefaults[sportOf(widget.court)]!['slotOptions'] as List).cast<int>();
    final price = int.tryParse(_priceCtrl.text.trim());
    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: bgColor,
        foregroundColor: textPrimary,
        title: Semantics(identifier: 'court_settings_screen', container: true,
          child: Text('${tr('הגדרות', 'Settings')} — ${widget.court['name']}', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900))),
      ),
      // Phone: one column. Computer: two columns side by side.
      body: LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth >= 1000;
        final colA = <Widget>[
          choiceLabel(tr('טלפון של המגרש', "Court's phone")),
          appTextField(
            controller: _phoneCtrl,
            label: tr('טלפון ליצירת קשר', 'Contact phone'),
            icon: Icons.phone_outlined,
            keyboardType: TextInputType.phone,
            identifier: 'court_settings_phone',
          ),
          const SizedBox(height: 4),
          Text(tr('שחקן שכבר הזמין היום ורוצה עוד שעה יתבקש להתקשר למספר הזה.',
                  'A player who already booked today and wants another time is asked to call this number.'),
            style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: spaceLg),
          choiceLabel(tr('מחיר לשעה', 'Price per hour')),
          appTextField(
            controller: _priceCtrl,
            label: tr('מחיר לשעה (₪)', 'Price per hour (₪)'),
            icon: Icons.payments_outlined,
            keyboardType: TextInputType.number,
            identifier: 'court_settings_price',
            validator: (v) {
              final n = int.tryParse((v ?? '').trim());
              return (n == null || n <= 0) ? tr('כתוב מחיר במספרים, למשל 300', 'Enter a number, e.g. 300') : null;
            },
          ),
          const SizedBox(height: spaceLg),
          choiceLabel(tr('כמה זמן כל הזמנה?', 'How long is each booking?')),
          Semantics(identifier: 'court_settings_slot', container: true, child: choiceRow<int>(
            [for (final m in options) (m, slotLengthLabel(m))],
            _slotMinutes,
            (m) => setState(() => _slotMinutes = m),
          )),
          if (price != null && price > 0) ...[
            const SizedBox(height: 6),
            Text(tr('מחיר להזמנה של ${slotLengthLabel(_slotMinutes)}: ₪${priceForSlot(price, _slotMinutes)}',
                    'Price for ${slotLengthLabel(_slotMinutes)}: ₪${priceForSlot(price, _slotMinutes)}'),
              style: TextStyle(color: accentGreen, fontSize: 13, fontWeight: FontWeight.w700)),
          ],
          const SizedBox(height: spaceLg),
          choiceLabel(tr('איך משלמים לך?', 'How do players pay you?')),
          Container(
            decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusMd), border: Border.all(color: borderColor)),
            child: Column(children: [
              Semantics(identifier: 'court_settings_pay_cash', container: true, child: SwitchListTile(
                value: _payCash,
                activeColor: accentGreen,
                onChanged: (v) => setState(() => _payCash = v),
                secondary: Icon(Icons.payments_outlined, color: accentGreen),
                title: Text(tr('מזומן במגרש', 'Cash at the court'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
              )),
              Divider(height: 1, color: borderColor),
              Semantics(identifier: 'court_settings_pay_paybox', container: true, child: SwitchListTile(
                value: _payPaybox,
                activeColor: accentGreen,
                onChanged: (v) => setState(() => _payPaybox = v),
                secondary: Icon(Icons.phone_iphone, color: const Color(0xFF00A3E0)),
                title: Text('PayBox', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
                subtitle: Text(tr('השחקן משלם מראש בקישור שלך', 'The player pays ahead with your link'),
                  style: TextStyle(color: textSecondary, fontSize: 12)),
              )),
              if (_payPaybox)
                Padding(
                  padding: const EdgeInsets.fromLTRB(spaceSm, 0, spaceSm, spaceSm),
                  child: appTextField(
                    controller: _payboxCtrl,
                    label: tr('קישור התשלום שלך מ-PayBox', 'Your PayBox payment link'),
                    icon: Icons.link,
                    keyboardType: TextInputType.url,
                    identifier: 'court_settings_paybox_link',
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 4),
          Text(tr('רק מי שמזמין משלם על כל ההזמנה. חברים שמצטרפים מתחשבנים איתו, לא איתך. כשהכסף אצלך, סמן "שולם" בהזמנה.',
                  'Only the person who books pays, for the whole booking. Friends who join settle with them, not you. When you have the money, mark the booking "paid".'),
            style: TextStyle(color: textSecondary, fontSize: 12, height: 1.4)),
          const SizedBox(height: spaceLg),
          choiceLabel(tr('כמה שחקנים בהזמנה אחת?', 'How many players per booking?')),
          Semantics(identifier: 'court_settings_players', container: true, child: Container(
            padding: const EdgeInsets.symmetric(horizontal: spaceSm, vertical: 6),
            decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusMd), border: Border.all(color: borderColor)),
            child: Row(children: [
              IconButton(
                onPressed: _maxPlayers > 2 ? () => setState(() => _maxPlayers--) : null,
                icon: Icon(Icons.remove_circle_outline, color: _maxPlayers > 2 ? accentGreen : textTertiary, size: 30),
              ),
              Expanded(child: Text(tr('$_maxPlayers שחקנים', '$_maxPlayers players'), textAlign: TextAlign.center,
                style: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900))),
              IconButton(
                onPressed: _maxPlayers < 30 ? () => setState(() => _maxPlayers++) : null,
                icon: Icon(Icons.add_circle_outline, color: _maxPlayers < 30 ? accentGreen : textTertiary, size: 30),
              ),
            ]),
          )),
          const SizedBox(height: 4),
          Text(tr('ההזמנה מתמלאת כשמגיעים למספר הזה. ברירת מחדל: פאדל וטניס 4, כדורגל 15.',
                  'A booking is full at this number. Default: padel and tennis 4, football 15.'),
            style: TextStyle(color: textSecondary, fontSize: 12)),
        ];
        final colB = <Widget>[
          choiceLabel(tr('שעות פתיחה', 'Opening hours')),
          Row(children: [
            Expanded(child: _timeDropdown(tr('פותחים ב-', 'Opens at'), 'court_settings_open', _open,
              kCourtTimes.where((t) => t != '00:00').toList(), (t) => setState(() => _open = t))),
            const SizedBox(width: spaceSm),
            Expanded(child: _timeDropdown(tr('סוגרים ב-', 'Closes at'), 'court_settings_close', _close,
              kCourtTimes, (t) => setState(() => _close = t))),
          ]),
          const SizedBox(height: spaceLg),
          choiceLabel(tr('איפה המגרש?', 'Where is the court?')),
          appTextField(
            controller: _addressCtrl,
            label: tr('כתובת, למשל: פאולוס השישי 12, נצרת', 'Address, e.g. 12 Main St, Nazareth'),
            icon: Icons.place_outlined,
            identifier: 'court_settings_address',
          ),
          const SizedBox(height: spaceSm),
          appTextField(
            controller: _mapsCtrl,
            label: tr('קישור מ-Waze או Google Maps (לא חובה)', 'Waze or Google Maps link (optional)'),
            icon: Icons.link,
            keyboardType: TextInputType.url,
            identifier: 'court_settings_maps',
          ),
          const SizedBox(height: 4),
          Text(tr('השחקנים יקבלו כפתור "נווט" ב-Waze וב-Google Maps.', 'Players get a "Navigate" button for Waze and Google Maps.'),
            style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: spaceLg),
          choiceLabel(tr('מה יש במגרש?', 'What does the court have?')),
          Semantics(identifier: 'court_settings_amenities', container: true, child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in kAmenities.entries)
              FilterChip(
                selected: _amenities.contains(e.key),
                onSelected: (v) => setState(() => v ? _amenities.add(e.key) : _amenities.remove(e.key)),
                avatar: Icon(e.value.$3, size: 16, color: _amenities.contains(e.key) ? onAccent : accentGreen),
                label: Text(tr(e.value.$1, e.value.$2)),
                showCheckmark: false,
                selectedColor: accentGreen,
                backgroundColor: cardColor,
                labelStyle: TextStyle(color: _amenities.contains(e.key) ? onAccent : textPrimary, fontWeight: FontWeight.w700),
                side: BorderSide(color: _amenities.contains(e.key) ? accentGreen : borderColor),
              ),
          ])),
        ];
        return Center(child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: wide ? 1100 : 520),
          child: Form(key: _formKey, child: ListView(padding: const EdgeInsets.all(spaceMd), children: [
            if (wide)
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: colA)),
                const SizedBox(width: spaceXl),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: colB)),
              ])
            else ...[...colA, const SizedBox(height: spaceLg), ...colB],
          if (_error.isNotEmpty) ...[
            const SizedBox(height: spaceSm),
            Text(_error, style: TextStyle(color: colorError, fontWeight: FontWeight.w700)),
          ],
          const SizedBox(height: spaceLg),
          appPrimaryButton(
            label: _saving ? tr('שומר...', 'Saving...') : tr('שמור', 'Save'),
            icon: _saving ? null : Icons.check_rounded,
            onPressed: _saving ? null : _save,
            identifier: 'court_settings_save',
          ),
          const SizedBox(height: spaceSm),
          adminHint(tr('שינוי אורך ההזמנה או השעות לא משנה הזמנות שכבר נקבעו.', "Changing the length or hours doesn't change existing bookings.")),
          const SizedBox(height: spaceXl),
          choiceLabel(tr('תמונות המגרש', 'Court photos')),
          CourtPhotosEditor(courtId: widget.court['id'] as String),
          const SizedBox(height: spaceXl),
          ])),
        ));
      }),
    );
  }
}
