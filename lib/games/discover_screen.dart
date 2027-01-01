import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../home/match_open.dart' show confirmAction;
import '../home/match_room.dart';
import '../home/next_game.dart' show gameDayLabel, hhmm;
import '../services/auth_service.dart' show requireAccount;
import '../services/catalog.dart';
import '../services/contact_share.dart' show fetchPhone;
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../services/server_calls.dart' as server;
import '../widgets/adaptive_grid.dart';
import '../widgets/booking_widgets.dart' show notBookedBadge;
import '../widgets/design/design.dart';
import 'open_games.dart';

// ==================== GAMES LOOKING FOR PLAYERS ====================
// "משחקים שמחפשים שחקנים", from Home and the Join tab: games whose
// organizer opened them (open_games, written by the server), in the next 7
// days, by city, day and sport. A card shows the court, the time, how many
// are missing, the organizer's first name and their note; no phones. A
// signed-in player asks with a short message (and, if they want, their
// phone for the organizer); nobody joins without the organizer's yes.
// "הבקשות שלי" on top: where each request stands.

/// Firestore and sign-in; the design preview and the tests replace it.
class DiscoverBackend {
  const DiscoverBackend();
  String get uid => FirebaseAuth.instance.currentUser?.uid ?? '';
  /// A real account (guests can look, not ask).
  bool get member => !(FirebaseAuth.instance.currentUser?.isAnonymous ?? true);

  Stream<List<OpenGameCard>> games() => FirebaseFirestore.instance.collection('open_games')
      .where('status', isEqualTo: 'open').orderBy('startAt').limit(200).snapshots()
      .map((s) => [for (final d in s.docs) OpenGameCard.fromMap(d.id, d.data())]);

  Stream<List<MyJoinRequest>> mine() => !member ? Stream.value(const []) : FirebaseFirestore.instance
      .collection('users').doc(uid).collection('join_requests').snapshots()
      .map((s) => [for (final d in s.docs) MyJoinRequest.fromMap(d.id, d.data())]);

  /// Players you blocked: their games don't show.
  Stream<Set<String>> blocked() => !member ? Stream.value(const {}) : FirebaseFirestore.instance
      .collection('users').doc(uid).collection('blocks').snapshots()
      .map((s) => {for (final d in s.docs) d.id});

  Future<String> phone() => fetchPhone(uid);

  /// The city picked on Home, so the list starts there.
  Future<String?> homeCity() async {
    try {
      final c = (await SharedPreferences.getInstance()).getString('homeCity') ?? '';
      return c.isEmpty ? null : c;
    } catch (_) {
      return null;
    }
  }

  Future<void> ask(String bookingId, String message, bool sharePhone) =>
      server.requestToJoin(bookingId, message: message, sharePhone: sharePhone);
  Future<void> cancel(String bookingId) => server.cancelRequest(bookingId);
  Future<bool> account(BuildContext context) => requireAccount(context);
  Widget room(String bookingId) => MatchRoomScreen(bookingId: bookingId);
}

/// The way in, on Home and in the Join tab.
class OpenGamesEntry extends StatelessWidget {
  final DiscoverBackend? backend;
  const OpenGamesEntry({super.key, this.backend});

  @override
  Widget build(BuildContext context) => RowGroup(children: [
    AppRow(
      semanticsId: 'open_games_entry',
      icon: Icons.person_search_outlined,
      title: tr('משחקים שמחפשים שחקנים', 'Games looking for players'),
      subtitle: tr('קבוצות שחסרים להן שחקנים בשבוע הקרוב. בקש להצטרף, והמארגן מאשר.',
          'Groups missing players this week. Ask to join, and the organizer approves.'),
      onTap: () => navigateTo(context, DiscoverScreen(backend: backend)),
    ),
  ]);
}

/// The Home card's title: "3 משחקים מחפשים שחקנים בנצרת" ("משחק אחד מחפש
/// שחקנים…" for one; no city when every city is shown).
String openGamesHomeTitle(int count, String? cityName) {
  final he = count == 1 ? 'משחק אחד מחפש שחקנים' : '$count משחקים מחפשים שחקנים';
  final en = count == 1 ? 'One game looking for players' : '$count games looking for players';
  return cityName == null || cityName.isEmpty ? tr(he, en) : tr('$he ב$cityName', '$en in $cityName');
}

