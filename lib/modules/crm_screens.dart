import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../school/school_logic.dart';
import 'crm_logic.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/catalog.dart';
import '../services/contact_share.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/design_widgets.dart';
import '../school/school_admin.dart';

// ==================== CRM: "My customers" (venue admin) ====================
// A card per customer (venue_customers, built by the server from bookings):
// search, automatic segments, tags and sports filters, a WhatsApp message to
// a whole group, and per customer: numbers, notes and tags.

String segmentLabel(String s) => switch (s) {
  kSegRegular => tr('קבועים', 'Regulars'),
  kSegInactive => tr('נעלמו', 'Gone quiet'),
  kSegDebtor => tr('חייבים', 'Owe money'),
  _ => tr('חדשים', 'New'),
};

Color segmentColor(String s) => switch (s) {
  kSegRegular => accentGreen,
  kSegInactive => colorWarning,
  kSegDebtor => colorError,
  _ => colorInfo,
};

String _customerName(Map<String, dynamic> c) {
  final n = ((c['name'] as String?) ?? '').trim();
  return n.isNotEmpty ? n : (((c['phone'] as String?) ?? '').isNotEmpty ? c['phone'] as String : tr('לקוח', 'Customer'));
}

/// "Today", "Yesterday", "5 days ago", "3 weeks ago" ... from yyyy-MM-dd.
String agoLabel(String ymdStr) {
  final d = parseYmd(ymdStr);
  if (d == null) return '';
  final now = DateTime.now();
  final days = DateTime(now.year, now.month, now.day).difference(d).inDays;
  if (days <= 0) return tr('היום', 'Today');
  if (days == 1) return tr('אתמול', 'Yesterday');
  if (days < 14) return tr('לפני $days ימים', '$days days ago');
  if (days < 60) return tr('לפני ${days ~/ 7} שבועות', '${days ~/ 7} weeks ago');
  return tr('לפני ${days ~/ 30} חודשים', '${days ~/ 30} months ago');
}

const List<String> kTagSuggestions = ['VIP', 'קבוע', 'מבטל ברגע האחרון', 'מאחר', 'משלם מראש'];

class CrmHome extends StatefulWidget {
  final String venueId;
  final bool readOnly;
  const CrmHome({super.key, required this.venueId, this.readOnly = false});
  @override State<CrmHome> createState() => _CrmHomeState();
}

class _CrmHomeState extends State<CrmHome> {
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _cards;
  final _search = TextEditingController();
  String _q = '';
  String? _segment;
  String? schoolTag;
  String? _sport;

