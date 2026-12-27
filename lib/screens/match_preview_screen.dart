import 'dart:async';
import 'package:flutter/material.dart';
import '../games/open_games.dart';
import '../games/safety_preview.dart' show MemorySafety;
import '../home/attendance.dart' show kAttendMaybe, kAttendNo, kAttendYes;
import '../home/match_open.dart';
import '../home/match_room.dart';
import '../home/player_stats.dart';
import '../home/match_teams.dart';
import '../services/catalog.dart';
import '../services/lang.dart';

// ==================== MATCH ROOM PREVIEW (debug builds only) ====================
// The real match room with sample players, for the states a test account
// can't easily reach. Nothing here reads or writes Firestore.
//   #/design-preview/match          18 coming, sixes, everyone placed (booker)
//   #/design-preview/match-waiting  17 coming in fives: two waiting, some maybe
//   #/design-preview/match-fives    14 coming in fives: 5, 5 and 4 on the bench
//   #/design-preview/match-full     18 coming in fives: a full bench, three waiting
//   #/design-preview/match-maybe    10 coming in fives, three "maybe"
//   #/design-preview/match-few      8 coming in fives: 4 and 4, no bench
//   #/design-preview/match-empty    not drawn yet
//   #/design-preview/match-limit    sevens past the court's limit
//   #/design-preview/match-player   what a player who isn't the booker sees
//   #/design-preview/match-vote     the game is over: the MVP vote
//   #/design-preview/match-over     the MVP on the pitch
//   #/design-preview/match-joined          just joined from a link: spot 12 of 15
//   #/design-preview/match-joined-maybe    just joined as "maybe"
//   #/design-preview/match-joined-waiting  just joined past three full teams
//   #/design-preview/match-pick       a player coming, before the draw: "רוצה לשחק עם..."
//   #/design-preview/match-pick-set   the same player, with a friend picked
//   #/design-preview/match-pairs      the organizer: two pairs asked to play together
//   #/design-preview/match-pairs-off  the organizer turned picking off
//   #/design-preview/match-open-off   the organizer, 3 missing: "פתוח לשחקנים נוספים" still off
//   #/design-preview/match-open       the game is open: how many, the note and two requests
//   #/design-preview/match-after      the organizer after the game: one marked "לא הגיע"
//   #/design-preview/match-waitlist     the organizer of a full game (18/18): two moved up, three waiting
//   #/design-preview/match-waitlist-me  the same game, for the second on the waiting list
//   #/design-preview/match-moved-up     the same game, for a player who just moved up
//   #/design-preview/match-waitlist-no  the same game, for a player who said "לא מגיע" (מגיע offers the list)
//   #/design-preview/invite                the invite a link opens (join_invite_screen.dart)
//   #/design-preview/invite-full           the invite to a full game: the waiting list instead

class MatchPreviewScreen extends StatefulWidget {
  final String variant;
  const MatchPreviewScreen({super.key, this.variant = 'match'});

  @override
  State<MatchPreviewScreen> createState() => _MatchPreviewScreenState();
}

