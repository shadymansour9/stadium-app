import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../games/games_logic.dart';
import '../theme/colors.dart' show isLightMode, toggleAppTheme;
import '../services/auth_service.dart';
import '../services/catalog.dart';
import '../services/court_photos.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../services/roles.dart';
import '../widgets/court_info.dart';
import '../widgets/design/design.dart';
import '../widgets/next_game_card.dart';
import 'contact_screen.dart';
import 'login_screen.dart';
import 'notifications_screen.dart';
import 'player_shell.dart';
import '../games/game_create.dart';
import '../home/home_widgets.dart';
import '../home/next_game.dart';

// ==================== HOME (player) ====================
// DESIGN.md 8: the hero video band with the header and greeting, the
// next-game card (or the guest card), the sport and city chips, and the
// places to play.
class VenueSelectionScreen extends StatefulWidget {
  const VenueSelectionScreen({super.key});

  @override
  State<VenueSelectionScreen> createState() => _VenueSelectionScreenState();
}

class _VenueSelectionScreenState extends State<VenueSelectionScreen> with WidgetsBindingObserver {
  final _courtsKey = GlobalKey();
  final _scroll = ScrollController();
  /// Selected sport filter (null = all). Chips only render when the visible
  /// venues span more than one sport, so football-only sites look unchanged.
  String? _sportFilter;
  /// Selected city filter key (null = all). Same rule: chips only render
  /// when venues are in more than one city.
  String? _cityFilter;

  @override
  void initState() {
    super.initState();
    // Courts the owner added or removed show up without a new release.
    loadCatalog().then((_) { if (mounted) setState(() {}); _pickStartCity(); });
    WidgetsBinding.instance.addObserver(this);
    _checkVerified();
  }

