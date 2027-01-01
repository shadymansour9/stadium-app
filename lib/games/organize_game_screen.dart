import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../home/match_room.dart';
import '../israel_cities.dart';
import '../services/auth_service.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/booking_widgets.dart' show DateStrip;
import '../widgets/city_field.dart';
import '../widgets/design/design.dart';
import 'open_games.dart' show newJoinToken;

// ==================== ORGANIZE A GAME ====================
// DESIGN.md 8 (Organize a game). A player sets up their own game: where,
// when, how long and how many. Where is a place they type, or a court in the
// app that isn't connected. The court itself is arranged with the court,
// never here.
//
// The game is a `bookings` doc, so it opens the full match room (RSVP, draw,
// pitch, MVP, open game, waiting list, reminders). It has ownGame: true and
// placeId (the court; empty for a typed place, whose name is stadiumName and
// city placeCity), and an empty stadiumId: no court's admin sees it, and it
// takes no time slot. firestore.rules checks all of this.
// (The older game page, game_create.dart, stays off: kPlayerGamesOn.)

/// Days ahead a game can be set. Dates are stored without a year and the
/// reminders look 15 days ahead, as for bookings.
const int kOrganizeDays = 14;
const int kOrganizeMaxPlayers = 30;

/// Courts a game can be organized at: the ones that can't be booked here.
List<Map<String, dynamic>> organizeCourts() => [for (final c in allStadiums) if (venueForStadium('${c['id']}') != null && !courtConnected(c)) c];

/// A typed place's name: 2 to 60 characters, as firestore.rules checks.
const int kPlaceMin = 2, kPlaceMax = 60;

/// What was typed, on one line: no spaces around or doubled, and none of the
/// invisible marks that come along with pasted text.
String cleanPlace(String s) =>
    s.replaceAll(RegExp('[\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]'), '').replaceAll(RegExp(r'\s+'), ' ').trim();

/// The booking doc of a player's own game: at [court], or at the [place] they
/// typed, in [city] (the English name, as venueCityKey; may be empty).
Map<String, dynamic> ownGameData({
  required String uid, required String name, Map<String, dynamic>? court,
  String place = '', String city = '', String sport = kSportFootball,
  required DateTime start, required int minutes, required int maxPlayers,
  required String code, required String token, required DateTime now,
}) {
  final from = '${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')}';
  final plays = court == null ? sport : sportOf(court);
  return {
    'ownGame': true,
    'placeId': court?['id'] ?? '',
    'stadiumId': '',
    'stadiumName': court == null ? cleanPlace(place) : court['name'] ?? '',
    if (court == null && city.isNotEmpty) 'placeCity': city,
    'userId': uid,
    'userName': name,
    'day': hebrewWeekday(start.weekday, isHebrew),
    'date': dateKeyOf(start),
    'time': '$from - ${addMinutes(from, minutes)}',
    'durationMinutes': minutes,
    'bookingCode': code,
    'joinToken': token,
    'players': [name],
    'playerIds': [uid],
    'roster': {uid: name},
    'maxPlayers': maxPlayers,
    // As for bookings: football is the missing one.
    if (isRacketSport(plays)) 'sport': plays,
    'createdAt': now.toIso8601String(),
  };
}

/// The player's game that crosses these hours, if any.
Map<String, dynamic>? clashingGame(Iterable<Map<String, dynamic>> mine, DateTime start, int minutes) {
  final end = start.add(Duration(minutes: minutes));
  for (final b in mine) {
    final s = bookingStart(b);
    if (s == null) continue;
    final e = s.add(Duration(minutes: (b['durationMinutes'] as num?)?.toInt() ?? 120));
    if (s.isBefore(end) && start.isBefore(e)) return b;
  }
  return null;
}

/// Opens the form; a guest is asked to sign in first.
Future<void> openOrganizeGame(BuildContext context, {Map<String, dynamic>? court}) async {
  if (!await requireAccount(context) || !context.mounted) return;
  await navigateTo(context, OrganizeGameScreen(court: court));
}

/// "ארגן משחק" on Home: the lime button, unless a game coming up has it
/// ([main] false).
class OrganizeGameCard extends StatelessWidget {
  final VoidCallback onOrganize;
  final bool main;
  const OrganizeGameCard({super.key, required this.onOrganize, this.main = true});