  @override
  void initState() {
    super.initState();
    _cards = schoolDb.collection('venue_customers').where('venueId', isEqualTo: widget.venueId).snapshots();
    _search.addListener(() {
      if (_search.text != _q) setState(() => _q = _search.text);
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Widget _chip(String id, String label, bool selected, VoidCallback onTap, {Color? color}) => Padding(
    padding: const EdgeInsetsDirectional.only(end: 6),
    child: Semantics(identifier: id, button: true, selected: selected, container: true, child: ChoiceChip(
      selected: selected,
      onSelected: (_) => onTap(),
      label: Text(label),
      showCheckmark: false,
      selectedColor: color ?? accentGreen,
      backgroundColor: cardColor,
      labelStyle: TextStyle(color: selected ? onAccent : textPrimary, fontWeight: FontWeight.w800, fontSize: 13),
      side: BorderSide(color: selected ? (color ?? accentGreen) : borderColor),
    )),
  );

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _cards,
      builder: (context, snap) {
        if (snap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
        if (!snap.hasData) return appLoading();
        final now = DateTime.now();
        final all = snap.data!.docs.map((d) => {...d.data(), 'id': d.id}).toList();
        if (all.isEmpty) {
          return appEmptyState(
            icon: Icons.people_alt_rounded,
            title: tr('עוד אין לקוחות', 'No customers yet'),
            subtitle: tr('כל מי שמזמין או מצטרף למשחק אצלך יופיע כאן אוטומטית. כשמדליקים את המודול, הלקוחות הקיימים נטענים תוך כמה דקות.',
                'Everyone who books or joins a game here shows up automatically. Existing customers load within a few minutes of turning this on.'),
          );
        }
        final segs = {for (final c in all) c['id'] as String: segmentsOf(c, now)};
        final tags = <String>{for (final c in all) ...((c['tags'] as List?) ?? const []).cast<String>()}.toList()..sort();
        final sports = <String>{for (final c in all) ...((c['sports'] as List?) ?? const []).cast<String>()}.toList()..sort();
        final shown = all.where((c) =>
            customerMatches(c, _q)
            && (_segment == null || segs[c['id']]!.contains(_segment))
            && (schoolTag == null || ((c['tags'] as List?) ?? const []).contains(schoolTag))
            && (_sport == null || ((c['sports'] as List?) ?? const []).contains(_sport))).toList()
          ..sort((a, b) => ((b['lastVisit'] as String?) ?? '').compareTo((a['lastVisit'] as String?) ?? ''));
        final withPhone = shown.where((c) => ((c['phone'] as String?) ?? '').isNotEmpty).toList();

        return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: kAdminMaxWidth), child: ListView(
          padding: const EdgeInsets.all(spaceMd),
          children: [
            appTextField(
              controller: _search,
              label: tr('חיפוש לפי שם או טלפון', 'Search by name or phone'),
              icon: Icons.search_rounded,
              identifier: 'crm_search',
            ),
            const SizedBox(height: spaceXs),
            SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
              _chip('crm_seg_all', tr('הכל (${all.length})', 'All (${all.length})'), _segment == null, () => setState(() => _segment = null)),
              for (final s in kSegments)
                _chip('crm_seg_$s', '${segmentLabel(s)} (${segs.values.where((x) => x.contains(s)).length})', _segment == s,
                  () => setState(() => _segment = _segment == s ? null : s), color: segmentColor(s)),
            ])),
            if (tags.isNotEmpty || sports.length > 1) ...[
              const SizedBox(height: spaceXs),
              SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
                for (final t in tags) _chip('crm_tag_$t', '#$t', schoolTag == t, () => setState(() => schoolTag = schoolTag == t ? null : t), color: accentTeal),
                if (sports.length > 1)
                  for (final s in sports) _chip('crm_sport_$s', sportLabel(s), _sport == s, () => setState(() => _sport = _sport == s ? null : s), color: colorInfo),
              ])),
            ],
            const SizedBox(height: spaceSm),
            Row(children: [
              Expanded(child: Text(tr('${shown.length} לקוחות', '${shown.length} customers'),
                style: TextStyle(color: textSecondary, fontWeight: FontWeight.w700))),
              if (withPhone.isNotEmpty)
                Semantics(identifier: 'crm_bulk_message', button: true, container: true, child: TextButton.icon(
                  onPressed: () => navigateTo(context, CrmBulkMessageScreen(
                    customers: withPhone,
                    title: _segment == null ? tr('${withPhone.length} לקוחות', '${withPhone.length} customers') : segmentLabel(_segment!),
                    segment: _segment,
                  )),
                  icon: const Icon(Icons.chat_rounded, color: Color(0xFF25D366)),
                  label: Text(tr('הודעה ל-${withPhone.length}', 'Message ${withPhone.length}'),
                    style: const TextStyle(color: Color(0xFF25D366), fontWeight: FontWeight.w900)),
                )),
            ]),
            const SizedBox(height: spaceXs),
            if (shown.isEmpty)
              Padding(padding: const EdgeInsets.only(top: spaceLg), child: appEmptyState(icon: Icons.search_off_rounded, title: tr('אין לקוחות שמתאימים', 'No matching customers')))
            else
              AdaptiveGrid(children: [
                for (final c in shown) _CustomerCard(card: c, segments: segs[c['id']]!, readOnly: widget.readOnly),
              ]),
            const SizedBox(height: spaceXl),
          ],
        )));
      },
    );
  }
}

class _CustomerCard extends StatelessWidget {
  final Map<String, dynamic> card;
  final Set<String> segments;
  final bool readOnly;
  const _CustomerCard({required this.card, required this.segments, required this.readOnly});

