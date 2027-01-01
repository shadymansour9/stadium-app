import 'package:flutter/material.dart';
import '../services/lang.dart';
import '../widgets/app_logo.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/booking_widgets.dart' show notBookedBadge;
import '../widgets/design/design.dart';
import 'attendance.dart';
import 'hero_video_band.dart';
import 'next_game.dart';

// ==================== HOME PIECES ====================
// DESIGN.md 8 (Home). Data in, widgets out: the real Home
// (screens/venue_selection_screen.dart) and the design preview fixtures
// build the same widgets.

/// Round 44px header button over the hero (bell, menu), with an optional
/// accent dot (unread notifications).
class HeaderCircle extends StatelessWidget {
  final IconData icon;
  final bool dot;
  const HeaderCircle({super.key, required this.icon, this.dot = false});

  @override
  Widget build(BuildContext context) {
    const c = kHeroColors; // on the hero: always the dark palette
    return SizedBox(width: AppSize.touch, height: AppSize.touch, child: Center(child: Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: c.border), color: c.bg.withValues(alpha: 0.35)),
      child: Stack(alignment: Alignment.center, children: [
        Icon(icon, size: AppSize.icon, color: c.textPrimary),
        if (dot)
          PositionedDirectional(top: 9, end: 10, child: Container(width: 8, height: 8,
            decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle, border: Border.all(color: c.bg, width: 1.5)))),
      ]),
    )));
  }
}

/// A tappable [HeaderCircle].
class HeaderButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool dot;
  final String? semanticsId;
  const HeaderButton({super.key, required this.icon, required this.tooltip, required this.onTap, this.dot = false, this.semanticsId});

  @override
  Widget build(BuildContext context) => Semantics(
    identifier: semanticsId,
    container: semanticsId != null,
    button: true,
    label: tooltip,
    child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: HeaderCircle(icon: icon, dot: dot)),
  );
}

/// Logo + wordmark at the start, [actions] at the end (main tab: no back).
class HomeHeader extends StatelessWidget {
  final List<Widget> actions;
  const HomeHeader({super.key, this.actions = const []});

  @override
  Widget build(BuildContext context) => Row(children: [
    // Expanded (not Flexible + Spacer, which split the free space): the
    // actions sit at the very end on wide screens too.
    Expanded(child: Align(alignment: AlignmentDirectional.centerStart,
      // A soft shade behind the logo and the name: floodlights pass
      // behind them in the video.
      child: HeroScrim(spread: const EdgeInsets.symmetric(horizontal: 48, vertical: 24), child: Row(mainAxisSize: MainAxisSize.min, children: [
        const AppLogo(size: 40, radius: AppRadius.sm),
        const SizedBox(width: AppSpace.s12),
        // 'home_screen': always on screen once Home is reached (E2E).
        Flexible(child: Semantics(
          identifier: 'home_screen', container: true, child: Text('STADIUM',
            maxLines: 1, overflow: TextOverflow.fade, softWrap: false, textDirection: TextDirection.ltr,
            style: context.text.h2.copyWith(color: kHeroColors.textPrimary, fontWeight: FontWeight.w700, letterSpacing: 2.4)))),
      ])))),
    const SizedBox(width: AppSpace.s8),
    for (var i = 0; i < actions.length; i++) ...[
      if (i > 0) const SizedBox(width: AppSpace.s4),
      actions[i],
    ],
  ]);
}

/// The next-game card: when, where, who's coming, and the RSVP.
class NextGameView extends StatefulWidget {
  final NextGame game;
  final GameAttendance attendance;
  final DateTime now;
  /// Saves the answer; false when it failed (the buttons stay).
  final Future<bool> Function(String value) onAnswer;
  final VoidCallback onOpenRoom;
  const NextGameView({super.key, required this.game, required this.attendance, required this.now,
    required this.onAnswer, required this.onOpenRoom});

  @override
  State<NextGameView> createState() => _NextGameViewState();
}

class _NextGameViewState extends State<NextGameView> {
  bool _changing = false;
  String? _saving;

