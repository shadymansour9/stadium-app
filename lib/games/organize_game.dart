import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/lang.dart';
import '../widgets/design/design.dart';
import 'open_games.dart' show newJoinToken;

// ==================== ORGANIZE A GAME ====================
// DESIGN.md 8 (Court that isn't connected). A player sets up their own game
// at a court from the list: a day, a start time and how many players, on the
// court's page (screens/place_screen.dart). The court itself is arranged
// with the court, never here.
//
// The game is a `bookings` doc, so it opens the full match room (RSVP, draw,
// pitch, MVP, open game, waiting list, reminders). It has ownGame: true and
// placeId (the court), and an empty stadiumId: no court's admin sees it, and
// it takes no time, so many groups can play at the same hour. firestore.rules
// checks all of this.
// (The older game page, game_create.dart, stays off: kPlayerGamesOn.)

/// Days ahead a game can be set. Dates are stored without a year and the
/// reminders look 15 days ahead, as for bookings.
const int kOrganizeDays = 14;
const int kOrganizeMaxPlayers = 30;

/// A game at a court that isn't connected is two hours long and starts on any
/// full hour, 06:00 to 23:00, whatever hours and slots the court has: the app
/// doesn't know its real ones.
const int kOrganizeMinutes = 120;
const int kOrganizeFirstHour = 6;
const int kOrganizeLastHour = 23;

/// The start times on [day] that are still ahead.
List<Map<String, String>> organizeTimes(DateTime day, DateTime now) => [
  for (var h = kOrganizeFirstHour; h <= kOrganizeLastHour; h++)
    if (DateTime(day.year, day.month, day.day, h).isAfter(now))
      {'start': '${h.toString().padLeft(2, '0')}:00', 'end': addMinutes('$h:00', kOrganizeMinutes)},
];

/// "20:00" on [day].
DateTime timeOn(DateTime day, String time) {
  final m = minutesOfTime(time);
  return DateTime(day.year, day.month, day.day, m ~/ 60, m % 60);
}

/// The booking doc of a player's own game at [court].
Map<String, dynamic> ownGameData({
  required String uid, required String name, required Map<String, dynamic> court,
  required DateTime start, required int minutes, required int maxPlayers,
  required String code, required String token, required DateTime now,
}) {
  final from = '${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')}';
  return {
    'ownGame': true,
    'placeId': court['id'],
    'stadiumId': '',
    'stadiumName': court['name'] ?? '',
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
    if (isRacketSport(sportOf(court))) 'sport': sportOf(court),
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

/// The player already has a game at these hours.
class GameClash implements Exception {
  final Map<String, dynamic> game;
  const GameClash(this.game);
}

/// Saves the signed-in player's game and gives its id. Throws [GameClash]
/// when they already have one then.
Future<String> createOwnGame({required Map<String, dynamic> court, required DateTime start, required int minutes, required int maxPlayers}) async {
  final user = FirebaseAuth.instance.currentUser!;
  final col = FirebaseFirestore.instance.collection('bookings');
  // A game past midnight also shows on the day before.
  final keys = {dateKeyOf(start), dateKeyOf(start.subtract(const Duration(days: 1)))};
  final mine = await col.where('userId', isEqualTo: user.uid).where('date', whereIn: keys.toList()).get()
      .timeout(const Duration(seconds: 15));
  final clash = clashingGame(mine.docs.map((d) => d.data()), start, minutes);
  if (clash != null) throw GameClash(clash);
  final now = DateTime.now();
  final ref = col.doc();
  await ref.set(ownGameData(
    uid: user.uid, name: user.displayName ?? user.email ?? '', court: court,
    start: start, minutes: minutes, maxPlayers: maxPlayers,
    code: (1000 + now.millisecondsSinceEpoch % 9000).toString(), token: newJoinToken(), now: now,
  )).timeout(const Duration(seconds: 15));
  return ref.id;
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

/// Where to play: the places players see, the public court first, then the
/// ones in [city] (Home's), then by city.
List<Map<String, dynamic>> organizeVenues({String? city}) {
  int rank(Map<String, dynamic> v) => everyCityVenue(v) ? 0 : venueCityKey(v) == city ? 1 : 2;
  String sortKey(Map<String, dynamic> v) => '${rank(v)} ${cityLabel(venueCityKey(v))} ${venueDisplayName(v)}';
  return venues.where(venueIsReady).toList()..sort((a, b) => sortKey(a).compareTo(sortKey(b)));
}

/// "ארגן משחק" on Home: the list of courts, and the picked one's page opens
/// ([open]). With a single place, straight to it.
Future<void> pickCourtToOrganize(BuildContext context, {String? city, required void Function(Map<String, dynamic> venue) open}) async {
  await ensureCatalog();
  if (!context.mounted) return;
  final list = organizeVenues(city: city);
  if (list.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('עוד אין מגרשים', 'No courts yet'))));
    return;
  }
  if (list.length == 1) return open(list.single);
  final venue = await showAppSheet<Map<String, dynamic>>(context, title: tr('איפה משחקים?', 'Where do you play?'),
    builder: (_) => CourtPicker(venues: list));
  if (venue != null && context.mounted) open(venue);
}

/// The places as rows; a search field once the list is long.
class CourtPicker extends StatefulWidget {
  final List<Map<String, dynamic>> venues;
  const CourtPicker({super.key, required this.venues});
  static const int searchFrom = 7;

  @override
  State<CourtPicker> createState() => _CourtPickerState();
}

class _CourtPickerState extends State<CourtPicker> {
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
      for (final v in widget.venues)
        if (q.isEmpty || [v['name'], v['nameEn'], v['region'], v['regionEn']].any((s) => '${s ?? ''}'.toLowerCase().contains(q))) v,
    ];
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.venues.length >= CourtPicker.searchFrom) ...[
        AppTextField(controller: _search, hint: tr('חיפוש לפי שם או עיר', 'Search by name or city'), prefixIcon: Icons.search_rounded,
          semanticsId: 'organize_court_search', onChanged: (_) => setState(() {})),
        const SizedBox(height: AppSpace.s16),
      ],
      if (rows.isEmpty)
        Padding(padding: const EdgeInsetsDirectional.symmetric(vertical: AppSpace.s24), child: Text(
          tr('לא מצאנו מגרש כזה', 'No court matches'), textAlign: TextAlign.center,
          style: context.text.body.copyWith(color: context.colors.textSecondary)))
      else
        Flexible(child: SingleChildScrollView(child: RowGroup(children: [
          for (final v in rows)
            AppRow(
              semanticsId: 'organize_court_${v['id']}',
              icon: sportIcon(venueSport(v)),
              title: venueDisplayName(v),
              subtitle: [cityLabel(venueCityKey(v)), for (final s in sportsOfVenue(v)) sportLabel(s)].join(' · '),
              onTap: () => Navigator.pop(context, v),
            ),
        ]))),
    ]);
  }
}