  @override
  Widget build(BuildContext context) => StadiumCard(
    semanticsId: 'organize_game_card',
    // Next to a taller card (wide screens), the button stays at the bottom.
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(tr('ארגן משחק', 'Organize a game'), style: context.text.h2),
        const SizedBox(height: AppSpace.s4),
        Text(tr('סגרת מגרש? קישור לחברים, אישורי הגעה וחלוקה לקבוצות.',
            'Got a court? A link for your friends, who is coming, and the teams.'),
          style: context.text.body.copyWith(color: context.colors.textSecondary)),
        const SizedBox(height: AppSpace.s16),
      ]),
      ButtonWidth(child: main
          ? PrimaryButton(label: tr('ארגן משחק', 'Organize a game'), semanticsId: 'home_organize', onPressed: onOrganize)
          : SecondaryButton(label: tr('ארגן משחק', 'Organize a game'), semanticsId: 'home_organize', onPressed: onOrganize)),
    ]),
  );
}

class OrganizeGameScreen extends StatefulWidget {
  /// Already chosen (from the court's page).
  final Map<String, dynamic>? court;
  const OrganizeGameScreen({super.key, this.court});

  @override
  State<OrganizeGameScreen> createState() => _OrganizeGameScreenState();
}

class _OrganizeGameScreenState extends State<OrganizeGameScreen> {
  /// Null: the place is typed.
  late Map<String, dynamic>? _court = widget.court;
  final _form = GlobalKey<FormState>();
  final _placeKey = GlobalKey();
  final _place = TextEditingController();
  final _city = TextEditingController();
  late String _sport = sportOf(widget.court);
  /// Sent once with something missing: the errors follow the typing.
  bool _tried = false;
  final List<DateTime> _dates = [
    for (var i = 0, n = DateTime.now(); i < kOrganizeDays; i++) DateTime(n.year, n.month, n.day + i),
  ];
  int _day = 1;
  String _time = '20:00';
  late int _minutes = _defaultMinutes;
  late int _max = courtMaxPlayers(_court).clamp(2, kOrganizeMaxPlayers);
  bool _busy = false;
  String _error = '';

  int get _defaultMinutes => sportDefaults[_sport]!['defaultSlotMinutes'] as int;

  @override
  void dispose() {
    _place.dispose();
    _city.dispose();
    super.dispose();
  }

  DateTime get _start {
    final m = minutesOfTime(_time);
    final d = _dates[_day];
    return DateTime(d.year, d.month, d.day, m ~/ 60, m % 60);
  }

  /// A court from the app, or null to type the place.
  void _setCourt(Map<String, dynamic>? court) {
    setState(() { _court = court; _error = ''; });
    if (court != null) _setSport(sportOf(court), court: court);
  }

  /// Another sport starts with its own usual length and number of players.
  void _setSport(String sport, {Map<String, dynamic>? court}) {
    if (sport == _sport) return;
    setState(() {
      _sport = sport;
      _minutes = _defaultMinutes;
      _max = courtMaxPlayers(court ?? {'type': sport}).clamp(2, kOrganizeMaxPlayers);
    });
  }

  Future<void> _pickCourt() async {
    final court = await showAppSheet<Map<String, dynamic>>(context, title: tr('איפה משחקים?', 'Where do you play?'),
      builder: (_) => const _CourtPicker());
    if (court != null && mounted) _setCourt(court.isEmpty ? null : court);
  }

  String _placeOf(Map<String, dynamic> court) {
    final venue = venueForStadium('${court['id']}');
    final name = '${venue?['name'] ?? ''}';
    return [
      if (name.isNotEmpty && name != court['name']) name,
      if (venue != null) cityLabel(venueCityKey(venue)),
      if (courtAddress(court).isNotEmpty) courtAddress(court),
    ].join(' · ');
  }