/// On Home, when games in the chosen city are looking for players: how
/// many and where, and the way in (the whole card opens the list). With
/// none, Home shows [OpenGamesHomeRow] instead.
class OpenGamesHomeCard extends StatelessWidget {
  final int count;
  /// Home's city, so the list opens on it (null: every city).
  final String? city;
  final DiscoverBackend? backend;
  const OpenGamesHomeCard({super.key, required this.count, this.city, this.backend});

  @override
  Widget build(BuildContext context) {
    void open() => navigateTo(context, DiscoverScreen(backend: backend, city: city));
    return StadiumCard(
      semanticsId: 'open_games_home',
      onTap: open,
      // Next to a taller card (wide screens), the button stays at the bottom.
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text(openGamesHomeTitle(count, city == null ? null : cityLabel(city!)), style: context.text.h2),
          const SizedBox(height: AppSpace.s4),
          Text(tr('קבוצות שחסרים להן שחקנים בשבוע הקרוב. בקש להצטרף, והמארגן מאשר.',
              'Groups missing players this week. Ask to join, and the organizer approves.'),
            style: context.text.body.copyWith(color: context.colors.textSecondary)),
        ]),
        Padding(
          padding: const EdgeInsetsDirectional.only(top: AppSpace.s16),
          child: ButtonWidth(child: SecondaryButton(label: tr('לרשימת המשחקים', 'See the games'), icon: Icons.person_search_outlined,
            semanticsId: 'open_games_home_open', onPressed: open)),
        ),
      ]),
    );
  }
}

/// On Home when no game in the chosen city is looking for players: one small
/// row, so the way in is always there. Home puts it under the cards, the full
/// width of the page (in the two-column grid it would leave an empty half).
class OpenGamesHomeRow extends StatelessWidget {
  /// Home's city, so the list opens on it (null: every city).
  final String? city;
  /// The list loaded and has none here: say so. Until then, just the title.
  final bool none;
  final DiscoverBackend? backend;
  const OpenGamesHomeRow({super.key, this.city, this.none = true, this.backend});

  @override
  Widget build(BuildContext context) {
    final where = city == null ? null : cityLabel(city!);
    return RowGroup(children: [
      AppRow(
        semanticsId: 'open_games_home_row',
        icon: Icons.person_search_outlined,
        title: tr('משחקים שמחפשים שחקנים', 'Games looking for players'),
        subtitle: !none ? null : where == null
            ? tr('כרגע אין משחקים פתוחים', 'No open games right now')
            : tr('כרגע אין משחקים פתוחים ב$where', 'No open games in $where right now'),
        onTap: () => navigateTo(context, DiscoverScreen(backend: backend, city: city)),
      ),
    ]);
  }
}

class DiscoverScreen extends StatefulWidget {
  final DiscoverBackend? backend;
  /// Today, for the preview and the tests.
  final DateTime? now;
  /// The city to start on (Home's); else the one picked on Home last time.
  final String? city;
  const DiscoverScreen({super.key, this.backend, this.now, this.city});

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  DiscoverBackend get _api => widget.backend ?? const DiscoverBackend();
  late final _games = _api.games();
  late final _mine = _api.mine();
  late final _blocked = _api.blocked();
  late String? _city = widget.city;
  DateTime? _day;
  String? _sport;
  bool _cityPicked = false;