  Future<void> _answer(String value) async {
    setState(() => _saving = value);
    try {
      final saved = await widget.onAnswer(value);
      if (saved && mounted) setState(() => _changing = false);
    } finally {
      if (mounted) setState(() => _saving = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final g = widget.game;
    final a = widget.attendance;
    final mine = a.mine;
    // "Maybe" isn't an answer the group can count on: Home keeps asking.
    final ask = mine == null || mine == kAttendMaybe || _changing;
    final badge = switch (mine) {
      kAttendYes => StatusBadge(label: tr('אישרת הגעה', "You're in"), icon: Icons.check_rounded),
      kAttendMaybe => StatusBadge(label: tr('ענית אולי', 'You said maybe'), tone: StatusTone.warning),
      kAttendNo => StatusBadge(label: tr('לא מגיע', 'Not coming'), tone: StatusTone.danger),
      _ => StatusBadge(label: tr('ממתין לאישור שלך', 'Waiting for you'), tone: StatusTone.warning),
    };
    final venue = (g.booking['stadiumName'] as String?) ?? '';
    final notBooked = notBookedBadge(g.booking);

    return StadiumCard(
      semanticsId: 'next_game_card',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('${tr('המשחק הבא', 'Next game')} · ${whenLabel(daysUntil(g.start, widget.now))}',
            style: t.label, maxLines: 1, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: AppSpace.s8),
          badge,
        ]),
        const SizedBox(height: AppSpace.s12),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(hhmm(g.start), style: t.display, textDirection: TextDirection.ltr),
            const SizedBox(height: AppSpace.s4),
            Text([gameDayLabel(g.start), if (venue.isNotEmpty) venue].join(' · '),
              style: t.label, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (notBooked != null) ...[const SizedBox(height: AppSpace.s8), notBooked],
          ])),
          const SizedBox(width: AppSpace.s12),
          Semantics(identifier: 'next_game_count', container: true, child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text.rich(TextSpan(children: [
              TextSpan(text: '${a.coming.length}', style: t.h1.tabular),
              TextSpan(text: '/${a.max}', style: t.h2.tabular.copyWith(color: c.textSecondary)),
            ]), textDirection: TextDirection.ltr),
            Text(tr('מגיעים', 'coming'), style: t.caption),
          ])),
        ]),
        const SizedBox(height: AppSpace.s16),
        Row(children: [
          if (a.coming.isNotEmpty) ...[
            AvatarStack(names: a.coming),
            const SizedBox(width: AppSpace.s8),
          ],
          Expanded(child: Text(missingLabel(a.missing), style: t.label, maxLines: 1, overflow: TextOverflow.ellipsis)),
        ]),
        const SizedBox(height: AppSpace.s16),
        if (ask) ...[
          Text(tr('אתה מגיע למשחק?', 'Are you coming?'), style: t.bodyStrong),
          const SizedBox(height: AppSpace.s12),
          ButtonWidth(maxWidth: ButtonWidth.pair, child: Row(children: [
            Expanded(child: PrimaryButton(label: tr('מגיע', "I'm in"), semanticsId: 'home_rsvp_yes',
              loading: _saving == kAttendYes, onPressed: _saving != null ? null : () => _answer(kAttendYes))),
            const SizedBox(width: AppSpace.s12),
            Expanded(child: SecondaryButton(label: tr('לא מגיע', "Can't make it"), semanticsId: 'home_rsvp_no',
              onPressed: _saving != null ? null : () => _answer(kAttendNo))),
          ])),
        ] else
          ButtonWidth(maxWidth: ButtonWidth.pair, child: Row(children: [
            Expanded(child: PrimaryButton(label: tr('לחדר המשחק', 'Match room'), semanticsId: 'home_match_room',
              onPressed: widget.onOpenRoom)),
            const SizedBox(width: AppSpace.s12),
            Expanded(child: SecondaryButton(label: tr('שינוי', 'Change'), semanticsId: 'home_rsvp_change',
              onPressed: () => setState(() => _changing = true))),
          ])),
      ]),
    );
  }
}

/// Signed in, no game in the coming week: book a court (or organize a game,
/// when no place takes bookings here), or join a game that's missing players.
class NoGameCard extends StatelessWidget {
  final VoidCallback onFind;
  /// Opens the games looking for players.
  final VoidCallback onFindGame;
  /// Instead of "find a court": no place here can be booked in the app.
  final VoidCallback? onOrganize;
  const NoGameCard({super.key, required this.onFind, required this.onFindGame, this.onOrganize});

