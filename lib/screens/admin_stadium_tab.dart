import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../excel_report.dart';
import '../theme/colors.dart';
import '../models/enums.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/errors.dart';
import '../services/export_service.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/booking_details_dialog.dart';
import '../widgets/booking_widgets.dart';
import '../widgets/manual_booking_dialog.dart';
import '../widgets/no_show_button.dart';
import 'booking_types_screen.dart';
import 'stadium_image_screen.dart';
import '../school/school_admin.dart';
import '../widgets/design/design.dart';

// ==================== ADMIN BOOK CARD (with cancel + phone) ====================
Widget _adminBookCard(Map<String,dynamic> b, {required String docId, required BuildContext context}) {
  final t = context.text;
  final players = (b['players'] as List?)??[];
  final phone = b['phone'] as String? ?? '';
  final type = isHebrew ? (b['bookingType'] as String?) ?? '' : (b['bookingTypeEn'] ?? b['bookingType'] ?? '') as String;
  return StadiumCard(
      onTap: () => showBookingDetails(context, b, isAdmin: true, docId: docId),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text((b['userName'] as String?) ?? '', style: t.bodyStrong, maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (b['isManual'] == true) ...[
            StatusBadge(label: tr('ידנית', 'Manual'), tone: StatusTone.neutral),
            const SizedBox(width: AppSpace.s8),
          ],
          Text('${b['bookingCode']??''}', style: t.label.tabular),
        ]),
        const SizedBox(height: AppSpace.s4),
        Text('${b['day']} ${b['date']} · \u2066${b['time']}\u2069', style: t.body.tabular, maxLines: 1, overflow: TextOverflow.ellipsis),
        Text([
          tr('${players.length}/${b['maxPlayers'] ?? 15} שחקנים', '${players.length}/${b['maxPlayers'] ?? 15} players'),
          if (phone.isNotEmpty) phone,
          if (type.isNotEmpty) type,
        ].join(' · '), style: t.label.tabular, maxLines: 1, overflow: TextOverflow.ellipsis),
        NoShowButton(docId: docId, booking: b),
      ]),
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
  late List<DateTime> _dates;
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
    _dates = List.generate(14, (i) => DateTime(now.year, now.month, now.day + i));
    _days = List.generate(14, (i) {
      final d = _dates[i];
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
          content: Text(tr('אורך המשבצות עודכן ל-$durationMinutes דקות', 'Slot length set to $durationMinutes min')),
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
        backgroundColor: colorError));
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

        final times = [for (final t in allStartTimes) (t, t)];
        return AppFormDialog(
          title: tr('עריכת שעה', 'Edit the time'),
          submitLabel: tr('שמור', 'Save'),
          error: errorMsg,
          onSubmit: overlap ? null : () async {
            final newSlots = List<Map<String,String>>.from(currentSlots);
            newSlots[index] = {'start': selStart, 'end': selEnd};
            await FirebaseFirestore.instance.collection('admin_schedule').doc(_docId).set(
              {'slots': newSlots.map((s) => {'start': s['start'], 'end': s['end']}).toList()},
              SetOptions(merge: true));
            if (ctx.mounted) Navigator.pop(ctx);
          },
          children: [
            Row(children: [
              Expanded(child: AppDropdown<String>(
                label: tr('שעת התחלה', 'Start time'),
                value: selStart,
                options: times,
                onChanged: (v) => setS(() {
                  selStart = v!;
                  selEnd = addTwoHours(selStart);
                }),
              )),
              const SizedBox(width: AppSpace.item),
              Expanded(child: AppDropdown<String>(
                // A new start moves the end too: rebuild with that value.
                key: ValueKey('end_$selStart'),
                label: tr('שעת סיום', 'End time'),
                value: allStartTimes.contains(selEnd) ? selEnd : allStartTimes.last,
                options: times,
                onChanged: (v) => setS(() => selEnd = v!),
              )),
            ]),
            // What the slots before and after allow.
            if (index > 0) Padding(
              padding: const EdgeInsetsDirectional.only(top: AppSpace.s8),
              child: Text(tr('השעה הקודמת מסתיימת ב-$prevEnd', 'The slot before ends at $prevEnd'), style: uiText.caption),
            ),
            if (index < currentSlots.length - 1) Padding(
              padding: const EdgeInsetsDirectional.only(top: AppSpace.s4),
              child: Text(tr('השעה הבאה מתחילה ב-$nextStart', 'The next slot starts at $nextStart'), style: uiText.caption),
            ),
          ],
        );
      },
    ));
  }

  Future<void> _toggleBlock(Map<String,String> slot, bool isBlocked, Set<String> bookedLabels) async {
    final label = slotRangeLabel(slot);
    if (bookedLabels.contains(label)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('לא ניתן לחסום שעה תפוסה', 'Cannot block a booked slot')), backgroundColor: colorError));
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
      padding: const EdgeInsetsDirectional.only(top: AppSpace.s16),
      child: FieldLabel(t),
    );

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          return AppFormDialog(
            title: tr('שעות סגורות קבועות', 'Closed hours every week'),
            subtitle: tr('השעות ייסגרו להזמנה בכל שבוע. קבוצות אימון שפתחת בלשונית "בית ספר" כבר סוגרות את השעות שלהן לבד.',
                'These hours are closed to bookings every week. Training groups from the School tab already close their own hours.'),
            submitLabel: tr('סגור את השעות', 'Close these hours'),
            submitId: 'closed_save',
            busy: saving,
            error: error,
            onSubmit: () async {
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
                  ));
                }
              } catch (e) {
                setS(() { saving = false; error = tr('שגיאה בשמירה', 'Error saving'); });
              }
            },
            children: [
              FieldLabel(tr('בשביל מי?', 'Who is it for?')),
              AppSegmented<String>(
                segments: [for (final k in const ['group', 'school', 'other']) AppSegment(k, fixedKindLabel(k), semanticsId: 'closed_kind_$k')],
                selected: kind,
                onChanged: (k) => setS(() => kind = k),
              ),
              const SizedBox(height: AppSpace.s16),
              AppTextField(
                controller: nameCtrl,
                label: tr('שם', 'Name'),
                hint: kind == 'school' ? tr('לדוגמה: בית ספר לכדורגל', 'e.g. Football school') : tr('לדוגמה: הקבוצה של אבי', "e.g. Avi's group"),
                semanticsId: 'closed_name',
              ),
              label(tr('באילו ימים?', 'Which days?')),
              Wrap(spacing: AppSpace.s8, children: [
                for (var i = 0; i < 7; i++)
                  AppChip(label: dayNames[i], selected: days.contains(i), semanticsId: 'closed_day_$i',
                    onTap: () => setS(() => days.contains(i) ? days.remove(i) : days.add(i))),
              ]),
              const SizedBox(height: AppSpace.s12),
              Row(children: [
                Expanded(child: AppDropdown<String>(
                  label: tr('משעה', 'From'),
                  semanticsId: 'closed_from',
                  value: from,
                  options: [for (final st in starts) (st, st)],
                  onChanged: (v) => setS(() {
                    from = v ?? from;
                    final ok = endsAfter(from);
                    if (!ok.contains(to)) to = ok.isNotEmpty ? ok.first : to;
                  }),
                )),
                const SizedBox(width: AppSpace.item),
                Expanded(child: AppDropdown<String>(
                  key: ValueKey('to_$from'),
                  label: tr('עד שעה', 'To'),
                  semanticsId: 'closed_to',
                  value: endsAfter(from).contains(to) ? to : null,
                  options: [for (final e in endsAfter(from)) (e, e)],
                  onChanged: (v) => setS(() => to = v ?? to),
                )),
              ]),
              label(tr('עד מתי?', 'Until when?')),
              Wrap(spacing: AppSpace.s8, children: [
                AppChip(label: tr('ללא הגבלה', 'No end'), selected: until == null, semanticsId: 'closed_until_none',
                  onTap: () => setS(() => until = null)),
                AppChip(
                  label: until == null ? tr('עד תאריך…', 'Until a date…') : tr('עד ${until!.day}/${until!.month}/${until!.year}', 'Until ${until!.day}/${until!.month}/${until!.year}'),
                  selected: until != null,
                  semanticsId: 'closed_until_date',
                  onTap: () async {
                    final now = DateTime.now();
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: until ?? now.add(const Duration(days: 90)),
                      firstDate: now,
                      lastDate: now.add(const Duration(days: 730)),
                    );
                    if (picked != null) setS(() => until = picked);
                  },
                ),
              ]),
            ],
          );
        },
      ),
    );
    disposeAfterDialog(nameCtrl);
  }

  /// A fixed slot in the schedule: free it for this date only, or cancel it.
  Future<void> _fixedSlotMenu(String blockId, String label) async {
    final date = _days[_selDay]['date']!;
    final choice = await showAppSheet<String>(context,
      title: tr('שעות קבועות · \u200E$label', 'Fixed hours · $label'),
      builder: (sheet) => RowGroup(children: [
        AppRow(
          icon: Icons.event_available_outlined,
          title: tr('לפנות רק ב-$date', 'Free only on $date'),
          subtitle: tr('לא מגיעים באותו יום: כל השעות שלהם בתאריך הזה נפתחות להזמנה. בשבוע הבא חוזר לקבוע.', 'Not coming that day: all their hours on this date open for booking. Fixed again next week.'),
          semanticsId: 'fixed_free_once',
          onTap: () => Navigator.pop(sheet, 'once'),
        ),
        AppRow(
          icon: Icons.delete_outline_rounded,
          title: tr('לבטל לכל השבועות', 'Cancel every week'),
          danger: true,
          onTap: () => Navigator.pop(sheet, 'all'),
        ),
      ]));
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
      ));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  Future<void> _cancelRecurringBlock(String docId, String label) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr('לבטל את השעות הקבועות?', 'Cancel the fixed hours?')),
        content: Text(tr('זה יסיר את ה"$label" מכל השבועות הבאים.', 'This removes "$label" from all upcoming weeks.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('השאר', 'Keep'))),
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('בטל', 'Cancel'), style: TextStyle(color: colorError))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await FirebaseFirestore.instance.collection('recurring_blocks').doc(docId).delete();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('השעות הקבועות בוטלו', 'Fixed hours cancelled')),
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
        if (!snap.hasData) return const SkeletonList();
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

        if (docs.isEmpty) {
          return EmptyState(
            icon: upcoming ? Icons.calendar_today_outlined : Icons.history_rounded,
            title: upcoming ? tr('אין הזמנות עתידיות', 'No upcoming bookings') : tr('אין היסטוריה', 'No history'),
          );
        }

        final allBookings = docs.map((d) => d.data()).toList();
        return PageList(maxWidth: AppSize.wide, top: AppSpace.s12, children: [
          Align(alignment: AlignmentDirectional.centerEnd, child: CompactButton(
            icon: Icons.download_outlined,
            label: upcoming ? tr('ייצוא עתידיות','Export upcoming') : tr('ייצוא היסטוריה','Export history'),
            onPressed: () => exportToCSV(context, allBookings, '${widget.stadiumId}_${upcoming ? 'upcoming' : 'history'}'),
          )),
          const SizedBox(height: AppSpace.item),
          AdaptiveGrid(children: [for (final d in docs) _adminBookCard(d.data(), docId: d.id, context: context)]),
        ]);
      },
    );
  }

  /// The day a booking is played (bookingStart settles the year).
  DateTime? _dayOf(QueryDocumentSnapshot<Map<String, dynamic>> d) {
    final start = bookingStart(d.data());
    return start == null ? null : DateTime(start.year, start.month, start.day);
  }

  List<QueryDocumentSnapshot<Map<String, dynamic>>> _filterByRange(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs, DateTime from, DateTime to) {
    return docs.where((d) {
      final date = _dayOf(d);
      return date != null && !date.isBefore(DateTime(from.year, from.month, from.day)) &&
             !date.isAfter(DateTime(to.year, to.month, to.day));
    }).toList();
  }

  int _revenue(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) => docs.fold(0, (s, d) => s + bookingAmount(d.data()));
  int _owed(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) => docs.fold(0, (s, d) => s + bookingMissingAmount(d.data()));
  int _players(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) => docs.fold(0, (s, d) => s + ((d.data()['players'] as List?)?.length ?? 0));

  Widget _exportIcon(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs, String exportName) => IconButton(
    icon: const Icon(Icons.download_outlined, size: AppSize.icon),
    tooltip: tr('ייצוא', 'Export'),
    onPressed: docs.isEmpty ? null : () => exportToCSV(context, docs.map((d) => d.data()).toList(), exportName),
  );

  /// "Daily · 3 bookings · owed ₪200", the income and an export button.
  Widget _periodRow({
    required String title,
    String? subtitle,
    bool players = false,
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
    required String exportName,
  }) => AppRow(
    title: title,
    subtitle: [
      if (subtitle != null) subtitle,
      tr('${docs.length} הזמנות', '${docs.length} bookings'),
      if (players) tr('${_players(docs)} שחקנים', '${_players(docs)} players'),
      if (_owed(docs) > 0) tr('חסר ₪${_owed(docs)}', '₪${_owed(docs)} owed'),
    ].join(' · '),
    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
      Text('₪${_revenue(docs)}', style: context.text.bodyStrong.tabular),
      const SizedBox(width: AppSpace.s4),
      _exportIcon(docs, exportName),
    ]),
  );

  Widget _buildStadiumReports() {
    return StreamBuilder(
      stream: _bookingsStream,
      builder: (context, snap) {
        if (!snap.hasData) return const SkeletonList();
        final docs = snap.data!.docs;
        final now = DateTime.now();

        final dayDocs   = _filterByRange(docs, DateTime(now.year, now.month, now.day), now);
        final weekStart = now.subtract(Duration(days: now.weekday - 1));
        final weekDocs  = _filterByRange(docs, weekStart, now);
        final monthDocs = _filterByRange(docs, DateTime(now.year, now.month, 1), now);
        final customDocs = _filterByRange(docs, _reportFrom, _reportTo);

        final monthNames   = ['','ינואר','פברואר','מרץ','אפריל','מאי','יוני','יולי','אוגוסט','ספטמבר','אוקטובר','נובמבר','דצמבר'];
        final monthNamesEn = ['','January','February','March','April','May','June','July','August','September','October','November','December'];
        String monthName(DateTime m) =>
            '${tr(monthNames[m.month], monthNamesEn[m.month])}${m.year == now.year ? '' : ' ${m.year}'}';

        // The first of each month that has bookings, newest first.
        final Map<DateTime, List<QueryDocumentSnapshot<Map<String, dynamic>>>> byMonth = {};
        for (final d in docs) {
          final day = _dayOf(d);
          if (day != null) byMonth.putIfAbsent(DateTime(day.year, day.month), () => []).add(d);
        }
        final sortedMonths = byMonth.keys.toList()..sort((a, b) => b.compareTo(a));

        // Custom date-picker helper
        Widget datePicker(DateTime val, bool isFrom) => CompactButton(
          icon: Icons.calendar_today_outlined,
          label: '${val.day}/${val.month}/${val.year}',
          onPressed: () async {
            final picked = await showDatePicker(
              context: context, initialDate: val,
              firstDate: DateTime(2024),
              lastDate: isFrom ? DateTime.now() : DateTime.now().add(const Duration(days: 1)));
            if (picked != null) setState(() { if (isFrom) _reportFrom = picked; else _reportTo = picked; });
          },
        );
        Widget figure(String value, String label) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value, style: context.text.h2.tabular, maxLines: 1),
          Text(label, style: context.text.caption),
        ]);

        return PageList(maxWidth: AppSize.wide, top: AppSpace.s16, children: [
          SectionHeader(title: tr('הכנסות וייצוא', 'Income and export')),
          const SizedBox(height: AppSpace.item),
          RowGroup(children: [
            _periodRow(title: tr('היום', 'Today'), docs: dayDocs,
              exportName: '${widget.stadiumId}_daily_${now.day}-${now.month}'),
            _periodRow(title: tr('השבוע', 'This week'), subtitle: '${weekStart.day}/${weekStart.month}–${now.day}/${now.month}',
              docs: weekDocs, exportName: '${widget.stadiumId}_weekly_${weekStart.day}-${weekStart.month}'),
            _periodRow(title: tr('החודש', 'This month'), subtitle: monthName(now),
              docs: monthDocs, exportName: '${widget.stadiumId}_monthly_${now.month}-${now.year}'),
          ]),

          const SizedBox(height: AppSpace.section),
          SectionHeader(title: tr('טווח תאריכים', 'Date range')),
          const SizedBox(height: AppSpace.item),
          StadiumCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              datePicker(_reportFrom, true),
              Text(tr('עד', 'to'), style: context.text.label),
              datePicker(_reportTo, false),
            ]),
            const SizedBox(height: AppSpace.s16),
            Wrap(spacing: AppSpace.s24, runSpacing: AppSpace.s12, children: [
              figure('${customDocs.length}', tr('הזמנות', 'bookings')),
              figure('${_players(customDocs)}', tr('שחקנים', 'players')),
              figure('₪${_revenue(customDocs)}', tr('הכנסות', 'income')),
              figure('₪${_owed(customDocs)}', tr('חסר', 'owed')),
            ]),
            const SizedBox(height: AppSpace.s16),
            SecondaryButton(
              label: tr('ייצוא הטווח', 'Export this range'),
              icon: Icons.download_outlined,
              onPressed: customDocs.isEmpty ? null : () => exportToCSV(context, customDocs.map((d) => d.data()).toList(),
                '${widget.stadiumId}_custom_${_reportFrom.day}-${_reportFrom.month}_${_reportTo.day}-${_reportTo.month}'),
            ),
          ])),

          const SizedBox(height: AppSpace.section),
          SectionHeader(title: tr('לפי חודש', 'By month')),
          const SizedBox(height: AppSpace.item),
          if (sortedMonths.isEmpty)
            Text(tr('אין עדיין הזמנות', 'No bookings yet'), style: context.text.body.copyWith(color: context.colors.textSecondary)),
          RowGroup(children: [
            for (final m in sortedMonths)
              _periodRow(title: monthName(m), players: true, docs: byMonth[m]!, exportName: '${widget.stadiumId}_${m.month}-${m.year}'),
          ]),
        ]);
      },
    );
  }

  Widget _daySelector() => Padding(
    padding: const EdgeInsetsDirectional.symmetric(vertical: AppSpace.s12),
    child: Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: AppSize.wide),
      child: Padding(
        padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.screen),
        child: DateStrip(days: _dates, selected: _selDay, onSelect: (i) => setState(() => _selDay = i)),
      ),
    )),
  );

  Widget _searchField(String id, String hint) => Center(child: ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: AppSize.wide),
    child: Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(AppSpace.screen, AppSpace.s12, AppSpace.screen, 0),
      child: AppTextField(
        hint: hint,
        prefixIcon: Icons.search_rounded,
        onChanged: (v) => setState(() => _search = v),
        semanticsId: id,
      ),
    ),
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
            tabs: [
              Tab(text: tr('הכנסות', 'Income')),
              Tab(text: tr('הזמנות שעברו', 'Past bookings')),
            ],
          ),
          Expanded(child: TabBarView(children: [
            _buildStadiumReports(),
            Column(children: [
              _searchField('past_search', tr('חיפוש לפי מספר הזמנה, שם או טלפון', 'Search by booking number, name or phone')),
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
        _searchField('booking_search', tr('חפש לפי שם, תאריך, טלפון...', 'Search by name, date, phone...')),
      ],
      // Tabs
      Center(heightFactor: 1, child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: AppSize.wide),
        child: TabBar(
        controller: _tabController,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s4),
        tabs: [
          Tab(text: tr('לוח זמנים','Schedule')),
          Tab(text: tr('עתידיות','Upcoming')),
          Tab(text: tr('היסטוריה','History')),
          Tab(text: tr('דוחות','Reports')),
        ],
      ),
      )),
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

          final ownSlots = schedData != null && schedData['slots'] != null;
          return PageList(maxWidth: AppSize.wide, top: AppSpace.s4, children: [
            Row(children: [
              Expanded(child: StatTile(value: '$totalBookings', label: tr('הזמנות', 'Bookings'))),
              const SizedBox(width: AppSpace.item),
              Expanded(child: StatTile(value: '₪$totalRevenue', label: tr('הכנסות', 'Income'))),
            ]),
            const SizedBox(height: AppSpace.s16),
            PrimaryButton(
              label: simple ? tr('הוספת הזמנה', 'Add a booking') : tr('הוסף הזמנה ידנית','Add a manual booking'),
              icon: Icons.add_rounded,
              onPressed: () => showManualBookingDialog(context, widget.stadiumName, widget.stadiumId, widget.price),
            ),
            const SizedBox(height: AppSpace.item),
            Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
              CompactButton(
                icon: Icons.event_repeat_outlined,
                label: tr('שעות סגורות קבועות', 'Closed hours every week'),
                onPressed: () => _showRecurringBlockDialog(),
              ),
              if (!simple && !widget.limitedTools) ...[
                CompactButton(
                  icon: Icons.category_outlined,
                  label: tr('סוגי הזמנות', 'Booking types'),
                  onPressed: () => navigateTo(context, BookingTypesScreen(stadiumId: widget.stadiumId, stadiumName: widget.stadiumName)),
                ),
                CompactButton(
                  icon: Icons.image_outlined,
                  label: tr('תמונה', 'Photo'),
                  onPressed: () => navigateTo(context, StadiumImageScreen(stadiumId: widget.stadiumId, stadiumName: widget.stadiumName)),
                ),
                CompactButton(
                  icon: Icons.groups_outlined,
                  label: tr('קבוצות', 'Groups'),
                  onPressed: () => navigateTo(context, OwnerSchoolScreen(courtId: widget.stadiumId)),
                ),
              ],
              if (!simple) CompactButton(
                icon: Icons.download_outlined,
                label: tr('ייצוא', 'Export'),
                onPressed: dayBookings.isEmpty ? null : () => exportToCSV(context, dayBookings, '${widget.stadiumId}_${_days[_selDay]['date']}'),
              ),
            ]),
            const SizedBox(height: AppSpace.section),
            SectionHeader(
              title: '${tr('השעות של', 'Times on')} ${_days[_selDay]['name']} ${_days[_selDay]['date']}',
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                if (ownSlots) GhostButton(label: tr('איפוס', 'Reset'), onPressed: _resetDay),
                PopupMenuButton<int>(
                  tooltip: tr('אורך משחק', 'Game length'),
                  icon: Icon(Icons.timelapse_rounded, color: textSecondary, size: AppSize.icon),
                  itemBuilder: (_) => [
                    for (final mins in (sportDefaults[_sport]!['slotOptions'] as List).cast<int>())
                      PopupMenuItem<int>(value: mins, child: Text(tr('$mins דקות', '$mins min'))),
                  ],
                  onSelected: (mins) => _setDayDuration(mins, bookedLabels.isNotEmpty),
                ),
              ]),
            ),
            const SizedBox(height: AppSpace.s4),
            Text(tr('לחץ על הזמנה כדי לראות פרטים או לבטל. אפשר לסגור שעה פנויה, למשל לתיקון המגרש.',
                'Tap a booking to see it or cancel it. You can close a free time, e.g. for repairs.'),
              style: context.text.label),
            const SizedBox(height: AppSpace.item),
            AdaptiveGrid(minItemWidth: 420, gap: AppSpace.s8, children: slots
              .where((slot) => !isToday || int.parse(slot['start']!.split(':')[0]) >= now.hour)
              .map<Widget>((slot) {
              final label = slotRangeLabel(slot);
              final isBooked  = bookedLabels.contains(label);
              final isBlocked = blockedLabels.contains(label);
              final fixedBlock = fixedBlockForSlot(recurringBlocks, widget.stadiumId, _days[_selDay]['date']!, label);
              final isFixed   = fixedBlock != null;
              final schoolName = (isBooked || isFixed) ? null
                  : trainingNameForSlot(trainingGroups, widget.stadiumId, _days[_selDay]['date']!, label);
              final fixedReason = isFixed ? recurringReasonForSlot(recurringBlocks, widget.stadiumId, _days[_selDay]['date']!, label) : null;
              final fixedId   = isFixed ? recurringIdForSlot(recurringBlocks, widget.stadiumId, _days[_selDay]['date']!, label) : null;
              final freedFixed = isFixed ? null : freedFixedForSlot(recurringBlocks, widget.stadiumId, _days[_selDay]['date']!, label);
              final time = Text(label.replaceAll(' - ', '–'), textDirection: TextDirection.ltr, style: context.text.h2.tabular);
              final match = !isBooked ? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]
                  : bookedDocs.where((d) => d.data()['time'] == label).toList();
              void openBooking(QueryDocumentSnapshot<Map<String, dynamic>> d) =>
                  showBookingDetails(context, d.data(), isAdmin: true, docId: d.id);

              // Booked: who, how to reach them and how full it is.
              if (isBooked) {
                final b = match.isEmpty ? const <String, dynamic>{} : match.first.data();
                final phone = (b['phone'] as String?) ?? '';
                return _slotCard(
                  time: time,
                  badge: StatusBadge(label: tr('תפוס', 'Booked'), tone: StatusTone.warning),
                  // Open booking (trial period): several groups at one time.
                  detail: match.length > 1
                      ? tr('${match.length} הזמנות', '${match.length} bookings')
                      : [
                          (b['userName'] as String?) ?? '',
                          if (phone.isNotEmpty) phone,
                          if (match.isNotEmpty) '${((b['players'] as List?) ?? const []).length}/${b['maxPlayers'] ?? 15}',
                        ].where((v) => v.isNotEmpty).join(' · '),
                  onTap: match.isEmpty ? null : match.length == 1 ? () => openBooking(match.first)
                      : () => showAppSheet<void>(context,
                          title: tr('${match.length} הזמנות ב-$label', '${match.length} bookings at $label'),
                          builder: (sheet) => SingleChildScrollView(child: RowGroup(children: [
                            for (final m in match) AppRow(
                              icon: Icons.person_outline_rounded,
                              title: (m.data()['userName'] as String?) ?? '',
                              subtitle: (m.data()['phone'] as String?) ?? '',
                              onTap: () { Navigator.pop(sheet); openBooking(m); },
                            ),
                          ]))),
                );
              }
              if (isFixed) {
                return _slotCard(
                  time: time,
                  badge: StatusBadge(label: fixedKindLabel(fixedBlock['kind'] as String?), tone: StatusTone.neutral, icon: Icons.event_repeat_outlined),
                  detail: fixedReason,
                  actions: [Semantics(identifier: 'fixed_options_$label', container: true, button: true, child: GhostButton(
                    label: tr('אפשרויות', 'Options'),
                    onPressed: fixedId != null ? () => _fixedSlotMenu(fixedId, label) : null,
                  ))],
                );
              }
              if (schoolName != null) {
                return _slotCard(
                  time: time,
                  badge: StatusBadge(label: tr('אימון', 'Training'), tone: StatusTone.info),
                  detail: schoolName,
                );
              }
              return _slotCard(
                time: time,
                badge: isBlocked ? StatusBadge(label: tr('סגור', 'Closed'), tone: StatusTone.danger)
                    : StatusBadge(label: tr('פנוי', 'Free')),
                detail: !isBlocked && freedFixed != null ? tr('הקבועים לא מגיעים', "The fixed group isn't coming") : null,
                actions: [
                  if (freedFixed != null) IconButton(
                    icon: const Icon(Icons.undo_rounded, size: AppSize.icon),
                    tooltip: tr('החזר לקבוע', 'Back to fixed'),
                    onPressed: () => _setFixedFree(freedFixed['id'] as String, _days[_selDay]['date']!, false),
                  ),
                  IconButton(icon: const Icon(Icons.edit_outlined, size: AppSize.icon), tooltip: tr('שינוי השעות', 'Change times'),
                    onPressed: () => _editSlot(slot, slots.indexOf(slot), bookedLabels, slots)),
                  GhostButton(label: isBlocked ? tr('פתח', 'Open') : tr('סגור שעה', 'Close'),
                    onPressed: () => _toggleBlock(slot, isBlocked, bookedLabels)),
                ],
              );
            }).toList()),
          ]);
        },
      ),
    );
    },
  );
    },
  );
  }

  /// One time on the board: the hours and their status, a line about who has
  /// it, and what the admin can do.
  Widget _slotCard({required Widget time, required Widget badge, String? detail, VoidCallback? onTap, List<Widget> actions = const []}) => StadiumCard(
      onTap: onTap,
      padding: const EdgeInsetsDirectional.fromSTEB(AppSpace.card, AppSpace.s8, AppSpace.s8, AppSpace.s8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: AppSize.touch),
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Wrap(spacing: AppSpace.s12, crossAxisAlignment: WrapCrossAlignment.center, children: [time, badge]),
            if (detail != null && detail.isNotEmpty)
              Text(detail, style: context.text.label.tabular, maxLines: 1, overflow: TextOverflow.ellipsis),
          ])),
          ...actions,
          if (onTap != null) Padding(
            padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s8),
            child: Icon(Icons.arrow_forward_ios_rounded, size: 14, color: context.colors.textSecondary),
          ),
        ]),
      ),
    );
}
