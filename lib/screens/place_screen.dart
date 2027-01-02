import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../games/organize_game.dart';
import '../home/match_room.dart';
import '../services/auth_service.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/contact_share.dart';
import '../services/court_photos.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart' show courtBookingLink;
import '../widgets/booking_done_dialog.dart';
import '../widgets/booking_widgets.dart';
import '../widgets/court_info.dart';
import '../widgets/design/design.dart';

// ==================== A COURT THAT ISN'T CONNECTED ====================
// DESIGN.md 8 (Court that isn't connected). The venue's owner hasn't agreed
// to take bookings through the app: never a price, a booking, the store or
// the school. Otherwise it's the booking screen: a day, a start time, how
// many players, the button, the window with the code, the links and the QR,
// and then the match room.
// The times are the court's hours; the app doesn't know which are taken.
class PlaceScreen extends StatefulWidget {
  final Map<String, dynamic> court;
  /// All courts of the venue.
  final List<Map<String, dynamic>> courts;
  /// Saves the game (tests pass their own).
  final Future<NewGame> Function({required Map<String, dynamic> court, required DateTime start, required int minutes, required int maxPlayers}) create;
  final Future<bool> Function(BuildContext) account;
  final Widget Function(String id)? room;
  /// The saved game, as it is on the server.
  final Stream<Map<String, dynamic>?> Function(String id)? live;
  /// Today, for the tests and the screenshots.
  final DateTime? now;
  const PlaceScreen({super.key, required this.court, this.courts = const [], this.create = createOwnGame,
    this.account = requireAccount, this.room, this.live, this.now});

  @override
  State<PlaceScreen> createState() => _PlaceScreenState();
}

class _PlaceScreenState extends State<PlaceScreen> {
  late Map<String, dynamic> _court = widget.court;
  late final List<DateTime> _dates = [
    for (var i = 0, n = _now; i < kOrganizeDays; i++) DateTime(n.year, n.month, n.day + i),
  ];
  int _day = 0;
  /// "20:00", once picked.
  String? _time;
  late int _max = _usualPlayers;
  bool _busy = false;
  /// Start times of the player's own games here on the day ("Yours").
  Set<String> _mine = const {};

  DateTime get _now => widget.now ?? DateTime.now();
  int get _usualPlayers => courtMaxPlayers(_court).clamp(2, kOrganizeMaxPlayers);

  @override
  void initState() {
    super.initState();
    _loadMine();
  }

  void _pickDay(int i) {
    if (i == _day) return;
    setState(() { _day = i; _time = null; _mine = const {}; });
    _loadMine();
  }

  void _pickCourt(Map<String, dynamic> court) {
    if (court['id'] == _court['id']) return;
    setState(() { _court = court; _time = null; _max = _usualPlayers; _mine = const {}; });
    _loadMine();
  }

