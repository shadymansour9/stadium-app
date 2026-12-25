import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../services/auth_service.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/contact_share.dart';
import '../services/court_photos.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/booking_share_panel.dart';
import '../widgets/booking_widgets.dart';
import '../widgets/court_info.dart';
import '../widgets/design/design.dart';
import '../widgets/no_show_button.dart';
import '../widgets/push_prompt_banner.dart';
import '../home/price_split.dart';
import '../games/open_games.dart' show newJoinToken;
import '../services/server_calls.dart' show newJoinLink;
import '../modules/store_shop.dart';

// ==================== BOOKING SCREEN ====================
// DESIGN.md 8 (Venue / booking): the court's picture, name and place, the
// days, the times as slot pills, and a sticky bar with the price and
// "continue". The booking flow itself (checks, transaction, dialogs) is
// unchanged.
class BookingScreen extends StatefulWidget {
  final Map<String, dynamic> stadium;
  /// All courts of the venue, for switching without going back.
  final List<Map<String, dynamic>>? courts;
  final int initialDay;
  const BookingScreen({super.key, required this.stadium, this.courts, this.initialDay = 0});
  @override State<BookingScreen> createState() => _BookingScreenState();
}
class _BookingScreenState extends State<BookingScreen> {
  int _selDay = 0; int? _selSlot; bool _booking = false;
  /// Times and taken slots are loading (first open, another day).
  bool _loading = true;
  /// The court's photos (court_photos), shown at the top.
  List<String> _photos = [];
  late List<Map<String, String>> _days;
  late List<DateTime> _dates;
  Set<String> _bookedSlots = {}, _blockedSlots = {};
  /// This player's own bookings at this court on the day ("Yours").
  Set<String> _myTimes = {};
  /// Taken times on this day the player asked to hear about (waitlist).
  Set<String> _waitingSlots = {};
  late List<Map<String, String>> _slots = defaultSlotsForStadium(widget.stadium);
  List<Map<String, dynamic>> _bookingTypes = [];
  Map<String, dynamic>? _selectedType;
  // Tennis only: singles (2 players) or doubles (4). Ignored for other sports.
  bool _tennisDoubles = false;
  /// How the booker will pay ('cash' / 'paybox'), from the court's methods.
  String? _payMethod;

  String get _sport => sportOf(widget.stadium);

  /// Max players for a new booking: the court's setting (default 4 for
  /// padel/tennis, 15 for football); tennis singles is always 2.
  int get _maxPlayersForBooking {
    if (_sport == kSportTennis && !_tennisDoubles) {
      return sportDefaults[kSportTennis]!['singlesPlayers'] as int;
    }
    return courtMaxPlayers(widget.stadium);
  }
  List<Map<String, dynamic>> _trainingGroups = [];
  List<Map<String, dynamic>> _recurringBlocks = [];

  @override void initState() { super.initState(); _selDay = widget.initialDay; _buildDays(); _loadData(); _loadPhotos(); }

  Future<void> _loadPhotos() async {
    try {
      final d = await FirebaseFirestore.instance.collection('court_photos').doc(widget.stadium['id'] as String).get();
      final list = courtPhotoLists(d.data()).$1.where((p) => p.isNotEmpty).toList();
      if (mounted && list.isNotEmpty) setState(() => _photos = list);
    } catch (_) {/* the thumbnail or the drawn pitch is enough */}
  }

  /// The court's photos (swipe), else its thumbnail, else a drawn pitch.
  Widget _cover() {
    final thumb = courtThumb(widget.stadium);
    final images = _photos.isNotEmpty ? _photos : [if (thumb != null) thumb];
    return Semantics(identifier: 'booking_hero', container: true,
      child: CourtCover(photos: images, photo: (src) => courtPhoto(src)));
  }

  /// "Haifa · Football · Parking": city, sport and what the place offers.
  String _placeLine(Map<String, dynamic>? venue, String title) {
    final court = widget.stadium['name'] as String? ?? '';
    return [
      if (court.isNotEmpty && court != title && (widget.courts?.length ?? 0) <= 1) court,
      if (venue != null) cityLabel(venueCityKey(venue)),
      sportLabel(_sport),
      for (final k in courtAmenities(widget.stadium).take(2)) tr(kAmenities[k]!.$1, kAmenities[k]!.$2),
    ].join(' · ');
  }

  void _switchCourt(Map<String, dynamic> court) {
    if (court['id'] == widget.stadium['id']) return;
    Navigator.of(context).pushReplacement(PageRouteBuilder(
      transitionDuration: Duration.zero,
      pageBuilder: (_, __, ___) => BookingScreen(stadium: court, courts: widget.courts, initialDay: _selDay),
    ));
  }