  DateTime get _now => widget.now ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    if (widget.city != null) return;
    _api.homeCity().then((c) {
      if (mounted && !_cityPicked && c != null) setState(() => _city = c);
    });
  }

  Future<void> _ask(OpenGameCard g) async {
    if (!await _api.account(context) || !mounted) return;
    final sent = await showAppSheet<bool>(context, title: tr('בקשה להצטרף', 'Ask to join'),
      builder: (_) => RequestSheet(game: g, backend: _api, now: _now));
    if (sent == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('הבקשה נשלחה. נודיע לך כשהמארגן יענה.', "Request sent. We'll let you know when the organizer answers."))));
    }
  }

  Future<void> _cancel(MyJoinRequest r) async {
    final ok = await confirmAction(context, semanticsId: 'request_cancel_confirm',
      title: tr('לבטל את הבקשה?', 'Cancel the request?'),
      text: tr('המארגן לא יראה אותה יותר. אפשר לבקש שוב כל עוד המשחק פתוח.', "The organizer won't see it anymore. You can ask again while the game is open."),
      yes: tr('בטל בקשה', 'Cancel request'), no: tr('השאר', 'Keep'));
    if (!ok || !mounted) return;
    try {
      await _api.cancel(r.bookingId);
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppTopBar(title: tr('משחקים שמחפשים שחקנים', 'Games looking for players'), showBack: true),
    body: StreamBuilder<List<OpenGameCard>>(
      stream: _games,
      builder: (context, games) => StreamBuilder<List<MyJoinRequest>>(
        stream: _mine,
        builder: (context, mine) => StreamBuilder<Set<String>>(
          stream: _blocked,
          builder: (context, blocked) => _body(games, mine.data ?? const [], blocked.data ?? const {}),
        ),
      ),
    ),
  );

  Widget _body(AsyncSnapshot<List<OpenGameCard>> games, List<MyJoinRequest> mine, Set<String> blocked) {
    final t = context.text;
    if (games.hasError) {
      return EmptyState(icon: Icons.wifi_off_rounded, semanticsId: 'discover_failed',
        title: tr('לא הצלחנו לטעון את המשחקים', "Couldn't load the games"),
        subtitle: tr('בדוק את החיבור ונסה שוב', 'Check your connection and try again'));
    }
    if (!games.hasData) return const SkeletonList(rows: 3, height: 180);
    final now = _now;
    // Everything you could ask for, before the filters (for the choices).
    final all = discoverGames(games.data!, now: now, uid: _api.uid, blocked: blocked);
    final shown = discoverGames(all, now: now, city: _city, day: _day, sport: _sport, uid: _api.uid, blocked: blocked);
    final requests = myRequestsShown(mine, now);
    final byGame = {for (final r in mine) r.bookingId: r};
    return PageList(children: [
      Text(tr('קבוצות שחסרים להן שחקנים. שלח בקשה עם כמה מילים על עצמך, והמארגן מאשר.',
          'Groups that are missing players. Send a request with a few words about yourself, and the organizer approves.'),
        style: t.label),
      if (requests.isNotEmpty) ...[
        const SizedBox(height: AppSpace.s24),
        SectionHeader(title: tr('הבקשות שלי', 'My requests'), semanticsId: 'my_requests'),
        const SizedBox(height: AppSpace.s12),
        RowGroup(children: [for (final r in requests) _requestRow(r)]),
      ],
      // Nothing open anywhere: no filters to play with.
      if (all.isNotEmpty) ...[
        const SizedBox(height: AppSpace.s24),
        _filters(all),
      ],
      const SizedBox(height: AppSpace.s16),
      if (shown.isEmpty)
        EmptyState(icon: Icons.person_search_outlined, semanticsId: 'discover_empty',
          title: all.isEmpty ? tr('אין כרגע משחקים שמחפשים שחקנים', 'No games are looking for players right now')
              : tr('אין משחקים שמתאימים לסינון', 'No games match these filters'),
          subtitle: all.isEmpty ? tr('כשמארגן יפתח משחק לשחקנים נוספים, הוא יופיע כאן', 'When an organizer opens a game to more players, it shows up here')
              : tr('נסה עיר אחרת או יום אחר', 'Try another city or day'))
      else
        AdaptiveGrid(maxColumns: 2, children: [for (final g in shown) _card(g, byGame[g.id])]),
    ]);
  }

  Widget _requestRow(MyJoinRequest r) {
    final tone = switch (r.status) {
      kReqPending => StatusTone.warning,
      kReqApproved => StatusTone.accent,
      _ => StatusTone.neutral,
    };
    final when = r.startAt == null ? '${r.date} ${r.time}' : '${gameDayLabel(r.startAt!)} · ${hhmm(r.startAt!)}';
    return AppRow(
      semanticsId: 'my_request_${r.bookingId}',
      icon: Icons.event_outlined,
      title: r.stadiumName,
      subtitle: [when, if (r.organizerName.isNotEmpty) tr('המארגן: ${r.organizerName}', 'Organizer: ${r.organizerName}')].join(' · '),
      trailing: StatusBadge(label: requestStatusLabel(r.status), tone: tone),
      onTap: switch (r.status) {
        kReqApproved => () => navigateTo(context, _api.room(r.bookingId)),
        kReqPending => () => _cancel(r),
        _ => null,
      },
    );
  }

  Widget _filters(List<OpenGameCard> all) {
    final today = DateTime(_now.year, _now.month, _now.day);
    final days = [for (var i = 0; i < kDiscoverDays; i++) today.add(Duration(days: i))];
    String dayName(DateTime d) => d == today ? tr('היום', 'Today')
        : d == today.add(const Duration(days: 1)) ? tr('מחר', 'Tomorrow') : gameDayLabel(d);
    final cities = discoverCities(all, mine: _city);
    if (_city != null && !cities.contains(_city)) cities.insert(0, _city!);
    final sports = {for (final g in all) openSportKey(g.sport)};
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: AppDropdown<String?>(semanticsId: 'discover_city', label: tr('עיר', 'City'), icon: Icons.location_on_outlined,
          value: _city,
          options: [(null, tr('כל הערים', 'All cities')), for (final c in cities) (c, cityLabel(c))],
          onChanged: (c) => setState(() { _city = c; _cityPicked = true; }))),
        const SizedBox(width: AppSpace.s12),
        Expanded(child: AppDropdown<DateTime?>(semanticsId: 'discover_day', label: tr('יום', 'Day'), icon: Icons.calendar_today_outlined,
          value: _day,
          options: [(null, tr('כל השבוע', 'All week')), for (final d in days) (d, dayName(d))],
          onChanged: (d) => setState(() => _day = d))),
      ]),
      if (sports.length > 1) ...[
        const SizedBox(height: AppSpace.s12),
        Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
          for (final s in const [kSportFootball, kSportPadel, kSportTennis])
            if (sports.contains(s))
              AppChip(label: sportLabel(s), selected: _sport == s, semanticsId: 'discover_sport_$s',
                onTap: () => setState(() => _sport = _sport == s ? null : s)),
        ]),
      ],
    ]);
  }

  Widget _card(OpenGameCard g, MyJoinRequest? asked) {
    final c = context.colors;
    final t = context.text;
    final start = g.startAt!;
    final place = [g.stadiumName, if (g.venueName.isNotEmpty && g.venueName != g.stadiumName) g.venueName, if (g.city.isNotEmpty) cityLabel(g.city)];
    final status = asked?.status;
    final notBooked = notBookedBadge({'stadiumId': g.stadiumId, 'placeId': g.placeId, 'ownGame': g.ownGame});
    return StadiumCard(
      semanticsId: 'open_game_${g.id}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(hhmm(start), style: t.display.tabular, textDirection: TextDirection.ltr),
            const SizedBox(height: AppSpace.s4),
            Text([gameDayLabel(start), ...place].join(' · '), style: t.label, maxLines: 2, overflow: TextOverflow.ellipsis),
            if (notBooked != null) ...[const SizedBox(height: AppSpace.s8), notBooked],
          ])),
          const SizedBox(width: AppSpace.s12),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            StatusBadge(tone: StatusTone.warning, label: g.missing == 1 ? tr('חסר שחקן אחד', 'One player missing') : tr('חסרים ${g.missing}', '${g.missing} missing')),
            const SizedBox(height: AppSpace.s8),
            Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(sportIcon(openSportKey(g.sport)), size: 16, color: c.textSecondary),
              const SizedBox(width: AppSpace.s4),
              Text(sportLabel(openSportKey(g.sport)), style: t.caption),
            ]),
          ]),
        ]),
        const SizedBox(height: AppSpace.s12),
        Row(children: [
          AppAvatar(name: g.organizerName, size: 24),
          const SizedBox(width: AppSpace.s8),
          Expanded(child: Text(tr('המארגן: ${g.organizerName}', 'Organizer: ${g.organizerName}'), style: t.label,
            maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (g.maxPlayers > 0)
            Text('${g.players}/${g.maxPlayers}', style: t.label.tabular, textDirection: TextDirection.ltr),
        ]),
        if (g.note.isNotEmpty) ...[
          const SizedBox(height: AppSpace.s8),
          Text(savedText(g.note), style: t.body.copyWith(color: c.textPrimary), maxLines: 3, overflow: TextOverflow.ellipsis),
        ],
        const SizedBox(height: AppSpace.s16),
        if (status == kReqPending || status == kReqApproved || status == kReqDeclined)
          Row(children: [
            StatusBadge(label: requestStatusLabel(status!),
              tone: status == kReqPending ? StatusTone.warning : status == kReqApproved ? StatusTone.accent : StatusTone.neutral),
            const Spacer(),
            if (status == kReqApproved)
              GhostButton(label: tr('לחדר המשחק', 'Match room'), onPressed: () => navigateTo(context, _api.room(g.id))),
          ])
        else
          SecondaryButton(label: tr('בקש להצטרף', 'Ask to join'), icon: Icons.person_add_alt_rounded,
            semanticsId: 'open_game_ask_${g.id}', onPressed: () => _ask(g)),
      ]),
    );
  }
}

