import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../school/school_logic.dart';
import 'crm_logic.dart';
import '../theme/colors.dart';
import '../services/catalog.dart';
import '../services/contact_share.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/adaptive_grid.dart';
import '../school/school_admin.dart';
import '../widgets/design/design.dart';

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
  String? _tag;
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

  Widget _chip(String id, String label, bool selected, VoidCallback onTap) => Padding(
    padding: const EdgeInsetsDirectional.only(end: AppSpace.s8),
    child: AppChip(semanticsId: id, label: label, selected: selected, onTap: onTap),
  );

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _cards,
      builder: (context, snap) {
        if (snap.hasError) return EmptyState(icon: Icons.error_outline_rounded, title: tr('שגיאה בטעינה', "Couldn't load"));
        if (!snap.hasData) return const SkeletonList();
        final now = DateTime.now();
        final all = snap.data!.docs.map((d) => {...d.data(), 'id': d.id}).toList();
        if (all.isEmpty) {
          return EmptyState(
            icon: Icons.people_alt_outlined,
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
            && (_tag == null || ((c['tags'] as List?) ?? const []).contains(_tag))
            && (_sport == null || ((c['sports'] as List?) ?? const []).contains(_sport))).toList()
          ..sort((a, b) => ((b['lastVisit'] as String?) ?? '').compareTo((a['lastVisit'] as String?) ?? ''));
        final withPhone = shown.where((c) => ((c['phone'] as String?) ?? '').isNotEmpty).toList();

        return PageList(maxWidth: AppSize.wide, top: AppSpace.s16, children: [
            AppTextField(
              controller: _search,
              label: tr('חיפוש לפי שם או טלפון', 'Search by name or phone'),
              prefixIcon: Icons.search_rounded,
              semanticsId: 'crm_search',
            ),
            const SizedBox(height: AppSpace.s8),
            SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
              _chip('crm_seg_all', tr('הכל (${all.length})', 'All (${all.length})'), _segment == null, () => setState(() => _segment = null)),
              for (final s in kSegments)
                _chip('crm_seg_$s', '${segmentLabel(s)} (${segs.values.where((x) => x.contains(s)).length})', _segment == s,
                  () => setState(() => _segment = _segment == s ? null : s)),
            ])),
            if (tags.isNotEmpty || sports.length > 1) ...[
              const SizedBox(height: AppSpace.s8),
              SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
                for (final t in tags) _chip('crm_tag_$t', '#$t', _tag == t, () => setState(() => _tag = _tag == t ? null : t)),
                if (sports.length > 1)
                  for (final s in sports) _chip('crm_sport_$s', sportLabel(s), _sport == s, () => setState(() => _sport = _sport == s ? null : s)),
              ])),
            ],
            const SizedBox(height: AppSpace.s12),
            Row(children: [
              Expanded(child: Text(tr('${shown.length} לקוחות', '${shown.length} customers'),
                style: uiText.bodyStrong.copyWith(color: textSecondary))),
              if (withPhone.isNotEmpty)
                GhostButton(semanticsId: 'crm_bulk_message', label: tr('הודעה ל-${withPhone.length}', 'Message ${withPhone.length}'), icon: Icons.chat_bubble_outline_rounded, onPressed: () => navigateTo(context, CrmBulkMessageScreen(
                    customers: withPhone,
                    title: _segment == null ? tr('${withPhone.length} לקוחות', '${withPhone.length} customers') : segmentLabel(_segment!),
                    segment: _segment,
                  ))),
            ]),
            const SizedBox(height: AppSpace.s8),
            if (shown.isEmpty)
              Padding(padding: const EdgeInsetsDirectional.only(top: AppSpace.s24), child: EmptyState(icon: Icons.search_off_rounded, title: tr('אין לקוחות שמתאימים', 'No matching customers')))
            else
              AdaptiveGrid(children: [
                for (final c in shown) _CustomerCard(card: c, segments: segs[c['id']]!, readOnly: widget.readOnly),
              ]),
            const SizedBox(height: AppSpace.s32),
          ]);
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
    return StadiumCard(semanticsId: 'crm_customer_${card['id']}', onTap: () => navigateTo(context, CrmCustomerScreen(cardId: card['id'] as String, readOnly: readOnly)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                AppAvatar(name: _customerName(card), size: 40),
                const SizedBox(width: AppSpace.s12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_customerName(card), maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: uiText.bodyStrong),
                  Text([
                    if (((card['phone'] as String?) ?? '').isNotEmpty) card['phone'] as String,
                    if (last.isNotEmpty) tr('ביקור אחרון: ${agoLabel(last)}', 'Last visit: ${agoLabel(last)}'),
                  ].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText.label),
                ])),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text('${(card['bookings'] as num?) ?? 0}', style: uiText.h2),
                  Text(tr('הזמנות', 'bookings'), style: uiText.caption),
                ]),
              ]),
              if (segments.isNotEmpty || tags.isNotEmpty || debt > 0) ...[
                const SizedBox(height: AppSpace.s8),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  for (final s in kSegments.where(segments.contains))
                    schoolTag(s == kSegDebtor ? tr('חייב ₪${debt.round()}', 'Owes ₪${debt.round()}') : segmentLabel(s), segmentColor(s)),
                  for (final t in tags) schoolTag('#$t', textSecondary),
                ]),
              ],
            ]));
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
      title: Text(tr('תגית חדשה', 'New tag')),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final s in kTagSuggestions.where((s) => !current.contains(s)))
            AppChip(label: s, onTap: () => Navigator.pop(ctx, s)),
        ]),
        const SizedBox(height: AppSpace.s12),
        AppTextField(controller: ctrl, label: tr('או כתוב תגית', 'Or type a tag'), prefixIcon: Icons.sell_outlined, semanticsId: 'crm_tag_new',
          onSubmitted: (v) => Navigator.pop(ctx, v)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ביטול', 'Cancel'))),
        TextButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(tr('הוסף', 'Add'))),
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
      appBar: schoolAppBar(tr('כרטיס לקוח', 'Customer'), 'crm_customer_screen', maxWidth: AppSize.column),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: _ref.snapshots(),
        builder: (context, snap) {
          if (snap.hasError) return EmptyState(icon: Icons.error_outline_rounded, title: tr('שגיאה בטעינה', "Couldn't load"));
          final c = snap.data?.data();
          if (c == null) return const SkeletonList();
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
          final details = [
            for (final (icon, label, value) in [
              (Icons.flag_outlined, tr('ביקור ראשון', 'First visit'), (c['firstVisit'] as String?) ?? ''),
              (Icons.history_rounded, tr('ביקור אחרון', 'Last visit'), agoLabel((c['lastVisit'] as String?) ?? '')),
              (Icons.stadium_outlined, tr('מגרש מועדף', 'Favorite court'), court),
              (Icons.schedule_rounded, tr('שעה מועדפת', 'Favorite time'), slotLabel),
              (Icons.sports_outlined, tr('ענפים', 'Sports'), ((c['sports'] as List?) ?? const []).cast<String>().map(sportLabel).join(', ')),
            ])
              if (value.isNotEmpty) InfoRow(icon: icon, label: label, value: value),
          ];
          return PageList(maxWidth: AppSize.column, top: AppSpace.s16, children: [
              Row(children: [
                AppAvatar(name: _customerName(c), size: 56),
                const SizedBox(width: AppSpace.s12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_customerName(c), style: uiText.h1),
                  if (phone.isNotEmpty) Text(phone, textDirection: TextDirection.ltr, style: uiText.body.copyWith(color: textSecondary)),
                  if (((c['userId'] as String?) ?? '').isEmpty)
                    Text(tr('בלי חשבון באפליקציה (הזמנות ידניות)', 'No app account (hand-entered bookings)'), style: uiText.label),
                ])),
                if (phone.isNotEmpty) ...[
                  IconButton(tooltip: tr('התקשר', 'Call'), onPressed: () => openExternalLink(context, Uri.parse('tel:$phone')),
                    icon: Icon(Icons.phone_outlined, color: context.colors.textSecondary)),
                  IconButton(tooltip: 'WhatsApp', onPressed: () => openExternalLink(context, waLink(phone, tr('היי {name}', 'Hi {name}'), name: (c['name'] as String?) ?? '')),
                    icon: const BrandLogo(Brand.whatsapp)),
                ],
              ]),
              if (segs.isNotEmpty) ...[
                const SizedBox(height: AppSpace.s8),
                Wrap(spacing: 6, children: [for (final s in kSegments.where(segs.contains)) schoolTag(segmentLabel(s), segmentColor(s))]),
              ],
              const SizedBox(height: AppSpace.s16),
              AdaptiveGrid(equalHeights: true, minItemWidth: 160, maxColumns: 3, children: [
                for (final (value, label, tone) in [
                  ('${(c['bookings'] as num?) ?? 0}', tr('הזמנות', 'Bookings'), StatusTone.neutral),
                  ('${(c['joined'] as num?) ?? 0}', tr('הצטרף למשחקים', 'Games joined'), StatusTone.neutral),
                  ('${(c['cancellations'] as num?) ?? 0}', tr('ביטולים', 'Cancellations'), StatusTone.neutral),
                  ('₪${((c['totalPaid'] as num?) ?? 0).round()}', tr('שילם בסך הכול', 'Paid in all'), StatusTone.neutral),
                  ('₪${((c['debt'] as num?) ?? 0).round()}', tr('חוב פתוח', 'Open debt'), ((c['debt'] as num?) ?? 0) > 0 ? StatusTone.danger : StatusTone.neutral),
                  ('₪${((c['storeSpent'] as num?) ?? 0).round()}', tr('קנה בחנות', 'Store purchases'), StatusTone.neutral),
                ])
                  StatTile(value: value, label: label, tone: tone),
              ]),
              const SizedBox(height: AppSpace.s16),
              if (details.isNotEmpty) RowGroup(children: details),
              const SizedBox(height: AppSpace.s24),
              FieldLabel(tr('תגיות', 'Tags')),
              Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                for (final t in tags)
                  InputChip(
                    label: Text('#$t'),
                    onDeleted: widget.readOnly ? null : () => _setTags(tags.where((x) => x != t).toList()),
                  ),
                if (!widget.readOnly)
                  AppChip(semanticsId: 'crm_tag_add', label: tr('תגית', 'Tag'), icon: Icons.add_rounded, onTap: () => _addTag(tags)),
              ]),
              const SizedBox(height: AppSpace.s24),
              FieldLabel(tr('הערות (רק מנהלי המקום רואים)', 'Notes (only your venue admins see these)')),
              schoolMultiline(_notes, tr('למשל: תמיד מאחר, לבקש מקדמה', 'e.g. always late, ask for a deposit'), 'crm_notes'),
              if (!widget.readOnly) ...[
                const SizedBox(height: AppSpace.s8),
                Align(alignment: AlignmentDirectional.centerEnd, child: GhostButton(label: _saving ? tr('שומר...', 'Saving...') : tr('שמור הערות', 'Save notes'), icon: Icons.check_rounded, onPressed: _saving ? null : _saveNotes)),
              ],
              if (visits.isNotEmpty) ...[
                const SizedBox(height: AppSpace.s24),
                FieldLabel(tr('ביקורים אחרונים', 'Recent visits')),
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
              const SizedBox(height: AppSpace.s32),
            ]);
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
      appBar: schoolAppBar(tr('הודעה ל${widget.title}', 'Message: ${widget.title}'), 'crm_bulk_screen', maxWidth: 600),
      body: PageList(maxWidth: 600, top: AppSpace.s16, children: [
          AppNotice(tone: StatusTone.info, text: tr('{name} יוחלף בשם הפרטי של כל לקוח. וואטסאפ נפתח לכל אחד בתורו, ואתה לוחץ "שלח". בלי עלות.',
              "{name} becomes each customer's first name. WhatsApp opens for each one in turn and you tap Send. No cost.")),
          const SizedBox(height: AppSpace.s16),
          schoolMultiline(_text, tr('ההודעה', 'Message'), 'crm_bulk_text'),
          const SizedBox(height: AppSpace.s16),
          LinearProgressIndicator(value: total == 0 ? 0 : _next / total, minHeight: 8, backgroundColor: context.colors.border, color: context.colors.accent),
          const SizedBox(height: AppSpace.s8),
          Text(tr('נשלח ל-$_next מתוך $total', '$_next of $total opened'), style: uiText.body.copyWith(color: textSecondary)),
          const SizedBox(height: AppSpace.s12),
          done
              ? AppNotice(tone: StatusTone.accent, icon: Icons.check_rounded, text: tr('סיימת', 'All done'))
              : BrandButton(
                  brand: Brand.whatsapp,
                  semanticsId: 'crm_bulk_next',
                  label: tr('פתח וואטסאפ ל${_customerName(current!)} (${_next + 1}/$total)', 'Open WhatsApp: ${_customerName(current)} (${_next + 1}/$total)'),
                  onPressed: _openNext,
                ),
          if (!done && _next > 0)
            GhostButton(label: tr('דלג על ${_customerName(current!)}', 'Skip ${_customerName(current)}'), onPressed: () => setState(() => _next++)),
          const SizedBox(height: AppSpace.s12),
          CompactButton(semanticsId: 'crm_bulk_copy', label: tr('העתק את כל המספרים', 'Copy all numbers'), icon: Icons.copy_rounded, onPressed: () async {
              await Clipboard.setData(ClipboardData(text: widget.customers.map((c) => c['phone'] as String).join('\n')));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('$total מספרים הועתקו', '$total numbers copied'))));
              }
            }),
          const SizedBox(height: AppSpace.s24),
          RowGroup(children: [
            for (var i = 0; i < total; i++)
              AppRow(
                leading: Icon(i < _next ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, size: AppSize.icon,
                  color: i < _next ? context.colors.accentText : context.colors.textSecondary),
                title: _customerName(widget.customers[i]),
                subtitle: '\u2066${widget.customers[i]['phone']}\u2069',
              ),
          ]),
        ]),
    );
  }
}
