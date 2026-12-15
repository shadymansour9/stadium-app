import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../excel_report.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../models/enums.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/errors.dart';
import '../services/export_service.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/booking_details_dialog.dart';
import '../widgets/design_widgets.dart';
import '../widgets/manual_booking_dialog.dart';
import '../widgets/no_show_button.dart';
import 'booking_types_screen.dart';
import 'stadium_image_screen.dart';
import '../school/school_admin.dart';

// ==================== ADMIN BOOK CARD (with cancel + phone) ====================
Widget _adminBookCard(Map<String,dynamic> b, {required String docId, required BuildContext context}) {
  final players = (b['players'] as List?)??[];
  final phone = b['phone'] as String? ?? '';
  final isManual = b['isManual'] == true;
  return GestureDetector(
    onTap: () => showBookingDetails(context, b, isAdmin: true, docId: docId),
    child: Container(margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(12), border: Border.all(color: isManual ? Colors.purple.withValues(alpha: 0.4) : borderColor)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(iconForType(b['bookingTypeIcon'] as String?), color: colorForType(b['bookingTypeColor'] as String?), size: 16),
          const SizedBox(width: 6),
          Expanded(child: Text(b['stadiumName']??'', style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900, fontSize: 14), overflow: TextOverflow.ellipsis)),
          if (isManual) Container(margin: const EdgeInsets.only(right: 6), padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2), decoration: BoxDecoration(color: Colors.purple.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(4)), child: const Text('MANUAL', style: TextStyle(color: Colors.purple, fontSize: 9, fontWeight: FontWeight.bold))),
          Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), decoration: BoxDecoration(color: accentAmber.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(6), border: Border.all(color: accentAmber.withValues(alpha: 0.3))), child: Text(b['bookingCode']??'', style: TextStyle(color: accentAmber, fontWeight: FontWeight.w900, letterSpacing: 2, fontSize: 12))),
          const SizedBox(width: 6),
          const Icon(Icons.info_outline, color: Colors.blue, size: 16),
        ]),
        const SizedBox(height: 6),
        Text('${b['userName']??''} • ${b['day']} ${b['date']} • ${b['time']}', style: TextStyle(color: textSecondary, fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
        if (phone.isNotEmpty) Row(children: [
          Icon(Icons.phone_outlined, color: accentGreen, size: 12),
          const SizedBox(width: 4),
          Expanded(child: Text(phone, style: TextStyle(color: accentGreen, fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis)),
        ]),
        const SizedBox(height: 4),
        Text('${players.length}/${b['maxPlayers'] ?? 15} ${tr('שחקנים','players')}', style: TextStyle(color: textSecondary, fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
        NoShowButton(docId: docId, booking: b),
      ])),
  );
}

class AdminStadiumTab extends StatefulWidget {
  final String stadiumName, stadiumId;
  final int price;
  /// Court admins manage bookings and the schedule only. Their rules don't
  /// cover booking types, images or training groups, so those tools are hidden.
  final bool limitedTools;
  final AdminTabMode mode;
  const AdminStadiumTab({super.key, required this.stadiumName, required this.stadiumId, required this.price, this.limitedTools = false, this.mode = AdminTabMode.full});
  @override State<AdminStadiumTab> createState() => _AdminStadiumTabState();
}
class _AdminStadiumTabState extends State<AdminStadiumTab> with SingleTickerProviderStateMixin {
  int _selDay = 0;
  // Court definition (for sport defaults). Football courts → unchanged paths.
  Map<String, dynamic>? get _court {
    for (final s in allStadiums) { if (s['id'] == widget.stadiumId) return s; }
    return null;
  }
  String get _sport => sportOf(_court);
  String _search = '';
  late List<Map<String, String>> _days;
  DateTime _reportFrom = DateTime.now().subtract(const Duration(days: 30));
  DateTime _reportTo = DateTime.now();
  late Stream<QuerySnapshot<Map<String, dynamic>>> _bookingsStream;
  late TabController _tabController;
  int _tabIndex = 0;

  @override void initState() {
    super.initState();
    _buildDays();
    _bookingsStream = FirebaseFirestore.instance.collection('bookings').where('stadiumId', isEqualTo: widget.stadiumId).snapshots();
    _tabController = TabController(length: 4, vsync: this);
    _tabController.addListener(() { if (!_tabController.indexIsChanging) setState(() => _tabIndex = _tabController.index); });
  }

  @override void dispose() { _tabController.dispose(); super.dispose(); }

  void _buildDays() {
    final now = DateTime.now();
    _days = List.generate(14, (i) {
      final d = now.add(Duration(days: i));
      return {'name': hebrewWeekday(d.weekday, isHebrew), 'date': '${d.day}/${d.month}', 'full': '${d.year}-${d.month.toString().padLeft(2,'0')}-${d.day.toString().padLeft(2,'0')}' };
    });
  }

  String get _docId => '${widget.stadiumId}_${_days[_selDay]['full']}';

  List<Map<String, String>> _getDaySlots(Map<String, dynamic>? schedData) {
    if (schedData != null && schedData['slots'] != null) {
      final raw = schedData['slots'] as List;
      return raw.map((s) => {'start': s['start'] as String, 'end': s['end'] as String}).toList();
    }
    if (schedData != null && schedData['slotDurationMinutes'] != null) {
      if (courtHasOwnHours(_court)) return _racketSlots(schedData['slotDurationMinutes'] as int);
      return buildDefaultSlots(schedData['slotDurationMinutes'] as int);
    }
    if (courtHasOwnHours(_court)) return defaultSlotsForStadium(_court);
    return List.from(defaultSlots);
  }

  List<Map<String, String>> _racketSlots(int mins) => buildSlotsBetween(
        (_court?['openTime'] as String?) ?? '08:00',
        (_court?['closeTime'] as String?) ?? '00:00',
        mins,
      );

