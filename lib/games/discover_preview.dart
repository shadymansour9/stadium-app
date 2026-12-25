import 'dart:async';
import 'package:flutter/material.dart';
import '../screens/match_preview_screen.dart';
import '../services/catalog.dart' show kSportFootball, kSportPadel;
import '../services/lang.dart';
import 'discover_screen.dart';
import 'open_games.dart';

// ==================== DISCOVER PREVIEW (debug builds only) ====================
//   #/design-preview/discover        games in two cities, a waiting and an approved request
//   #/design-preview/discover-empty  no games, no requests
// Sending a request or cancelling one only changes this page.

/// Games looking for players, from the next hours to five days out.
List<OpenGameCard> sampleOpenGames(DateTime now) {
  final day = DateTime(now.year, now.month, now.day);
  final nazareth = tr('נצרת', 'Nazareth'), haifa = tr('חיפה', 'Haifa');
  OpenGameCard game(String id, int days, int hour, {required String court, String venue = '', required String city,
      String sport = kSportFootball, required int missing, required int players, required int max,
      required String organizer, String note = ''}) {
    final start = day.add(Duration(days: days, hours: hour));
    return OpenGameCard(id: id, stadiumName: court, venueName: venue, city: city, sport: sport,
      date: '${start.day}/${start.month}', time: '${hour.toString().padLeft(2, '0')}:00 - ${(hour + 2).toString().padLeft(2, '0')}:00',
      note: note, organizerId: 'org-$id', organizerName: organizer, startAt: start,
      missing: missing, players: players, maxPlayers: max);
  }
  return [
    game('g1', 1, 20, court: tr('ארנה צפון', 'Arena North'), venue: tr('מתחם הספורט', 'Sports Park'), city: nazareth,
      missing: 3, players: 9, max: 12, organizer: tr('עומר', 'Omer'),
      note: tr('חסר שוער ושני שחקני הגנה. רמה בינונית', 'Need a keeper and two defenders. Medium level')),
    game('g2', 2, 21, court: tr('מגרש הכרמל', 'Carmel Field'), city: haifa,
      missing: 1, players: 13, max: 14, organizer: tr('דניאל', 'Daniel')),
    game('g3', 3, 19, court: tr('פאדל טאון', 'Padel Town'), city: nazareth, sport: kSportPadel,
      missing: 2, players: 2, max: 4, organizer: tr('מאיה', 'Maya'), note: tr('זוגות, למתחילים', 'Doubles, beginners')),
    game('g4', 5, 18, court: tr('ארנה צפון', 'Arena North'), city: nazareth,
      missing: 4, players: 10, max: 15, organizer: tr('כרים', 'Karim'), note: tr('משחק כל שבוע', 'Every week')),
  ];
}

List<MyJoinRequest> sampleMyRequests(DateTime now) {
  final day = DateTime(now.year, now.month, now.day);
  return [
    MyJoinRequest(bookingId: 'g2', status: kReqPending, stadiumName: tr('מגרש הכרמל', 'Carmel Field'),
      organizerName: tr('דניאל', 'Daniel'), startAt: day.add(const Duration(days: 2, hours: 21))),
    MyJoinRequest(bookingId: 'm9', status: kReqApproved, stadiumName: tr('ארנה צפון', 'Arena North'),
      organizerName: tr('רמי', 'Rami'), startAt: day.add(const Duration(days: 4, hours: 20))),
  ];
}

/// In memory; [empty] has nothing to show.
class PreviewDiscover extends DiscoverBackend {
  final bool empty;
  PreviewDiscover({this.empty = false}) : _mine = empty ? [] : sampleMyRequests(DateTime.now());
  final List<MyJoinRequest> _mine;
  final _updates = StreamController<List<MyJoinRequest>>.broadcast();

  @override String get uid => 'me';
  @override bool get member => true;
  @override Stream<List<OpenGameCard>> games() => Stream.value(empty ? const [] : sampleOpenGames(DateTime.now()));
  @override Stream<List<MyJoinRequest>> mine() async* {
    yield List.of(_mine);
    yield* _updates.stream;
  }
  @override Stream<Set<String>> blocked() => Stream.value(const {});
  @override Future<String> phone() async => '0521234567';
  @override Future<String?> homeCity() async => null;
  @override Future<void> ask(String bookingId, String message, bool sharePhone) async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final g = sampleOpenGames(DateTime.now()).firstWhere((g) => g.id == bookingId);
    _mine.add(MyJoinRequest(bookingId: bookingId, status: kReqPending, stadiumName: g.stadiumName,
      organizerName: g.organizerName, startAt: g.startAt));
    _updates.add(List.of(_mine));
  }
  @override Future<void> cancel(String bookingId) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    _mine.removeWhere((r) => r.bookingId == bookingId);
    _updates.add(List.of(_mine));
  }
  @override Future<bool> account(BuildContext context) async => true;
  @override Widget room(String bookingId) => const MatchPreviewScreen(variant: 'match-joined');
}

Widget discoverPreviewFor(String variant) =>
    DiscoverScreen(backend: PreviewDiscover(empty: variant == 'discover-empty'));