  @override
  Widget build(BuildContext context) => StadiumCard(
      semanticsId: 'no_game_card',
      // Next to a taller card (wide screens), the buttons stay at the bottom.
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text(tr('אין לך משחק בשבוע הקרוב', 'No game this week'), style: context.text.h2),
          const SizedBox(height: AppSpace.s4),
          Text(onOrganize == null ? tr('הזמן מגרש ושלח לחברים קישור להצטרפות.', 'Book a court and send your friends a join link.')
              : tr('ארגן משחק ושלח לחברים קישור להצטרפות.', 'Organize a game and send your friends a join link.'),
            style: context.text.body.copyWith(color: context.colors.textSecondary)),
          const SizedBox(height: AppSpace.s16),
        ]),
        // Side by side; one under the other on a narrow phone or with large
        // text, rather than cut the words.
        ButtonWidth(maxWidth: ButtonWidth.pair, child: ButtonPair(
          first: onOrganize == null
              ? PrimaryButton(label: tr('מצא מגרש', 'Find a court'), semanticsId: 'home_find_court', onPressed: onFind)
              : PrimaryButton(label: tr('ארגן משחק', 'Organize a game'), semanticsId: 'home_organize', onPressed: onOrganize),
          second: SecondaryButton(label: tr('מצא משחק פתוח', 'Find a game'), semanticsId: 'home_find_game', onPressed: onFindGame),
        )),
      ]),
    );
}

/// The games didn't load (no connection): Home doesn't know, so it doesn't
/// say "no game".
class GamesFailedCard extends StatelessWidget {
  final VoidCallback onRetry;
  const GamesFailedCard({super.key, required this.onRetry});

  @override
  Widget build(BuildContext context) => StadiumCard(
    semanticsId: 'games_failed_card',
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(tr('לא הצלחנו לטעון את המשחקים שלך', "Couldn't load your games"), style: context.text.h2),
      const SizedBox(height: AppSpace.s4),
      Text(tr('בדוק את החיבור לאינטרנט ונסה שוב.', 'Check your internet connection and try again.'),
        style: context.text.body.copyWith(color: context.colors.textSecondary)),
      const SizedBox(height: AppSpace.s16),
      ButtonWidth(child: SecondaryButton(label: tr('נסה שוב', 'Try again'), semanticsId: 'home_games_retry', onPressed: onRetry)),
    ]),
  );
}

/// Guests have no games and no RSVP: what they're missing and a way in.
class GuestCard extends StatelessWidget {
  final VoidCallback onSignIn;
  const GuestCard({super.key, required this.onSignIn});

  @override
  Widget build(BuildContext context) => StadiumCard(
    semanticsId: 'guest_banner',
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Icon(Icons.visibility_outlined, size: AppSize.icon, color: context.colors.textSecondary),
        const SizedBox(width: AppSpace.s8),
        Expanded(child: Text(tr('אתה גולש כאורח', "You're browsing as a guest"), style: context.text.h2)),
      ]),
      const SizedBox(height: AppSpace.s8),
      Text(tr('כדי לארגן משחק ולאשר הגעה למשחקים צריך להתחבר.', 'Sign in to organize games and answer game invites.'),
        style: context.text.body.copyWith(color: context.colors.textSecondary)),
      const SizedBox(height: AppSpace.s16),
      ButtonWidth(child: PrimaryButton(label: tr('כניסה / הרשמה', 'Sign in / Register'), semanticsId: 'guest_sign_in', onPressed: onSignIn)),
    ]),
  );
}

/// A place in "courts near you": thumbnail at the start, name and place,
/// the price at the end (or the tag, for a place that isn't connected).
class VenueTile extends StatelessWidget {
  final String id;
  final String name;
  /// "נצרת · 2 מגרשים".
  final String place;
  /// Lowest price per hour, null when unknown.
  final int? price;
  /// Courts with different prices: "from".
  final bool priceFrom;
  /// One player's share of a usual booking (0: unknown).
  final int share;
  /// "לא מחובר", instead of a price.
  final String? tag;
  /// The cover: a court photo, else the drawn pitch.
  final Widget? photo;
  final VoidCallback onTap;
  const VenueTile({super.key, required this.id, required this.name, required this.place, required this.price,
    this.priceFrom = false, this.share = 0, this.tag, this.photo, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return StadiumCard(
      semanticsId: 'venue_card_$id',
      onTap: onTap,
      child: Semantics(identifier: 'venue_book_$id', button: true, container: true, child: SizedBox(
        height: 80,
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: SizedBox(width: 80, child: photo ?? const MiniPitch(boxes: false)),
          ),
          const SizedBox(width: AppSpace.s12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: t.h2, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(place, style: t.label, maxLines: 1, overflow: TextOverflow.ellipsis),
            const Spacer(),
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              if (tag != null)
                Semantics(identifier: 'venue_tag_$id', container: true, child: StatusBadge(label: tag!, tone: StatusTone.neutral))
              else Expanded(child: share > 0
                  ? Text(tr('כ-₪$share לשחקן', '~₪$share a player'), style: t.label.copyWith(color: c.accentText),
                      maxLines: 1, overflow: TextOverflow.ellipsis)
                  : const SizedBox.shrink()),
              if (price != null)
                Semantics(identifier: 'venue_price_$id', container: true, child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                    if (priceFrom) Text(tr('החל מ-', 'from '), style: t.caption),
                    Text('₪$price', style: t.h2.tabular),
                    const SizedBox(width: AppSpace.s4),
                    Text(tr('לשעה', '/ hour'), style: t.caption),
                  ])),
            ]),
          ])),
        ]),
      )),
    );
  }
}

