import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/court_photos.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../widgets/court_info.dart';
import '../widgets/design/design.dart';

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
    if (_loading) return const Skeleton.card(height: 160);
    final canAdd = _thumbs.length < kMaxCourtPhotos && !_busy;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      GridView.count(
        crossAxisCount: MediaQuery.of(context).size.width >= 1000 ? 4 : 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: AppSpace.s12,
        crossAxisSpacing: AppSpace.s12,
        childAspectRatio: 4 / 3,
        children: [
          for (var i = 0; i < _thumbs.length; i++)
            Semantics(identifier: 'court_photo_$i', container: true, child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: Stack(fit: StackFit.expand, children: [
                courtPhoto(_thumbs[i]),
                if (i == 0)
                  PositionedDirectional(top: AppSpace.s8, start: AppSpace.s8, child: _tag(tr('תמונה ראשית', 'Cover'),
                    fill: context.colors.accent, fg: context.colors.onAccent))
                else
                  PositionedDirectional(top: AppSpace.s8, start: AppSpace.s8, child: _tag(tr('הפוך לראשית', 'Make cover'),
                    fill: _onPhoto, fg: Colors.white, onTap: _busy ? null : () => _makeFirst(i))),
                PositionedDirectional(top: AppSpace.s4, end: AppSpace.s4, child: Material(
                  color: _onPhoto, shape: const CircleBorder(),
                  child: IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: tr('הסר תמונה', 'Remove the photo'),
                    onPressed: _busy ? null : () => _remove(i),
                    icon: const Icon(Icons.close_rounded, color: Colors.white, size: 18),
                  ),
                )),
              ]),
            )),
          if (_thumbs.length < kMaxCourtPhotos)
            Semantics(identifier: 'court_photo_add', button: true, container: true, child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.md),
              onTap: canAdd ? _add : null,
              child: Container(
                decoration: BoxDecoration(
                  color: context.colors.surface,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  border: Border.all(color: context.colors.border),
                ),
                child: Center(child: _busy
                    ? const CircularProgressIndicator()
                    : Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.add_a_photo_outlined, color: context.colors.textSecondary, size: AppSize.icon),
                        const SizedBox(height: AppSpace.s8),
                        Text(tr('הוסף תמונה', 'Add a photo'), style: context.text.label),
                      ])),
              ),
            )),
        ],
      ),
      const SizedBox(height: AppSpace.s8),
      Text(tr('עד $kMaxCourtPhotos תמונות. הראשונה מופיעה בכרטיס המגרש בדף הבית. התמונות נשמרות מיד.',
              'Up to $kMaxCourtPhotos photos. The first shows on the Home card. Photos save right away.'),
        style: uiText.label),
    ]);
  }

  /// Over a photo: dark at 60% in both themes, so white stays readable.
  static final Color _onPhoto = AppColors.dark.bg.withValues(alpha: 0.6);

  Widget _tag(String text, {required Color fill, required Color fg, VoidCallback? onTap}) => Material(
    color: fill,
    borderRadius: BorderRadius.circular(AppRadius.sm),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Padding(
        padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s8, vertical: AppSpace.s4),
        child: Text(text, style: context.text.caption.copyWith(color: fg)),
      ),
    ),
  );
}

/// A court's details: price, opening hours, booking length, payment, address
/// and photos. Opened by the court's admin, and by the owner from the courts
/// list, who can also rename the court ([canEditName]).
class CourtSettingsScreen extends StatefulWidget {
  final Map<String, dynamic> court;
  /// Shows the court's name as a field. Only for people the rules let
  /// change it (today the owner).
  final bool canEditName;
  const CourtSettingsScreen({super.key, required this.court, this.canEditName = false});
  @override State<CourtSettingsScreen> createState() => _CourtSettingsScreenState();
}

