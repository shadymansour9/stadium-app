import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../theme/text_styles.dart';
import '../services/auth_service.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/contact_share.dart';
import '../services/court_photos.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/app_bars.dart';
import '../widgets/booking_share_panel.dart';
import '../widgets/court_info.dart';
import '../widgets/design_widgets.dart';
import '../widgets/no_show_button.dart';
import '../widgets/push_prompt_banner.dart';
import '../home/price_split.dart';
import '../modules/store_shop.dart';

// ==================== BOOKING SCREEN ====================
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
  /// The court's photos (court_photos), shown at the top.
  List<String> _photos = [];
  int _photoIdx = 0;
  late List<Map<String, String>> _days;
  Set<String> _bookedSlots = {}, _blockedSlots = {};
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
    } catch (_) {/* the thumbnail or the plain header is enough */}
  }

  /// Big header: the court's photos (swipe), its name, place and address.
  Widget _hero() {
    final venue = venueForStadium(widget.stadium['id'] as String);
    final thumb = courtThumb(widget.stadium);
    final images = _photos.isNotEmpty ? _photos : [if (thumb != null) thumb];
    final sport = sportOf(widget.stadium);
    final place = [sportLabel(sport), if (venue != null) venue['name'] as String, if (venue != null) cityLabel(venueCityKey(venue))].join(' · ');
    // Taller on a computer, where the photo spans a wide screen.
    final heroHeight = MediaQuery.of(context).size.width >= 1000 ? 420.0 : 300.0;
    return Semantics(identifier: 'booking_hero', container: true, child: ClipRect(
      child: SizedBox(height: heroHeight, child: Stack(fit: StackFit.expand, children: [
        if (images.isEmpty)
          Container(
            decoration: BoxDecoration(gradient: LinearGradient(
              begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd,
              colors: coverGradient,
            )),
            child: Align(alignment: const Alignment(0, -0.3),
              child: Icon(sportIcon(sport), size: 72, color: isLightMode ? Colors.white.withValues(alpha: 0.9) : accentGreen)),
          )
        else
          PageView.builder(
            itemCount: images.length,
            onPageChanged: (i) => setState(() => _photoIdx = i),
            itemBuilder: (_, i) => courtPhoto(images[i]),
          ),
        const IgnorePointer(child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
          begin: Alignment.topCenter, end: Alignment.bottomCenter,
          colors: [Colors.transparent, Color(0xCC000000)], stops: [0.3, 1],
        )))),
        PositionedDirectional(bottom: 46, start: 18, end: 18, child: IgnorePointer(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(place, style: const TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(widget.stadium['name'] as String, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w900)),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), border: Border.all(color: accentGreen, width: 1.5)),
              child: Text(sportLabel(sport), style: TextStyle(color: accentGreen, fontSize: 12, fontWeight: FontWeight.w800)),
            ),
            if (courtAddress(widget.stadium).isNotEmpty) ...[
              const SizedBox(height: 2),
              Row(children: [
                const Icon(Icons.place_outlined, size: 14, color: Colors.white70),
                const SizedBox(width: 3),
                Flexible(child: Text(courtAddress(widget.stadium), maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70, fontSize: 13))),
              ]),
            ],
          ],
        ))),
        if (images.length > 1)
          Positioned(top: 12, left: 0, right: 0, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 0; i < images.length; i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: i == _photoIdx ? 18 : 7, height: 7,
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: i == _photoIdx ? 1 : 0.6), borderRadius: BorderRadius.circular(4)),
              ),
          ])),
      ])),
    ));
  }

  /// Bottom bar once a time is picked: price, the time, and "Book now".
  Widget? _bookBar() {
    final i = _selSlot;
    if (i == null || i >= _visibleSlots.length) return null;
    final label = slotRangeLabel(_visibleSlots[i]);
    final price = _selectedType?['price'] ?? widget.stadium['price'];
    return Container(
      decoration: BoxDecoration(
        color: cardColor,
        border: Border(top: BorderSide(color: borderColor)),
        boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 12, offset: Offset(0, -2))],
      ),
      child: SafeArea(top: false, child: Padding(
        padding: const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceMd, spaceSm),
        child: Center(heightFactor: 1, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 720), child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(tr('מחיר', 'Price'), style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w600)),
            Text('₪$price', style: TextStyle(color: textPrimary, fontSize: 34, fontWeight: FontWeight.w700, height: 1.05,
              fontFamily: kNumberFont, fontFamilyFallback: kNumberFontFallback, fontVariations: kNumberWeight)),
            Text('${_selDay == 0 ? tr('היום', 'Today') : _selDay == 1 ? tr('מחר', 'Tomorrow') : _days[_selDay]['name']} ${_days[_selDay]['date']} · \u200E$label',
              style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w700)),
          ])),
          Semantics(identifier: 'book_now', button: true, container: true, child: SizedBox(height: 54, child: ElevatedButton.icon(
            onPressed: _booking ? null : _book,
            icon: const Icon(Icons.check_circle_outline, size: 20),
            label: Text(tr('הזמן עכשיו', 'Book now'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
            style: ElevatedButton.styleFrom(
              backgroundColor: accentGreen, foregroundColor: onAccent, iconColor: onAccent, elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 26),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
            ),
          ))),
        ]))),
      )),
    );
  }

  void _switchCourt(Map<String, dynamic> court) {
    if (court['id'] == widget.stadium['id']) return;
    Navigator.of(context).pushReplacement(PageRouteBuilder(
      transitionDuration: Duration.zero,
      pageBuilder: (_, __, ___) => BookingScreen(stadium: court, courts: widget.courts, initialDay: _selDay),
    ));
  }

  Widget _courtPicker() {
    final courts = widget.courts!;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      appSectionTitle(isRacketSport(_sport) ? tr('בחר ${courtWord(_sport, '', '')}', 'Choose a court') : tr('בחר מגרש', 'Choose a field')),
      const SizedBox(height: spaceXs),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final c in courts) Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: Semantics(
              identifier: 'stadium_card_${c['id']}',
              button: true,
              selected: c['id'] == widget.stadium['id'],
              container: true,
              child: ChoiceChip(
                selected: c['id'] == widget.stadium['id'],
                onSelected: (_) => _switchCourt(c),
                showCheckmark: false,
                avatar: Icon(sportIcon(sportOf(c)), size: 16, color: c['id'] == widget.stadium['id'] ? bgColor : accentGreen),
                label: Text(c['name'] as String),
                labelStyle: TextStyle(color: c['id'] == widget.stadium['id'] ? bgColor : textPrimary, fontWeight: FontWeight.w800, fontSize: 13),
                selectedColor: accentGreen,
                backgroundColor: cardColor,
                side: BorderSide(color: c['id'] == widget.stadium['id'] ? accentGreen : borderColor),
              ),
            ),
          ),
        ]),
      ),
      const SizedBox(height: spaceMd),
    ]);
  }

  void _buildDays() {
    final now = DateTime.now();
    _days = List.generate(14, (i) {
      final d = now.add(Duration(days: i));
      return {
        'name': hebrewWeekday(d.weekday, isHebrew),
        'date': '${d.day}/${d.month}',
        'full': '${d.year}-${d.month.toString().padLeft(2,'0')}-${d.day.toString().padLeft(2,'0')}',
      };
    });
  }

  String get _docId => '${widget.stadium['id']}_${_days[_selDay]['full']}';

  Future<void> _loadData() async {
    final date = _days[_selDay]['date']!;
    final results = await Future.wait([
      FirebaseFirestore.instance.collection('booking_slots').where('stadiumId', isEqualTo: widget.stadium['id']).where('date', isEqualTo: date).get(),
      FirebaseFirestore.instance.collection('admin_schedule').doc(_docId).get(),
      FirebaseFirestore.instance.collection('booking_types').where('stadiumId', isEqualTo: widget.stadium['id']).get(),
      FirebaseFirestore.instance.collection('school_groups').where('stadiumId', isEqualTo: widget.stadium['id']).get(),
      FirebaseFirestore.instance.collection('recurring_blocks').where('stadiumId', isEqualTo: widget.stadium['id']).get(),
    ]);
    _loadWaitlist(date);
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
    setState(() {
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
        backgroundColor: cardColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusXl)),
        title: Semantics(identifier: 'waitlist_dialog', container: true, child: Row(children: [
          Icon(waiting ? Icons.notifications_off_outlined : Icons.notifications_active_outlined, color: accentAmber),
          const SizedBox(width: 8),
          Expanded(child: Text(waiting ? tr('להפסיק לחכות לשעה הזו?', 'Stop waiting for this time?') : tr('השעה תפוסה', 'This time is taken'),
            style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900))),
        ])),
        content: Text(
          waiting
              ? tr('לא נשלח לך מייל אם $label מתפנה.', "We won't email you if $label frees up.")
              : tr('רוצה שנשלח לך מייל אם $label מתפנה? מי שמזמין ראשון תופס.', 'Want an email if $label frees up? First to book gets it.'),
          style: TextStyle(color: textSecondary),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
          Semantics(identifier: 'waitlist_confirm', button: true, container: true, child: TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(waiting ? tr('הפסק לחכות', 'Stop waiting') : tr('תודיעו לי', 'Notify me'),
              style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900)),
          )),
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

  String? _trainingNameFor(String label) =>
      trainingNameForSlot(_trainingGroups, widget.stadium['id'] as String, _days[_selDay]['date']!, label);

  String? _recurringReasonFor(String label) =>
      recurringReasonForSlot(_recurringBlocks, widget.stadium['id'] as String, _days[_selDay]['date']!, label);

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
        backgroundColor: cardColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusXl)),
        title: Semantics(identifier: 'noshow_blocked_dialog', container: true, child: Row(children: [
          Icon(Icons.person_off_outlined, color: colorError),
          const SizedBox(width: 8),
          Expanded(child: Text(tr('הזמנה דרך המגרש', 'Book through the court'),
            style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900))),
        ])),
        content: Text(
          tr('סומנת $count פעמים שלא הגעת להזמנה. מעכשיו מזמינים דרך המגרש${phone.isEmpty ? '' : ' בטלפון $phone'}.',
             'You were marked $count times as not showing up. From now on, book through the court${phone.isEmpty ? '' : ' at $phone'}.'),
          style: TextStyle(color: textSecondary),
        ),
        actions: [
          if (phone.isNotEmpty)
            TextButton.icon(
              onPressed: () { Navigator.pop(ctx); openExternalLink(context, Uri(scheme: 'tel', path: phone)); },
              icon: Icon(Icons.call, color: accentGreen, size: 18),
              label: Text(tr('התקשר', 'Call'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900)),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('הבנתי', 'OK'), style: TextStyle(color: textSecondary))),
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
          if (seen.add(d.id) && d.data()['date'] == date && names.contains(d.data()['stadiumName'])) d,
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
        backgroundColor: cardColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusXl)),
        title: Semantics(identifier: 'daily_limit_dialog', container: true, child: Row(children: [
          Icon(Icons.event_busy_outlined, color: colorWarning),
          const SizedBox(width: 8),
          Expanded(child: Text(isToday ? tr('כבר יש לך משחק היום', 'You already play today')
                                       : tr('כבר יש לך משחק ביום הזה', 'You already play that day'),
            style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, fontSize: 17))),
        ])),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(joined
              ? tr('הצטרפת למשחק של ${b['userName'] ?? 'חבר'}: ${b['date']} בשעה ${b['time']}.', "You joined ${b['userName'] ?? 'a friend'}'s game: ${b['date']} at ${b['time']}.")
              : tr('ההזמנה שלך: ${b['date']} בשעה ${b['time']}.', 'Your booking: ${b['date']} at ${b['time']}.'),
            style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(phone.isEmpty
              ? tr('אפשר להזמין שעה אחת ביום ב$placeName. רוצה עוד שעה? פנה למנהל המגרש והוא יוסיף אותה בשבילך.',
                   'You can book one time a day at $placeName. Want another? Ask the court manager to add it for you.')
              : tr('אפשר להזמין שעה אחת ביום ב$placeName. רוצה עוד שעה? התקשר למנהל המגרש והוא יוסיף אותה בשבילך.',
                   'You can book one time a day at $placeName. Want another? Call the court manager to add it for you.'),
            style: TextStyle(color: textSecondary, fontSize: 13, height: 1.4)),
          if (phone.isNotEmpty) ...[
            const SizedBox(height: spaceMd),
            Row(children: [
              Expanded(child: adminActionButton('daily_limit_call', Icons.call, tr('התקשר', 'Call'), accentGreen,
                () => openExternalLink(ctx, Uri(scheme: 'tel', path: phone)))),
              const SizedBox(width: spaceXs),
              Expanded(child: adminActionButton('daily_limit_whatsapp', Icons.chat, 'WhatsApp', const Color(0xFF25D366),
                () => sendWhatsApp(ctx,
                  tr('שלום, יש לי הזמנה ב-${b['date']} בשעה ${b['time']} ב$placeName ואני רוצה להזמין עוד שעה באותו יום: ${slotRangeLabel(_visibleSlots[_selSlot!])}',
                     'Hi, I have a booking on ${b['date']} at ${b['time']} at $placeName and would like another time that day: ${slotRangeLabel(_visibleSlots[_selSlot!])}'),
                  phone: phone))),
            ]),
          ],
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('סגור', 'Close'), style: TextStyle(color: textSecondary))),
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
      builder: (ctx) => Dialog(
        backgroundColor: cardColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusXl)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Padding(
            padding: const EdgeInsets.all(spaceLg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 64, height: 64,
                    decoration: BoxDecoration(
                      color: accentGreen.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(Icons.event_available_rounded, color: accentGreen, size: 32),
                  ),
                ),
                const SizedBox(height: spaceMd),
                Text(
                  tr('אישור הזמנה', 'Confirm Booking'),
                  style: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 4),
                Text(
                  tr('בדוק את הפרטים לפני האישור', 'Review details before confirming'),
                  style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w500),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: spaceLg),
                Container(
                  padding: const EdgeInsets.all(spaceMd),
                  decoration: BoxDecoration(
                    color: bgSecondary,
                    borderRadius: BorderRadius.circular(radiusLg),
                    border: Border.all(color: borderColor),
                  ),
                  child: Column(children: [
                    _confirmRow(sportIcon(sportOf(widget.stadium)), courtWord(sportOf(widget.stadium), 'מגרש', 'Field'), widget.stadium['name'] as String),
                    const SizedBox(height: 10),
                    _confirmRow(Icons.calendar_today_outlined, tr('תאריך', 'Date'), _days[_selDay]['date']!),
                    const SizedBox(height: 10),
                    _confirmRow(Icons.access_time, tr('שעה', 'Time'), label),
                    if (isRacketSport(_sport)) ...[
                      const SizedBox(height: 10),
                      StatefulBuilder(builder: (ctx2, setDlg) => Column(children: [
                        if (_sport == kSportTennis) ...[
                          Row(children: [
                            for (final doubles in [false, true]) ...[
                              Expanded(
                                child: Semantics(
                                  identifier: doubles ? 'booking_format_doubles' : 'booking_format_singles',
                                  container: true,
                                  button: true,
                                  selected: _tennisDoubles == doubles,
                                  child: ChoiceChip(
                                    selected: _tennisDoubles == doubles,
                                    onSelected: (_) { setState(() => _tennisDoubles = doubles); setDlg(() {}); },
                                    showCheckmark: false,
                                    label: SizedBox(
                                      width: double.infinity,
                                      child: Text(
                                        doubles ? tr('זוגות (4)', 'Doubles (4)') : tr('יחידים (2)', 'Singles (2)'),
                                        textAlign: TextAlign.center,
                                      ),
                                    ),
                                    labelStyle: TextStyle(color: _tennisDoubles == doubles ? bgColor : textPrimary, fontWeight: FontWeight.w700, fontSize: 13),
                                    selectedColor: accentGreen,
                                    backgroundColor: cardColor,
                                    side: BorderSide(color: _tennisDoubles == doubles ? accentGreen : borderColor),
                                  ),
                                ),
                              ),
                              if (!doubles) const SizedBox(width: 8),
                            ],
                          ]),
                          const SizedBox(height: 10),
                        ],
                        Semantics(
                          identifier: 'booking_players_count',
                          container: true,
                          child: _confirmRow(Icons.group_outlined, tr('מקסימום שחקנים', 'Max players'), '$_maxPlayersForBooking'),
                        ),
                      ])),
                    ],
                    if (_selectedType != null) ...[
                      const SizedBox(height: 10),
                      _confirmRow(
                        Icons.category_outlined,
                        tr('סוג', 'Type'),
                        isHebrew
                            ? (_selectedType!['name'] as String? ?? 'כדורגל')
                            : (_selectedType!['nameEn'] as String? ?? 'Football'),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Container(height: 1, color: borderColor),
                    const SizedBox(height: 10),
                    Row(children: [
                      Icon(Icons.payments_outlined, color: accentGreen, size: 16),
                      const SizedBox(width: 8),
                      Text(
                        tr('מחיר:', 'Price:'),
                        style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      const Spacer(),
                      Text(
                        '₪${_selectedType?['price'] ?? widget.stadium['price']}',
                        style: TextStyle(color: accentGreen, fontSize: 18, fontWeight: FontWeight.w900),
                      ),
                    ]),
                    if (payMethods.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(tr('איך תשלם?', 'How will you pay?'),
                        style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      StatefulBuilder(builder: (ctx3, setPay) => Row(children: [
                        for (final m in payMethods) ...[
                          if (m != payMethods.first) const SizedBox(width: 8),
                          Expanded(child: Semantics(
                            identifier: 'booking_pay_$m',
                            button: true,
                            selected: _payMethod == m,
                            container: true,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(radiusMd),
                              onTap: () { _payMethod = m; setPay(() {}); },
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 10),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: _payMethod == m ? accentGreen.withValues(alpha: 0.15) : bgColor,
                                  borderRadius: BorderRadius.circular(radiusMd),
                                  border: Border.all(color: _payMethod == m ? accentGreen : borderColor, width: _payMethod == m ? 2 : 1),
                                ),
                                child: Text(payMethodLabel(m), style: TextStyle(
                                  color: _payMethod == m ? accentGreen : textPrimary, fontSize: 13, fontWeight: FontWeight.w800)),
                              ),
                            ),
                          )),
                        ],
                      ])),
                      const SizedBox(height: 6),
                      Text(tr('אתה משלם על כל ההזמנה. חברים שמצטרפים מתחשבנים איתך.',
                              'You pay for the whole booking. Friends who join settle with you.'),
                        style: TextStyle(color: textTertiary, fontSize: 11)),
                    ],
                  ]),
                ),
                const SizedBox(height: spaceLg),
                Row(children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: borderColor),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                      ),
                      child: Text(
                        tr('ביטול', 'Cancel'),
                        style: TextStyle(color: textSecondary, fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  const SizedBox(width: spaceSm),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton.icon(
                      onPressed: () => Navigator.pop(ctx, true),
                      icon: const Icon(Icons.check_circle_outline, size: 18),
                      label: Text(
                        tr('אשר הזמנה', 'Confirm'),
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accentGreen,
                        foregroundColor: bgColor, iconColor: bgColor,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                        elevation: 0,
                      ),
                    ),
                  ),
                ]),
              ],
            ),
          ),
        ),
      ),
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
        if (context.mounted) _dlg(
          tr('שעה תפוסה', 'Slot Taken'),
          tr('$label כבר תפוס. בחר שעה אחרת.', '$label is already booked.'),
          err: true,
        );
        return;
      }
      if (userExisting.docs.isNotEmpty) {
        setState(() { _booking = false; });
        final otherStadium = (userExisting.docs.first.data()['stadiumName'] as String?) ?? '';
        if (context.mounted) _dlg(
          tr('כבר הזמנת', 'Already Booked'),
          tr('כבר יש לך הזמנה באותה שעה ב-$otherStadium',
             'You already have a booking at this time at $otherStadium'),
          err: true,
        );
        return;
      }
    } catch (e) {
      setState(() { _booking = false; });
      if (context.mounted) showAppError(context, e);
      return;
    }

    String userPhone = '';
    try {
      final userDoc = await FirebaseFirestore.instance.collection('users').doc(user?.uid).get();
      userPhone = (userDoc.data()?['phone'] as String?) ?? '';
    } catch (_) {}

    final code = (1000 + DateTime.now().millisecondsSinceEpoch % 9000).toString();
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
        if (context.mounted) _dlg(
          tr('שעה תפוסה', 'Slot Taken'),
          tr('$label כבר תפוס. בחר שעה אחרת.', '$label is already booked.'),
          err: true,
        );
      } else if (context.mounted) {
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
    // The public slot list updates a moment later on the server; show ours now.
    setState(() { if (!courtOpenBooking(widget.stadium)) _bookedSlots.add(label); _booking = false; _selSlot = null; });
    if (!mounted) return;
    showDialog(context: context, builder: (dialogContext) => AlertDialog(
      scrollable: true,
      backgroundColor: cardColor, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(tr('ההזמנה אושרה!','Booking Confirmed!'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10)),
          child: Column(children: [Text(widget.stadium['name'], style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold)), Text('${_days[_selDay]['name']} $date • $label', style: TextStyle(color: textSecondary, fontSize: 13))])),
        if (courtHasLocation(widget.stadium)) ...[
          const SizedBox(height: 12),
          navigateButtons(dialogContext, widget.stadium),
        ],
        if (_payMethod == 'paybox') ...[
          const SizedBox(height: 14),
          Semantics(identifier: 'booking_pay_now', button: true, container: true, child: SizedBox(
            width: double.infinity, height: 50,
            child: ElevatedButton.icon(
              onPressed: () => openPaybox(dialogContext, widget.stadium),
              icon: const Icon(Icons.phone_iphone, size: 20),
              label: Text(tr('שלם ₪$typePrice ב-PayBox', 'Pay ₪$typePrice with PayBox'), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF00A3E0), foregroundColor: Colors.white, iconColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
            ),
          )),
          const SizedBox(height: 8),
          // The code tells the court admin which booking a PayBox payment is for.
          Row(children: [
            Expanded(child: Text(tr('חשוב: בהערה בתשלום כתוב $code', 'Important: write $code in the payment note'),
              style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w800))),
            TextButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: code));
                ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(
                  content: Text(tr('הקוד הועתק', 'Code copied')), backgroundColor: accentGreen, duration: const Duration(seconds: 1)));
              },
              icon: Icon(Icons.copy, size: 16, color: accentGreen),
              label: Text(tr('העתק', 'Copy'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
            ),
          ]),
        ] else if (_payMethod == 'cash') ...[
          const SizedBox(height: 12),
          Text(tr('התשלום: ₪$typePrice במזומן במגרש', 'Payment: ₪$typePrice cash at the court'),
            style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
        ],
        const SizedBox(height: 20),
        BookingSharePanel(bookingId: bookingRef.id, code: code, summary: '${widget.stadium['name']} • ${_days[_selDay]['name']} $date • $label'
            '${courtHasLocation(widget.stadium) ? '\n📍 ${courtAddress(widget.stadium).isNotEmpty ? '${courtAddress(widget.stadium)} ' : ''}${wazeUri(widget.stadium)}' : ''}'),
        // Now that a game is booked, offer the reminders (not on the home).
        if (!isGuestUser) const PushPromptBanner(),
      ]),
      actions: [ElevatedButton(onPressed: () => Navigator.pop(dialogContext), style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor, iconColor: bgColor, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))), child: Text(tr('הבנתי','GOT IT'), style: const TextStyle(fontWeight: FontWeight.w900)))],
    ));
  }

  Widget _fixedRequestCard() => Semantics(
    identifier: 'fixed_request_open',
    button: true,
    container: true,
    child: Material(
      color: cardColor,
      borderRadius: BorderRadius.circular(radiusLg),
      child: InkWell(
        onTap: _requestFixedSlot,
        borderRadius: BorderRadius.circular(radiusLg),
        child: Container(
          padding: const EdgeInsets.all(spaceSm),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(radiusLg), border: Border.all(color: borderColor)),
          child: Row(children: [
            Icon(Icons.event_repeat, color: accentGreen, size: 26),
            const SizedBox(width: spaceSm),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('משחקים כל שבוע באותה שעה?', 'Play at the same time every week?'),
                style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w900)),
              const SizedBox(height: 2),
              Text(tr('בקשו שעה קבועה, והמנהל יאשר', 'Ask for a fixed slot and the manager will approve'),
                style: TextStyle(color: textSecondary, fontSize: 12)),
            ])),
            Icon(isHebrew ? Icons.chevron_left : Icons.chevron_right, color: accentGreen),
          ]),
        ),
      ),
    ),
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
        backgroundColor: cardColor,
        title: Text(tr('בקשה לשעה קבועה', 'Fixed weekly slot'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('באיזה יום?', 'Which day?'), style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (var i = 0; i < 7; i++)
                ChoiceChip(
                  selected: day == i,
                  onSelected: (_) => setS(() => day = i),
                  label: Text(isHebrew ? trainingDayNames[i] : trainingDayNamesEn[i]),
                  showCheckmark: false,
                  selectedColor: Colors.purple,
                  labelStyle: TextStyle(color: day == i ? Colors.white : textPrimary, fontWeight: FontWeight.w700, fontSize: 12),
                  backgroundColor: bgSecondary,
                ),
            ]),
            const SizedBox(height: spaceMd),
            Text(tr('באיזו שעה?', 'What time?'), style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final l in labels)
                ChoiceChip(
                  selected: time == l,
                  onSelected: (_) => setS(() => time = l),
                  label: Text(l, textDirection: TextDirection.ltr),
                  showCheckmark: false,
                  selectedColor: Colors.purple,
                  labelStyle: TextStyle(color: time == l ? Colors.white : textPrimary, fontWeight: FontWeight.w700, fontSize: 12),
                  backgroundColor: bgSecondary,
                ),
            ]),
            const SizedBox(height: spaceMd),
            appTextField(controller: noteCtrl, label: tr('הערה למנהל (לא חובה)', 'Note to the manager (optional)'), icon: Icons.notes),
          ])),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
          Semantics(
            identifier: 'fixed_request_send',
            button: true,
            container: true,
            child: ElevatedButton(
              onPressed: time == null ? null : () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(backgroundColor: Colors.purple, foregroundColor: Colors.white, iconColor: Colors.white, elevation: 0),
              child: Text(tr('שלח בקשה', 'Send request'), style: const TextStyle(fontWeight: FontWeight.w900)),
            ),
          ),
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
        backgroundColor: accentGreen,
      ));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  void _dlg(String t, String msg, {bool err = false}) => showDialog(context: context, builder: (_) => AlertDialog(
    backgroundColor: cardColor, title: Text(t, style: TextStyle(color: err?Colors.red:accentGreen, fontWeight: FontWeight.bold)),
    content: Text(msg, style: TextStyle(color: textSecondary)),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('אישור','OK'), style: TextStyle(color: accentGreen)))],
  ));

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final isMobile = width < 700;
    final visible = _visibleSlots;

    return Scaffold(
      backgroundColor: bgColor,
      appBar: PlayerAppBar(title: widget.stadium['name'] as String),
      bottomNavigationBar: _bookBar(),
      body: SafeArea(
        child: Column(
          children: [
            // BODY
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: spaceMd),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _hero(),
                // The content rises over the photo with rounded corners.
                Transform.translate(offset: const Offset(0, -28), child: Container(
                  decoration: BoxDecoration(color: bgColor, borderRadius: const BorderRadius.vertical(top: Radius.circular(28))),
                  padding: EdgeInsets.fromLTRB(isMobile ? spaceMd : spaceXl, spaceLg, isMobile ? spaceMd : spaceXl, 0),
                  child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1100),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Tagged 'booking_screen' below: rendered as soon as
                        // this screen builds, before Firestore loads (E2E).
                        if (courtAmenities(widget.stadium).isNotEmpty) ...[
                          amenityChips(courtAmenities(widget.stadium)),
                          const SizedBox(height: spaceMd),
                        ],
                        if (courtHasLocation(widget.stadium)) ...[
                          navigateButtons(context, widget.stadium),
                          const SizedBox(height: spaceMd),
                        ],
                        if ((widget.courts?.length ?? 0) > 1) _courtPicker(),
                        if (storeOpenAt(venueForStadium(widget.stadium['id'] as String)))
                          storeBanner(context, venueForStadium(widget.stadium['id'] as String)!),
                        appSectionTitle(tr('בחר תאריך', 'SELECT DATE'), identifier: 'booking_screen'),
                        const SizedBox(height: spaceXs),
                        SizedBox(
                          height: 92,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: _days.length,
                            separatorBuilder: (_, __) => const SizedBox(width: 8),
                            itemBuilder: (ctx, i) {
                              final d = _days[i];
                              final selected = i == _selDay;
                              return InkWell(
                                onTap: () { setState(() { _selDay = i; _selSlot = null; }); _loadData(); },
                                borderRadius: BorderRadius.circular(radiusLg),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  width: 70,
                                  decoration: BoxDecoration(
                                    color: selected ? accentGreen.withValues(alpha: 0.08) : cardColor,
                                    borderRadius: BorderRadius.circular(18),
                                    border: Border.all(
                                      color: selected ? accentGreen : cardColor,
                                      width: 2,
                                    ),
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        (d['date'] as String).split('/').first,
                                        style: TextStyle(
                                          color: selected ? accentGreen : textPrimary,
                                          fontSize: 32, fontWeight: FontWeight.w700, height: 1.05,
                                          fontFamily: kNumberFont, fontFamilyFallback: kNumberFontFallback, fontVariations: kNumberWeight,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        i == 0 ? tr('היום', 'Today') : i == 1 ? tr('מחר', 'Tmrw') : d['name'] as String,
                                        style: TextStyle(
                                          color: selected ? accentGreen : textSecondary,
                                          fontSize: 13, fontWeight: FontWeight.w700,
                                          letterSpacing: isHebrew ? 0 : 1,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        if (_bookingTypes.length > 1) ...[
                          const SizedBox(height: spaceLg),
                          appSectionTitle(tr('סוג הזמנה', 'BOOKING TYPE')),
                          const SizedBox(height: spaceXs),
                          SizedBox(
                            height: 96,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: _bookingTypes.length,
                              separatorBuilder: (_, __) => const SizedBox(width: 8),
                              itemBuilder: (ctx, i) {
                                final t = _bookingTypes[i];
                                final isSel = _selectedType == t || (_selectedType?['name'] == t['name'] && _selectedType?['icon'] == t['icon']);
                                final col = colorForType(t['color'] as String?);
                                return InkWell(
                                  onTap: () => setState(() => _selectedType = t),
                                  borderRadius: BorderRadius.circular(radiusLg),
                                  child: Container(
                                    width: 110,
                                    decoration: BoxDecoration(
                                      color: isSel ? col.withValues(alpha: 0.18) : cardColor,
                                      borderRadius: BorderRadius.circular(radiusLg),
                                      border: Border.all(color: isSel ? col : borderColor, width: isSel ? 1.5 : 1),
                                    ),
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Icon(iconForType(t['icon'] as String?), color: col, size: 24),
                                        const SizedBox(height: 4),
                                        Text(
                                          isHebrew ? (t['name'] ?? '') : (t['nameEn'] ?? t['name'] ?? ''),
                                          style: TextStyle(color: isSel ? col : textPrimary, fontSize: 11, fontWeight: FontWeight.bold),
                                          textAlign: TextAlign.center,
                                        ),
                                        const SizedBox(height: 2),
                                        Text('₪${t['price']}', style: TextStyle(color: isSel ? col : textSecondary, fontSize: 10)),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                        const SizedBox(height: spaceLg),
                        appSectionTitle(tr('בחר שעה', 'SELECT TIME')),
                        const SizedBox(height: spaceXs),
                        Text(
                          _selectedType?['price'] != null
                              ? tr('בחר שעה פנויה · ₪${_selectedType!['price']} להזמנה',
                                   'Pick a free time · ₪${_selectedType!['price']} per booking')
                              : tr('בחר שעה פנויה', 'Pick a free time'),
                          style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                        if (_selectedType?['price'] is num) ...[
                          const SizedBox(height: spaceXs),
                          PriceSplitRow(
                            total: (_selectedType!['price'] as num).round(),
                            players: _maxPlayersForBooking,
                            maxPlayers: _maxPlayersForBooking,
                          ),
                        ],
                        const SizedBox(height: spaceMd),
                        if (visible.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: spaceXl),
                            child: Center(
                              child: Column(
                                children: [
                                  Icon(Icons.schedule, color: textSecondary, size: 48),
                                  const SizedBox(height: 12),
                                  Text(tr('אין שעות פנויות היום', 'No more slots today'), style: TextStyle(color: textSecondary)),
                                  const SizedBox(height: 8),
                                  TextButton(
                                    onPressed: () { setState(() { _selDay = 1; _selSlot = null; }); _loadData(); },
                                    child: Text(tr('צפה במחר ←', 'View tomorrow →'), style: TextStyle(color: accentGreen)),
                                  ),
                                ],
                              ),
                            ),
                          )
                        else
                          GridView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: isMobile ? 2 : 4,
                              mainAxisSpacing: spaceXs,
                              crossAxisSpacing: spaceXs,
                              childAspectRatio: 2.4,
                            ),
                            itemCount: visible.length,
                            itemBuilder: (ctx, i) {
                              final slot = visible[i];
                              final label = slotRangeLabel(slot);
                              final status = _status(label);
                              return _SlotCard(
                                label: label,
                                status: status,
                                trainingName: status == 'training' ? _trainingNameFor(label) : null,
                                fixedReason: status == 'fixed' ? _recurringReasonFor(label) : null,
                                selected: _selSlot == i,
                                waiting: _waitingSlots.contains(label),
                                onTap: _booking
                                    ? null
                                    : status == 'available'
                                        ? () => setState(() => _selSlot = _selSlot == i ? null : i)
                                        // Taken by a booking or a weekly slot: these can free up.
                                        : (status == 'booked' || status == 'fixed') && !isGuestUser
                                            ? () => _toggleWaitlist(label)
                                            : null,
                              );
                            },
                          ),
                        if (_booking) ...[
                          const SizedBox(height: spaceMd),
                          appLoading(message: tr('מבצע הזמנה...', 'Booking...')),
                        ],
                        const SizedBox(height: spaceLg),
                        _fixedRequestCard(),
                      ],
                    ),
                  ),
                ),
                )),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _confirmRow(IconData icon, String label, String value) {
    return Row(children: [
      Icon(icon, color: textSecondary, size: 16),
      const SizedBox(width: 8),
      Text(
        label,
        style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w600),
      ),
      const Spacer(),
      Flexible(
        child: Text(
          value,
          style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w800),
          textAlign: TextAlign.end,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ]);
  }
}

class _SlotCard extends StatelessWidget {
  final String label;
  final String status;
  final String? trainingName;
  final String? fixedReason;
  final VoidCallback? onTap;
  final bool selected;
  /// On the waitlist for this taken time.
  final bool waiting;

  const _SlotCard({
    required this.label,
    required this.status,
    this.trainingName,
    this.fixedReason,
    this.onTap,
    this.selected = false,
    this.waiting = false,
  });

  @override
  Widget build(BuildContext context) {
    Color bgClr, brdClr, txtClr;
    String badge;

    // Players see two states only: free (green, tappable) or taken (dim).
    // Why a time is taken (booking, training, fixed, closed) is the admin's business.
    if (status == 'available' && selected) {
      bgClr = accentGreen.withValues(alpha: 0.10);
      brdClr = accentGreen;
      txtClr = accentGreen;
      badge = isHebrew ? 'נבחר ✓' : 'SELECTED ✓';
    } else if (status == 'available') {
      bgClr = cardColor;
      brdClr = isLightMode ? borderColor : cardColor;
      txtClr = textPrimary;
      badge = isHebrew ? 'פנוי' : 'FREE';
    } else {
      bgClr = cardColor.withValues(alpha: 0.4);
      brdClr = borderColor.withValues(alpha: 0.5);
      txtClr = textTertiary;
      badge = waiting ? tr('נודיע לך', "WE'LL TELL YOU") : (isHebrew ? 'תפוס' : 'TAKEN');
    }
    // A taken time you can wait for shows a bell.
    final bell = status != 'available' && onTap != null;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(radiusLg),
      child: Container(
        decoration: BoxDecoration(
          color: bgClr,
          borderRadius: BorderRadius.circular(radiusLg),
          border: Border.all(color: brdClr),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              textDirection: TextDirection.ltr,
              style: TextStyle(
                color: txtClr, fontSize: 15, fontWeight: FontWeight.w900,
                decoration: status == 'available' ? null : TextDecoration.lineThrough,
                decorationColor: txtClr,
              ),
            ),
            const SizedBox(height: 2),
            Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(child: Text(
                badge,
                style: TextStyle(
                  color: waiting ? accentAmber : txtClr, fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 1.2,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              )),
              if (bell) ...[
                const SizedBox(width: 3),
                Icon(waiting ? Icons.notifications_active : Icons.notifications_none, size: 11,
                  color: waiting ? accentAmber : txtClr),
              ],
            ]),
          ],
        ),
      ),
    );
  }
}