/// Home's page: the hero band (header + greeting) and the content on
/// solid bg below it.
class HomeLayout extends StatelessWidget {
  final ScrollController? scroll;
  final Widget header;
  final String greeting;
  final String line;
  /// Next game / guest / verify / welcome cards, under the band.
  final List<Widget> cards;
  /// One small row under the cards, the full width of the column: in the
  /// two-column grid it would leave an empty half beside it.
  final Widget? belowCards;
  /// Sport and city chips (one Wrap).
  final Widget? filters;
  final String venuesTitle;
  /// Clears the filters ("הכל"); null hides the action.
  final VoidCallback? onSeeAll;
  /// On the venues title, so "find a court" can scroll to it.
  final Key? venuesKey;
  final List<Widget> venues;
  /// Instead of / under the list (no courts, nothing matches).
  final Widget? venuesEmpty;
  const HomeLayout({super.key, this.scroll, required this.header, required this.greeting, required this.line,
    this.cards = const [], this.belowCards, this.filters, required this.venuesTitle, this.onSeeAll, this.venuesKey,
    this.venues = const [], this.venuesEmpty});

  static const double maxWidth = AppSize.wide;

  Widget _limit(Widget child) => PageColumn(maxWidth: maxWidth,
    child: Padding(padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.screen), child: child));

  @override
  Widget build(BuildContext context) {
    final t = context.text;
    return LayoutBuilder(builder: (context, box) {
      final width = AppSize.columnFor(box.maxWidth, maxWidth) - AppSpace.screen * 2;
      // A tile is never narrower than on a phone.
      final cols = width < 660 ? 1 : width < 1000 ? 2 : 3;
      final tileW = (width - AppSpace.item * (cols - 1)) / cols;
      return ListView(controller: scroll, padding: EdgeInsets.zero, children: [
        // The hero's text sits in the same centred column as the content
        // below it, in white on the (always dark) video.
        HeroVideoBand(scroll: scroll, height: heroHeightFor(box.maxWidth, MediaQuery.sizeOf(context).height),
          child: SafeArea(bottom: false, child: _limit(Padding(
          padding: const EdgeInsetsDirectional.only(top: AppSpace.s12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            header,
            const SizedBox(height: AppSpace.s32),
            // The only shade on the video: a soft oval behind these two lines.
            HeroScrim(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(greeting, style: t.h1.copyWith(color: kHeroColors.textPrimary), maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: AppSpace.s4),
              // One short line, clear of the ball in the middle of the video.
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: width * 0.55 < 180 ? 180 : width * 0.55),
                child: Text(line, style: t.body.copyWith(color: kHeroSubtitle), maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ])),
          ]),
        )))),
        // Light mode: the dark band ends above the first card.
        if (context.isLight) const SizedBox(height: AppSpace.s16),
        _limit(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AdaptiveGrid(maxColumns: 2, equalHeights: true, children: cards),
          if (belowCards != null) ...[
            if (cards.isNotEmpty) const SizedBox(height: AppSpace.item),
            belowCards!,
          ],
          const SizedBox(height: AppSpace.section),
          if (filters != null) ...[
            filters!,
            const SizedBox(height: AppSpace.s24),
          ],
          KeyedSubtree(key: venuesKey, child: SectionHeader(title: venuesTitle,
            actionLabel: onSeeAll == null ? null : tr('הכל', 'All'), onAction: onSeeAll)),
          const SizedBox(height: AppSpace.s12),
          Wrap(spacing: AppSpace.item, runSpacing: AppSpace.item, children: [
            for (final v in venues) SizedBox(width: tileW, child: v),
          ]),
          if (venuesEmpty != null) venuesEmpty!,
          const SizedBox(height: AppSpace.section),
        ])),
      ]);
    });
  }
}