  Future<void> _loadMine() async {
    final court = _court['id'];
    final date = dateKeyOf(_dates[_day]);
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null || isGuestUser) return;
      final snap = await FirebaseFirestore.instance.collection('bookings').where('playerIds', arrayContains: uid).get();
      if (!mounted || court != _court['id'] || date != dateKeyOf(_dates[_day])) return;
      setState(() => _mine = {
        for (final d in snap.docs)
          if (bookingPlaceId(d.data()) == court && d.data()['date'] == date) '${d.data()['time']}'.split('-').first.trim(),
      });
    } catch (_) {/* "Yours" is a nice-to-have */}
  }

  Future<void> _organize(Map<String, String> slot) async {
    if (_busy || !await widget.account(context) || !mounted) return;
    final start = timeOn(_dates[_day], slot['start']!);
    // The page was left open past the time.
    if (!start.isAfter(_now)) return setState(() => _time = null);
    setState(() => _busy = true);
    try {
      final game = await widget.create(court: _court, start: start,
        minutes: slotLengthMinutes(slot['start']!, slot['end']!), maxPlayers: _max);
      if (!mounted) return;
      setState(() { _busy = false; _time = null; _mine = {..._mine, slot['start']!}; });
      final name = '${_court['name'] ?? ''}';
      final day = '${hebrewWeekday(start.weekday, isHebrew)} ${dateKeyOf(start)}';
      final live = widget.live?.call(game.id)
          ?? FirebaseFirestore.instance.collection('bookings').doc(game.id).snapshots().map((d) => d.data());
      await showDialog<void>(context: context, builder: (_) => BookingDoneDialog(
        title: tr('המשחק נוצר', 'Your game is ready'),
        court: name, when: '$day · ${slotRange(slot)}',
        bookingId: game.id, code: game.code, token: game.token, live: live, prompt: widget.live == null,
        summary: '$name • $day • ${slotRangeLabel(slot)}${courtPlaceLines(_court)}',
        extras: (dialog, _) => [
          const SizedBox(height: AppSpace.s12),
          Align(alignment: AlignmentDirectional.centerStart,
            child: StatusBadge(label: notBookedLabel, tone: StatusTone.neutral, icon: Icons.info_outline_rounded)),
          if (courtHasLocation(_court)) ...[
            const SizedBox(height: AppSpace.s12),
            navigateButtons(dialog, _court),
          ],
        ],
      ));
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => widget.room?.call(game.id) ?? MatchRoomScreen(bookingId: game.id)));
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      if (e is! GameClash) return showAppError(context, e);
      showDialog<void>(context: context, builder: (ctx) => AlertDialog(
        title: Semantics(identifier: 'organize_clash', container: true,
          child: Text(tr('כבר יש לך משחק בשעות האלה', 'You already have a game then'))),
        content: Text('${e.game['stadiumName'] ?? ''} · ${e.game['date'] ?? ''} · \u2066${e.game['time'] ?? ''}\u2069'),
        actions: [GhostButton(label: tr('הבנתי', 'OK'), onPressed: () => Navigator.pop(ctx))],
      ));
    }
  }

  Widget _pill(Map<String, String> slot) {
    final start = slot['start']!;
    final mine = _mine.contains(start);
    return SlotPill(
      time: start,
      state: slotStateFor(status: 'available', selected: _time == start, mine: mine),
      semanticsId: 'slot_$start',
      onTap: _busy ? null
          : mine ? () => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(tr('זה המשחק שלך. הוא מופיע ב"המשחקים שלי"', "That's your game. It's in My games"))))
          : () => setState(() => _time = _time == start ? null : start),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.text;
    final venue = venueForStadium('${_court['id']}');
    final everywhere = everyCityVenue(venue);
    final courtName = '${_court['name'] ?? ''}';
    final venueName = venue == null ? '' : venueDisplayName(venue);
    final name = venueName.isEmpty ? courtName : venueName;
    final thumb = courtPhotosAllowed(_court) ? courtThumb(_court) : null;
    final many = widget.courts.length > 1;
    final times = organizeTimes(_court, _dates[_day], _now);
    final picked = times.where((s) => s['start'] == _time).firstOrNull;
    final length = picked ?? times.firstOrNull;
    final minutes = length == null ? 0 : slotLengthMinutes(length['start']!, length['end']!);
    return Scaffold(
      appBar: AppTopBar(
        title: tr('ארגון משחק', 'Organize a game'),
        actions: [
          Builder(builder: (button) => CircleIconButton(
            icon: sharesLinks ? Icons.share_outlined : Icons.link_rounded,
            tooltip: sharesLinks ? tr('שתף את המגרש', 'Share court') : tr('העתק קישור למגרש', 'Copy court link'),
            semanticsId: 'place_share',
            onPressed: () => shareOrCopyLink(button, link: courtBookingLink('${_court['id']}'), title: name,
              copied: tr('הקישור למגרש הועתק', 'Court link copied')))),
        ],
      ),
      bottomNavigationBar: BookBar(
        label: tr('ארגן משחק', 'Organize a game'),
        semanticsId: 'place_organize',
        range: picked == null ? null : slotRange(picked),
        loading: _busy,
        onBook: () { if (picked != null) _organize(picked); },
      ),
      body: BookingLayout(
        cover: CourtCover(photos: [if (thumb != null) thumb], photo: (src) => courtPhoto(src)),
        name: name,
        // An English page's title may be the venue's English name.
        place: courtPlaceLine(_court, venue, name, many: many || courtName == '${venue?['name'] ?? ''}'),
        address: courtAddress(_court),
        extras: [
          if (courtHasLocation(_court)) navigateButtons(context, _court),
          if (many) Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
            for (final o in widget.courts)
              AppChip(label: '${o['name'] ?? ''}', icon: sportIcon(sportOf(o)), selected: o['id'] == _court['id'],
                semanticsId: 'stadium_card_${o['id']}', onTap: () => _pickCourt(o)),
          ]),
          AppNotice(semanticsId: 'not_connected_note', tone: StatusTone.info, text: notConnectedNote),
        ],
        dateStrip: Semantics(identifier: 'place_screen', container: true,
          child: DateStrip(days: _dates, selected: _day, onSelect: _pickDay)),
        minutesLabel: minutes > 0 ? tr("משחק של $minutes דק'", '$minutes-min game') : '',
        slots: [for (final s in times) _pill(s)],
        // Never "free": the app doesn't know, and no time is ever taken here.
        slotsTitle: tr('באיזו שעה?', 'What time?'),
        legend: false,
        slotsEmpty: times.isNotEmpty ? null : EmptyState(
          semanticsId: 'place_no_times',
          icon: Icons.schedule_rounded,
          title: tr('אין עוד שעות היום', 'No more times today'),
          actionLabel: tr('לשעות של מחר', "See tomorrow's times"),
          onAction: () => _pickDay(_day + 1),
        ),
        below: [
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(tr('כמה שחקנים?', 'How many players?'), style: t.h2),
            const SizedBox(height: AppSpace.s12),
            AppStepper(semanticsId: 'organize_max', value: _max, min: 2, max: kOrganizeMaxPlayers,
              label: (n) => tr('$n שחקנים', '$n players'), onChanged: _busy ? null : (n) => setState(() => _max = n)),
          ]),
          // The public court has no owner to write to us.
          if (!everywhere) RowGroup(children: [
            AppRow(semanticsId: 'place_owner_contact', icon: Icons.storefront_outlined,
              title: tr('בעל המגרש? צרו קשר', 'Own this court? Contact us'),
              subtitle: '\u2066$kOwnerContactEmail\u2069',
              onTap: () => mailAboutCourt(context, [name, if (courtName.isNotEmpty && courtName != name) courtName].join(' · '))),
          ]),
        ],
      ),
    );
  }
}