/// The sample booking for [variant]; also used by test/match_room_test.dart.
Map<String, dynamic> sampleMatch(String variant, DateTime now) {
  const names = ['יוסי כהן', 'מוחמד עלי', 'דניאל לוי', 'רמי חדד', 'עומר נסר', 'איתי בר', 'אלון גל', 'תומר שמש', 'כרים סעיד',
    'ליאור דהן', 'סאמר ח׳ורי', 'נועם פז', 'גיא רון', 'רועי אדר', 'באסל עיסא', 'עידו מור', 'טל שגב', 'ניר אלון', 'אמיר זועבי', 'שי כץ'];
  // Play with a friend: 12 coming in fives, not drawn yet.
  final picking = kPickVariants.contains(variant);
  // Open game: 5 coming in fives, two more on the list (3 missing), not drawn.
  final opening = kOpenVariants.contains(variant);
  if (opening) return _sampleOpen(variant, now, names);
  if (kWaitVariants.contains(variant)) return sampleWaitlist(now);
  final coming = picking ? 12 : switch (variant) { 'match-waiting' => 17, 'match-fives' => 14, 'match-maybe' => 10, 'match-few' => 8, 'match-empty' => 6, 'match-limit' => 15, _ => 18 };
  final others = picking ? 3 : switch (variant) { 'match-waiting' => 3, 'match-maybe' => 4, 'match-few' || 'match-empty' => 6, _ => 0 };
  final size = picking ? 5 : switch (variant) { 'match-waiting' || 'match-fives' || 'match-full' || 'match-maybe' || 'match-few' => 5, 'match-limit' => 7, _ => 6 };
  final ids = [for (var i = 0; i < coming + others; i++) 'p$i'];
  final over = variant == 'match-vote' || variant == 'match-over' || variant == 'match-after';
  final day = over ? now.subtract(const Duration(days: 1)) : now.add(const Duration(days: 2));
  // Placed in sign-up order: the preview looks the same every time.
  final t = teamTargets(coming, size);
  return {
    'userId': 'p0',
    'stadiumName': tr('ארנה צפון', 'Arena North'),
    'date': '${day.day}/${day.month}',
    'time': '20:00 - 21:30',
    'durationMinutes': 90,
    'bookingCode': '4821',
    'priceAmount': 350,
    'maxPlayers': picking ? 15 : switch (variant) { 'match-limit' || 'match-fives' || 'match-maybe' || 'match-few' || 'match-empty' => 15, _ => 21 },
    if (variant == 'match-pairs') 'pairCount': 2,
    // After the game: the organizer marked one who came through the open game.
    if (variant == 'match-after') ...{'missed': {'p6': true}, 'openJoined': {'p6': true}},
    if (variant == 'match-pairs-off') 'pairsOff': true,
    'playerIds': ids,
    'players': [for (var i = 0; i < ids.length; i++) names[i]],
    'roster': {for (var i = 0; i < ids.length; i++) ids[i]: names[i]},
    'attending': {
      for (var i = 0; i < coming; i++) ids[i]: 'yes',
      if (variant == 'match-maybe')
        for (var i = 0; i < others; i++) ids[coming + i]: i < 3 ? 'maybe' : 'no'
      else for (var i = 0; i < others; i++)
        if (i % 3 != 2) ids[coming + i]: i.isEven ? 'maybe' : 'no',
    },
    if (variant != 'match-empty' && !picking) ...{
      'teamSize': size,
      'teams': {for (var i = 0; i < coming; i++) ids[i]: i < t.a ? kTeamA : i < t.a + t.b ? kTeamB : kTeamC},
    },
  };
}

/// The open-game previews (match_open.dart).
const kOpenVariants = {'match-open-off', 'match-open'};

Map<String, dynamic> _sampleOpen(String variant, DateTime now, List<String> names) {
  final day = now.add(const Duration(days: 2));
  final ids = [for (var i = 0; i < 7; i++) 'p$i'];
  return {
    'userId': 'p0',
    'stadiumName': tr('ארנה צפון', 'Arena North'),
    'date': '${day.day}/${day.month}',
    'time': '20:00 - 21:30',
    'durationMinutes': 90,
    'bookingCode': '4821',
    'joinToken': 'preview-token-0123456789',
    'priceAmount': 350,
    'maxPlayers': 15,
    'teamSize': 5,
    'playerIds': ids,
    'players': [for (var i = 0; i < ids.length; i++) names[i]],
    'roster': {for (var i = 0; i < ids.length; i++) ids[i]: names[i]},
    'attending': {for (var i = 0; i < 5; i++) ids[i]: 'yes', ids[5]: 'maybe'},
    if (variant == 'match-open')
      'openGame': {'on': true, 'missing': 3, 'note': tr('מחפשים שוער ושני שחקני הגנה', 'Looking for a goalkeeper and two defenders')},
  };
}

/// Two players asking to join the open game: one who shared their phone and
/// played with two on the list, one new to the app.
List<JoinRequest> sampleRequests(DateTime now) => [
  JoinRequest(uid: 'r1', name: 'סאמי ח׳ורי', city: 'נצרת', phone: '0521234567',
    message: 'אני שוער, משחק כל שבוע בחמישי. אשמח להצטרף!',
    stats: const RequestStats(games: 23, promised: 21, came: 20, noShows: 1, playedWith: 2, playedWithNames: ['יוסי כהן', 'רמי חדד']),
    createdAt: now.subtract(const Duration(hours: 3))),
  JoinRequest(uid: 'r2', name: 'Daniel Rosen', city: 'חיפה',
    message: 'Defender, I play on weekends. Happy to join!',
    stats: const RequestStats(games: 1, promised: 1, came: 1),
    createdAt: now.subtract(const Duration(minutes: 20))),
];

