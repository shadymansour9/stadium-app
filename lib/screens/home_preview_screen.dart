import 'package:flutter/material.dart';
import '../games/discover_preview.dart';
import '../games/discover_screen.dart' show DiscoverScreen, OpenGamesHomeCard, OpenGamesHomeRow;
import '../home/attendance.dart';
import '../home/home_widgets.dart';
import '../home/next_game.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../theme/colors.dart' show toggleAppTheme;
import '../widgets/design/design.dart';

// ==================== HOME PREVIEW (debug builds only) ====================
// The real Home widgets filled with sample data, for the states a test
// account can't easily reach: #/design-preview/home (not answered),
// home-yes, home-no, home-nogame, home-guest, home-open and home-nogame-open (games
// looking for players; the others show the small row for none). Nothing here reads or writes
// Firestore; the RSVP buttons only change this page.

class HomePreviewScreen extends StatefulWidget {
  final String variant;
  const HomePreviewScreen({super.key, this.variant = 'home'});

  @override
  State<HomePreviewScreen> createState() => _HomePreviewScreenState();
}

class _HomePreviewScreenState extends State<HomePreviewScreen> {
  late String? _mine = switch (widget.variant) {
    'home-yes' => kAttendYes,
    'home-no' => kAttendNo,
    _ => null,
  };
  String _sport = 'football';
  int _tab = 0;

  static const _coming = ['מוחמד', 'עומר', 'רמי', 'דניאל', 'איתי', 'יוסי', 'אלון', 'תומר', 'כרים', 'ליאור', 'סאמר', 'נועם'];

  @override
  Widget build(BuildContext context) {
    final guest = widget.variant == 'home-guest';
    final noGame = widget.variant.startsWith('home-nogame');
    final open = widget.variant.endsWith('-open');
    final discover = PreviewDiscover();
    final city = tr('נצרת', 'Nazareth');
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day + 2, 20);
    final game = NextGame('preview', {'stadiumName': tr('ארנה צפון', 'Arena North')}, start);

    return Scaffold(
      bottomNavigationBar: AppBottomNav(current: _tab, onSelect: (i) => setState(() => _tab = i), items: [
        AppNavItem(0, 'preview_tab_home', Icons.home_outlined, tr('בית', 'Home')),
        AppNavItem(1, 'preview_tab_bookings', Icons.calendar_month_outlined, tr('ההזמנות שלי', 'My bookings')),
        AppNavItem(3, 'preview_tab_join', Icons.group_add_outlined, tr('הצטרף', 'Join')),
        AppNavItem(4, 'preview_tab_profile', Icons.person_outline_rounded, tr('פרופיל', 'Profile')),
      ]),
      body: HomeLayout(
        header: HomeHeader(actions: [
          // Preview only: the bell switches the language, the menu the theme.
          HeaderButton(icon: Icons.notifications_none_rounded, tooltip: tr('שפה', 'Language'), dot: true,
            semanticsId: 'preview_lang', onTap: () => toggleAppLanguage(context)),
          HeaderButton(icon: Icons.menu_rounded, tooltip: tr('ערכת צבעים', 'Theme'), semanticsId: 'preview_theme',
            onTap: () => setState(toggleAppTheme)),
        ]),
        greeting: homeGreeting(19, guest ? '' : tr('יוסי', 'Yossi')),
        line: guest ? tr('מצא מגרש והזמן בכמה שניות', 'Find a court and book in seconds')
            : noGame ? tr('בוא נמצא לך מגרש', "Let's find you a court")
            : tr('יש לך משחק השבוע', 'You have a game this week'),
        cards: [
          if (guest) GuestCard(onSignIn: () {})
          else if (noGame) NoGameCard(onFind: () {}, onFindGame: () => navigateTo(context, DiscoverScreen(backend: discover, city: city)))
          else NextGameView(
            game: game,
            attendance: GameAttendance(coming: _coming, max: 14, mine: _mine),
            now: now,
            onAnswer: (v) async {
              await Future<void>.delayed(const Duration(milliseconds: 400));
              setState(() => _mine = v);
              return true;
            },
            onOpenRoom: () {},
          ),
          if (open) OpenGamesHomeCard(count: 3, city: city, backend: discover),
        ],
        belowCards: open ? null : OpenGamesHomeRow(city: city, backend: PreviewDiscover(empty: true)),
        filters: Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
          for (final (id, he, en) in const [('football', 'כדורגל', 'Football'), ('padel', 'פאדל', 'Padel'), ('tennis', 'טניס', 'Tennis')])
            AppChip(label: tr(he, en), selected: _sport == id, onTap: () => setState(() => _sport = _sport == id ? '' : id)),
          AppChip(label: tr('חיפה', 'Haifa'), icon: Icons.location_on_outlined, onTap: () {}),
          AppChip(label: tr('נצרת', 'Nazareth'), icon: Icons.location_on_outlined, onTap: () {}),
        ]),
        venuesTitle: tr('מגרשים קרובים', 'Courts near you'),
        onSeeAll: () {},
        venues: [
          VenueTile(id: 'p1', name: tr('ארנה צפון', 'Arena North'), place: tr('חיפה · 2 מגרשים', 'Haifa · 2 fields'),
            price: 350, share: 24, onTap: () {}),
          VenueTile(id: 'p2', name: tr('מגרש הכרמל', 'Carmel Field'), place: tr('חיפה · מגרש אחד', 'Haifa · 1 field'),
            price: 300, share: 20, onTap: () {}),
          VenueTile(id: 'p3', name: tr('פאדל טאון', 'Padel Town'), place: tr('נצרת · 3 מגרשי פאדל', 'Nazareth · 3 courts'),
            price: 160, priceFrom: true, share: 60, onTap: () {}),
        ],
      ),
    );
  }
}