/// The request: a few words about yourself (required) and, if you want,
/// your phone for the organizer. Pops true once it's sent.
class RequestSheet extends StatefulWidget {
  final OpenGameCard game;
  final DiscoverBackend backend;
  final DateTime now;
  const RequestSheet({super.key, required this.game, required this.backend, required this.now});

  @override
  State<RequestSheet> createState() => _RequestSheetState();
}

class _RequestSheetState extends State<RequestSheet> {
  final _message = TextEditingController();
  late final Future<String> _phone = widget.backend.phone();
  bool _sharePhone = false;
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() { _sending = true; _error = null; });
    try {
      await widget.backend.ask(widget.game.id, cleanRequestMessage(_message.text), _sharePhone);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() { _sending = false; _error = errorMessageFor(e); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.text;
    final g = widget.game;
    final start = g.startAt;
    final ok = requestMessageOk(_message.text);
    return SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Text([if (start != null) '${gameDayLabel(start)} · ${hhmm(start)}', g.stadiumName, tr('המארגן: ${g.organizerName}', 'Organizer: ${g.organizerName}')].join(' · '),
        style: t.bodyStrong),
      if (g.note.isNotEmpty) ...[
        const SizedBox(height: AppSpace.s4),
        Text(savedText(g.note), style: t.label),
      ],
      const SizedBox(height: AppSpace.s16),
      AppTextField(controller: _message, label: tr('כמה מילים על עצמך', 'A few words about yourself'),
        hint: tr('אני שוער, משחק כל שבוע...', 'I play in goal, every week...'),
        maxLines: 3, maxLength: kRequestMessageMax, semanticsId: 'request_message_field', enabled: !_sending,
        onChanged: (_) => setState(() {})),
      const SizedBox(height: AppSpace.s12),
      FutureBuilder<String>(future: _phone, builder: (context, phone) {
        final has = (phone.data ?? '').trim().isNotEmpty;
        return RowGroup(children: [
          SwitchRow(
            semanticsId: 'request_share_phone',
            icon: Icons.phone_outlined,
            title: tr('המארגן יכול לראות את הטלפון שלי', 'The organizer can see my phone'),
            subtitle: !phone.hasData ? null : has
                ? tr('רק המארגן של המשחק הזה, כדי לכתוב לך בוואטסאפ', 'Only this game\'s organizer, to message you on WhatsApp')
                : tr('אין מספר טלפון בפרופיל שלך', 'There is no phone number on your profile'),
            value: _sharePhone && has,
            onChanged: has && !_sending ? (v) => setState(() => _sharePhone = v) : null,
          ),
        ]);
      }),
      const SizedBox(height: AppSpace.s12),
      Text(tr('אף אחד לא נכנס בלי אישור המארגן. אפשר לשלוח עד $kOpenRequestsMax בקשות בבת אחת.',
          'Nobody gets in without the organizer\'s approval. You can have up to $kOpenRequestsMax requests at a time.'),
        style: t.caption),
      if (_error != null) ...[
        const SizedBox(height: AppSpace.s12),
        AppNotice(semanticsId: 'request_error', tone: StatusTone.danger, icon: Icons.error_outline_rounded, text: _error!),
      ],
      const SizedBox(height: AppSpace.s16),
      PrimaryButton(label: tr('שלח בקשה', 'Send request'), icon: Icons.send_rounded, semanticsId: 'request_send',
        loading: _sending, onPressed: ok && !_sending ? _send : null),
    ]));
  }
}