/// The waiting-list previews: who's looking ([kWaitViewer]).
const kWaitVariants = {'match-waitlist', 'match-waitlist-me', 'match-moved-up', 'match-waitlist-no'};
const kWaitViewer = {'match-waitlist': 'p0', 'match-waitlist-me': 'w2', 'match-moved-up': 'p17', 'match-waitlist-no': 'p15'};

/// A full game, 18/18 in sixes, not drawn: 15 coming, one maybe, one "not
/// coming" (p15) whose spot went to the first waiting, p17 and p18 moved
/// up and haven't answered, three more waiting (w1, w2, w3).
Map<String, dynamic> sampleWaitlist(DateTime now) {
  const names = ['יוסי כהן', 'מוחמד עלי', 'דניאל לוי', 'רמי חדד', 'עומר נסר', 'איתי בר', 'אלון גל', 'תומר שמש', 'כרים סעיד',
    'ליאור דהן', 'סאמר ח׳ורי', 'נועם פז', 'גיא רון', 'רועי אדר', 'באסל עיסא', 'עידו מור', 'טל שגב', 'ניר אלון', 'אמיר זועבי'];
  final day = now.add(const Duration(days: 2));
  final ids = [for (var i = 0; i < names.length; i++) 'p$i'];
  return {
    'userId': 'p0',
    'stadiumName': tr('ארנה צפון', 'Arena North'),
    'date': '${day.day}/${day.month}',
    'time': '20:00 - 21:30',
    'durationMinutes': 90,
    'bookingCode': '4821',
    'joinToken': 'preview-token-0123456789',
    'priceAmount': 360,
    'maxPlayers': 18,
    'teamSize': 6,
    'playerIds': ids,
    'players': names,
    'roster': {for (var i = 0; i < ids.length; i++) ids[i]: names[i]},
    'attending': {for (var i = 0; i < 15; i++) ids[i]: kAttendYes, 'p15': kAttendNo, 'p16': kAttendMaybe},
    'movedUp': {'p17': {'team': null, 'pushed': true}, 'p18': {'team': null, 'pushed': true}},
    'waitIds': ['w1', 'w2', 'w3'],
    'waitNames': {'w1': 'שחר לוי', 'w2': 'Daniel Rosen', 'w3': 'וליד מנסור'},
    'full': true,
  };
}

/// Play with a friend, before the draw: a player picking (match-pick) or with
/// a pick (match-pick-set), the organizer with two pairs (match-pairs) or with
/// picking turned off (match-pairs-off).
const kPickVariants = {'match-pick', 'match-pick-set', 'match-pairs', 'match-pairs-off'};

/// The player who joins in the joined previews.
const kJoinedId = 'me';

/// The game a link invites to, as the room has it before anyone joins: 11 on
/// the list, teams not drawn ([waiting]: 20, three full teams of five drawn).
Map<String, dynamic> sampleBeforeJoin(DateTime now, {bool waiting = false}) {
  final b = sampleMatch(waiting ? 'match-waiting' : 'match-empty', now);
  if (waiting) return b;
  final ids = (b['playerIds'] as List).take(11).toList();
  return {
    ...b,
    'playerIds': ids,
    'players': (b['players'] as List).take(11).toList(),
    'roster': {for (final id in ids) id: (b['roster'] as Map)[id]},
    'attending': {for (final e in (b['attending'] as Map).entries) if (ids.contains(e.key)) e.key: e.value},
  };
}

/// [kJoinedId] just joined from a link: match-joined (coming),
/// match-joined-maybe, match-joined-waiting (coming, past three teams).
Map<String, dynamic> sampleJoined(String variant, DateTime now) {
  final b = sampleBeforeJoin(now, waiting: variant == 'match-joined-waiting');
  return {
    ...b,
    'playerIds': [...b['playerIds'] as List, kJoinedId],
    'players': [...b['players'] as List, 'שחר לוי'],
    'roster': {...b['roster'] as Map, kJoinedId: 'שחר לוי'},
    'attending': {...b['attending'] as Map, kJoinedId: variant == 'match-joined-maybe' ? kAttendMaybe : kAttendYes},
  };
}

/// Made-up numbers for the player card.
const samplePlayerStats = PlayerStats(games: 24, mvp: 5, promised: 25, came: 23, sports: [kSportFootball, kSportPadel],
  venue: 'מגרש מרכזי', teammates: [('מוחמד עלי', 18), ('דניאל לוי', 15), ('רמי חדד', 11)]);