  Future<void> _setDayDuration(int durationMinutes, bool hasBookedSlots) async {
    if (hasBookedSlots) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('לא ניתן לשנות אורך משבצות כשיש הזמנות', 'Cannot change slot length while bookings exist')),
          backgroundColor: colorError,
        ));
      }
      return;
    }
    try {
      final newSlots = courtHasOwnHours(_court) ? _racketSlots(durationMinutes) : buildDefaultSlots(durationMinutes);
      await FirebaseFirestore.instance.collection('admin_schedule').doc(_docId).set({
        'slots': newSlots.map((s) => {'start': s['start'], 'end': s['end']}).toList(),
        'slotDurationMinutes': durationMinutes,
      }, SetOptions(merge: true));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('אורך המשבצות עודכן ל-$durationMinutes דקות ✓', 'Slot length set to $durationMinutes min ✓')),
          backgroundColor: accentGreen,
        ));
      }
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  // Converts "HH:mm" to minutes since midnight for comparison
  int _toMinutes(String t) {
    if (t == '00:00') return 24 * 60;
    final p = t.split(':');
    return int.parse(p[0]) * 60 + int.parse(p[1]);
  }

  Future<void> _editSlot(Map<String, String> slot, int index, Set<String> bookedLabels, List<Map<String,String>> currentSlots) async {
    final label = slotRangeLabel(slot);
    if (bookedLabels.contains(label)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('לא ניתן לערוך שעה תפוסה', 'Cannot edit a booked slot')),
        backgroundColor: Colors.red));
      return;
    }

    String selStart = slot['start']!;
    String selEnd   = slot['end']!;

    // Boundaries from adjacent slots
    final prevEnd  = index > 0 ? currentSlots[index - 1]['end']! : '00:00';
    final nextStart = index < currentSlots.length - 1 ? currentSlots[index + 1]['start']! : '00:00';
    final prevMins  = index > 0 ? _toMinutes(prevEnd) : 0;
    final nextMins  = index < currentSlots.length - 1 ? _toMinutes(nextStart) : 24 * 60;

    await showDialog(context: context, builder: (_) => StatefulBuilder(
      builder: (ctx, setS) {
        final startMins = _toMinutes(selStart);
        final endMins   = _toMinutes(selEnd);
        final overlap   = startMins >= endMins || startMins < prevMins || endMins > nextMins;
        final errorMsg  = overlap
            ? (startMins >= endMins
                ? tr('שעת סיום חייבת להיות אחרי ההתחלה', 'End must be after start')
                : startMins < prevMins
                    ? tr('חפיפה עם המשבצת הקודמת', 'Overlaps with previous slot')
                    : tr('חפיפה עם המשבצת הבאה', 'Overlaps with next slot'))
            : '';

        return AlertDialog(
          backgroundColor: cardColor,
          title: Text(tr('עריכת משבצת', 'Edit Slot'),
              style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            // Previous slot boundary hint
            if (index > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  tr('המשבצת הקודמת מסתיימת ב-$prevEnd', 'Previous slot ends at $prevEnd'),
                  style: TextStyle(color: textSecondary, fontSize: 11)),
              ),

            // Start time
            Text(tr('שעת התחלה', 'Start time'),
                style: TextStyle(color: textSecondary, fontSize: 12, letterSpacing: isHebrew ? 0 : 1)),
            const SizedBox(height: 6),
            DropdownButton<String>(
              value: selStart, dropdownColor: cardColor, isExpanded: true,
              items: allStartTimes.map((t) => DropdownMenuItem(
                value: t,
                child: Text(t, style: TextStyle(color: textPrimary)))).toList(),
              onChanged: (v) => setS(() {
                selStart = v!;
                selEnd = addTwoHours(selStart);
              }),
            ),
            const SizedBox(height: 12),

            // End time
            Text(tr('שעת סיום', 'End time'),
                style: TextStyle(color: textSecondary, fontSize: 12, letterSpacing: isHebrew ? 0 : 1)),
            const SizedBox(height: 6),
            DropdownButton<String>(
              value: allStartTimes.contains(selEnd) ? selEnd : allStartTimes.last,
              dropdownColor: cardColor, isExpanded: true,
              items: allStartTimes.map((t) => DropdownMenuItem(
                value: t,
                child: Text(t, style: TextStyle(color: textPrimary)))).toList(),
              onChanged: (v) => setS(() => selEnd = v!),
            ),

            // Next slot boundary hint
            if (index < currentSlots.length - 1)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  tr('המשבצת הבאה מתחילה ב-$nextStart', 'Next slot starts at $nextStart'),
                  style: TextStyle(color: textSecondary, fontSize: 11)),
              ),

            // Overlap error
            if (errorMsg.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.red.withValues(alpha: 0.4)),
                  ),
                  child: Row(children: [
                    const Icon(Icons.warning_amber_rounded, color: Colors.red, size: 14),
                    const SizedBox(width: 6),
                    Expanded(child: Text(errorMsg,
                        style: const TextStyle(color: Colors.red, fontSize: 12))),
                  ]),
                ),
              ),
          ]),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('ביטול', 'Cancel'),
                  style: TextStyle(color: textSecondary))),
            ElevatedButton(
              onPressed: overlap ? null : () async {
                final newSlots = List<Map<String,String>>.from(currentSlots);
                newSlots[index] = {'start': selStart, 'end': selEnd};
                await FirebaseFirestore.instance.collection('admin_schedule').doc(_docId).set(
                  {'slots': newSlots.map((s) => {'start': s['start'], 'end': s['end']}).toList()},
                  SetOptions(merge: true));
                if (ctx.mounted) Navigator.pop(ctx);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: overlap ? Colors.grey[800] : accentGreen,
                foregroundColor: bgColor),
              child: Text(tr('שמור', 'SAVE'),
                  style: const TextStyle(fontWeight: FontWeight.w900))),
          ],
        );
      },
    ));
  }

  Future<void> _toggleBlock(Map<String,String> slot, bool isBlocked, Set<String> bookedLabels) async {
    final label = slotRangeLabel(slot);
    if (bookedLabels.contains(label)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('לא ניתן לחסום שעה תפוסה', 'Cannot block a booked slot')), backgroundColor: Colors.red));
      return;
    }
    final ref = FirebaseFirestore.instance.collection('admin_schedule').doc(_docId);
    if (isBlocked) {
      await ref.set({'blocked': FieldValue.arrayRemove([label])}, SetOptions(merge: true));
    } else {
      await ref.set({'blocked': FieldValue.arrayUnion([label])}, SetOptions(merge: true));
    }
  }

  Future<void> _resetDay() async => FirebaseFirestore.instance.collection('admin_schedule').doc(_docId).delete();

  /// "Closed hours every week": a group or school keeps a from-to range on
  /// one or more days, until a date or with no end.
  Future<void> _showRecurringBlockDialog() async {
    final slots = defaultSlotsForStadium(_court);
    if (slots.isEmpty) return;
    final starts = [for (final s in slots) s['start']!];
    final ends = [for (final s in slots) s['end']!];
    String kind = 'group';
    final days = <int>{};
    String from = starts.first;
    String to = ends.first;
    DateTime? until;
    final nameCtrl = TextEditingController();
    bool saving = false;
    String? error;
    final dayNames = isHebrew ? trainingDayNames : trainingDayNamesEn;

    List<String> endsAfter(String f) => [for (final e in ends) if (endMinutes(e) > minutesOfTime(f)) e];

    Widget label(String t) => Padding(
      padding: const EdgeInsets.only(bottom: 6, top: spaceMd),
      child: Text(t, style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w700)),
    );
    Widget chip(String id, String text, bool sel, VoidCallback onTap, {Color? color}) {
      final c = color ?? accentGreen;
      return Semantics(identifier: id, container: true, button: true, selected: sel, child: ChoiceChip(
        label: Text(text),
        selected: sel,
        showCheckmark: false,
        onSelected: (_) => onTap(),
        backgroundColor: bgSecondary,
        selectedColor: c.withValues(alpha: 0.2),
        labelStyle: TextStyle(color: sel ? c : textSecondary, fontWeight: sel ? FontWeight.w800 : FontWeight.w500),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusSm), side: BorderSide(color: sel ? c : borderColor)),
      ));
    }
    InputDecoration box() => InputDecoration(
      filled: true,
      fillColor: bgSecondary,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: accentGreen, width: 2)),
    );

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final kindColor = fixedKindColor(kind);
          return Dialog(
            backgroundColor: cardColor,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusXl)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(spaceLg),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Icon(Icons.event_repeat_outlined, color: kindColor),
                    const SizedBox(width: 8),
                    Expanded(child: Text(tr('שעות סגורות קבועות', 'Closed hours every week'),
                      style: TextStyle(color: textPrimary, fontSize: 18, fontWeight: FontWeight.w900))),
                  ]),
                  const SizedBox(height: 6),
                  Text(tr('השעות ייסגרו להזמנה בכל שבוע. קבוצות אימון שפתחת בלשונית "בית ספר" כבר סוגרות את השעות שלהן לבד.',
                      'These hours are closed to bookings every week. Training groups from the School tab already close their own hours.'),
                    style: TextStyle(color: textSecondary, fontSize: 12, height: 1.4)),
                  label(tr('בשביל מי?', 'Who is it for?')),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final k in const ['group', 'school', 'other'])
                      chip('closed_kind_$k', fixedKindLabel(k), kind == k, () => setS(() => kind = k), color: fixedKindColor(k)),
                  ]),
                  label(tr('שם', 'Name')),
                  Semantics(identifier: 'closed_name', container: true, child: TextField(
                    controller: nameCtrl,
                    style: TextStyle(color: textPrimary, fontSize: 14),
                    decoration: box().copyWith(
                      hintText: kind == 'school' ? tr('לדוגמה: בית ספר לכדורגל', 'e.g. Football school') : tr('לדוגמה: הקבוצה של אבי', "e.g. Avi's group"),
                      hintStyle: TextStyle(color: textTertiary, fontSize: 13)),
                  )),
                  label(tr('באילו ימים?', 'Which days?')),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (var i = 0; i < 7; i++)
                      chip('closed_day_$i', dayNames[i], days.contains(i), () => setS(() => days.contains(i) ? days.remove(i) : days.add(i)), color: kindColor),
                  ]),
                  label(tr('באילו שעות?', 'Which hours?')),
                  Row(children: [
                    Expanded(child: Semantics(identifier: 'closed_from', container: true, child: DropdownButtonFormField<String>(
                      value: from,
                      isExpanded: true,
                      dropdownColor: cardColor,
                      style: TextStyle(color: textPrimary, fontSize: 14),
                      decoration: box().copyWith(labelText: tr('משעה', 'From'), labelStyle: TextStyle(color: textSecondary)),
                      items: [for (final st in starts) DropdownMenuItem(value: st, child: Text(st, textDirection: TextDirection.ltr))],
                      onChanged: (v) => setS(() {
                        from = v ?? from;
                        final ok = endsAfter(from);
                        if (!ok.contains(to)) to = ok.isNotEmpty ? ok.first : to;
                      }),
                    ))),
                    const SizedBox(width: spaceSm),
                    Expanded(child: Semantics(identifier: 'closed_to', container: true, child: DropdownButtonFormField<String>(
                      key: ValueKey('to_$from'),
                      value: endsAfter(from).contains(to) ? to : null,
                      isExpanded: true,
                      dropdownColor: cardColor,
                      style: TextStyle(color: textPrimary, fontSize: 14),
                      decoration: box().copyWith(labelText: tr('עד שעה', 'To'), labelStyle: TextStyle(color: textSecondary)),
                      items: [for (final e in endsAfter(from)) DropdownMenuItem(value: e, child: Text(e, textDirection: TextDirection.ltr))],
                      onChanged: (v) => setS(() => to = v ?? to),
                    ))),
                  ]),
                  label(tr('עד מתי?', 'Until when?')),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    chip('closed_until_none', tr('ללא הגבלה', 'No end'), until == null, () => setS(() => until = null), color: kindColor),
                    chip('closed_until_date',
                      until == null ? tr('עד תאריך…', 'Until a date…') : tr('עד ${until!.day}/${until!.month}/${until!.year}', 'Until ${until!.day}/${until!.month}/${until!.year}'),
                      until != null, () async {
                        final now = DateTime.now();
                        final picked = await showDatePicker(
                          context: ctx,
                          initialDate: until ?? now.add(const Duration(days: 90)),
                          firstDate: now,
                          lastDate: now.add(const Duration(days: 730)),
                        );
                        if (picked != null) setS(() => until = picked);
                      }, color: kindColor),
                  ]),
                  if (error != null) ...[
                    const SizedBox(height: spaceSm),
                    Text(error!, style: TextStyle(color: colorError, fontSize: 13, fontWeight: FontWeight.w700)),
                  ],
                  const SizedBox(height: spaceLg),
                  Row(children: [
                    Expanded(child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: borderColor),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                      ),
                      child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary, fontWeight: FontWeight.w700)),
                    )),
                    const SizedBox(width: spaceSm),
                    Expanded(flex: 2, child: Semantics(identifier: 'closed_save', container: true, button: true, child: ElevatedButton.icon(
                      onPressed: saving ? null : () async {
                        final name = nameCtrl.text.trim();
                        if (name.isEmpty || days.isEmpty) {
                          setS(() => error = name.isEmpty ? tr('כתוב שם', 'Write a name') : tr('בחר לפחות יום אחד', 'Pick at least one day'));
                          return;
                        }
                        setS(() { saving = true; error = null; });
                        try {
                          final col = FirebaseFirestore.instance.collection('recurring_blocks');
                          final snap = await col.where('stadiumId', isEqualTo: widget.stadiumId).get();
                          final sortedDays = days.toList()..sort();
                          final clash = fixedClash([for (final d in snap.docs) {'id': d.id, ...d.data()}],
                            sortedDays, minutesOfTime(from), endMinutes(to));
                          if (clash != null) {
                            setS(() {
                              saving = false;
                              error = tr('חופף ל"${clash['reason'] ?? ''}" (${fixedDaysLabel(clash)} · \u200E${fixedTimeLabel(clash)})',
                                'Overlaps "${clash['reason'] ?? ''}" (${fixedDaysLabel(clash)} · ${fixedTimeLabel(clash)})');
                            });
                            return;
                          }
                          await col.add({
                            'stadiumId': widget.stadiumId,
                            'stadiumName': widget.stadiumName,
                            'kind': kind,
                            'reason': name,
                            'days': sortedDays,
                            'dayOfWeek': sortedDays.first,
                            'dayName': trainingDayNames[sortedDays.first],
                            'startTime': from,
                            'endTime': to,
                            'time': '$from - $to',
                            if (until != null)
                              'until': '${until!.year}-${until!.month.toString().padLeft(2, '0')}-${until!.day.toString().padLeft(2, '0')}',
                            'skipDates': <String>[],
                            'createdAt': DateTime.now().toIso8601String(),
                            'active': true,
                          });
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                              content: Text(tr('השעות נסגרו: $name · ${fixedDaysLabel({'days': sortedDays})}', 'Closed: $name · ${fixedDaysLabel({'days': sortedDays})}')),
                              backgroundColor: accentGreen,
                            ));
                          }
                        } catch (e) {
                          setS(() { saving = false; error = tr('שגיאה בשמירה', 'Error saving'); });
                        }
                      },
                      icon: saving
                          ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: onAccent))
                          : const Icon(Icons.lock_clock_outlined, size: 18),
                      label: Text(saving ? tr('שומר...', 'Saving...') : tr('סגור את השעות', 'Close these hours'),
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accentGreen,
                        foregroundColor: onAccent, iconColor: onAccent,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                        elevation: 0,
                      ),
                    ))),
                  ]),
                ]),
              ),
            ),
          );
        },
      ),
    );
    disposeAfterDialog(nameCtrl);
  }

  /// A fixed slot in the schedule: free it for this date only, or cancel it.
  Future<void> _fixedSlotMenu(String blockId, String label) async {
    final date = _days[_selDay]['date']!;
    final choice = await showDialog<String>(context: context, builder: (dctx) => SimpleDialog(
      backgroundColor: cardColor,
      title: Text(tr('שעות קבועות · \u200E$label', 'Fixed hours · $label'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
      children: [
        Semantics(identifier: 'fixed_free_once', container: true, button: true, child: SimpleDialogOption(
          onPressed: () => Navigator.pop(dctx, 'once'),
          child: Row(children: [
            Icon(Icons.event_available, color: accentGreen),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('לפנות רק ב-$date', 'Free only on $date'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
              Text(tr('לא מגיעים באותו יום: כל השעות שלהם בתאריך הזה נפתחות להזמנה. בשבוע הבא חוזר לקבוע.', 'Not coming that day: all their hours on this date open for booking. Fixed again next week.'),
                style: TextStyle(color: textSecondary, fontSize: 12)),
            ])),
          ]),
        )),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(dctx, 'all'),
          child: Row(children: [
            const Icon(Icons.delete_outline, color: Colors.red),
            const SizedBox(width: 10),
            Text(tr('לבטל לכל השבועות', 'Cancel every week'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w800)),
          ]),
        ),
      ],
    ));
    if (choice == 'once') await _setFixedFree(blockId, date, true);
    if (choice == 'all') await _cancelRecurringBlock(blockId, label);
  }

  Future<void> _setFixedFree(String blockId, String date, bool free) async {
    try {
      await FirebaseFirestore.instance.collection('recurring_blocks').doc(blockId).update({
        'skipDates': free ? FieldValue.arrayUnion([date]) : FieldValue.arrayRemove([date]),
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(free ? tr('ב-$date השעות פנויות להזמנה', '$date is free to book') : tr('השעות חזרו להיות קבועות', 'Fixed again')),
        backgroundColor: accentGreen,
      ));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  Future<void> _cancelRecurringBlock(String docId, String label) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: cardColor,
        title: Text(tr('ביטול הזמנה קבועה?', 'Cancel Recurring Block?'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
        content: Text(tr('זה יסיר את ה"$label" מכל השבועות הבאים.', 'This removes "$label" from all upcoming weeks.'), style: TextStyle(color: textSecondary)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('השאר', 'KEEP'), style: TextStyle(color: textSecondary))),
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('בטל', 'CANCEL'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await FirebaseFirestore.instance.collection('recurring_blocks').doc(docId).delete();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('ההזמנה הקבועה בוטלה ✓', 'Recurring block cancelled ✓')),
          backgroundColor: accentGreen,
        ));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('שגיאה בביטול', 'Error cancelling')),
          backgroundColor: colorError,
        ));
      }
    }
  }

  Widget _buildBookingsList({required bool upcoming}) {
    // Cap to 200 most-recent bookings per stadium. Older ones live in
    // exports/reports tab. Keeps reads + memory bounded as data grows.
    return StreamBuilder(
      stream: FirebaseFirestore.instance
          .collection('bookings')
          .where('stadiumName', isEqualTo: widget.stadiumName)
          .snapshots(),
      builder: (ctx, snap) {
        if (!snap.hasData) return Center(child: CircularProgressIndicator(color: accentGreen));
        final now = DateTime.now();
        // bookingStart reads "d/m" across the new year (January after December).
        var docs = snap.data!.docs.where((d) {
          final start = bookingStart(d.data());
          if (start == null) return upcoming;
          return upcoming ? start.isAfter(now) : start.isBefore(now);
        }).toList()
          ..sort((a, b) {
            final da = bookingStart(a.data()), db = bookingStart(b.data());
            if (da == null || db == null) return 0;
            return upcoming ? da.compareTo(db) : db.compareTo(da);
          });

        // Search filter
        if (_search.isNotEmpty) {
          docs = docs.where((d) {
            final b = d.data();
            return (b['userName'] as String? ?? '').toLowerCase().contains(_search.toLowerCase()) ||
                   (b['date'] as String? ?? '').contains(_search) ||
                   (b['phone'] as String? ?? '').contains(_search) ||
                   (b['bookingCode']?.toString() ?? '').contains(_search.trim());
          }).toList();
        }

        if (docs.isEmpty) return Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(upcoming ? Icons.calendar_today_outlined : Icons.history, color: mutedIcon, size: 48),
          const SizedBox(height: 12),
          Text(upcoming ? tr('אין הזמנות עתידיות','No upcoming bookings') : tr('אין היסטוריה','No history'), style: TextStyle(color: textSecondary)),
        ]));

        final allBookings = docs.map((d) => d.data()).toList();
        return ListView(padding: const EdgeInsets.all(12), children: [
          SizedBox(width: double.infinity, child: ElevatedButton.icon(
            onPressed: () => exportToCSV(context, allBookings, '${widget.stadiumId}_${upcoming ? 'upcoming' : 'history'}'),
            icon: const Icon(Icons.download_outlined, size: 16),
            label: Text(upcoming ? tr('ייצוא עתידיות','Export Upcoming') : tr('ייצוא היסטוריה','Export History')),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.green.shade700, foregroundColor: Colors.white, iconColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
          )),
          const SizedBox(height: 12),
          AdaptiveGrid(children: [for (final d in docs) _adminBookCard(d.data(), docId: d.id, context: context)]),
        ]);
      },
    );
  }

  List<QueryDocumentSnapshot<Map<String, dynamic>>> _filterByRange(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs, DateTime from, DateTime to) {
    return docs.where((d) {
      try {
        final parts = (d.data()['date'] as String).split('/');
        final date = DateTime(DateTime.now().year, int.parse(parts[1]), int.parse(parts[0]));
        return !date.isBefore(DateTime(from.year, from.month, from.day)) &&
               !date.isAfter(DateTime(to.year, to.month, to.day));
      } catch (_) { return false; }
    }).toList();
  }

  Widget _periodRow({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
    required String exportName,
  }) {
    final rev = docs.fold(0, (s, d) => s + (int.tryParse((d.data()['price'] as String? ?? '0').split('/').first.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0));
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(color: cardColor, border: Border.all(color: borderColor)),
      child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(width: 3, color: color),
        Expanded(child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        leading: Container(
          width: 40, height: 40,
          decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
          child: Icon(icon, color: color, size: 20),
        ),
        title: Text(title, style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 13)),
        subtitle: Text(
          '${docs.length} ${tr('הזמנות', 'bookings')}  ·  ₪$rev'
          '${docs.fold<int>(0, (s, d) => s + bookingMissingAmount(d.data())) > 0 ? '  ·  ${tr('חסר', 'owed')} ₪${docs.fold<int>(0, (s, d) => s + bookingMissingAmount(d.data()))}' : ''}'
          '  ·  $subtitle',
          style: TextStyle(color: docs.isEmpty ? textSecondary : color.withValues(alpha: 0.8), fontSize: 11),
        ),
        trailing: docs.isEmpty
          ? Icon(Icons.download_outlined, color: borderColor, size: 22)
          : IconButton(
              icon: Icon(Icons.download_outlined, color: color, size: 22),
              tooltip: tr('ייצוא', 'Export'),
              onPressed: () => exportToCSV(context, docs.map((d) => d.data()).toList(), exportName),
            ),
        )),
      ])),
    ));
  }

  Widget _chip(String value, String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20)),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(value, style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 13)),
      Text(label, style: TextStyle(color: textSecondary, fontSize: 9)),
    ]),
  );

  Widget _buildStadiumReports() {
    return StreamBuilder(
      stream: _bookingsStream,
      builder: (context, snap) {
        if (!snap.hasData) return Center(child: CircularProgressIndicator(color: accentGreen));
        final docs = snap.data!.docs;
        final now = DateTime.now();

        final dayDocs   = _filterByRange(docs, DateTime(now.year, now.month, now.day), now);
        final weekStart = now.subtract(Duration(days: now.weekday - 1));
        final weekDocs  = _filterByRange(docs, weekStart, now);
        final monthDocs = _filterByRange(docs, DateTime(now.year, now.month, 1), now);
        final customDocs = _filterByRange(docs, _reportFrom, _reportTo);

        final monthNames   = ['','ינואר','פברואר','מרץ','אפריל','מאי','יוני','יולי','אוגוסט','ספטמבר','אוקטובר','נובמבר','דצמבר'];
        final monthNamesEn = ['','Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];

        final Map<String, List<QueryDocumentSnapshot<Map<String, dynamic>>>> byMonth = {};
        for (final d in docs) {
          try {
            final parts = (d.data()['date'] as String).split('/');
            final key = '${parts[1]}/${now.year}';
            byMonth.putIfAbsent(key, () => []).add(d);
          } catch (_) {}
        }
        final sortedMonths = byMonth.keys.toList()
          ..sort((a, b) => (int.tryParse(b.split('/')[0]) ?? 0).compareTo(int.tryParse(a.split('/')[0]) ?? 0));

        // Custom date-picker helper
        Widget datePicker(DateTime val, bool isFrom) => GestureDetector(
          onTap: () async {
            final picked = await showDatePicker(
              context: context, initialDate: val,
              firstDate: DateTime(2024),
              lastDate: isFrom ? DateTime.now() : DateTime.now().add(const Duration(days: 1)),
              builder: (_, child) => Theme(data: appThemeData(), child: child!));
            if (picked != null) setState(() { if (isFrom) _reportFrom = picked; else _reportTo = picked; });
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(color: bgColor, borderRadius: BorderRadius.circular(8), border: Border.all(color: accentGreen.withValues(alpha: 0.35))),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.calendar_today_outlined, color: accentGreen, size: 13),
              const SizedBox(width: 5),
              Text('${val.day}/${val.month}/${val.year}', style: TextStyle(color: accentGreen, fontSize: 12, fontWeight: FontWeight.bold)),
            ]),
          ),
        );

        final customRev = customDocs.fold(0, (s, d) => s + (int.tryParse((d.data()['price'] as String? ?? '0').split('/').first.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0));
        final customPlayers = customDocs.fold(0, (s, d) => s + ((d.data()['players'] as List?)?.length ?? 0));

        return ListView(padding: const EdgeInsets.all(14), children: [
          // ── header ──
          secTitle(tr('ייצוא מהיר', 'QUICK EXPORT')), const SizedBox(height: 10),

          _periodRow(icon: Icons.today, color: accentGreen, title: tr('יומי', 'Daily'),
            subtitle: '${now.day}/${now.month}/${now.year}', docs: dayDocs,
            exportName: '${widget.stadiumId}_daily_${now.day}-${now.month}'),

          _periodRow(icon: Icons.date_range, color: Colors.blue, title: tr('שבועי', 'Weekly'),
            subtitle: tr('${weekStart.day}/${weekStart.month} — ${now.day}/${now.month}', '${weekStart.day}/${weekStart.month} — ${now.day}/${now.month}'),
            docs: weekDocs, exportName: '${widget.stadiumId}_weekly_${weekStart.day}-${weekStart.month}'),

          _periodRow(icon: Icons.calendar_month, color: Colors.purple, title: tr('חודשי', 'Monthly'),
            subtitle: tr(monthNames[now.month], monthNamesEn[now.month]) + ' ${now.year}',
            docs: monthDocs, exportName: '${widget.stadiumId}_monthly_${now.month}-${now.year}'),

          const SizedBox(height: 4),

          // ── custom range card ──
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Container(
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(color: cardColor, border: Border.all(color: borderColor)),
            child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(width: 3, color: colorWarning),
              Expanded(child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(width: 36, height: 36, decoration: BoxDecoration(color: colorWarning.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
                  child: Icon(Icons.tune, color: colorWarning, size: 18)),
                const SizedBox(width: 10),
                Text(tr('טווח מותאם', 'Custom Range'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 13)),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                datePicker(_reportFrom, true),
                Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('→', style: TextStyle(color: textSecondary, fontSize: 16))),
                datePicker(_reportTo, false),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                _chip('${customDocs.length}', tr('הזמנות', 'bookings'), colorWarning),
                const SizedBox(width: 6),
                _chip('$customPlayers', tr('שחקנים', 'players'), Colors.blue),
                const SizedBox(width: 6),
                _chip('₪$customRev', tr('הכנסות', 'revenue'), accentGreen),
                const SizedBox(width: 6),
                _chip('₪${customDocs.fold<int>(0, (s, d) => s + bookingMissingAmount(d.data()))}', tr('חסר', 'owed'), colorError),
                const Spacer(),
                ElevatedButton.icon(
                  onPressed: customDocs.isEmpty ? null : () => exportToCSV(context, customDocs.map((d) => d.data()).toList(),
                    '${widget.stadiumId}_custom_${_reportFrom.day}-${_reportFrom.month}_${_reportTo.day}-${_reportTo.month}'),
                  icon: const Icon(Icons.download_outlined, size: 14),
                  label: Text(tr('ייצוא', 'Export'), style: const TextStyle(fontSize: 12)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: customDocs.isEmpty ? borderColor : colorWarning,
                    foregroundColor: Colors.white, iconColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  ),
                ),
              ]),
            ]),
          )),
        ])),
      )),
          const SizedBox(height: 12),
          secTitle(tr('היסטוריה חודשית', 'MONTHLY HISTORY')), const SizedBox(height: 10),

          if (sortedMonths.isEmpty)
            Center(child: Padding(padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text(tr('אין נתונים', 'No data'), style: TextStyle(color: textSecondary)))),

          ...sortedMonths.map((month) {
            final mDocs    = byMonth[month]!;
            final mRev     = mDocs.fold(0, (s, d) => s + (int.tryParse((d.data()['price'] as String? ?? '0').split('/').first.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0));
            final mPlayers = mDocs.fold(0, (s, d) => s + ((d.data()['players'] as List?)?.length ?? 0));
            final mNum     = int.tryParse(month.split('/')[0]) ?? 0;
            final mLabel   = tr(monthNames[mNum], monthNamesEn[mNum]);
            return Container(
              margin: const EdgeInsets.only(bottom: 6),
              decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(10), border: Border.all(color: borderColor)),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                leading: Container(width: 38, height: 38,
                  decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
                  child: Center(child: Text('$mNum', style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold, fontSize: 13)))),
                title: Text(mLabel, style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 13)),
                subtitle: Text('${mDocs.length} ${tr('הזמנות', 'bookings')}  ·  $mPlayers ${tr('שחקנים', 'players')}'
                  '${mDocs.fold<int>(0, (s, d) => s + bookingMissingAmount(d.data())) > 0 ? '  ·  ${tr('חסר', 'owed')} ₪${mDocs.fold<int>(0, (s, d) => s + bookingMissingAmount(d.data()))}' : ''}',
                  style: TextStyle(color: textSecondary, fontSize: 11)),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text('₪$mRev', style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold, fontSize: 14)),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: Icon(Icons.download_outlined, color: accentGreen, size: 20),
                    onPressed: () => exportToCSV(context, mDocs.map((d) => d.data()).toList(), '${widget.stadiumId}_${month.replaceAll('/', '-')}'),
                  ),
                ]),
              ),
            );
          }),
          const SizedBox(height: 16),
        ]);
      },
    );
  }

  Widget _daySelector() =>
        SizedBox(height: 80, child: ListView.builder(
      scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      itemCount: _days.length,
      itemBuilder: (ctx, i) {
        final isSel = _selDay == i;
        return GestureDetector(
          onTap: () => setState(() => _selDay = i),
          child: Container(margin: const EdgeInsets.only(right: 8), padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(color: isSel ? accentGreen : cardColor, borderRadius: BorderRadius.circular(10), border: Border.all(color: isSel ? accentGreen : i==0 ? accentGreen.withValues(alpha: 0.4) : borderColor)),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(_days[i]['name']!, style: TextStyle(color: isSel?bgColor:textSecondary, fontWeight: FontWeight.bold, fontSize: 11)),
              Text(_days[i]['date']!, style: TextStyle(color: isSel?bgColor.withValues(alpha: 0.7):const Color(0xFF555555), fontSize: 10)),
              if (i==0) Text(tr('היום', 'TODAY'), style: TextStyle(color: isSel?bgColor:accentGreen, fontSize: 8, fontWeight: FontWeight.w900)),
            ]),
          ),
        );
      },
    ));

  @override
  Widget build(BuildContext context) {
    if (widget.mode == AdminTabMode.schedule) {
      return Column(children: [_daySelector(), Expanded(child: _buildScheduleView())]);
    }
    if (widget.mode == AdminTabMode.reports) {
      return DefaultTabController(
        length: 2,
        child: Column(children: [
          TabBar(
            indicatorColor: accentGreen, labelColor: accentGreen, unselectedLabelColor: textSecondary,
            tabs: [
              Tab(text: tr('הכנסות', 'Income')),
              Tab(text: tr('הזמנות שעברו', 'Past bookings')),
            ],
          ),
          Expanded(child: TabBarView(children: [
            _buildStadiumReports(),
            Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                child: Semantics(identifier: 'past_search', container: true, child: TextField(
                  onChanged: (v) => setState(() => _search = v),
                  style: TextStyle(color: textPrimary, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: tr('חיפוש לפי מספר הזמנה, שם או טלפון', 'Search by booking number, name or phone'),
                    hintStyle: TextStyle(color: textSecondary, fontSize: 12),
                    prefixIcon: Icon(Icons.search, color: textSecondary, size: 18),
                    filled: true, fillColor: cardColor, contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: borderColor)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: borderColor)),
                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: accentGreen, width: 1.5)),
                  ),
                )),
              ),
              Expanded(child: _buildBookingsList(upcoming: false)),
            ]),
          ])),
        ]),
      );
    }
    final isReports = _tabIndex == 3;
    return Column(children: [
      if (!isReports) ...[
        _daySelector(),
        // Search bar
        Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4), child: TextField(
          onChanged: (v) => setState(() => _search = v),
          style: TextStyle(color: textPrimary, fontSize: 13),
          decoration: InputDecoration(
            hintText: tr('חפש לפי שם, תאריך, טלפון...', 'Search by name, date, phone...'),
            hintStyle: TextStyle(color: textSecondary, fontSize: 12),
            prefixIcon: Icon(Icons.search, color: textSecondary, size: 18),
            filled: true, fillColor: cardColor, contentPadding: const EdgeInsets.symmetric(vertical: 8),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: borderColor)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: borderColor)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: accentGreen, width: 1.5)),
          ),
        )),
      ],
      // Tabs
      TabBar(
        controller: _tabController,
        indicatorColor: accentGreen, labelColor: accentGreen, unselectedLabelColor: textSecondary,
        isScrollable: true,
        tabs: [
          Tab(text: tr('לוח זמנים','Schedule')),
          Tab(text: tr('עתידיות','Upcoming')),
          Tab(text: tr('היסטוריה','History')),
          Tab(text: tr('דוחות','Reports')),
        ],
      ),
      Expanded(child: TabBarView(controller: _tabController, children: [
        _buildScheduleView(),
        _buildBookingsList(upcoming: true),
        _buildBookingsList(upcoming: false),
        _buildStadiumReports(),
      ])),
    ]);
  }

  Widget _buildScheduleView() {
    final simple = widget.mode == AdminTabMode.schedule;
    return StreamBuilder(
      stream: FirebaseFirestore.instance.collection('recurring_blocks').where('stadiumId', isEqualTo: widget.stadiumId).snapshots(),
      builder: (ctx, recurSnap) {
        final recurringBlocks = (recurSnap.data?.docs ?? []).map((d) => {'id': d.id, ...d.data()}).toList();
        return StreamBuilder(
      stream: FirebaseFirestore.instance.collection('school_groups').where('stadiumId', isEqualTo: widget.stadiumId).snapshots(),
      builder: (ctx, trainSnap) {
        final trainingGroups = schoolGroupsAsTraining(trainSnap.data?.docs ?? const []);
        return StreamBuilder(
          stream: FirebaseFirestore.instance.collection('bookings').where('stadiumId', isEqualTo: widget.stadiumId).where('date', isEqualTo: _days[_selDay]['date']).snapshots(),
          builder: (ctx, bookSnap) => StreamBuilder(
            stream: FirebaseFirestore.instance.collection('admin_schedule').doc(_docId).snapshots(),
            builder: (ctx, schedSnap) {
          final bookedDocs = bookSnap.data?.docs ?? [];
          final bookedLabels = bookedDocs.map((d) => d.data()['time'] as String).toSet();
          final schedData = schedSnap.hasData && schedSnap.data!.exists ? schedSnap.data!.data() : null;
          final blockedLabels = schedData != null ? Set<String>.from(schedData['blocked'] ?? []) : <String>{};
          final slots = _getDaySlots(schedData);
          final isToday = _selDay == 0;
          final now = DateTime.now();
          final selectedDate = _days[_selDay]['date']!;
          final dayBookings = bookedDocs
              .where((b) => (b.data()['date'] as String?) == selectedDate)
              .map((d) => d.data())
              .toList();
          final totalBookings = dayBookings.length;
          final totalRevenue = totalBookings * widget.price;

          return ListView(padding: const EdgeInsets.all(spaceSm), children: [
            appCard(
              padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
              child: IntrinsicHeight(
                child: Row(children: [
                  Expanded(child: appStatCell('$totalBookings', tr('הזמנות','BOOKINGS'))),
                  Container(width: 1, color: borderColor),
                  Expanded(child: appStatCell('₪$totalRevenue', tr('הכנסות','REVENUE'))),
                ]),
              ),
            ),
            const SizedBox(height: spaceMd),
            if (simple) ...[
              adminHint(tr('בחר יום למעלה. ירוק = פנוי, כתום = מוזמן. אפשר לסגור שעה (למשל לתיקון המגרש) וללחוץ על הזמנה כדי לראות פרטים או לבטל.',
                  'Pick a day above. Green = free, orange = booked. You can close a time (e.g. for repairs) and tap a booking to see it or cancel.')),
              const SizedBox(height: spaceMd),
            ],
            appPrimaryButton(
              label: simple ? tr('הוספת הזמנה', 'Add a booking') : tr('הוסף הזמנה ידנית','Add Manual Booking'),
              icon: Icons.add_circle_outline,
              onPressed: () => showManualBookingDialog(context, widget.stadiumName, widget.stadiumId, widget.price),
            ),
            const SizedBox(height: spaceMd),
            if (!simple) Row(children: [
              if (!widget.limitedTools) ...[
                Expanded(child: appToolButton(
                  icon: Icons.category_outlined,
                  label: tr('סוגים','Types'),
                  onTap: () => navigateTo(context, BookingTypesScreen(stadiumId: widget.stadiumId, stadiumName: widget.stadiumName)),
                )),
                const SizedBox(width: spaceXs),
                Expanded(child: appToolButton(
                  icon: Icons.image_outlined,
                  label: tr('תמונה','Image'),
                  onTap: () => navigateTo(context, StadiumImageScreen(stadiumId: widget.stadiumId, stadiumName: widget.stadiumName)),
                )),
                const SizedBox(width: spaceXs),
                Expanded(child: appToolButton(
                  icon: Icons.groups_outlined,
                  label: tr('קבוצות','Groups'),
                  onTap: () => navigateTo(context, OwnerSchoolScreen(courtId: widget.stadiumId)),
                )),
                const SizedBox(width: spaceXs),
              ],
              Expanded(child: appToolButton(
                icon: Icons.file_download_outlined,
                label: tr('ייצוא','Export'),
                onTap: dayBookings.isEmpty ? null : () => exportToCSV(context, dayBookings, '${widget.stadiumId}_${_days[_selDay]['date']}'),
              )),
            ]),
            const SizedBox(height: spaceSm),
            SizedBox(
              width: double.infinity, height: 46,
              child: OutlinedButton.icon(
                onPressed: () => _showRecurringBlockDialog(),
                icon: const Icon(Icons.event_repeat_outlined, size: 18, color: Colors.purple),
                label: Text(
                  tr('שעות סגורות קבועות (קבוצה / בית ספר)', 'Closed hours every week (group / school)'),
                  style: const TextStyle(color: Colors.purple, fontSize: 13, fontWeight: FontWeight.w800),
                ),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: Colors.purple.withValues(alpha: 0.4)),
                  backgroundColor: Colors.purple.withValues(alpha: 0.06),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(children: [
              secTitle(simple ? '${tr('השעות של', 'TIMES ON')} ${_days[_selDay]['name']} ${_days[_selDay]['date']}' : '${tr('לוח זמנים', 'SCHEDULE')} — ${_days[_selDay]['date']}'), const Spacer(),
              PopupMenuButton<int>(
                tooltip: tr('אורך משבצת', 'Slot length'),
                icon: simple ? null : Icon(Icons.schedule, color: textSecondary, size: 18),
                child: simple
                    ? Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.schedule, color: textSecondary, size: 16),
                          const SizedBox(width: 4),
                          Text(tr('אורך משחק', 'Game length'), style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w700)),
                        ]),
                      )
                    : null,
                color: cardColor,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(radiusLg),
                  side: BorderSide(color: borderColor),
                ),
                itemBuilder: (_) => [
                  for (final mins in (sportDefaults[_sport]!['slotOptions'] as List).cast<int>())
                    PopupMenuItem<int>(value: mins, child: Text(tr('$mins דקות', '$mins min'), style: TextStyle(color: textPrimary, fontSize: 13))),
                ],
                onSelected: (mins) => _setDayDuration(mins, bookedLabels.isNotEmpty),
              ),
              if (schedData != null && schedData['slots'] != null)
                TextButton(onPressed: _resetDay, child: Text(tr('איפוס', 'RESET'), style: TextStyle(color: colorWarning, fontSize: 11, fontWeight: FontWeight.w900))),
            ]),
            const SizedBox(height: 6),
            Row(children: [
              _dot(accentGreen, tr('פנוי','Free')), const SizedBox(width: 12),
              _dot(colorWarning, tr('תפוס','Booked')), const SizedBox(width: 12),
              _dot(Colors.red, tr('חסום','Blocked')), const SizedBox(width: 12),
              _dot(Colors.purple, tr('קבוע','Fixed')), const SizedBox(width: 12),
              _dot(Colors.blue, tr('בית ספר','School')),
            ]),
            const SizedBox(height: 12),
            AdaptiveGrid(minItemWidth: 420, children: slots.map<Widget>((slot) {
              final label = slotRangeLabel(slot);
              final isBooked  = bookedLabels.contains(label);
              final isBlocked = blockedLabels.contains(label);
              final fixedBlock = fixedBlockForSlot(recurringBlocks, widget.stadiumId, _days[_selDay]['date']!, label);
              final isFixed   = fixedBlock != null;
              final fixedClr  = fixedKindColor(fixedBlock?['kind'] as String?);
              final schoolName = (isBooked || isFixed) ? null
                  : trainingNameForSlot(trainingGroups, widget.stadiumId, _days[_selDay]['date']!, label);
              final fixedReason = isFixed ? recurringReasonForSlot(recurringBlocks, widget.stadiumId, _days[_selDay]['date']!, label) : null;
              final fixedId   = isFixed ? recurringIdForSlot(recurringBlocks, widget.stadiumId, _days[_selDay]['date']!, label) : null;
              final freedFixed = isFixed ? null : freedFixedForSlot(recurringBlocks, widget.stadiumId, _days[_selDay]['date']!, label);
              if (isToday) {
                final h = int.parse(slot['start']!.split(':')[0]);
                if (h < now.hour) return const SizedBox.shrink();
              }
              Color bg, border, textClr;
              if (isBooked)        { bg = colorWarning.withValues(alpha: 0.1); border = colorWarning.withValues(alpha: 0.5); textClr = colorWarning; }
              else if (isFixed)    { bg = fixedClr.withValues(alpha: 0.1); border = fixedClr.withValues(alpha: 0.5); textClr = fixedClr; }
              else if (schoolName != null) { bg = Colors.blue.withValues(alpha: 0.08); border = Colors.blue.withValues(alpha: 0.45); textClr = Colors.blue; }
              else if (isBlocked)  { bg = Colors.red.withValues(alpha: 0.08);   border = Colors.red.withValues(alpha: 0.4);    textClr = Colors.red; }
              else                 { bg = cardColor; border = accentGreen.withValues(alpha: 0.3); textClr = textPrimary; }
              return GestureDetector(
                onLongPress: (isFixed && fixedId != null) ? () => _fixedSlotMenu(fixedId, label) : null,
                child: Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12), border: Border.all(color: border)),
                child: Row(children: [
                  SizedBox(width: 120, child: Text(label, textDirection: TextDirection.ltr, style: TextStyle(color: textClr, fontWeight: FontWeight.w900, fontSize: 15))),
                  if (isBooked)        _badge(tr('תפוס','BOOKED'), colorWarning)
                  else if (isFixed)    Flexible(child: _badge('${fixedKindLabel(fixedBlock['kind'] as String?)} · ${fixedReason ?? ''}', fixedClr))
                  else if (schoolName != null) Flexible(child: _badge(schoolName, Colors.blue))
                  else if (isBlocked)  _badge(tr('חסום','BLOCKED'), Colors.red)
                  else if (freedFixed != null) _badge(tr('פנוי · הקבועים לא מגיעים', 'FREE · fixed group off'), accentGreen)
                  else                 _badge(tr('פנוי','FREE'), accentGreen),
                  const Spacer(),
                  if (isFixed) ...[
                    Semantics(identifier: 'fixed_options_$label', container: true, button: true, child: TextButton(
                      onPressed: fixedId != null ? () => _fixedSlotMenu(fixedId, label) : null,
                      child: Text(tr('אפשרויות', 'Options'), style: TextStyle(color: fixedClr, fontWeight: FontWeight.w800, fontSize: 12)),
                    )),
                  ] else if (schoolName != null) ...[
                    Text(tr('אימון', 'Training'), style: const TextStyle(color: Colors.blue, fontSize: 12, fontWeight: FontWeight.w700)),
                  ] else if (!isBooked) ...[
                    if (freedFixed != null)
                      IconButton(
                        icon: const Icon(Icons.undo_rounded, size: 18),
                        color: Colors.purple,
                        tooltip: tr('החזר לקבוע', 'Back to fixed'),
                        onPressed: () => _setFixedFree(freedFixed['id'] as String, _days[_selDay]['date']!, false),
                      ),
                    IconButton(icon: const Icon(Icons.edit_outlined, size: 18), color: textSecondary, tooltip: tr('שינוי השעות', 'Change times'), onPressed: () => _editSlot(slot, slots.indexOf(slot), bookedLabels, slots)),
                    if (simple)
                      TextButton(
                        onPressed: () => _toggleBlock(slot, isBlocked, bookedLabels),
                        child: Text(isBlocked ? tr('פתח', 'Open') : tr('סגור שעה', 'Close'),
                          style: TextStyle(color: isBlocked ? accentGreen : Colors.red, fontWeight: FontWeight.w800, fontSize: 12)),
                      )
                    else
                      IconButton(icon: Icon(isBlocked ? Icons.lock_open_outlined : Icons.block_outlined, size: 18), color: isBlocked ? accentGreen : Colors.red, onPressed: () => _toggleBlock(slot, isBlocked, bookedLabels)),
                  ] else ...[
                    Builder(builder: (ctx) {
                      try {
                        final match = bookedDocs.where((d) => d.data()['time'] == label).toList();
                        // Open booking (trial period): several groups at one time.
                        if (match.length > 1) {
                          return TextButton(
                            onPressed: () => showModalBottomSheet<void>(
                              context: context,
                              backgroundColor: cardColor,
                              shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
                              builder: (sheetCtx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
                                ListTile(title: Text(tr('${match.length} הזמנות ב-$label', '${match.length} bookings at $label'),
                                  style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900))),
                                for (final m in match)
                                  ListTile(
                                    leading: Icon(Icons.person_outline, color: colorWarning),
                                    title: Text((m.data()['userName'] as String?) ?? '', style: TextStyle(color: textPrimary)),
                                    subtitle: Text((m.data()['phone'] as String?) ?? '', style: TextStyle(color: textSecondary)),
                                    trailing: Icon(Icons.info_outline, color: accentGreen, size: 18),
                                    onTap: () {
                                      Navigator.pop(sheetCtx);
                                      showBookingDetails(context, m.data(), isAdmin: true, docId: m.id);
                                    }),
                                const SizedBox(height: spaceSm),
                              ])),
                            ),
                            child: Text(tr('${match.length} הזמנות · פרטים', '${match.length} bookings · details'),
                              style: TextStyle(color: colorWarning, fontWeight: FontWeight.w800, fontSize: 12)),
                          );
                        }
                        if (match.isNotEmpty) {
                          final bookingData = match.first.data();
                          final count = ((bookingData['players'] as List?) ?? []).length;
                          final phone = bookingData['phone'] as String? ?? '';
                          if (simple) {
                            return TextButton(
                              onPressed: () => showBookingDetails(context, bookingData, isAdmin: true, docId: match.first.id),
                              child: Text('${(bookingData['userName'] as String?) ?? ''} · ${tr('פרטים', 'Details')}',
                                style: TextStyle(color: colorWarning, fontWeight: FontWeight.w800, fontSize: 12)),
                            );
                          }
                          return GestureDetector(
                            onTap: () => showBookingDetails(context, bookingData, isAdmin: true, docId: match.first.id),
                            child: Row(children: [
                              if (phone.isNotEmpty) ...[Text(phone, style: TextStyle(color: accentGreen, fontSize: 11)), const SizedBox(width: 4)],
                              Text('$count/${bookingData['maxPlayers'] ?? 15}', style: TextStyle(color: textSecondary, fontSize: 12)),
                              const SizedBox(width: 4),
                              Icon(Icons.info_outline, color: accentGreen, size: 16),
                            ]),
                          );
                        }
                        return Text(tr('תפוס','booked'), style: TextStyle(color: textSecondary, fontSize: 12));
                      } catch (_) { return Text(tr('תפוס','booked'), style: TextStyle(color: textSecondary, fontSize: 12)); }
                    }),
                  ],
                ]),
              ),
              );
            }).toList()),
            const SizedBox(height: 8),
            if (!simple) Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.blue.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.blue.withValues(alpha: 0.2))),
              child: Row(children: [const Icon(Icons.info_outline, color: Colors.blue, size: 14), const SizedBox(width: 8), Expanded(child: Text('${tr('ערוך','Edit')} · ${tr('חסום/בטל','Block')} · ${tr('לחץ לפרטים וביטול','Tap for details and cancel')}', style: const TextStyle(color: Colors.blue, fontSize: 11)))])),
          ]);
        },
      ),
    );
    },
  );
    },
  );
  }

  Widget _dot(Color c, String l) => Row(children: [Container(width: 8, height: 8, decoration: BoxDecoration(color: c, shape: BoxShape.circle)), const SizedBox(width: 3), Text(l, style: TextStyle(color: textSecondary, fontSize: 10))]);
  Widget _badge(String t, Color c) => Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), decoration: BoxDecoration(color: c.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(6), border: Border.all(color: c.withValues(alpha: 0.4))), child: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c, fontSize: 10, fontWeight: FontWeight.w900)));
}