  @override
  Widget build(BuildContext context) {
    final debt = (card['debt'] as num?) ?? 0;
    final last = (card['lastVisit'] as String?) ?? '';
    final tags = ((card['tags'] as List?) ?? const []).cast<String>();
    return Semantics(
      identifier: 'crm_customer_${card['id']}',
      button: true,
      container: true,
      child: Material(
        color: cardColor,
        borderRadius: BorderRadius.circular(radiusXl),
        child: InkWell(
          borderRadius: BorderRadius.circular(radiusXl),
          onTap: () => navigateTo(context, CrmCustomerScreen(cardId: card['id'] as String, readOnly: readOnly)),
          child: Container(
            padding: const EdgeInsets.all(spaceMd),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(radiusXl), border: Border.all(color: borderColor)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: accentGreen.withValues(alpha: 0.15),
                  child: Text(_customerName(card).characters.first, style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900)),
                ),
                const SizedBox(width: spaceSm),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_customerName(card), maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: textPrimary, fontSize: 15, fontWeight: FontWeight.w900)),
                  Text([
                    if (((card['phone'] as String?) ?? '').isNotEmpty) card['phone'] as String,
                    if (last.isNotEmpty) tr('ביקור אחרון: ${agoLabel(last)}', 'Last visit: ${agoLabel(last)}'),
                  ].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textSecondary, fontSize: 12)),
                ])),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text('${(card['bookings'] as num?) ?? 0}', style: TextStyle(color: textPrimary, fontSize: 18, fontWeight: FontWeight.w900)),
                  Text(tr('הזמנות', 'bookings'), style: TextStyle(color: textSecondary, fontSize: 11)),
                ]),
              ]),
              if (segments.isNotEmpty || tags.isNotEmpty || debt > 0) ...[
                const SizedBox(height: spaceXs),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  for (final s in kSegments.where(segments.contains))
                    schoolTag(s == kSegDebtor ? tr('חייב ₪${debt.round()}', 'Owes ₪${debt.round()}') : segmentLabel(s), segmentColor(s)),
                  for (final t in tags) schoolTag('#$t', accentTeal),
                ]),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

class CrmCustomerScreen extends StatefulWidget {
  final String cardId;
  final bool readOnly;
  const CrmCustomerScreen({super.key, required this.cardId, this.readOnly = false});
  @override State<CrmCustomerScreen> createState() => _CrmCustomerScreenState();
}

class _CrmCustomerScreenState extends State<CrmCustomerScreen> {
  final _notes = TextEditingController();
  bool _loaded = false;
  bool _saving = false;