class _MatchPreviewScreenState extends State<MatchPreviewScreen> {
  bool get _joined => widget.variant.startsWith('match-joined');
  String get _uid => kWaitViewer[widget.variant]
      ?? (_joined ? kJoinedId : widget.variant == 'match-player' || widget.variant.startsWith('match-pick') ? 'p3' : 'p0');
  late String? _pick = widget.variant == 'match-pick-set' ? 'p1' : null;
  late Map<String, dynamic> _b = _joined ? sampleJoined(widget.variant, DateTime.now()) : sampleMatch(widget.variant, DateTime.now());
  late List<JoinRequest> _requests = widget.variant == 'match-open' ? sampleRequests(DateTime.now()) : const [];
  /// The organizer's open game, in memory.
  late final _open = OpenGameActions(
    setOpen: (on, {missing, note}) => _set({'openGame': {
      ...?(_b['openGame'] as Map?), 'on': on,
      if (missing != null) 'missing': missing, if (note != null) 'note': note, if (!on) 'closedBy': 'organizer',
    }}),
    answer: (uid, approve) async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final r = _requests.firstWhere((r) => r.uid == uid);
      setState(() {
        _requests = [for (final x in _requests) if (x.uid != uid) x];
        if (approve) {
          _b = {..._b, 'playerIds': [..._b['playerIds'] as List, uid], 'players': [..._b['players'] as List, r.name],
            'roster': {..._b['roster'] as Map, uid: r.name}, 'openJoined': {...?(_b['openJoined'] as Map?), uid: true}};
        }
      });
    },
    remove: (uid) => _set({
      'playerIds': [for (final id in _b['playerIds'] as List) if (id != uid) id],
      'roster': {for (final e in (_b['roster'] as Map).entries) if (e.key != uid) e.key: e.value},
      'attending': {for (final e in (_b['attending'] as Map).entries) if (e.key != uid) e.key: e.value},
      'waitIds': [for (final id in (_b['waitIds'] as List?) ?? const []) if (id != uid) id],
    }),
    markMissed: (uid, missed) => _set({'missed': {...?(_b['missed'] as Map?), uid: missed}}),
    newLink: () async => newJoinToken(),
  );
  late final Map<String, String> _votes = {
    if (widget.variant == 'match-over') ...{'p0': 'p1', 'p2': 'p1', 'p3': 'p1', 'p4': 'p8'},
    if (widget.variant == 'match-vote') 'p2': 'p1',
  };

  /// Report and block, in memory.
  final _safety = MemorySafety();
  Set<String> _blocked = const {};
  late final StreamSubscription<Map<String, String>> _blocks;

  @override
  void initState() {
    super.initState();
    _blocks = _safety.blocked().listen((b) { if (mounted) setState(() => _blocked = b.keys.toSet()); });
  }

  @override
  void dispose() {
    _blocks.cancel();
    super.dispose();
  }

  Future<void> _set(Map<String, dynamic> change) async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    setState(() => _b = {..._b, ...change});
  }

  @override
  Widget build(BuildContext context) => MatchRoomView(
    bookingId: 'preview',
    b: _b,
    uid: _uid,
    votes: _votes,
    joined: _joined,
    onAnswer: (v) => _set({'attending': {...(_b['attending'] as Map), _uid: v}}),
    onTeams: (teams, size, drawn) => _set({'teams': teams, 'teamSize': size}),
    onClearTeams: () => _set({'teams': <String, String>{}}),
    stats: (id) async => samplePlayerStats,
    onVote: (id) async => setState(() => _votes['p0'] = id),
    myPick: _pick,
    onPick: (friend) async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      setState(() => _pick = friend);
    },
    onPairsOff: (off) => _set({'pairsOff': off}),
    open: _open,
    requests: _requests,
    safety: _safety,
    blocked: _blocked,
    // The waiting list, in memory.
    onJoinWaitlist: () async {
      await _set({'waitIds': [...(_b['waitIds'] as List?) ?? const [], _uid],
        'waitNames': {...?(_b['waitNames'] as Map?), _uid: (_b['roster'] as Map)[_uid]}});
      return (status: 'waiting', place: waitPlace(_b, _uid));
    },
    onLeaveWaitlist: () => _set({'waitIds': [for (final id in (_b['waitIds'] as List?) ?? const []) if (id != _uid) id]}),
    // The server's draw, in memory: the same sizes, without the picks.
    onDraw: (size, racket) async {
      await Future<void>.delayed(const Duration(milliseconds: 800));
      final coming = lineupOf(_b).coming;
      await _set({'teams': drawTeams(coming, racket ? (coming.length + 1) ~/ 2 : size), 'teamSize': size});
    },
  );
}