  Widget _courtPicker() => Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
    for (final c in widget.courts!)
      AppChip(
        label: c['name'] as String,
        icon: sportIcon(sportOf(c)),
        selected: c['id'] == widget.stadium['id'],
        semanticsId: 'stadium_card_${c['id']}',
        onTap: () => _switchCourt(c),
      ),
  ]);

  void _buildDays() {
    final now = DateTime.now();
    _dates = List.generate(14, (i) => DateTime(now.year, now.month, now.day + i));
    _days = [
      for (final d in _dates) {
        'name': hebrewWeekday(d.weekday, isHebrew),
        'date': '${d.day}/${d.month}',
        'full': '${d.year}-${d.month.toString().padLeft(2,'0')}-${d.day.toString().padLeft(2,'0')}',
      },
    ];
  }

  void _pickDay(int i) {
    if (i == _selDay) return;
    setState(() { _selDay = i; _selSlot = null; });
    _loadData();
  }

  String get _docId => '${widget.stadium['id']}_${_days[_selDay]['full']}';

  Future<void> _loadData() async {
    final date = _days[_selDay]['date']!;
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        FirebaseFirestore.instance.collection('booking_slots').where('stadiumId', isEqualTo: widget.stadium['id']).where('date', isEqualTo: date).get(),
        FirebaseFirestore.instance.collection('admin_schedule').doc(_docId).get(),
        FirebaseFirestore.instance.collection('booking_types').where('stadiumId', isEqualTo: widget.stadium['id']).get(),
        FirebaseFirestore.instance.collection('school_groups').where('stadiumId', isEqualTo: widget.stadium['id']).get(),
        FirebaseFirestore.instance.collection('recurring_blocks').where('stadiumId', isEqualTo: widget.stadium['id']).get(),
      ]);
      _loadWaitlist(date);
      _loadMine(date);
      final bSnap = results[0] as QuerySnapshot<Map<String, dynamic>>;
      final sSnap = results[1] as DocumentSnapshot<Map<String, dynamic>>;
      final tSnap = results[2] as QuerySnapshot<Map<String, dynamic>>;
      final gSnap = results[3] as QuerySnapshot<Map<String, dynamic>>;
      final rSnap = results[4] as QuerySnapshot<Map<String, dynamic>>;
      List<Map<String, dynamic>> types = tSnap.docs.map((d) => {'id': d.id, ...d.data()}).toList();
      if (types.isEmpty && courtHasOwnHours(widget.stadium)) {
        types = [plainCourtType(widget.stadium)];
      }
      if (types.isEmpty) {
        types = defaultBookingTypes.map((t) => {...t, 'price': widget.stadium['price'] ?? t['price']}).toList();
      }
      if (!mounted) return;
      setState(() {
        _loading = false;
        _bookedSlots = courtOpenBooking(widget.stadium) ? <String>{} : bSnap.docs.map((d) => d.data()['time'] as String).toSet();
        _trainingGroups = schoolGroupsAsTraining(gSnap.docs);
        _recurringBlocks = rSnap.docs.map((d) => {'id': d.id, ...d.data()}).toList();
        _bookingTypes = types;
        if (_selectedType == null && types.isNotEmpty) _selectedType = types.first;
        if (sSnap.exists) {
          _blockedSlots = Set<String>.from(sSnap.data()?['blocked'] ?? []);
          if (sSnap.data()?['slots'] != null) {
            final raw = sSnap.data()!['slots'] as List;
            _slots = raw.map((s) => {'start': s['start'] as String, 'end': s['end'] as String}).toList();
          } else if (sSnap.data()?['slotDurationMinutes'] != null && courtHasOwnHours(widget.stadium)) {
            _slots = buildSlotsBetween(
              (widget.stadium['openTime'] as String?) ?? '08:00',
              (widget.stadium['closeTime'] as String?) ?? '00:00',
              sSnap.data()!['slotDurationMinutes'] as int,
            );
          } else { _slots = defaultSlotsForStadium(widget.stadium); }
        } else { _blockedSlots = {}; _slots = defaultSlotsForStadium(widget.stadium); }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showAppError(context, e);
    }
  }

  /// The player's own games here on [date], booked or joined: "Yours".
  Future<void> _loadMine(String date) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || isGuestUser) return;
    final col = FirebaseFirestore.instance.collection('bookings');
    try {
      final snaps = await Future.wait([
        col.where('userId', isEqualTo: uid).where('date', isEqualTo: date).get(),
        col.where('playerIds', arrayContains: uid).get(),
      ]);
      if (!mounted || _days[_selDay]['date'] != date) return;
      setState(() => _myTimes = {
        for (final s in snaps)
          for (final d in s.docs)
            if (d.data()['stadiumId'] == widget.stadium['id'] && d.data()['date'] == date) '${d.data()['time']}',
      });
    } catch (_) {/* "Yours" is a nice-to-have */}
  }

  String _waitlistId(String date, String label) {
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final start = label.split('-').first.trim();
    return '${uid}_${widget.stadium['id']}_${date.replaceAll('/', '-')}_$start';
  }

  Future<void> _loadWaitlist(String date) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || isGuestUser) return;
    try {
      final snap = await FirebaseFirestore.instance.collection('waitlist').where('userId', isEqualTo: uid).get();
      if (!mounted) return;
      setState(() => _waitingSlots = {
        for (final d in snap.docs)
          if (d.data()['stadiumId'] == widget.stadium['id'] && d.data()['date'] == date) d.data()['time'] as String,
      });
    } catch (_) {/* waitlist is a nice-to-have */}
  }

  /// A taken time: ask to get an email if it frees up (or stop waiting).
  Future<void> _toggleWaitlist(String label) async {
    if (!await requireAccount(context) || !mounted) return;
    final date = _days[_selDay]['date']!;
    final waiting = _waitingSlots.contains(label);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Semantics(identifier: 'waitlist_dialog', container: true, child: Row(children: [
          Icon(waiting ? Icons.notifications_off_outlined : Icons.notifications_active_outlined, color: ctx.colors.warning),
          const SizedBox(width: AppSpace.s8),
          Expanded(child: Text(waiting ? tr('להפסיק לחכות לשעה הזו?', 'Stop waiting for this time?') : tr('השעה תפוסה', 'This time is taken'))),
        ])),
        content: Text(
          waiting
              ? tr('לא נשלח לך מייל אם $label מתפנה.', "We won't email you if $label frees up.")
              : tr('רוצה שנשלח לך מייל אם $label מתפנה? מי שמזמין ראשון תופס.', 'Want an email if $label frees up? First to book gets it.'),
        ),
        actions: [
          GhostButton(label: tr('ביטול', 'Cancel'), onPressed: () => Navigator.pop(ctx, false)),
          PrimaryButton(label: waiting ? tr('הפסק לחכות', 'Stop waiting') : tr('תודיעו לי', 'Notify me'),
            expand: false, semanticsId: 'waitlist_confirm', onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final ref = FirebaseFirestore.instance.collection('waitlist').doc(_waitlistId(date, label));
    try {
      if (waiting) {
        await ref.delete();
      } else {
        await ref.set({
          'userId': FirebaseAuth.instance.currentUser!.uid,
          'stadiumId': widget.stadium['id'],
          'stadiumName': widget.stadium['name'] ?? '',
          'date': date,
          'time': label,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
      if (!mounted) return;
      setState(() => waiting ? _waitingSlots.remove(label) : _waitingSlots.add(label));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(waiting
          ? tr('הוסרת מרשימת ההמתנה', 'Removed from the waitlist')
          : tr('נשלח לך מייל אם השעה מתפנה', "We'll email you if it frees up"))));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  String _status(String label) {
    if (recurringBlockForSlot(_recurringBlocks, widget.stadium['id'] as String, _days[_selDay]['date']!, label)) return 'fixed';
    if (_blockedSlots.contains(label)) return 'blocked';
    if (_bookedSlots.contains(label))  return 'booked';
    if (trainingOverlapForSlot(_trainingGroups, widget.stadium['id'] as String, _days[_selDay]['date']!, label)) return 'training';
    return 'available';
  }

  List<Map<String,String>> get _visibleSlots {
    final now = DateTime.now();
    return _slots.where((s) {
      if (_selDay != 0) return true;
      final h = int.parse(s['start']!.split(':')[0]);
      return h > now.hour;
    }).toList();
  }

  /// After kNoShowLimit "didn't show up" marks, booking goes through the court.
  /// True (after telling them whom to call) when that's the case.
  Future<bool> _blockedForNoShows() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;
    int count;
    try {
      final u = await FirebaseFirestore.instance.collection('users').doc(uid).get();
      count = (u.data()?['noShows'] as num?)?.toInt() ?? 0;
    } catch (_) {
      return false;
    }
    if (count < kNoShowLimit || !mounted) return false;
    final phone = ((widget.stadium['contactPhone'] as String?) ?? '').trim();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Semantics(identifier: 'noshow_blocked_dialog', container: true, child: Row(children: [
          Icon(Icons.person_off_outlined, color: ctx.colors.danger),
          const SizedBox(width: AppSpace.s8),
          Expanded(child: Text(tr('הזמנה דרך המגרש', 'Book through the court'))),
        ])),
        content: Text(
          tr('סומנת $count פעמים שלא הגעת להזמנה. מעכשיו מזמינים דרך המגרש${phone.isEmpty ? '' : ' בטלפון $phone'}.',
             'You were marked $count times as not showing up. From now on, book through the court${phone.isEmpty ? '' : ' at $phone'}.'),
        ),
        actions: [
          if (phone.isNotEmpty)
            SecondaryButton(label: tr('התקשר', 'Call'), icon: Icons.call_outlined, expand: false,
              onPressed: () { Navigator.pop(ctx); openExternalLink(context, Uri(scheme: 'tel', path: phone)); }),
          GhostButton(label: tr('הבנתי', 'OK'), onPressed: () => Navigator.pop(ctx)),
        ],
      ),
    );
    return true;
  }

  /// A player books one time per day at each place. Another one goes through
  /// the court admin, who adds it by hand (their bookings have no limit).
  /// True when the player already has one, after telling them whom to call.
  Future<bool> _alreadyBookedThatDay() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;
    final date = _days[_selDay]['date'];
    final venue = venueForStadium(widget.stadium['id'] as String);
    final ids = ((venue?['stadiumIds'] as List?) ?? [widget.stadium['id']]).cast<String>();
    final names = <String>{
      for (final id in ids) (stadiumById(id)?['name'] as String?) ?? '',
      widget.stadium['name'] as String,
    }..remove('');
    final col = FirebaseFirestore.instance.collection('bookings');
    final List<QuerySnapshot<Map<String, dynamic>>> snaps;
    try {
      snaps = await Future.wait([
        col.where('userId', isEqualTo: uid).where('date', isEqualTo: date).get(),
        // games joined from a friend's link or code
        col.where('playerIds', arrayContains: uid).get(),
      ]);
    } catch (_) {
      return false; // can't check right now: let the booking go ahead
    }
    final seen = <String>{};
    final mine = [
      for (final snap in snaps)
        for (final d in snap.docs)
          if (seen.add(d.id) && d.data()['date'] == date
              && (ids.contains(d.data()['stadiumId']) || names.contains(d.data()['stadiumName']))) d,
    ];
    if (mine.isEmpty || !mounted) return false;
    final b = mine.first.data();
    final joined = b['userId'] != uid;
    final phone = ((widget.stadium['contactPhone'] as String?) ?? '').trim();
    final isToday = _selDay == 0;
    final placeName = (venue?['name'] as String?) ?? (widget.stadium['name'] as String);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Semantics(identifier: 'daily_limit_dialog', container: true, child: Row(children: [
          Icon(Icons.event_busy_outlined, color: ctx.colors.warning),
          const SizedBox(width: AppSpace.s8),
          Expanded(child: Text(isToday ? tr('כבר יש לך משחק היום', 'You already play today')
                                       : tr('כבר יש לך משחק ביום הזה', 'You already play that day'))),
        ])),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(joined
              ? tr('הצטרפת למשחק של ${b['userName'] ?? 'חבר'}: ${b['date']} בשעה ${b['time']}.', "You joined ${b['userName'] ?? 'a friend'}'s game: ${b['date']} at ${b['time']}.")
              : tr('ההזמנה שלך: ${b['date']} בשעה ${b['time']}.', 'Your booking: ${b['date']} at ${b['time']}.'),
            style: ctx.text.bodyStrong),
          const SizedBox(height: AppSpace.s8),
          Text(phone.isEmpty
              ? tr('אפשר להזמין שעה אחת ביום ב$placeName. רוצה עוד שעה? פנה למנהל המגרש והוא יוסיף אותה בשבילך.',
                   'You can book one time a day at $placeName. Want another? Ask the court manager to add it for you.')
              : tr('אפשר להזמין שעה אחת ביום ב$placeName. רוצה עוד שעה? התקשר למנהל המגרש והוא יוסיף אותה בשבילך.',
                   'You can book one time a day at $placeName. Want another? Call the court manager to add it for you.'),
            style: ctx.text.body.copyWith(color: ctx.colors.textSecondary)),
          if (phone.isNotEmpty) ...[
            const SizedBox(height: AppSpace.s16),
            Row(children: [
              Expanded(child: SecondaryButton(label: tr('התקשר', 'Call'), icon: Icons.call_outlined, semanticsId: 'daily_limit_call',
                onPressed: () => openExternalLink(ctx, Uri(scheme: 'tel', path: phone)))),
              const SizedBox(width: AppSpace.s8),
              Expanded(child: BrandButton(brand: Brand.whatsapp, label: 'WhatsApp', semanticsId: 'daily_limit_whatsapp',
                onPressed: () => sendWhatsApp(ctx,
                  tr('שלום, יש לי הזמנה ב-${b['date']} בשעה ${b['time']} ב$placeName ואני רוצה להזמין עוד שעה באותו יום: ${slotRangeLabel(_visibleSlots[_selSlot!])}',
                     'Hi, I have a booking on ${b['date']} at ${b['time']} at $placeName and would like another time that day: ${slotRangeLabel(_visibleSlots[_selSlot!])}'),
                  phone: phone))),
            ]),
          ],
        ]),
        actions: [
          GhostButton(label: tr('סגור', 'Close'), onPressed: () => Navigator.pop(ctx)),
        ],
      ),
    );
    return true;
  }

  Future<void> _book() async {
    if (_selSlot == null) return;
    if (!await requireAccount(context) || !mounted) return;
    if (await _blockedForNoShows() || !mounted) return;
    if (await _alreadyBookedThatDay() || !mounted) return;
    final slot = _visibleSlots[_selSlot!];
    final label = slotRangeLabel(slot);
    final payMethods = courtPayMethods(widget.stadium);
    _payMethod = payMethods.isEmpty ? null : (payMethods.contains(_payMethod) ? _payMethod : payMethods.first);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final c = ctx.colors;
        final t = ctx.text;
        return Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              padding: const EdgeInsetsDirectional.all(AppSpace.s24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Container(
                      width: 48, height: 48,
                      decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(AppRadius.sm)),
                      child: Icon(Icons.event_available_rounded, color: c.accentText, size: AppSize.icon),
                    ),
                    const SizedBox(width: AppSpace.s12),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(tr('אישור הזמנה', 'Confirm booking'), style: t.h2),
                      Text(tr('בדוק את הפרטים לפני האישור', 'Check the details before confirming'), style: t.label),
                    ])),
                  ]),
                  const SizedBox(height: AppSpace.s24),
                  Container(
                    padding: const EdgeInsetsDirectional.all(AppSpace.s16),
                    decoration: BoxDecoration(
                      color: c.bg,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      border: Border.all(color: c.border),
                    ),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      _confirmRow(ctx, sportIcon(sportOf(widget.stadium)), courtWord(sportOf(widget.stadium), 'מגרש', 'Field'), widget.stadium['name'] as String),
                      const SizedBox(height: AppSpace.s12),
                      _confirmRow(ctx, Icons.calendar_today_outlined, tr('תאריך', 'Date'), _days[_selDay]['date']!),
                      const SizedBox(height: AppSpace.s12),
                      _confirmRow(ctx, Icons.schedule_rounded, tr('שעה', 'Time'), slotRange(slot), ltr: true),
                      if (isRacketSport(_sport)) ...[
                        const SizedBox(height: AppSpace.s12),
                        StatefulBuilder(builder: (ctx2, setDlg) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          if (_sport == kSportTennis) ...[
                            Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
                              for (final doubles in [false, true])
                                AppChip(
                                  label: doubles ? tr('זוגות (4)', 'Doubles (4)') : tr('יחידים (2)', 'Singles (2)'),
                                  selected: _tennisDoubles == doubles,
                                  semanticsId: doubles ? 'booking_format_doubles' : 'booking_format_singles',
                                  onTap: () { setState(() => _tennisDoubles = doubles); setDlg(() {}); },
                                ),
                            ]),
                            const SizedBox(height: AppSpace.s12),
                          ],
                          Semantics(
                            identifier: 'booking_players_count',
                            container: true,
                            child: _confirmRow(ctx2, Icons.group_outlined, tr('מקסימום שחקנים', 'Max players'), '$_maxPlayersForBooking'),
                          ),
                        ])),
                      ],
                      if (_selectedType != null) ...[
                        const SizedBox(height: AppSpace.s12),
                        _confirmRow(
                          ctx,
                          Icons.category_outlined,
                          tr('סוג', 'Type'),
                          isHebrew
                              ? (_selectedType!['name'] as String? ?? 'כדורגל')
                              : (_selectedType!['nameEn'] as String? ?? 'Football'),
                        ),
                      ],
                      const SizedBox(height: AppSpace.s12),
                      Divider(height: 1, color: c.border),
                      const SizedBox(height: AppSpace.s12),
                      Row(children: [
                        Expanded(child: Text(tr('מחיר', 'Price'), style: t.label)),
                        Text('₪${_selectedType?['price'] ?? widget.stadium['price']}', style: t.h2.tabular),
                      ]),
                      if (payMethods.isNotEmpty) ...[
                        const SizedBox(height: AppSpace.s16),
                        Text(tr('איך תשלם?', 'How will you pay?'), style: t.label),
                        const SizedBox(height: AppSpace.s8),
                        StatefulBuilder(builder: (ctx3, setPay) => Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
                          for (final m in payMethods)
                            AppChip(
                              label: payMethodLabel(m),
                              selected: _payMethod == m,
                              semanticsId: 'booking_pay_$m',
                              onTap: () { _payMethod = m; setPay(() {}); },
                            ),
                        ])),
                        const SizedBox(height: AppSpace.s8),
                        Text(tr('אתה משלם על כל ההזמנה. חברים שמצטרפים מתחשבנים איתך.',
                                'You pay for the whole booking. Friends who join settle with you.'),
                          style: t.caption),
                      ],
                    ]),
                  ),
                  const SizedBox(height: AppSpace.s24),
                  Row(children: [
                    Expanded(child: SecondaryButton(label: tr('ביטול', 'Cancel'), onPressed: () => Navigator.pop(ctx, false))),
                    const SizedBox(width: AppSpace.s12),
                    Expanded(flex: 2, child: PrimaryButton(label: tr('אשר הזמנה', 'Confirm'), icon: Icons.check_rounded,
                      semanticsId: 'booking_confirm', onPressed: () => Navigator.pop(ctx, true))),
                  ]),
                ],
              ),
            ),
          ),
        );
      },
    );

    if (confirmed != true) return;
    if (!mounted) return;

    setState(() { _booking = true; });
    final user = FirebaseAuth.instance.currentUser;
    final myName = user?.displayName ?? user?.email ?? '';
    final date = _days[_selDay]['date']!;

    // Pre-flight checks (transactions can only do .get() on specific docs,
    // not queries — so these query-based safety checks live outside the txn):
    //   1) Slot-taken via legacy booking (any old random-ID doc in this slot)
    //   2) User has another booking at this same time on any stadium
    try {
      final results = await Future.wait([
        FirebaseFirestore.instance
            .collection('booking_slots')
            .where('stadiumId', isEqualTo: widget.stadium['id'])
            .where('date', isEqualTo: date)
            .where('time', isEqualTo: label)
            .get(),
        FirebaseFirestore.instance
            .collection('bookings')
            .where('userId', isEqualTo: user?.uid)
            .where('date', isEqualTo: date)
            .where('time', isEqualTo: label)
            .get(),
      ]);
      final slotExisting = results[0];
      final userExisting = results[1];
      if (slotExisting.docs.isNotEmpty && !courtOpenBooking(widget.stadium)) {
        setState(() { _booking = false; });
        if (mounted) _dlg(
          tr('שעה תפוסה', 'Slot taken'),
          tr('$label כבר תפוס. בחר שעה אחרת.', '$label is already booked.'),
          err: true,
        );
        return;
      }
      if (userExisting.docs.isNotEmpty) {
        setState(() { _booking = false; });
        final otherStadium = (userExisting.docs.first.data()['stadiumName'] as String?) ?? '';
        if (mounted) _dlg(
          tr('כבר הזמנת', 'Already booked'),
          tr('כבר יש לך הזמנה באותה שעה ב-$otherStadium',
             'You already have a booking at this time at $otherStadium'),
          err: true,
        );
        return;
      }
    } catch (e) {
      setState(() { _booking = false; });
      if (mounted) showAppError(context, e);
      return;
    }

    String userPhone = '';
    try {
      final userDoc = await FirebaseFirestore.instance.collection('users').doc(user?.uid).get();
      userPhone = (userDoc.data()?['phone'] as String?) ?? '';
    } catch (_) {}

    final code = (1000 + DateTime.now().millisecondsSinceEpoch % 9000).toString();
    final token = newJoinToken();
    final bookedSlot = _visibleSlots[_selSlot!];
    final durationMins = slotLengthMinutes(bookedSlot['start']!, bookedSlot['end']!);
    final stadiumPricePerHour = (widget.stadium['pricePerHour'] as int?)
        ?? (((widget.stadium['price'] as int?) ?? 300) ~/ 2);
    final typeRatePerHour = (_selectedType?['pricePerHour'] as int?)
        ?? (((_selectedType?['price'] as int?) ?? stadiumPricePerHour * 2) ~/ 2);
    final typePrice = priceForSlot(typeRatePerHour, durationMins);

    // Atomic slot reservation via transaction. We use a deterministic doc ID
    // ({stadiumId}_{date}_{startTime}) so the bookings collection structurally
    // enforces "one booking per slot" — even if two users tap CONFIRM at the
    // exact same millisecond, only one transaction wins.
    final startTime = bookedSlot['start']!;
    final slotKey   = '${widget.stadium['id']}_${date.replaceAll('/', '-')}_$startTime';
    // In a trial period (open booking) each booking gets its own id instead.
    final bookingRef = courtOpenBooking(widget.stadium)
        ? FirebaseFirestore.instance.collection('bookings').doc()
        : FirebaseFirestore.instance.collection('bookings').doc(slotKey);

    final bookingData = <String, dynamic>{
      'userId': user?.uid ?? '',
      'userName': myName,
      'phone': userPhone,
      'stadiumName': widget.stadium['name'] ?? '',
      'stadiumId': widget.stadium['id'] ?? '',
      'day': _days[_selDay]['name'] ?? '',
      'date': date,
      'time': label,
      'price': priceLabel(typePrice, durationMins),
      'priceAmount': typePrice,
      'durationMinutes': durationMins,
      'bookingCode': code,
      // The link's secret: without it a link lets nobody in.
      'joinToken': token,
      if (_payMethod != null) ...{'payMethod': _payMethod, 'paymentStatus': 'unpaid'},
      'players': [myName],
      'playerIds': [if (user != null) user.uid],
      if (user != null) 'roster': {user.uid: myName},
      'createdAt': DateTime.now().toIso8601String(),
      'maxPlayers': _maxPlayersForBooking,
      if (isRacketSport(_sport)) ...{
        'sport': _sport,
        if (_sport == kSportTennis) 'format': _tennisDoubles ? 'doubles' : 'singles',
      },
      if (widget.stadium['isDemo'] == true) 'isDemo': true,
      if (_selectedType != null) ...{
        'bookingType':      _selectedType!['name']   ?? '',
        'bookingTypeEn':    _selectedType!['nameEn'] ?? '',
        'bookingTypeIcon':  _selectedType!['icon']   ?? '',
        'bookingTypeColor': _selectedType!['color']  ?? '',
      },
    };

    try {
      await FirebaseFirestore.instance.runTransaction((txn) async {
        final snap = await txn.get(bookingRef);
        if (snap.exists) {
          // Another user grabbed this slot in the same millisecond — bail.
          throw FirebaseException(plugin: 'cloud_firestore', code: 'already-exists');
        }
        final cap = bookingData['maxPlayers'] as int?;
        if (cap != null && (bookingData['players'] as List).length > cap) {
          throw FirebaseException(plugin: 'cloud_firestore', code: 'failed-precondition', message: 'too-many-players');
        }
        txn.set(bookingRef, bookingData);
      });
    } catch (e) {
      setState(() { _booking = false; });
      if (e is FirebaseException && (e.code == 'already-exists' || e.code == 'permission-denied')) {
        if (mounted) _dlg(
          tr('שעה תפוסה', 'Slot taken'),
          tr('$label כבר תפוס. בחר שעה אחרת.', '$label is already booked.'),
          err: true,
        );
      } else if (mounted) {
        showAppError(context, e);
      }
      return;
    }

    // Best-effort notification — failure here doesn't roll back the booking.
    try {
      await FirebaseFirestore.instance.collection('notifications').add({
        'userId': user?.uid,
        'title': tr('ההזמנה אושרה','Booking Confirmed'),
        'body': tr('ההזמנה שלך ב-${widget.stadium['name']} ב-${_days[_selDay]['name']} $date • $label', 'Your booking at ${widget.stadium['name']} on ${_days[_selDay]['name']} $date • $label'),
        'read': false, 'createdAt': DateTime.now().toIso8601String(),
      });
    } catch (_) {/* non-critical */}

    await _loadData();
    if (!mounted) return;
    // The public slot list updates a moment later on the server; show ours now.
    setState(() {
      if (!courtOpenBooking(widget.stadium)) _bookedSlots.add(label);
      _myTimes = {..._myTimes, label};
      _booking = false;
      _selSlot = null;
    });
    final live = bookingRef.snapshots();
    showDialog(context: context, builder: (dialogContext) => StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: live,
      builder: (dialogContext, snap) {
      final c = dialogContext.colors;
      final t = dialogContext.text;
      final saved = snap.data?.data();
      final code = '${saved?['bookingCode'] ?? ''}'.isEmpty ? bookingData['bookingCode'] as String : '${saved!['bookingCode']}';
      final token = '${saved?['joinToken'] ?? ''}'.isEmpty ? bookingData['joinToken'] as String : '${saved!['joinToken']}';
      return AlertDialog(
        scrollable: true,
        title: Text(tr('ההזמנה אושרה', 'Booking confirmed')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsetsDirectional.all(AppSpace.s12),
            decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(AppRadius.sm)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.stadium['name'] as String, style: t.bodyStrong.copyWith(color: c.accentText)),
              Text('${_days[_selDay]['name']} $date · ${slotRange(bookedSlot)}', style: t.label),
            ]),
          ),
          if (courtHasLocation(widget.stadium)) ...[
            const SizedBox(height: AppSpace.s12),
            navigateButtons(dialogContext, widget.stadium),
          ],
          if (_payMethod == 'paybox') ...[
            const SizedBox(height: AppSpace.s16),
            PayboxButton(label: tr('שלם ₪$typePrice ב-PayBox', 'Pay ₪$typePrice with PayBox'),
              semanticsId: 'booking_pay_now', onPressed: () => openPaybox(dialogContext, widget.stadium)),
            const SizedBox(height: AppSpace.s8),
            // The code tells the court admin which booking a PayBox payment is for.
            Row(children: [
              Expanded(child: Text(tr('חשוב: בהערה בתשלום כתוב $code', 'Important: write $code in the payment note'),
                style: t.bodyStrong)),
              GhostButton(label: tr('העתק', 'Copy'), icon: Icons.copy_rounded, onPressed: () {
                Clipboard.setData(ClipboardData(text: code));
                ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(
                  content: Text(tr('הקוד הועתק', 'Code copied')), duration: const Duration(seconds: 1)));
              }),
            ]),
          ] else if (_payMethod == 'cash') ...[
            const SizedBox(height: AppSpace.s12),
            Text(tr('התשלום: ₪$typePrice במזומן במגרש', 'Payment: ₪$typePrice cash at the court'), style: t.bodyStrong),
          ],
          const SizedBox(height: AppSpace.s20),
          BookingSharePanel(bookingId: bookingRef.id, code: code, token: token,
              onNewLink: () => newJoinLink(bookingRef.id), summary: '${widget.stadium['name']} • ${_days[_selDay]['name']} $date • $label'
              '${courtHasLocation(widget.stadium) ? '\n📍 ${courtAddress(widget.stadium).isNotEmpty ? '${courtAddress(widget.stadium)} ' : ''}${wazeUri(widget.stadium)}' : ''}'),
          // Now that a game is booked, offer the reminders (not on the home).
          if (!isGuestUser) const PushPromptBanner(),
        ]),
        actions: [
          PrimaryButton(label: tr('הבנתי', 'Got it'), expand: false, semanticsId: 'booking_done',
            onPressed: () => Navigator.pop(dialogContext)),
        ],
      );
    }));
  }

  Widget _fixedRequestCard() => StadiumCard(
    semanticsId: 'fixed_request_open',
    onTap: _requestFixedSlot,
    child: Row(children: [
      Icon(Icons.event_repeat_rounded, color: context.colors.textSecondary, size: AppSize.icon),
      const SizedBox(width: AppSpace.s12),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('משחקים כל שבוע באותה שעה?', 'Play at the same time every week?'), style: context.text.bodyStrong),
        const SizedBox(height: AppSpace.s4),
        Text(tr('בקשו שעה קבועה, והמנהל יאשר', 'Ask for a fixed slot and the manager will approve'), style: context.text.label),
      ])),
      Icon(Directionality.of(context) == TextDirection.rtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
        color: context.colors.textSecondary),
    ]),
  );

  Future<void> _requestFixedSlot() async {
    if (!await requireAccount(context) || !mounted) return;
    final labels = _slots.map(slotRangeLabel).toList();
    var day = weekdayFromDateString(_days[_selDay]['date']!);
    String? time;
    final noteCtrl = TextEditingController();
    final send = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) => AlertDialog(
        title: Text(tr('בקשה לשעה קבועה', 'Fixed weekly slot')),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('באיזה יום?', 'Which day?'), style: ctx.text.label),
            const SizedBox(height: AppSpace.s8),
            Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
              for (var i = 0; i < 7; i++)
                AppChip(label: isHebrew ? trainingDayNames[i] : trainingDayNamesEn[i], selected: day == i,
                  onTap: () => setS(() => day = i)),
            ]),
            const SizedBox(height: AppSpace.s16),
            Text(tr('באיזו שעה?', 'What time?'), style: ctx.text.label),
            const SizedBox(height: AppSpace.s8),
            Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
              for (final l in labels)
                AppChip(label: l.replaceAll(' - ', '–'), selected: time == l, onTap: () => setS(() => time = l)),
            ]),
            const SizedBox(height: AppSpace.s16),
            AppTextField(controller: noteCtrl, label: tr('הערה למנהל (לא חובה)', 'Note to the manager (optional)')),
          ])),
        ),
        actions: [
          GhostButton(label: tr('ביטול', 'Cancel'), onPressed: () => Navigator.pop(ctx, false)),
          PrimaryButton(label: tr('שלח בקשה', 'Send request'), expand: false, semanticsId: 'fixed_request_send',
            onPressed: time == null ? null : () => Navigator.pop(ctx, true)),
        ],
      )),
    );
    if (send != true || time == null || !mounted) return;
    try {
      final user = FirebaseAuth.instance.currentUser!;
      final profile = (await FirebaseFirestore.instance.collection('users').doc(user.uid).get()).data() ?? {};
      final id = widget.stadium['id'] as String;
      await FirebaseFirestore.instance.collection('fixed_requests').add({
        'stadiumId': id,
        'stadiumName': widget.stadium['name'],
        'venueId': venueForStadium(id)?['id'],
        'dayOfWeek': day,
        'time': time,
        'note': noteCtrl.text.trim(),
        'userId': user.uid,
        'userName': (profile['name'] as String?) ?? user.displayName ?? '',
        'phone': (profile['phone'] as String?) ?? '',
        'status': 'pending',
        'createdAt': DateTime.now().toIso8601String(),
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('הבקשה נשלחה למנהל. תקבל הודעה כשהוא יענה', "Request sent. You'll get a notification when the manager answers")),
      ));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  void _dlg(String t, String msg, {bool err = false}) => showDialog(context: context, builder: (ctx) => AlertDialog(
    title: Text(t, style: err ? ctx.text.h2.copyWith(color: ctx.colors.danger) : null),
    content: Text(msg),
    actions: [GhostButton(label: tr('אישור', 'OK'), onPressed: () => Navigator.pop(ctx))],
  ));

  /// The court's direct booking link: the share sheet on phones, copied on
  /// the website.
  Future<void> _shareCourt(BuildContext button, String title) => shareOrCopyLink(button,
    link: courtBookingLink(widget.stadium['id'] as String),
    title: title,
    copied: tr('הקישור למגרש הועתק', 'Court link copied'));

  Widget _slotPill(int i, Map<String, String> slot) {
    final label = slotRangeLabel(slot);
    final status = _status(label);
    final mine = _myTimes.contains(label);
    final state = slotStateFor(status: status, selected: _selSlot == i, mine: mine);
    final waiting = _waitingSlots.contains(label);
    // Taken by a booking or a weekly slot: these can free up (waitlist).
    final canWait = !mine && (status == 'booked' || status == 'fixed') && !isGuestUser;
    final c = context.colors;
    return SlotPill(
      time: slot['start']!,
      state: state,
      semanticsId: 'slot_${slot['start']}',
      trailing: canWait ? Icon(waiting ? Icons.notifications_active_rounded : Icons.notifications_none_rounded,
        size: 14, color: waiting ? c.warning : c.textDisabled) : null,
      onTap: _booking ? null
          : mine ? () => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(tr('זו ההזמנה שלך. היא מופיעה ב"ההזמנות שלי"', "That's your booking. It's in My bookings"))))
          : status == 'available' ? () => setState(() => _selSlot = _selSlot == i ? null : i)
          : canWait ? () => _toggleWaitlist(label)
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visibleSlots;
    final venue = venueForStadium(widget.stadium['id'] as String);
    final title = (venue?['name'] as String?) ?? (widget.stadium['name'] as String);
    final sel = _selSlot != null && _selSlot! < visible.length ? visible[_selSlot!] : null;
    final minutesOf = sel ?? (visible.isNotEmpty ? visible.first : null);
    final minutes = minutesOf == null ? 0 : slotLengthMinutes(minutesOf['start']!, minutesOf['end']!);

    return Scaffold(
      appBar: AppTopBar(
        title: tr('הזמנת מגרש', 'Book a court'),
        actions: [
          Builder(builder: (button) => CircleIconButton(
            icon: sharesLinks ? Icons.share_outlined : Icons.link_rounded,
            tooltip: sharesLinks ? tr('שתף את המגרש', 'Share court') : tr('העתק קישור למגרש', 'Copy court link'),
            semanticsId: 'booking_share', onPressed: () => _shareCourt(button, title))),
        ],
      ),
      bottomNavigationBar: BookBar(
        price: '₪${_selectedType?['price'] ?? widget.stadium['price'] ?? ''}',
        range: sel == null ? null : slotRange(sel),
        loading: _booking,
        onBook: _book,
      ),
      body: BookingLayout(
        cover: _cover(),
        name: title,
        place: _placeLine(venue, title),
        address: courtAddress(widget.stadium),
        extras: [
          if (courtHasLocation(widget.stadium)) navigateButtons(context, widget.stadium),
          if ((widget.courts?.length ?? 0) > 1) _courtPicker(),
          if (storeOpenAt(venue)) storeBanner(context, venue!),
        ],
        // 'booking_screen': drawn as soon as the screen builds, before
        // Firestore answers (E2E arrival marker).
        dateStrip: Semantics(identifier: 'booking_screen', container: true,
          child: DateStrip(days: _dates, selected: _selDay, onSelect: _pickDay)),
        types: _bookingTypes.length > 1 ? Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
          for (var i = 0; i < _bookingTypes.length; i++)
            AppChip(
              label: '${isHebrew ? (_bookingTypes[i]['name'] ?? '') : (_bookingTypes[i]['nameEn'] ?? _bookingTypes[i]['name'] ?? '')} · ₪${_bookingTypes[i]['price']}',
              icon: iconForType(_bookingTypes[i]['icon'] as String?),
              selected: _selectedType == _bookingTypes[i] ||
                  (_selectedType?['name'] == _bookingTypes[i]['name'] && _selectedType?['icon'] == _bookingTypes[i]['icon']),
              semanticsId: 'booking_type_$i',
              onTap: () => setState(() => _selectedType = _bookingTypes[i]),
            ),
        ]) : null,
        minutesLabel: minutes > 0 ? tr("משחק של $minutes דק'", '$minutes-min game') : '',
        slots: [for (var i = 0; i < visible.length; i++) _slotPill(i, visible[i])],
        slotsEmpty: _loading
            ? Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
                for (var i = 0; i < 9; i++) const FractionallySizedBox(widthFactor: 0.31, child: Skeleton(height: AppSize.slot)),
              ])
            : visible.isEmpty
                ? EmptyState(
                    semanticsId: 'booking_no_slots',
                    icon: Icons.schedule_rounded,
                    title: tr('אין שעות פנויות היום', 'No more times today'),
                    actionLabel: _selDay + 1 < _dates.length ? tr('לשעות של מחר', "See tomorrow's times") : null,
                    onAction: () => _pickDay(_selDay + 1),
                  )
                : null,
        below: [
          if (_selectedType?['price'] is num)
            PriceSplitRow(
              total: (_selectedType!['price'] as num).round(),
              players: _maxPlayersForBooking,
              maxPlayers: _maxPlayersForBooking,
            ),
          _fixedRequestCard(),
        ],
      ),
    );
  }

  Widget _confirmRow(BuildContext ctx, IconData icon, String label, String value, {bool ltr = false}) {
    return Row(children: [
      Icon(icon, color: ctx.colors.textSecondary, size: 18),
      const SizedBox(width: AppSpace.s8),
      Text(label, style: ctx.text.label),
      const SizedBox(width: AppSpace.s12),
      Expanded(
        child: Text(
          value,
          style: ctx.text.bodyStrong.tabular,
          textAlign: TextAlign.end,
          textDirection: ltr ? TextDirection.ltr : null,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ]);
  }
}