  DocumentReference<Map<String, dynamic>> get _ref => schoolDb.collection('venue_customers').doc(widget.cardId);

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _saveNotes() async {
    setState(() => _saving = true);
    try {
      await _ref.update({'notes': _notes.text.trim(), 'notesUpdatedAt': FieldValue.serverTimestamp()}).timeout(const Duration(seconds: 15));
      if (mounted) schoolSaved(context);
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _setTags(List<String> tags) async {
    try {
      await _ref.update({'tags': tags}).timeout(const Duration(seconds: 15));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  Future<void> _addTag(List<String> current) async {
    final ctrl = TextEditingController();
    final tag = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: cardColor,
      title: Text(tr('תגית חדשה', 'New tag'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final s in kTagSuggestions.where((s) => !current.contains(s)))
            ActionChip(onPressed: () => Navigator.pop(ctx, s), label: Text(s), backgroundColor: cardColor, side: BorderSide(color: borderColor),
              labelStyle: TextStyle(color: textPrimary, fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: spaceSm),
        appTextField(controller: ctrl, label: tr('או כתוב תגית', 'Or type a tag'), icon: Icons.sell_outlined, identifier: 'crm_tag_new',
          onSubmitted: (v) => Navigator.pop(ctx, v)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ביטול', 'Cancel'))),
        TextButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(tr('הוסף', 'Add'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900))),
      ],
    ));
    ctrl.dispose();
    final t = (tag ?? '').trim();
    if (t.isEmpty || current.contains(t) || current.length >= 20) return;
    await _setTags([...current, t]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      appBar: schoolAppBar(tr('כרטיס לקוח', 'Customer'), 'crm_customer_screen'),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: _ref.snapshots(),
        builder: (context, snap) {
          if (snap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
          final c = snap.data?.data();
          if (c == null) return appLoading();
          if (!_loaded) {
            _notes.text = (c['notes'] as String?) ?? '';
            _loaded = true;
          }
          final now = DateTime.now();
          final segs = segmentsOf(c, now);
          final phone = (c['phone'] as String?) ?? '';
          final tags = ((c['tags'] as List?) ?? const []).cast<String>();
          final court = (stadiumById((c['favoriteCourt'] as String?) ?? '')?['name'] as String?) ?? '';
          final slot = ((c['favoriteSlot'] as String?) ?? '').split(' ');
          final slotLabel = slot.length == 2 && int.tryParse(slot[0]) != null ? '${tr('יום', '')} ${dayShort(int.parse(slot[0]))} ${slot[1]}'.trim() : '';
          final visits = ((c['visits'] as List?) ?? const []).cast<String>();
          Widget info(IconData icon, String label, String value) => value.isEmpty ? const SizedBox.shrink() : Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(children: [
              Icon(icon, size: 18, color: textSecondary),
              const SizedBox(width: 8),
              Text('$label: ', style: TextStyle(color: textSecondary, fontSize: 14)),
              Expanded(child: Text(value, style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w700))),
            ]),
          );
          return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: ListView(
            padding: const EdgeInsets.all(spaceMd),
            children: [
              Row(children: [
                CircleAvatar(radius: 28, backgroundColor: accentGreen.withValues(alpha: 0.15),
                  child: Text(_customerName(c).characters.first, style: TextStyle(color: accentGreen, fontSize: 22, fontWeight: FontWeight.w900))),
                const SizedBox(width: spaceSm),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_customerName(c), style: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900)),
                  if (phone.isNotEmpty) Text(phone, textDirection: TextDirection.ltr, style: TextStyle(color: textSecondary)),
                  if (((c['userId'] as String?) ?? '').isEmpty)
                    Text(tr('בלי חשבון באפליקציה (הזמנות ידניות)', 'No app account (hand-entered bookings)'), style: TextStyle(color: textTertiary, fontSize: 12)),
                ])),
                if (phone.isNotEmpty) ...[
                  IconButton(tooltip: tr('התקשר', 'Call'), onPressed: () => openExternalLink(context, Uri.parse('tel:$phone')),
                    icon: Icon(Icons.phone_rounded, color: accentGreen)),
                  IconButton(tooltip: 'WhatsApp', onPressed: () => openExternalLink(context, waLink(phone, tr('היי {name}', 'Hi {name}'), name: (c['name'] as String?) ?? '')),
                    icon: const Icon(Icons.chat_rounded, color: Color(0xFF25D366))),
                ],
              ]),
              if (segs.isNotEmpty) ...[
                const SizedBox(height: spaceXs),
                Wrap(spacing: 6, children: [for (final s in kSegments.where(segs.contains)) schoolTag(segmentLabel(s), segmentColor(s))]),
              ],
              const SizedBox(height: spaceMd),
              AdaptiveGrid(children: [
                adminStatTile('${(c['bookings'] as num?) ?? 0}', tr('הזמנות', 'Bookings'), Icons.event_available_rounded, accentGreen),
                adminStatTile('${(c['joined'] as num?) ?? 0}', tr('הצטרף למשחקים', 'Games joined'), Icons.group_add_rounded, colorInfo),
                adminStatTile('${(c['cancellations'] as num?) ?? 0}', tr('ביטולים', 'Cancellations'), Icons.event_busy_rounded, colorWarning),
                adminStatTile('₪${((c['totalPaid'] as num?) ?? 0).round()}', tr('שילם בסך הכול', 'Paid in all'), Icons.payments_rounded, accentTeal),
                adminStatTile('₪${((c['debt'] as num?) ?? 0).round()}', tr('חוב פתוח', 'Open debt'), Icons.money_off_rounded, colorError),
                adminStatTile('₪${((c['storeSpent'] as num?) ?? 0).round()}', tr('קנה בחנות', 'Store purchases'), Icons.storefront_rounded, accentAmber),
              ]),
              const SizedBox(height: spaceMd),
              info(Icons.flag_outlined, tr('ביקור ראשון', 'First visit'), (c['firstVisit'] as String?) ?? ''),
              info(Icons.history_rounded, tr('ביקור אחרון', 'Last visit'), agoLabel((c['lastVisit'] as String?) ?? '')),
              info(Icons.stadium_outlined, tr('מגרש מועדף', 'Favorite court'), court),
              info(Icons.schedule_rounded, tr('שעה מועדפת', 'Favorite time'), slotLabel),
              info(Icons.sports_rounded, tr('ענפים', 'Sports'), ((c['sports'] as List?) ?? const []).cast<String>().map(sportLabel).join(', ')),
              const SizedBox(height: spaceLg),
              choiceLabel(tr('תגיות', 'Tags')),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final t in tags)
                  InputChip(
                    label: Text('#$t'),
                    onDeleted: widget.readOnly ? null : () => _setTags(tags.where((x) => x != t).toList()),
                    backgroundColor: accentTeal.withValues(alpha: 0.10),
                    side: BorderSide(color: accentTeal.withValues(alpha: 0.5)),
                    labelStyle: TextStyle(color: accentTeal, fontWeight: FontWeight.w800),
                  ),
                if (!widget.readOnly)
                  Semantics(identifier: 'crm_tag_add', button: true, container: true, child: ActionChip(
                    onPressed: () => _addTag(tags),
                    avatar: Icon(Icons.add_rounded, size: 18, color: accentGreen),
                    label: Text(tr('תגית', 'Tag')),
                    backgroundColor: cardColor,
                    labelStyle: TextStyle(color: accentGreen, fontWeight: FontWeight.w800),
                    side: BorderSide(color: accentGreen.withValues(alpha: 0.6)),
                  )),
              ]),
              const SizedBox(height: spaceLg),
              choiceLabel(tr('הערות (רק מנהלי המקום רואים)', 'Notes (only your venue admins see these)')),
              schoolMultiline(_notes, tr('למשל: תמיד מאחר, לבקש מקדמה', 'e.g. always late, ask for a deposit'), 'crm_notes'),
              if (!widget.readOnly) ...[
                const SizedBox(height: spaceXs),
                Align(alignment: AlignmentDirectional.centerEnd, child: TextButton.icon(
                  onPressed: _saving ? null : _saveNotes,
                  icon: Icon(Icons.check_rounded, color: accentGreen),
                  label: Text(_saving ? tr('שומר...', 'Saving...') : tr('שמור הערות', 'Save notes'),
                    style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900)),
                )),
              ],
              if (visits.isNotEmpty) ...[
                const SizedBox(height: spaceLg),
                choiceLabel(tr('ביקורים אחרונים', 'Recent visits')),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final v in visits.take(20))
                    Builder(builder: (_) {
                      final d = parseYmd(v);
                      final ahead = d != null && d.isAfter(DateTime(now.year, now.month, now.day));
                      return schoolTag(d == null ? v : '${dayShort(d.weekday)} ${d.day}/${d.month}${d.year != now.year ? '/${d.year % 100}' : ''}',
                        ahead ? colorInfo : textSecondary);
                    }),
                ]),
              ],
              const SizedBox(height: spaceXl),
            ],
          )));
        },
      ),
    );
  }
}