  /// Opens on the city chosen last time, else the city in the profile, as
  /// long as there are courts there. "All cities" is one tap away.
  Future<void> _pickStartCity() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cities = {for (final v in venues.where(venueIsReady)) venueCityKey(v)};
      if (prefs.containsKey('homeCity')) {
        final saved = prefs.getString('homeCity') ?? '';
        if (mounted) setState(() => _cityFilter = cities.contains(saved) ? saved : null);
        return;
      }
      final user = FirebaseAuth.instance.currentUser;
      if (user == null || user.isAnonymous) return;
      final doc = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
      final mine = ((doc.data()?['city'] as String?) ?? '').trim();
      if (mine.isEmpty) return;
      for (final v in venues.where(venueIsReady)) {
        if (v['region'] == mine || v['regionEn'] == mine) {
          if (mounted) setState(() => _cityFilter = venueCityKey(v));
          return;
        }
      }
    } catch (_) {/* stay on all cities */}
  }

  void _setCity(String? c) {
    setState(() => _cityFilter = c);
    SharedPreferences.getInstance().then((p) => p.setString('homeCity', c ?? '')).catchError((_) => false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    super.dispose();
  }

  // The verification link usually opens elsewhere (mail app, another tab), so
  // check again whenever the user comes back to the app.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkVerified();
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _checkVerified({bool fromButton = false}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.isAnonymous || user.emailVerified) return;
    bool verified;
    try {
      verified = await refreshVerified(user);
    } catch (_) {
      if (fromButton && mounted) _say(tr('לא הצלחנו לבדוק, נסה שוב', "Couldn't check, please try again"));
      return;
    }
    if (!mounted) return;
    if (!verified) {
      if (fromButton) _say(tr('עדיין לא אומת. פתח את הקישור שקיבלת במייל', 'Not verified yet. Open the link in the email'));
      return;
    }
    _say(tr('האימייל אומת', 'Email verified'));
    // The owner and court admins get their screens as soon as they verify.
    final fresh = FirebaseAuth.instance.currentUser;
    final Widget home = fresh == null ? widget : await homeScreenForUser(fresh);
    if (!mounted) return;
    if (home is PlayerShell) {
      setState(() {});
    } else {
      Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => home), (route) => false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final readyVenues = venues.where(venueIsReady).toList();
    final allSports = <String>{for (final v in readyVenues) ...sportsOfVenue(v)};
    final showSportFilter = allSports.length > 1;
    final allCities = <String>[];
    for (final v in readyVenues) {
      final c = venueCityKey(v);
      if (!allCities.contains(c)) allCities.add(c);
    }
    final showCityFilter = allCities.length > 1;
    final shownVenues = readyVenues.where((v) {
      if (showSportFilter && _sportFilter != null && !sportsOfVenue(v).contains(_sportFilter)) return false;
      if (showCityFilter && _cityFilter != null && venueCityKey(v) != _cityFilter) return false;
      return true;
    }).toList();
    final filtered = (showSportFilter && _sportFilter != null) || (showCityFilter && _cityFilter != null);

    // First name only, else the email prefix.
    final user = FirebaseAuth.instance.currentUser;
    final fullName = (user?.displayName ?? '').trim();
    final firstName = isGuestUser ? '' : fullName.isNotEmpty
        ? fullName.split(RegExp(r'\s+')).first
        : (user?.email?.split('@').first ?? '');

    void onFind() {
      // One court to choose from: go straight to booking it. On a wide
      // screen the list is already in view, so scrolling alone looked like
      // the button did nothing.
      if (shownVenues.length == 1) {
        openVenueBooking(context, shownVenues.first);
        return;
      }
      final c = _courtsKey.currentContext;
      if (c != null) Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 450), curve: AppMotion.curve);
    }

    Widget page({String? line, Widget? gameCard}) => HomeLayout(
      scroll: _scroll,
      header: HomeHeader(actions: [_bell(user), _menu(context)]),
      greeting: homeGreeting(DateTime.now().hour, firstName),
      line: line ?? tr('מצא מגרש והזמן בכמה שניות', 'Find a court and book in seconds'),
      cards: [
        if (isGuestUser) GuestCard(onSignIn: () => navigateTo(context, const LoginScreen())),
        if (gameCard != null) gameCard,
        if (kPlayerGamesOn) organizeGameCard(context),
        if (user != null && !user.isAnonymous && !user.emailVerified) _verifyCard(user),
        if (!seenWelcome) _welcomeCard(),
      ],
      filters: showSportFilter || showCityFilter ? Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
        if (showSportFilter)
          for (final s in const [kSportFootball, kSportPadel, kSportTennis])
            if (allSports.contains(s))
              AppChip(
                label: sportLabel(s),
                selected: _sportFilter == s,
                semanticsId: 'sport_card_$s',
                onTap: () => setState(() {
                  _sportFilter = _sportFilter == s ? null : s;
                  // e.g. tennis while on Nazareth with no tennis there:
                  // show every city instead of an empty page.
                  final sport = _sportFilter, city = _cityFilter;
                  if (sport != null && city != null &&
                      !readyVenues.any((v) => venueCityKey(v) == city && sportsOfVenue(v).contains(sport))) {
                    _cityFilter = null;
                  }
                }),
              ),
        if (showCityFilter)
          for (final c in allCities)
            AppChip(
              label: cityLabel(c),
              icon: Icons.location_on_outlined,
              selected: _cityFilter == c,
              semanticsId: 'city_filter_${c.toLowerCase().replaceAll(' ', '_')}',
              onTap: () => _setCity(_cityFilter == c ? null : c),
            ),
      ]) : null,
      venuesKey: _courtsKey,
      venuesTitle: showCityFilter && _cityFilter != null
          ? tr('מגרשים ב${cityLabel(_cityFilter!)}', 'Courts in ${cityLabel(_cityFilter!)}')
          : tr('מגרשים קרובים', 'Courts near you'),
      onSeeAll: filtered ? () { setState(() => _sportFilter = null); _setCity(null); } : null,
      venues: [for (final v in shownVenues) _venueTile(v)],
      venuesEmpty: readyVenues.isEmpty
          ? EmptyState(
              semanticsId: 'venues_empty',
              icon: Icons.stadium_outlined,
              title: tr('עוד אין מגרשים', 'No courts yet'),
              subtitle: tr('מגרשים חדשים יופיעו כאן בקרוב', 'New courts will show up here soon'),
            )
          : shownVenues.isEmpty && filtered
              ? Semantics(identifier: 'venue_filter_empty', container: true, child: Padding(
                  padding: const EdgeInsetsDirectional.symmetric(vertical: AppSpace.s24),
                  child: Text(tr('אין מקומות שמתאימים לסינון', 'No places match these filters'),
                    style: context.text.body.copyWith(color: context.colors.textSecondary)),
                ))
              : null,
    );

    return Scaffold(
      body: user == null || user.isAnonymous
          ? page()
          : NextGameFeed(uid: user.uid, builder: (context, game, loading) => page(
              line: loading ? null : _gameLine(game),
              gameCard: nextGameCard(context, uid: user.uid, game: game, loading: loading, onFind: onFind),
            )),
    );
  }

  /// The muted line under the greeting.
  String _gameLine(NextGame? game) {
    if (game == null) return tr('בוא נמצא לך מגרש', "Let's find you a court");
    return switch (daysUntil(game.start, DateTime.now())) {
      <= 0 => tr('יש לך משחק היום', 'You have a game today'),
      1 => tr('יש לך משחק מחר', 'You have a game tomorrow'),
      _ => tr('יש לך משחק השבוע', 'You have a game this week'),
    };
  }

  Widget _venueTile(Map<String, dynamic> venue) {
    final id = venue['id'] as String;
    final ids = (venue['stadiumIds'] as List? ?? const []).cast<String>();
    final name = isHebrew ? (venue['name'] as String? ?? '') : (venue['nameEn'] as String? ?? venue['name'] as String? ?? '');
    final sport = venueSport(venue);
    final rates = <int>[
      for (final s in allStadiums)
        if (ids.contains(s['id']) && s['pricePerHour'] is num) (s['pricePerHour'] as num).round(),
    ];
    final lowest = rates.isEmpty ? null : rates.reduce((a, b) => a < b ? a : b);
    // One player's share of a usual booking on the cheapest court.
    Map<String, dynamic>? cheapest;
    for (final s in allStadiums) {
      if (ids.contains(s['id']) && s['pricePerHour'] is num && (s['pricePerHour'] as num).round() == lowest) { cheapest = s; break; }
    }
    final share = cheapest == null ? 0 : splitPrice(
      lowest! * ((cheapest['slotMinutes'] as int?) ?? (sportDefaults[sportOf(cheapest)]!['defaultSlotMinutes'] as int)) / 60,
      courtMaxPlayers(cheapest));
    final photo = venueThumb(venue);
    final courts = ids.length == 1
        ? courtWord(sport, 'מגרש אחד', '1 field')
        : '${ids.length} ${courtWord(sport, 'מגרשים', 'fields', plural: true)}';
    return VenueTile(
      id: id,
      name: name,
      place: '${cityLabel(venueCityKey(venue))} · $courts',
      price: lowest,
      priceFrom: rates.toSet().length > 1,
      share: share,
      photo: photo == null ? null : courtPhoto(photo),
      onTap: () => openVenueBooking(context, venue),
    );
  }

  Widget _bell(User? user) => StreamBuilder<QuerySnapshot>(
    stream: user == null ? null : FirebaseFirestore.instance
        .collection('notifications')
        .where('userId', isEqualTo: user.uid)
        .where('read', isEqualTo: false)
        .snapshots(),
    builder: (context, snap) => HeaderButton(
      icon: Icons.notifications_none_rounded,
      tooltip: tr('התראות', 'Notifications'),
      dot: (snap.data?.docs.length ?? 0) > 0,
      semanticsId: 'home_notifications',
      onTap: () async {
        if (!await requireAccount(context) || !context.mounted) return;
        navigateTo(context, const NotificationsScreen());
      },
    ),
  );

  Widget _verifyCard(User user) => StadiumCard(
    semanticsId: 'verify_card',
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(tr('אימייל לא אומת', 'Email not verified'), style: context.text.h2)),
        StatusBadge(label: tr('ממתין', 'Pending'), tone: StatusTone.warning),
      ]),
      const SizedBox(height: AppSpace.s4),
      Text(tr('פתח את הקישור שקיבלת במייל. בדוק גם בספאם.', 'Open the link in the email. Check SPAM too.'),
        style: context.text.body.copyWith(color: context.colors.textSecondary)),
      const SizedBox(height: AppSpace.s16),
      Row(children: [
        Expanded(child: SecondaryButton(label: tr('אימתתי', "I've verified"), semanticsId: 'verify_check',
          onPressed: () => _checkVerified(fromButton: true))),
        const SizedBox(width: AppSpace.s12),
        Expanded(child: GhostButton(label: tr('שלח שוב', 'Resend'), semanticsId: 'verify_resend', onPressed: () async {
          try {
            await user.sendEmailVerification();
            if (mounted) _say(tr('נשלח שוב', 'Resent'));
          } catch (_) {}
        })),
      ]),
    ]),
  );

  Widget _welcomeCard() {
    final c = context.colors;
    Widget step(int n, IconData icon, String text) => Padding(
      padding: const EdgeInsetsDirectional.only(top: AppSpace.s12),
      child: Row(children: [
        Container(
          width: AppSize.avatar, height: AppSize.avatar,
          decoration: BoxDecoration(color: c.accentSoft, shape: BoxShape.circle),
          child: Icon(icon, color: c.accentText, size: 18),
        ),
        const SizedBox(width: AppSpace.s12),
        Expanded(child: Text('$n. $text', style: context.text.body)),
      ]),
    );
    return StadiumCard(
      semanticsId: 'welcome_card',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('איך זה עובד?', 'How it works'), style: context.text.h2),
        step(1, Icons.place_outlined, tr('בוחרים מקום', 'Pick a place')),
        step(2, Icons.schedule_rounded, tr('בוחרים שעה ומזמינים', 'Pick a time and book')),
        step(3, Icons.send_outlined, tr('שולחים לחברים קישור להצטרפות', 'Send friends a join link')),
        const SizedBox(height: AppSpace.s8),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: GhostButton(label: tr('הבנתי', 'Got it'), semanticsId: 'welcome_dismiss', onPressed: () {
            setState(() => seenWelcome = true);
            SharedPreferences.getInstance().then((p) => p.setBool('seenWelcome', true)).catchError((_) => false);
          }),
        ),
      ]),
    );
  }

  Widget _menu(BuildContext context) {
    final c = context.colors;
    Widget row(IconData icon, String label, {Color? color}) => Row(children: [
      Icon(icon, color: color ?? c.textSecondary, size: AppSize.icon),
      const SizedBox(width: AppSpace.s12),
      Text(label, style: context.text.body.copyWith(color: color ?? c.textPrimary)),
    ]);
    return PopupMenuButton<String>(
      tooltip: tr('תפריט', 'Menu'),
      padding: EdgeInsets.zero,
      offset: const Offset(0, 52),
      itemBuilder: (ctx) => [
        PopupMenuItem<String>(value: 'contact', child: row(Icons.support_agent_outlined, tr('צור קשר', 'Contact'))),
        PopupMenuItem<String>(value: 'theme', child: row(
          isLightMode ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
          isLightMode ? tr('מצב כהה', 'Dark mode') : tr('מצב בהיר', 'Light mode'))),
        PopupMenuItem<String>(value: 'language', child: row(Icons.language, isHebrew ? 'English' : 'עברית')),
        const PopupMenuDivider(),
        if (isGuestUser)
          PopupMenuItem<String>(value: 'login', child: row(Icons.login, tr('כניסה / הרשמה', 'Sign in / Register'), color: c.accentText))
        else
          PopupMenuItem<String>(value: 'logout', child: row(Icons.logout, tr('יציאה', 'Sign out'), color: c.danger)),
      ],
      onSelected: (value) async {
        switch (value) {
          case 'contact':
            navigateTo(context, const ContactScreen());
          case 'theme':
            toggleAppTheme();
          case 'language':
            toggleAppLanguage(context);
          case 'login':
            navigateTo(context, const LoginScreen());
          case 'logout':
            final ok = await showDialog<bool>(
              context: context,
              builder: (dialog) => AlertDialog(
                title: Text(tr('יציאה?', 'Sign out?')),
                content: Text(tr('האם אתה בטוח שברצונך לצאת?', 'Are you sure you want to sign out?')),
                actions: [
                  GhostButton(label: tr('ביטול', 'Cancel'), onPressed: () => Navigator.pop(dialog, false)),
                  DangerButton(label: tr('יציאה', 'Sign out'), expand: false, onPressed: () => Navigator.pop(dialog, true)),
                ],
              ),
            );
            if (ok == true && context.mounted) await signOutUser(context);
        }
      },
      child: const HeaderCircle(icon: Icons.menu_rounded),
    );
  }
}