  Future<void> _create() async {
    if (_busy) return;
    final court = _court;
    if (court == null && !_form.currentState!.validate()) {
      _tried = true;
      // The error is under the field, maybe scrolled away.
      await Scrollable.ensureVisible(_placeKey.currentContext!, duration: AppMotion.normal, curve: AppMotion.curve);
      return;
    }
    if (!_start.isAfter(DateTime.now())) return setState(() => _error = tr('השעה הזו כבר עברה. בחר שעה אחרת.', 'That time has passed. Pick another.'));
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    setState(() { _busy = true; _error = ''; });
    try {
      final col = FirebaseFirestore.instance.collection('bookings');
      // A game past midnight also shows on the day before.
      final keys = {dateKeyOf(_start), dateKeyOf(_start.subtract(const Duration(days: 1)))};
      final mine = await col.where('userId', isEqualTo: user.uid).where('date', whereIn: keys.toList()).get()
          .timeout(const Duration(seconds: 15));
      final clash = clashingGame(mine.docs.map((d) => d.data()), _start, _minutes);
      if (clash != null) {
        if (mounted) {
          setState(() {
            _busy = false;
            _error = tr('כבר יש לך משחק בשעות האלה: ${clash['stadiumName'] ?? ''}, \u2066${clash['time'] ?? ''}\u2069.',
                'You already have a game then: ${clash['stadiumName'] ?? ''}, ${clash['time'] ?? ''}.');
          });
        }
        return;
      }
      final now = DateTime.now();
      final ref = col.doc();
      await ref.set(ownGameData(
        uid: user.uid, name: user.displayName ?? user.email ?? '', court: court,
        place: _place.text, city: exactCity(_city.text)?.$2 ?? '', sport: _sport,
        start: _start, minutes: _minutes, maxPlayers: _max,
        code: (1000 + now.millisecondsSinceEpoch % 9000).toString(), token: newJoinToken(), now: now,
      )).timeout(const Duration(seconds: 15));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('המשחק נוצר. עכשיו מזמינים חברים', 'Your game is ready. Now invite your friends'))));
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => MatchRoomScreen(bookingId: ref.id)));
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppError(context, e);
    }
  }

  /// The place's name, its city and the sport (a court brings all three),
  /// and the way to the courts in the app when there are any.
  List<Widget> _typedPlace() => [
    Form(key: _form, child: Column(key: _placeKey, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AppTextField(
        semanticsId: 'organize_place',
        controller: _place,
        label: tr('שם המקום', "The place's name"),
        hint: tr('למשל: המגרש ליד בית הספר', 'For example: the court by the school'),
        prefixIcon: Icons.place_outlined,
        maxLength: kPlaceMax,
        textInputAction: TextInputAction.next,
        onChanged: (_) { if (_tried) _form.currentState?.validate(); },
        validator: (v) => cleanPlace(v ?? '').length < kPlaceMin ? tr('כתוב איפה משחקים', 'Type where you play') : null,
      ),
      const SizedBox(height: AppSpace.s8),
      // Everyone in the game sees it, and every user once the game is open.
      Semantics(identifier: 'organize_place_hint', container: true, child: Text(
        tr('לא לכתוב כתובת מגורים', "Don't write a home address"), style: context.text.caption)),
      const SizedBox(height: AppSpace.s16),
      CityField(controller: _city, label: tr('עיר (לא חובה)', 'City (optional)'), english: !isHebrew, identifier: 'organize_city',
        onPicked: (_) { if (_tried) _form.currentState?.validate(); }),
    ])),
    if (organizeCourts().isNotEmpty) ...[
      const SizedBox(height: AppSpace.s8),
      Align(alignment: AlignmentDirectional.centerStart, child: GhostButton(semanticsId: 'organize_pick_court',
        label: tr('בחירת מגרש מהאפליקציה', 'Pick a court from the app'), onPressed: _pickCourt)),
    ],
    const SizedBox(height: AppSpace.s24),
    FieldLabel(tr('במה משחקים?', 'What do you play?')),
    Semantics(identifier: 'organize_sport', container: true, child: AppChoice<String>(
      [for (final s in const [kSportFootball, kSportPadel, kSportTennis]) (s, sportLabel(s))], _sport, _setSport)),
  ];

  @override
  Widget build(BuildContext context) {
    final court = _court;
    const gap = SizedBox(height: AppSpace.s24);
    return Scaffold(
      appBar: AppTopBar(title: tr('ארגן משחק', 'Organize a game'), showBack: true),
      // One column, not a lazy list: the place's form is checked from the
      // button, also when it's scrolled away.
      body: PageList(top: AppSpace.s16, children: [Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(identifier: 'organize_game_screen', container: true,
          child: AppNotice(semanticsId: 'organize_note', tone: StatusTone.info, text: notConnectedNote)),
        gap,
        FieldLabel(tr('איפה?', 'Where?')),
        if (court == null) ..._typedPlace()
        else RowGroup(children: [AppRow(
          semanticsId: 'organize_court',
          icon: Icons.place_outlined,
          title: '${court['name'] ?? ''}',
          subtitle: _placeOf(court),
          onTap: _pickCourt,
        )]),
        gap,
        FieldLabel(tr('מתי?', 'When?')),
        DateStrip(days: _dates, selected: _day, onSelect: (i) => setState(() { _day = i; _error = ''; })),
        const SizedBox(height: AppSpace.s16),
        AppDropdown<String>(semanticsId: 'organize_time', label: tr('שעת התחלה', 'Starts at'), value: _time,
          options: [for (final t in kCourtTimes) if (t != '00:00') (t, t)],
          onChanged: (t) { if (t != null) setState(() { _time = t; _error = ''; }); }),
        gap,
        FieldLabel(tr('כמה זמן?', 'How long?')),
        Semantics(identifier: 'organize_duration', container: true, child: AppChoice<int>(
          [for (final m in const [60, 90, 120]) (m, slotLengthLabel(m))], _minutes, (m) => setState(() => _minutes = m))),
        gap,
        FieldLabel(tr('כמה שחקנים?', 'How many players?')),
        AppStepper(semanticsId: 'organize_max', value: _max, min: 2, max: kOrganizeMaxPlayers,
          label: (n) => tr('$n שחקנים', '$n players'), onChanged: (n) => setState(() => _max = n)),
        gap,
        if (_error.isNotEmpty) ...[
          AppNotice(semanticsId: 'organize_error', tone: StatusTone.danger, icon: Icons.error_outline_rounded, text: _error),
          const SizedBox(height: AppSpace.s16),
        ],
        ButtonWidth(child: PrimaryButton(label: tr('צור משחק', 'Create the game'), semanticsId: 'organize_create',
          loading: _busy, onPressed: _busy ? null : _create)),
      ])]),
    );
  }
}

