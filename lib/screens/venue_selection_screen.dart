import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../games/games_logic.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../theme/text_styles.dart';
import '../services/auth_service.dart';
import '../services/catalog.dart';
import '../services/court_photos.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../services/roles.dart';
import '../widgets/app_logo.dart';
import '../widgets/court_info.dart';
import '../widgets/design_widgets.dart';
import '../widgets/next_game_card.dart';
import 'contact_screen.dart';
import 'login_screen.dart';
import 'notifications_screen.dart';
import 'player_shell.dart';
import '../games/game_create.dart';
import '../home/home_hero.dart';

// ==================== VENUE SELECTION ====================
class VenueSelectionScreen extends StatefulWidget {
  const VenueSelectionScreen({super.key});

  @override
  State<VenueSelectionScreen> createState() => _VenueSelectionScreenState();
}

class _VenueSelectionScreenState extends State<VenueSelectionScreen> with WidgetsBindingObserver {
  final _courtsKey = GlobalKey();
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
    super.dispose();
  }

  // The verification link usually opens elsewhere (mail app, another tab), so
  // check again whenever the user comes back to the app.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkVerified();
  }

  Future<void> _checkVerified({bool fromButton = false}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.isAnonymous || user.emailVerified) return;
    bool verified;
    try {
      verified = await refreshVerified(user);
    } catch (_) {
      if (fromButton && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('לא הצלחנו לבדוק, נסה שוב', "Couldn't check, please try again")),
          backgroundColor: colorError,
        ));
      }
      return;
    }
    if (!mounted) return;
    if (!verified) {
      if (fromButton) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('עדיין לא אומת. פתח את הקישור שקיבלת במייל', 'Not verified yet. Open the link in the email')),
          backgroundColor: colorWarning,
        ));
      }
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr('האימייל אומת ✓', 'Email verified ✓')),
      backgroundColor: accentGreen,
      duration: const Duration(seconds: 2),
    ));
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
    final width = MediaQuery.of(context).size.width;
    final isMobile = width < 700;
    final isNarrow = width < 360;
    final isTablet = width >= 700 && width < 1100;
    final crossAxisCount = isMobile ? 1 : (isTablet ? 2 : 3);

    // First name only — keeps the greeting tight in the hero header.
    // Falls back to email-prefix or just "Welcome" if neither is set.
    final user = FirebaseAuth.instance.currentUser;
    final fullName = (user?.displayName ?? '').trim();
    final firstName = fullName.isNotEmpty
        ? fullName.split(RegExp(r'\s+')).first
        : (user?.email?.split('@').first ?? '');

    return Scaffold(
      backgroundColor: bgColor,
      body: SafeArea(
        child: Column(
          children: [
            // ============== HEADER ==============
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: isMobile ? spaceMd : spaceXl,
                vertical: spaceMd,
              ),
              decoration: BoxDecoration(
                color: bgColor,
                border: Border(bottom: BorderSide(color: borderColor)),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1400),
                  child: Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            const AppLogo(size: 40, radius: 11),
                            const SizedBox(width: spaceSm),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // Tagged 'home_screen' — this title is
                                  // always rendered (unlike the greeting
                                  // below, which depends on venues/name)
                                  // so automated tests can use it as proof
                                  // login succeeded and this screen was
                                  // reached. No visual change: same Text,
                                  // just wrapped.
                                  Semantics(
                                    identifier: 'home_screen',
                                    container: true,
                                    child: Text(
                                      'STADIUM',
                                      style: TextStyle(
                                        color: textPrimary,
                                        fontSize: isNarrow ? 14 : 22,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: isNarrow ? 1 : 2,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (!isMobile)
                                    Text(
                                      tr('הזמנת מגרשים בקלות', 'Book courts easily'),
                                      style: TextStyle(
                                        color: textSecondary,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: spaceSm),
                      StreamBuilder<QuerySnapshot>(
                        stream: FirebaseAuth.instance.currentUser != null
                            ? FirebaseFirestore.instance
                                .collection('notifications')
                                .where('userId', isEqualTo: FirebaseAuth.instance.currentUser!.uid)
                                .where('read', isEqualTo: false)
                                .snapshots()
                            : null,
                        builder: (ctx, snap) {
                          final unreadCount = snap.data?.docs.length ?? 0;
                          return _topIconButton(
                            icon: Icons.notifications_outlined,
                            onTap: () async {
                              if (!await requireAccount(context) || !context.mounted) return;
                              navigateTo(context, const NotificationsScreen(),);
                            },
                            badge: unreadCount > 0 ? '$unreadCount' : null,
                          );
                        },
                      ),
                      const SizedBox(width: spaceSm),
                      _menuButton(context),
                    ],
                  ),
                ),
              ),
            ),

            // ============== BODY ==============
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: isMobile ? spaceMd : spaceXl,
                  vertical: spaceMd,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1400),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        HomeHero(
                          firstName: firstName,
                          onFind: () {
                            // One court to choose from: go straight to booking it.
                            // On a wide screen the list is already in view, so
                            // scrolling alone looked like the button did nothing.
                            if (shownVenues.length == 1) {
                              openVenueBooking(context, shownVenues.first);
                              return;
                            }
                            final c = _courtsKey.currentContext;
                            if (c != null) Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
                          },
                        ),

                        if (!seenWelcome) ...[
                          const SizedBox(height: spaceMd),
                          _welcomeCard(),
                        ],

                        const NextGameCard(),

                        if (kPlayerGamesOn) organizeGameCard(context),


                        if (isGuestUser) ...[
                          const SizedBox(height: spaceMd),
                          Semantics(
                            identifier: 'guest_banner',
                            container: true,
                            child: Container(
                              padding: const EdgeInsets.all(spaceSm),
                              decoration: BoxDecoration(
                                color: accentGreen.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(radiusLg),
                                border: Border.all(color: accentGreen.withValues(alpha: 0.3)),
                              ),
                              child: Row(children: [
                                Icon(Icons.visibility_outlined, color: accentGreen, size: 20),
                                const SizedBox(width: spaceSm),
                                Expanded(
                                  child: Text(tr('אתה גולש כאורח. כדי להזמין צריך להתחבר.', "You're browsing as a guest. Sign in to book."),
                                    style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w700)),
                                ),
                                TextButton(
                                  onPressed: () => navigateTo(context, const LoginScreen()),
                                  style: TextButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor,
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8)),
                                  child: Text(tr('כניסה', 'Sign in'), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13)),
                                ),
                              ]),
                            ),
                          ),
                        ],

                        Builder(builder: (ctx) {
                          final user = FirebaseAuth.instance.currentUser;
                          if (user == null || user.isAnonymous || user.emailVerified) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.only(top: spaceMd),
                            child: Container(
                              padding: const EdgeInsets.all(spaceMd),
                              decoration: BoxDecoration(
                                color: colorWarning.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(radiusLg),
                                border: Border.all(color: colorWarning.withValues(alpha: 0.3)),
                              ),
                              child: Row(children: [
                                Container(
                                  width: 40, height: 40,
                                  decoration: BoxDecoration(
                                    color: colorWarning.withValues(alpha: 0.2),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(Icons.mark_email_unread_rounded, color: colorWarning, size: 20),
                                ),
                                const SizedBox(width: spaceSm),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        tr('אימייל לא אומת', 'Email not verified'),
                                        style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w800),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        tr('בדוק את תיבת הדואר ואת הספאם', 'Check inbox and SPAM folder'),
                                        style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w500),
                                      ),
                                    ],
                                  ),
                                ),
                                Semantics(
                                  identifier: 'verify_check',
                                  button: true,
                                  container: true,
                                  child: TextButton(
                                    onPressed: () => _checkVerified(fromButton: true),
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                      backgroundColor: accentGreen.withValues(alpha: 0.15),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusSm)),
                                    ),
                                    child: Text(
                                      tr('אימתתי', "I've verified"),
                                      style: TextStyle(color: accentGreen, fontSize: 11, fontWeight: FontWeight.w800),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                TextButton(
                                  onPressed: () async {
                                    try {
                                      await user.sendEmailVerification();
                                      if (ctx.mounted) {
                                        ScaffoldMessenger.of(ctx).showSnackBar(
                                          SnackBar(
                                            content: Text(tr('נשלח שוב', 'Resent')),
                                            backgroundColor: accentGreen,
                                          ),
                                        );
                                      }
                                    } catch (_) {}
                                  },
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                    backgroundColor: colorWarning.withValues(alpha: 0.15),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusSm)),
                                  ),
                                  child: Text(
                                    tr('שלח שוב', 'Resend'),
                                    style: TextStyle(color: colorWarning, fontSize: 11, fontWeight: FontWeight.w800),
                                  ),
                                ),
                              ]),
                            ),
                          );
                        }),

                        const SizedBox(height: spaceLg),

                        // Only sports that have courts, and only when there's a choice.
                        if (showSportFilter) ...[
                          appSectionTitle(tr('בחר ספורט', 'CHOOSE YOUR SPORT')),
                          const SizedBox(height: spaceXs),
                          _SportCards(
                            sports: [for (final s in const [kSportFootball, kSportPadel, kSportTennis]) if (allSports.contains(s)) s],
                            available: allSports,
                            selected: showSportFilter ? _sportFilter : null,
                            onSelected: (s) => setState(() {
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
                          const SizedBox(height: spaceLg),
                        ],
                        KeyedSubtree(key: _courtsKey, child: appSectionTitle(_cityFilter != null
                            ? tr('מגרשים ב${cityLabel(_cityFilter!)}', 'COURTS IN ${cityLabel(_cityFilter!).toUpperCase()}')
                            : tr('מגרשים קרובים אליך', 'GROUNDS NEAR YOU'))),

                        if (showCityFilter)
                          _CityFilterChips(
                            cities: allCities,
                            selected: _cityFilter,
                            onSelected: _setCity,
                          ),

                        if (readyVenues.isEmpty)
                          Semantics(
                            identifier: 'venues_empty',
                            container: true,
                            child: appEmptyState(
                              icon: Icons.stadium_outlined,
                              title: tr('עוד אין מגרשים', 'No courts yet'),
                              subtitle: tr('מגרשים חדשים יופיעו כאן בקרוב', 'New courts will show up here soon'),
                            ),
                          ),

                        if (shownVenues.isEmpty && (showSportFilter || showCityFilter))
                          Semantics(
                            identifier: 'venue_filter_empty',
                            container: true,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: spaceLg),
                              child: Text(
                                tr('אין מקומות שמתאימים לסינון', 'No places match these filters'),
                                textAlign: TextAlign.center,
                                style: TextStyle(color: textSecondary, fontSize: 14, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),

                        const SizedBox(height: spaceXs),

                        LayoutBuilder(builder: (ctx, box) {
                          final w = (box.maxWidth - spaceSm * (crossAxisCount - 1)) / crossAxisCount;
                          return Wrap(spacing: spaceSm, runSpacing: spaceSm, children: [
                            for (final v in shownVenues)
                              SizedBox(
                                width: w,
                                child: _VenueCard(
                                  venue: v,
                                  identifier: 'venue_card_${v['id']}',
                                  onTap: () => openVenueBooking(context, v),
                                ),
                              ),
                          ]);
                        }),
                        const SizedBox(height: spaceLg),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          ],
        ),
      ),
    );
  }

  Widget _welcomeCard() {
    Widget step(int n, IconData icon, String text) => Expanded(
      child: Column(children: [
        Container(
          width: 40, height: 40,
          decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.15), shape: BoxShape.circle),
          child: Icon(icon, color: accentGreen, size: 20),
        ),
        const SizedBox(height: 6),
        Text('$n. $text',
          textAlign: TextAlign.center,
          style: TextStyle(color: textPrimary, fontSize: 12, fontWeight: FontWeight.w700, height: 1.3)),
      ]),
    );
    return Semantics(
      identifier: 'welcome_card',
      container: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(spaceMd, spaceMd, spaceMd, spaceSm),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(radiusXl),
          border: Border.all(color: accentGreen.withValues(alpha: 0.35)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr('איך זה עובד?', 'How it works'), style: TextStyle(color: textPrimary, fontSize: 15, fontWeight: FontWeight.w900)),
          const SizedBox(height: spaceSm),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            step(1, Icons.place_rounded, tr('בוחרים מקום', 'Pick a place')),
            step(2, Icons.schedule_rounded, tr('בוחרים שעה ומזמינים', 'Pick a time and book')),
            step(3, Icons.send_rounded, tr('שולחים לחברים קישור להצטרפות', 'Send friends a join link')),
          ]),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Semantics(
              identifier: 'welcome_dismiss',
              button: true,
              container: true,
              child: TextButton(
                onPressed: () {
                  setState(() => seenWelcome = true);
                  SharedPreferences.getInstance().then((p) => p.setBool('seenWelcome', true)).catchError((_) => false);
                },
                child: Text(tr('הבנתי', 'Got it'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _topIconButton({required IconData icon, required VoidCallback onTap, String? badge}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 40, height: 40,
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: borderColor),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(icon, color: textPrimary, size: 18),
            if (badge != null)
              Positioned(
                bottom: 4, right: 4,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                    color: accentGreen,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    badge,
                    style: TextStyle(color: bgColor, fontSize: 7, fontWeight: FontWeight.w900),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _menuButton(BuildContext context) {
    return Container(
      width: 40, height: 40,
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
      ),
      child: PopupMenuButton<String>(
        tooltip: tr('תפריט', 'Menu'),
        icon: Icon(Icons.menu, color: textPrimary, size: 18),
        padding: EdgeInsets.zero,
        color: cardColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusLg),
          side: BorderSide(color: borderColor),
        ),
        offset: const Offset(0, 48),
        itemBuilder: (ctx) => [
          PopupMenuItem<String>(
            value: 'contact',
            child: _menuRow(Icons.contact_support_outlined, tr('צור קשר', 'Contact'), accentAmber),
          ),
          PopupMenuItem<String>(
            value: 'theme',
            child: _menuRow(isLightMode ? Icons.dark_mode_outlined : Icons.light_mode_outlined, isLightMode ? tr('מצב כהה', 'Dark mode') : tr('מצב בהיר', 'Light mode'), textPrimary),
          ),
          PopupMenuItem<String>(
            value: 'language',
            child: _menuRow(Icons.language, isHebrew ? 'English' : 'עברית', textPrimary),
          ),
          const PopupMenuDivider(),
          if (isGuestUser)
            PopupMenuItem<String>(
              value: 'login',
              child: _menuRow(Icons.login, tr('כניסה / הרשמה', 'Sign in / Register'), accentGreen),
            )
          else
            PopupMenuItem<String>(
              value: 'logout',
              child: _menuRow(Icons.logout, tr('יציאה', 'Sign Out'), Colors.red),
            ),
        ],
        onSelected: (value) async {
          switch (value) {
            case 'contact':
              navigateTo(context, const ContactScreen());
              break;
            case 'theme':
              toggleAppTheme();
              break;
            case 'language':
              toggleAppLanguage(context);
              break;
            case 'login':
              navigateTo(context, const LoginScreen());
              break;
            case 'logout':
              final ok = await showDialog<bool>(
                context: context,
                builder: (_) => AlertDialog(
                  backgroundColor: cardColor,
                  title: Text(
                    tr('יציאה?', 'Sign Out?'),
                    style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold),
                  ),
                  content: Text(
                    tr('האם אתה בטוח שברצונך לצאת?', 'Are you sure you want to sign out?'),
                    style: TextStyle(color: textSecondary),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary)),
                    ),
                    ElevatedButton(
                      onPressed: () => Navigator.pop(context, true),
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
                      child: Text(tr('יציאה', 'Sign Out'), style: const TextStyle(fontWeight: FontWeight.w900)),
                    ),
                  ],
                ),
              );
              if (ok == true && context.mounted) await signOutUser(context);
              break;
          }
        },
      ),
    );
  }

  Widget _menuRow(IconData icon, String label, Color iconColor) {
    return Row(
      children: [
        Icon(icon, color: iconColor, size: 18),
        const SizedBox(width: spaceSm),
        Text(
          label,
          style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

// ====================================================
// VENUE CARD WIDGET
// ====================================================
/// Sport filter chips for the venue selection screen. Each chip carries a
/// Semantics identifier `sport_filter_{all|football|padel|tennis}` for E2E.
class _CityFilterChips extends StatelessWidget {
  final List<String> cities;
  final String? selected;
  final ValueChanged<String?> onSelected;
  const _CityFilterChips({required this.cities, required this.selected, required this.onSelected});

  Widget _chip(String id, String label, bool isSel, VoidCallback onTap) {
    return Semantics(
      identifier: 'city_filter_$id',
      container: true,
      button: true,
      selected: isSel,
      child: ChoiceChip(
        selected: isSel,
        onSelected: (_) => onTap(),
        avatar: Icon(Icons.location_on_outlined, size: 16, color: isSel ? bgColor : accentGreen),
        label: Text(label),
        showCheckmark: false,
        labelStyle: TextStyle(color: isSel ? bgColor : textPrimary, fontWeight: FontWeight.w700, fontSize: 13),
        selectedColor: accentGreen,
        backgroundColor: cardColor,
        side: BorderSide(color: isSel ? accentGreen : borderColor),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: spaceSm),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
        _chip('all', tr('כל הערים', 'All cities'), selected == null, () => onSelected(null)),
        for (final c in cities)
          _chip(c.toLowerCase().replaceAll(' ', '_'), cityLabel(c), selected == c, () => onSelected(c)),
        ].expand((w) => [w, const SizedBox(width: 8)]).toList()),
      ),
    );
  }
}

/// "Choose your sport": the three sports side by side, sized to the space
/// they get; a sport without courts yet is dimmed as "soon". A tap filters.
class _SportCards extends StatelessWidget {
  final List<String> sports;
  final Set<String> available;
  final String? selected;
  final ValueChanged<String> onSelected;
  const _SportCards({required this.sports, required this.available, required this.selected, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth > 700;
      return SizedBox(
        height: wide ? 150 : 112,
        child: Row(children: [
          for (var i = 0; i < sports.length; i++) ...[
            if (i > 0) const SizedBox(width: spaceSm),
            Expanded(child: _card(sports[i], wide)),
          ],
        ]),
      );
    });
  }

  Widget _card(String sp, bool wide) {
    final sel = selected == sp;
    final open = available.contains(sp);
    return Semantics(
      identifier: 'sport_card_$sp',
      button: open,
      selected: sel,
      container: true,
      child: GestureDetector(
        onTap: open ? () => onSelected(sp) : null,
        child: Opacity(
          opacity: open ? 1 : 0.45,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(wide ? 26 : 20),
              border: Border.all(color: sel ? accentGreen : Colors.transparent, width: 2),
              gradient: LinearGradient(
                begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd,
                colors: coverGradient,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(children: [
              PositionedDirectional(end: -14, bottom: -18,
                child: Icon(sportIcon(sp), size: wide ? 140 : 90, color: Colors.white.withValues(alpha: 0.08))),
              Center(child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  FittedBox(fit: BoxFit.scaleDown, child: Text(sportLabel(sp).toUpperCase(),
                    style: TextStyle(color: Colors.white, fontSize: wide ? 44 : 26, fontWeight: FontWeight.w900,
                      fontFamily: kNumberFont, fontFamilyFallback: kNumberFontFallback, fontVariations: kNumberWeight, height: 1,
                      shadows: const [Shadow(blurRadius: 10, color: Colors.black45)]))),
                  if (!open) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.4), borderRadius: BorderRadius.circular(10)),
                      child: Text(tr('בקרוב', 'Soon'), style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ]),
              )),
              if (sel)
                PositionedDirectional(top: 8, start: 10, child: Icon(Icons.check_circle, color: accentGreen, size: 20)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _VenueCard extends StatelessWidget {
  final Map<String, dynamic> venue;
  final VoidCallback onTap;
  final String? identifier;

  const _VenueCard({required this.venue, required this.onTap, this.identifier});

  @override
  Widget build(BuildContext context) {
    final id = venue['id'] as String;
    final ids = (venue['stadiumIds'] as List? ?? const []).cast<String>();
    final name = isHebrew ? (venue['name'] as String? ?? '') : (venue['nameEn'] as String? ?? venue['name'] as String? ?? '');
    final city = cityLabel(venueCityKey(venue));
    final sports = sportsOfVenue(venue);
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
    final amen = <String>{
      for (final s in allStadiums) if (ids.contains(s['id'])) ...courtAmenities(s),
    }.take(3).toList();

    final picture = ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: SizedBox(height: 165, child: Stack(fit: StackFit.expand, children: [
        if (photo != null)
          courtPhoto(photo)
        else
          Container(
            decoration: BoxDecoration(gradient: LinearGradient(
              begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd, colors: coverGradient)),
            child: Center(child: Icon(sportIcon(sport), size: 64, color: isLightMode ? Colors.white.withValues(alpha: 0.9) : accentGreen)),
          ),
        PositionedDirectional(top: 10, start: 10, child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(20)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(sportIcon(sport), size: 13, color: Colors.white),
            const SizedBox(width: 4),
            Text(sports.map(sportLabel).join(' / '), style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
          ]),
        )),
      ])),
    );

    final card = Semantics(
      identifier: 'venue_book_$id',
      button: true,
      container: true,
      child: Material(
        color: cardColor,
        borderRadius: BorderRadius.circular(28),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              picture,
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 12, 8, 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: textPrimary, fontSize: 19, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text('$city · ${ids.length} ${courtWord(sport, 'מגרשים', 'fields', plural: true)}',
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
                    if (amen.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(spacing: 10, children: [
                        for (final k in amen) Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(kAmenities[k]!.$3, size: 13, color: accentGreen),
                          const SizedBox(width: 3),
                          Text(tr(kAmenities[k]!.$1, kAmenities[k]!.$2), style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w600)),
                        ]),
                      ]),
                    ],
                  ])),
                  if (lowest != null)
                    Semantics(identifier: 'venue_price_$id', container: true, child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
                        if (rates.toSet().length > 1)
                          Text(tr('החל מ-', 'from'), style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w600)),
                        Text('₪$lowest', style: TextStyle(color: textPrimary, fontSize: 30, fontWeight: FontWeight.w700,
                          fontFamily: kNumberFont, fontFamilyFallback: kNumberFontFallback, fontVariations: kNumberWeight, height: 1)),
                        Text(tr('לשעה', 'per hour'), style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w600)),
                        if (share > 0)
                          Padding(padding: const EdgeInsets.only(top: 3), child: Text(tr('כ-₪$share לשחקן', '~₪$share a player'),
                            style: TextStyle(color: accentGreen, fontSize: 12, fontWeight: FontWeight.w800))),
                      ],
                    )),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 6, 6, 4),
                child: SizedBox(height: 46, child: ElevatedButton(
                  onPressed: onTap,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accentGreen, foregroundColor: onAccent, elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  child: Text(tr('הזמן עכשיו', 'Book now'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                )),
              ),
            ]),
          ),
        ),
      ),
    );
    return identifier == null ? card : Semantics(identifier: identifier, container: true, child: card);
  }
}