class _CourtSettingsScreenState extends State<CourtSettingsScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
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
    _nameCtrl = TextEditingController(text: '${c['name'] ?? ''}');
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
    _nameCtrl.dispose();
    _priceCtrl.dispose();
    _phoneCtrl.dispose();
    _addressCtrl.dispose();
    _mapsCtrl.dispose();
    _payboxCtrl.dispose();
    super.dispose();
  }

  Widget _timeDropdown(String label, String id, String value, List<String> items, ValueChanged<String> onChanged) =>
      AppDropdown<String>(label: label, semanticsId: id, value: value, options: [for (final t in items) (t, t)],
        onChanged: (v) { if (v != null) onChanged(v); });

  /// The line under a field that explains it.
  Widget _help(String text) => Padding(
    padding: const EdgeInsetsDirectional.only(top: AppSpace.s8),
    child: Text(text, style: context.text.label),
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
    final id = widget.court['id'] as String;
    final name = _nameCtrl.text.trim();
    final renamed = courtRenamed(widget.court, name, canEditName: widget.canEditName);
    setState(() => _saving = true);
    try {
      if (renamed) {
        await loadCatalog();
        if (courtNameTaken(name, exceptId: id)) {
          if (mounted) {
            setState(() {
              _saving = false;
              _error = tr('כבר קיים מגרש בשם "$name". בחר שם אחר.', 'A court named "$name" already exists. Choose another name.');
            });
          }
          return;
        }
      }
      await FirebaseFirestore.instance.collection('stadiums').doc(id).update({
        if (renamed) 'name': name,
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
        content: Text(tr('נשמר', 'Saved')),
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
    const gap = SizedBox(height: AppSpace.s24);
    // Two columns side by side from 1000 wide (a computer, a big tablet), else one.
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    return Scaffold(
      appBar: AppTopBar(
        title: '',
        titleWidget: Semantics(identifier: 'court_settings_screen', container: true,
          child: Text('${tr('הגדרות', 'Settings')} · ${widget.court['name']}', style: context.text.h2, maxLines: 1, overflow: TextOverflow.ellipsis)),
        maxWidth: wide ? AppSize.wide : AppSize.column,
      ),
      body: Builder(builder: (context) {
        final colA = <Widget>[
          if (widget.canEditName) ...[
            AppTextField(
              controller: _nameCtrl,
              label: tr('שם המגרש', 'Court name'),
              prefixIcon: Icons.label_outline_rounded,
              semanticsId: 'court_settings_name',
              validator: (v) => (v ?? '').trim().isEmpty ? tr('כתוב שם למגרש', 'Enter a name for the court') : null,
            ),
            _help(tr('השחקנים רואים את השם כשהם מזמינים. הזמנות שכבר נקבעו נשארות עם השם הקודם.',
                    'Players see this name when they book. Bookings already made keep the old name.')),
            gap,
          ],
          AppTextField(
            controller: _phoneCtrl,
            label: tr('טלפון ליצירת קשר', 'Contact phone'),
            prefixIcon: Icons.phone_outlined,
            keyboardType: TextInputType.phone,
            semanticsId: 'court_settings_phone',
          ),
          _help(tr('שחקן שכבר הזמין היום ורוצה עוד שעה יתבקש להתקשר למספר הזה.',
                  'A player who already booked today and wants another time is asked to call this number.')),
          gap,
          AppTextField(
            controller: _priceCtrl,
            label: tr('מחיר לשעה (₪)', 'Price per hour (₪)'),
            prefixIcon: Icons.payments_outlined,
            keyboardType: TextInputType.number,
            semanticsId: 'court_settings_price',
            onChanged: (_) => setState(() {}),
            validator: (v) {
              final n = int.tryParse((v ?? '').trim());
              return (n == null || n <= 0) ? tr('כתוב מחיר במספרים, למשל 300', 'Enter a number, e.g. 300') : null;
            },
          ),
          gap,
          FieldLabel(tr('כמה זמן כל הזמנה?', 'How long is each booking?')),
          Semantics(identifier: 'court_settings_slot', container: true, child: AppChoice<int>(
            [for (final m in options) (m, slotLengthLabel(m))],
            _slotMinutes,
            (m) => setState(() => _slotMinutes = m),
          )),
          if (price != null && price > 0)
            _help(tr('מחיר להזמנה של ${slotLengthLabel(_slotMinutes)}: ₪${priceForSlot(price, _slotMinutes)}',
                    'Price for ${slotLengthLabel(_slotMinutes)}: ₪${priceForSlot(price, _slotMinutes)}')),
          gap,
          FieldLabel(tr('איך משלמים לך?', 'How do players pay you?')),
          RowGroup(children: [
            SwitchRow(
              icon: Icons.payments_outlined,
              title: tr('מזומן במגרש', 'Cash at the court'),
              value: _payCash,
              onChanged: (v) => setState(() => _payCash = v),
              semanticsId: 'court_settings_pay_cash',
            ),
            SwitchRow(
              icon: Icons.phone_iphone_rounded,
              title: 'PayBox',
              subtitle: tr('השחקן משלם מראש בקישור שלך', 'The player pays ahead with your link'),
              value: _payPaybox,
              onChanged: (v) => setState(() => _payPaybox = v),
              semanticsId: 'court_settings_pay_paybox',
            ),
          ]),
          if (_payPaybox) ...[
            const SizedBox(height: AppSpace.item),
            AppTextField(
              controller: _payboxCtrl,
              label: tr('קישור התשלום שלך מ-PayBox', 'Your PayBox payment link'),
              prefixIcon: Icons.link_rounded,
              keyboardType: TextInputType.url,
              forceLtr: true,
              semanticsId: 'court_settings_paybox_link',
            ),
          ],
          _help(tr('רק מי שמזמין משלם על כל ההזמנה. חברים שמצטרפים מתחשבנים איתו, לא איתך. כשהכסף אצלך, סמן "שולם" בהזמנה.',
                  'Only the person who books pays, for the whole booking. Friends who join settle with them, not you. When you have the money, mark the booking "paid".')),
          gap,
          FieldLabel(tr('כמה שחקנים בהזמנה אחת?', 'How many players per booking?')),
          AppStepper(
            value: _maxPlayers,
            min: 2,
            max: 30,
            label: (n) => tr('$n שחקנים', '$n players'),
            onChanged: (n) => setState(() => _maxPlayers = n),
            semanticsId: 'court_settings_players',
          ),
          _help(tr('ההזמנה מתמלאת כשמגיעים למספר הזה. ברירת מחדל: פאדל וטניס 4, כדורגל 15.',
                  'A booking is full at this number. Default: padel and tennis 4, football 15.')),
        ];
        final colB = <Widget>[
          Row(children: [
            Expanded(child: _timeDropdown(tr('פותחים ב-', 'Opens at'), 'court_settings_open', _open,
              kCourtTimes.where((t) => t != '00:00').toList(), (t) => setState(() => _open = t))),
            const SizedBox(width: AppSpace.item),
            Expanded(child: _timeDropdown(tr('סוגרים ב-', 'Closes at'), 'court_settings_close', _close,
              kCourtTimes, (t) => setState(() => _close = t))),
          ]),
          gap,
          AppTextField(
            controller: _addressCtrl,
            label: tr('כתובת', 'Address'),
            hint: tr('למשל: פאולוס השישי 12, נצרת', 'e.g. 12 Main St, Nazareth'),
            prefixIcon: Icons.place_outlined,
            semanticsId: 'court_settings_address',
          ),
          const SizedBox(height: AppSpace.s16),
          AppTextField(
            controller: _mapsCtrl,
            label: tr('קישור מ-Waze או Google Maps (לא חובה)', 'Waze or Google Maps link (optional)'),
            prefixIcon: Icons.link_rounded,
            keyboardType: TextInputType.url,
            forceLtr: true,
            semanticsId: 'court_settings_maps',
          ),
          _help(tr('השחקנים יקבלו כפתור "נווט" ב-Waze וב-Google Maps.', 'Players get a "Navigate" button for Waze and Google Maps.')),
          gap,
          FieldLabel(tr('מה יש במגרש?', 'What does the court have?')),
          Semantics(identifier: 'court_settings_amenities', container: true, child: Wrap(spacing: AppSpace.s8, children: [
            for (final e in kAmenities.entries)
              AppChip(
                label: tr(e.value.$1, e.value.$2),
                icon: e.value.$3,
                selected: _amenities.contains(e.key),
                onTap: () => setState(() => _amenities.contains(e.key) ? _amenities.remove(e.key) : _amenities.add(e.key)),
              ),
          ])),
        ];
        return Form(key: _formKey, child: PageList(maxWidth: wide ? AppSize.wide : AppSize.column, top: AppSpace.s16, children: [
          if (wide)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: colA)),
              const SizedBox(width: AppSpace.s32),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: colB)),
            ])
          else ...[...colA, gap, ...colB],
          gap,
          if (_error.isNotEmpty) ...[
            AppNotice(text: _error, tone: StatusTone.danger, icon: Icons.error_outline_rounded),
            const SizedBox(height: AppSpace.item),
          ],
          ButtonWidth(child: PrimaryButton(label: tr('שמור', 'Save'), loading: _saving, onPressed: _save, semanticsId: 'court_settings_save')),
          _help(tr('שינוי אורך ההזמנה או השעות לא משנה הזמנות שכבר נקבעו.', "Changing the length or hours doesn't change existing bookings.")),
          const SizedBox(height: AppSpace.section),
          SectionHeader(title: tr('תמונות המגרש', 'Court photos')),
          const SizedBox(height: AppSpace.item),
          CourtPhotosEditor(courtId: widget.court['id'] as String),
        ]));
      }),
    );
  }
}