/// The courts, by city, with a search field. Gives the court, or an empty map
/// to type another place.
class _CourtPicker extends StatefulWidget {
  const _CourtPicker();

  @override
  State<_CourtPicker> createState() => _CourtPickerState();
}

class _CourtPickerState extends State<_CourtPicker> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _search.text.trim().toLowerCase();
    final rows = [
      for (final c in organizeCourts())
        (court: c, venue: venueForStadium('${c['id']}')!),
    ].where((r) => q.isEmpty || [r.court['name'], r.venue['name'], r.venue['nameEn'], r.venue['region'], r.venue['regionEn'], courtAddress(r.court)]
        .any((s) => '${s ?? ''}'.toLowerCase().contains(q))).toList()
      ..sort((a, b) => cityLabel(venueCityKey(a.venue)).compareTo(cityLabel(venueCityKey(b.venue))));
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      RowGroup(children: [AppRow(
        semanticsId: 'organize_other_place',
        icon: Icons.edit_outlined,
        title: tr('מקום אחר', 'Another place'),
        subtitle: tr('כותבים את שם המקום', 'Type its name'),
        onTap: () => Navigator.pop(context, <String, dynamic>{}),
      )]),
      const SizedBox(height: AppSpace.s16),
      AppTextField(controller: _search, hint: tr('חיפוש לפי שם או עיר', 'Search by name or city'), prefixIcon: Icons.search_rounded,
        semanticsId: 'organize_court_search', onChanged: (_) => setState(() {})),
      const SizedBox(height: AppSpace.s16),
      if (rows.isEmpty)
        Padding(padding: const EdgeInsetsDirectional.symmetric(vertical: AppSpace.s24), child: Text(
          tr('לא מצאנו מגרש כזה', 'No court matches'), textAlign: TextAlign.center,
          style: context.text.body.copyWith(color: context.colors.textSecondary)))
      else
        Flexible(child: SingleChildScrollView(child: RowGroup(children: [
          for (final r in rows)
            AppRow(
              semanticsId: 'organize_court_${r.court['id']}',
              icon: sportIcon(sportOf(r.court)),
              title: '${r.court['name'] ?? ''}',
              subtitle: [
                if (r.venue['name'] != r.court['name']) '${r.venue['name'] ?? ''}',
                cityLabel(venueCityKey(r.venue)),
                sportLabel(sportOf(r.court)),
              ].join(' · '),
              onTap: () => Navigator.pop(context, r.court),
            ),
        ]))),
    ]);
  }
}