/// One WhatsApp message to a group: opens each customer's chat in turn
/// (no paid messaging), or copies all the numbers.
class CrmBulkMessageScreen extends StatefulWidget {
  final List<Map<String, dynamic>> customers;
  final String title;
  final String? segment;
  const CrmBulkMessageScreen({super.key, required this.customers, required this.title, this.segment});
  @override State<CrmBulkMessageScreen> createState() => _CrmBulkMessageScreenState();
}

class _CrmBulkMessageScreenState extends State<CrmBulkMessageScreen> {
  late final TextEditingController _text;
  int _next = 0;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: switch (widget.segment) {
      kSegInactive => tr('היי {name}, מתגעגעים אליך במגרש! השבוע יש שעות פנויות, נשמח לראות אותך 💪', "Hi {name}, we miss you at the court! There are free times this week, hope to see you 💪"),
      kSegDebtor => tr('היי {name}, נשאר תשלום פתוח על הזמנה אצלנו. אפשר להסדיר בביקור הבא או ב-PayBox. תודה!', 'Hi {name}, there is an open payment for a booking with us. You can settle it on your next visit or with PayBox. Thanks!'),
      kSegNew => tr('היי {name}, תודה שהזמנת אצלנו! נשמח לראות אותך שוב 🙌', 'Hi {name}, thanks for booking with us! Hope to see you again 🙌'),
      kSegRegular => tr('היי {name}, תודה שאתה איתנו כל שבוע! 🙏', 'Hi {name}, thanks for being with us every week! 🙏'),
      _ => tr('היי {name}, ', 'Hi {name}, '),
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _openNext() async {
    if (_next >= widget.customers.length) return;
    final c = widget.customers[_next];
    await openExternalLink(context, waLink(c['phone'] as String, _text.text, name: (c['name'] as String?) ?? ''));
    if (mounted) setState(() => _next++);
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.customers.length;
    final done = _next >= total;
    final current = done ? null : widget.customers[_next];
    return Scaffold(
      backgroundColor: bgColor,
      appBar: schoolAppBar(tr('הודעה ל${widget.title}', 'Message: ${widget.title}'), 'crm_bulk_screen'),
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 600), child: ListView(
        padding: const EdgeInsets.all(spaceMd),
        children: [
          adminHint(tr('{name} יוחלף בשם הפרטי של כל לקוח. וואטסאפ נפתח לכל אחד בתורו, ואתה לוחץ "שלח". בלי עלות.',
              "{name} becomes each customer's first name. WhatsApp opens for each one in turn and you tap Send. No cost.")),
          const SizedBox(height: spaceMd),
          schoolMultiline(_text, tr('ההודעה', 'Message'), 'crm_bulk_text'),
          const SizedBox(height: spaceMd),
          LinearProgressIndicator(value: total == 0 ? 0 : _next / total, minHeight: 8, backgroundColor: borderColor, color: const Color(0xFF25D366)),
          const SizedBox(height: 6),
          Text(tr('נשלח ל-$_next מתוך $total', '$_next of $total opened'), style: TextStyle(color: textSecondary)),
          const SizedBox(height: spaceSm),
          appPrimaryButton(
            label: done ? tr('סיימת', 'All done')
                : tr('פתח וואטסאפ ל${_customerName(current!)} (${_next + 1}/$total)', 'Open WhatsApp: ${_customerName(current)} (${_next + 1}/$total)'),
            icon: done ? Icons.check_rounded : Icons.chat_rounded,
            identifier: 'crm_bulk_next',
            onPressed: done ? null : _openNext,
          ),
          if (!done && _next > 0)
            TextButton(onPressed: () => setState(() => _next++), child: Text(tr('דלג על ${_customerName(current!)}', 'Skip ${_customerName(current)}'), style: TextStyle(color: textSecondary))),
          const SizedBox(height: spaceSm),
          Semantics(identifier: 'crm_bulk_copy', button: true, container: true, child: OutlinedButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: widget.customers.map((c) => c['phone'] as String).join('\n')));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('$total מספרים הועתקו', '$total numbers copied')), backgroundColor: accentGreen));
              }
            },
            icon: Icon(Icons.copy_rounded, color: colorInfo),
            label: Text(tr('העתק את כל המספרים', 'Copy all numbers'), style: TextStyle(color: colorInfo, fontWeight: FontWeight.w800)),
          )),
          const SizedBox(height: spaceLg),
          for (var i = 0; i < total; i++)
            ListTile(
              dense: true,
              leading: Icon(i < _next ? Icons.check_circle_rounded : Icons.radio_button_unchecked, color: i < _next ? const Color(0xFF25D366) : textTertiary),
              title: Text(_customerName(widget.customers[i]), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w700)),
              subtitle: Text(widget.customers[i]['phone'] as String, textDirection: TextDirection.ltr, style: TextStyle(color: textSecondary)),
            ),
        ],
      ))),
    );
  }
}
