import 'package:flutter/material.dart';
import '../services/lang.dart';
import '../theme/colors.dart' show toggleAppTheme;
import '../widgets/design/design.dart';
import 'booking_preview_screen.dart';
import '../games/discover_preview.dart';
import '../games/safety_preview.dart' show safetyPreviewFor;
import 'join_by_code_screen.dart';
import '../dev/app_screens.dart';
import 'home_preview_screen.dart';
import 'invite_preview.dart';
import 'join_invite_screen.dart';
import 'match_preview_screen.dart';

// ==================== DESIGN PREVIEW (debug builds only) ====================
// Every Night Match token and component in every state, in the current
// theme and language: open the debug web build at #/design-preview.
// Sample data only; nothing here reads or writes Firestore.

/// The preview page for a route name: /design-preview, or a screen
/// fixture (/design-preview/home, home-yes, home-no, home-nogame,
/// home-guest, home-open, home-nogame-open, booking, match and its variants, invite, invite-old, invite-full,
/// discover, discover-empty, join, reports, blocked; add /en for English).
Widget designPreviewFor(String name) {
  final page = Uri.parse(name).pathSegments;
  if (page.length > 2 && page[1] == 'app') return AppScreenPreview(name: page[2]);
  if (page.length > 1 && page[1].startsWith('home')) return HomePreviewScreen(variant: page[1]);
  if (page.length > 1 && page[1] == 'booking') return const BookingPreviewScreen();
  if (page.length > 1 && page[1].startsWith('match')) return MatchPreviewScreen(variant: page[1]);
  if (page.length > 1 && page[1] == 'invite') {
    return const JoinInviteScreen(bookingId: 'preview', token: 'preview-token-0123456789', backend: PreviewInvite());
  }
  if (page.length > 1 && page[1] == 'invite-full') {
    return const JoinInviteScreen(bookingId: 'preview', token: 'preview-token-0123456789', backend: PreviewInvite(full: true));
  }
  // A link from before links had a secret: the code field instead.
  if (page.length > 1 && page[1] == 'invite-old') return const JoinInviteScreen(bookingId: 'preview', backend: PreviewInvite());
  if (page.length > 1 && page[1].startsWith('discover')) return discoverPreviewFor(page[1]);
  if (page.length > 1 && page[1] == 'join') return JoinByCodeScreen(discover: PreviewDiscover());
  if (page.length > 1 && (page[1] == 'reports' || page[1] == 'blocked')) return safetyPreviewFor(page[1]);
  return const DesignPreviewScreen();
}

class DesignPreviewScreen extends StatefulWidget {
  const DesignPreviewScreen({super.key});
  @override
  State<DesignPreviewScreen> createState() => _DesignPreviewScreenState();
}

class _DesignPreviewScreenState extends State<DesignPreviewScreen> {
  int _slot = 6;
  String _chip = 'football';
  int _tab = 0;
  bool _loading = false;

  Widget _section(String title, List<Widget> children) => Padding(
    padding: const EdgeInsetsDirectional.only(top: AppSpace.section),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader(title: title),
      const SizedBox(height: AppSpace.s12),
      ...children,
    ]),
  );

  Widget _swatch(String name, Color color) {
    final c = context.colors;
    final hex = '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
    final alpha = (color.a * 100).round();
    return SizedBox(width: 104, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(height: 44, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: c.border))),
      const SizedBox(height: AppSpace.s4),
      Text(name, style: context.text.caption.copyWith(color: c.textPrimary)),
      Text(alpha < 100 ? '$hex @$alpha%' : hex, textDirection: TextDirection.ltr, style: context.text.caption),
    ]));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    const times = ['11:00', '12:30', '14:00', '15:30', '17:00', '18:30', '20:00', '21:30', '23:00'];
    SlotState stateOf(int i) => i == _slot ? SlotState.selected
        : const {0, 2, 4}.contains(i) ? SlotState.booked
        : i == 7 ? SlotState.mine : SlotState.free;

    return Scaffold(
      appBar: AppTopBar(
        title: tr('תצוגת עיצוב', 'Design preview'),
        showBack: false,
        actions: [
          CircleIconButton(icon: context.isLight ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
            tooltip: tr('ערכת צבעים', 'Theme'), semanticsId: 'preview_theme', onPressed: () => setState(toggleAppTheme)),
          const SizedBox(width: AppSpace.s8),
          CircleIconButton(icon: Icons.translate_rounded, tooltip: tr('שפה', 'Language'), semanticsId: 'preview_lang',
            onPressed: () => toggleAppLanguage(context)),
        ],
      ),
      bottomNavigationBar: AppBottomNav(current: _tab, onSelect: (i) => setState(() => _tab = i), items: [
        AppNavItem(0, 'preview_tab_home', Icons.home_outlined, tr('בית', 'Home')),
        AppNavItem(1, 'preview_tab_courts', Icons.search_rounded, tr('מגרשים', 'Courts')),
        AppNavItem(2, 'preview_tab_bookings', Icons.calendar_today_outlined, tr('ההזמנות שלי', 'My bookings')),
        AppNavItem(3, 'preview_tab_profile', Icons.person_outline_rounded, tr('פרופיל', 'Profile')),
      ]),
      body: ListView(
        padding: const EdgeInsetsDirectional.fromSTEB(AppSpace.screen, 0, AppSpace.screen, AppSpace.s48),
        children: [
          _section(tr('צבעים', 'Colours'), [
            Wrap(spacing: AppSpace.s12, runSpacing: AppSpace.s12, children: [
              _swatch('bg', c.bg), _swatch('surface', c.surface), _swatch('surfaceRaised', c.surfaceRaised),
              _swatch('border', c.border), _swatch('textPrimary', c.textPrimary), _swatch('textSecondary', c.textSecondary),
              _swatch('textDisabled', c.textDisabled), _swatch('accent', c.accent), _swatch('accentText', c.accentText),
              _swatch('onAccent', c.onAccent), _swatch('accentSoft', c.accentSoft), _swatch('warning', c.warning),
              _swatch('danger', c.danger), _swatch('info', c.info), _swatch('team A', TeamColors.a),
              _swatch('team B', TeamColors.b), _swatch('team C', TeamColors.c), _swatch('pitch', TeamColors.pitch),
            ]),
          ]),
          _section(tr('טיפוגרפיה', 'Type'), [
            Text('20:00', style: t.display),
            Text(tr('ארנה צפון', 'North Arena'), style: t.h1),
            Text(tr('שעות פנויות', 'Free times'), style: t.h2),
            Text(tr('משחק של 90 דקות על דשא סינתטי, 7 נגד 7.', 'A 90-minute game on artificial grass, 7 a side.'), style: t.body),
            Text(tr('יום ה׳ · 18.12 · ארנה צפון', 'Thu · 18.12 · North Arena'), style: t.bodyStrong),
            Text(tr('חיפה · 2.4 ק״מ', 'Haifa · 2.4 km'), style: t.label),
            Text(tr('מגיעים', 'COMING'), style: t.caption),
          ]),
          _section(tr('כפתורים', 'Buttons'), [
            PrimaryButton(label: tr('המשך להזמנה', 'Continue to booking'), loading: _loading, onPressed: () {
              setState(() => _loading = true);
              Future.delayed(const Duration(seconds: 2), () { if (mounted) setState(() => _loading = false); });
            }),
            const SizedBox(height: AppSpace.s12),
            PrimaryButton(label: tr('הזמן חברים', 'Invite friends'), icon: Icons.person_add_alt_outlined, onPressed: () {}),
            const SizedBox(height: AppSpace.s12),
            PrimaryButton(label: tr('לא זמין', 'Unavailable'), onPressed: null),
            const SizedBox(height: AppSpace.s12),
            Row(children: [
              Expanded(child: PrimaryButton(label: tr('מגיע', 'Coming'), onPressed: () {})),
              const SizedBox(width: AppSpace.s12),
              Expanded(child: SecondaryButton(label: tr('לא מגיע', 'Not coming'), onPressed: () {})),
            ]),
            const SizedBox(height: AppSpace.s12),
            DangerButton(label: tr('ביטול הזמנה', 'Cancel booking'), onPressed: () {}),
            const SizedBox(height: AppSpace.s12),
            Row(children: [
              Expanded(child: BrandButton(brand: Brand.waze, label: 'Waze', onPressed: () {})),
              const SizedBox(width: AppSpace.s12),
              Expanded(child: BrandButton(brand: Brand.whatsapp, label: 'WhatsApp', onPressed: () {})),
            ]),
            const SizedBox(height: AppSpace.s12),
            PayboxButton(label: tr('שלם ₪350 ב-PayBox', 'Pay ₪350 with PayBox'), onPressed: () {}),
            const SizedBox(height: AppSpace.s8),
            Row(children: [
              GhostButton(label: tr('הכל', 'See all'), onPressed: () {}),
              const Spacer(),
              CircleIconButton(icon: Icons.ios_share_rounded, tooltip: tr('שיתוף', 'Share'), onPressed: () {}),
              const SizedBox(width: AppSpace.s8),
              CircleIconButton(icon: Icons.favorite_border_rounded, tooltip: tr('שמירה', 'Save'), onPressed: () {}),
            ]),
          ]),
          _section(tr('כרטיס', 'Card'), [
            StadiumCard(onTap: () {}, child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('ארנה צפון', 'North Arena'), style: t.h2),
                Text(tr('חיפה · 2.4 ק״מ', 'Haifa · 2.4 km'), style: t.label),
                const SizedBox(height: AppSpace.s12),
                Text('₪350', style: t.h2.tabular),
              ])),
              StatusBadge(label: tr('6 שעות פנויות היום', '6 free today')),
            ])),
            const SizedBox(height: AppSpace.s12),
            StadiumCard(selected: true, child: Text(tr('כרטיס נבחר', 'Selected card'), style: t.bodyStrong)),
          ]),
          _section(tr('שעות', 'Slots'), [
            GridView(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: AppSpace.s12,
                crossAxisSpacing: AppSpace.s12,
                mainAxisExtent: AppSize.slot,
              ),
              children: [
                for (var i = 0; i < times.length; i++)
                  SlotPill(time: times[i], state: stateOf(i),
                    onTap: stateOf(i) == SlotState.booked ? null : () => setState(() => _slot = i)),
              ],
            ),
          ]),
          _section(tr('צ׳יפים ותגיות', 'Chips & badges'), [
            Wrap(spacing: AppSpace.s8, children: [
              for (final (s, label) in [('football', tr('כדורגל', 'Football')), ('padel', tr('פאדל', 'Padel')),
                  ('tennis', tr('טניס', 'Tennis')), ('basketball', tr('כדורסל', 'Basketball'))])
                AppChip(label: label, selected: _chip == s, semanticsId: 'preview_chip_$s', onTap: () => setState(() => _chip = s)),
            ]),
            const SizedBox(height: AppSpace.s12),
            Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
              StatusBadge(label: tr('אישרת הגעה', 'You\'re in'), icon: Icons.check_rounded),
              StatusBadge(label: tr('ממתין לאישור שלך', 'Waiting for you'), tone: StatusTone.warning),
              StatusBadge(label: tr('לא מגיע', 'Not coming'), tone: StatusTone.danger),
              StatusBadge(label: tr('מידע', 'Info'), tone: StatusTone.info),
              StatusBadge(label: tr('הסתיים', 'Done'), tone: StatusTone.neutral),
            ]),
          ]),
          _section(tr('שדות', 'Fields'), [
            AppTextField(label: tr('שם מלא', 'Full name'), hint: tr('לדוגמה: יוסי כהן', 'e.g. Dana Levi')),
            const SizedBox(height: AppSpace.s16),
            AppTextField(label: tr('טלפון', 'Phone'), hint: '050-0000000', keyboardType: TextInputType.phone,
              errorText: tr('מספר לא תקין', 'Not a valid number')),
          ]),
          _section(tr('אווטרים', 'Avatars'), [
            Wrap(spacing: AppSpace.s12, runSpacing: AppSpace.s12, crossAxisAlignment: WrapCrossAlignment.center, children: [
              AppAvatar(name: tr('מוחמד', 'Mo')),
              AppAvatar(name: tr('יוסי', 'Yossi'), color: TeamColors.a),
              AppAvatar(name: tr('אלון', 'Alon'), color: TeamColors.b),
              AppAvatar(name: tr('גיא', 'Guy'), color: TeamColors.c),
              AppAvatar(name: tr('מוחמד', 'Mo'), color: TeamColors.a, ring: true),
              AvatarStack(names: [tr('מוחמד', 'Mo'), tr('עומר', 'Omer'), tr('רמי', 'Rami'), 'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I']),
            ]),
          ]),
          _section(tr('גיליון ודיאלוג', 'Sheet & dialog'), [
            Row(children: [
              Expanded(child: SecondaryButton(label: tr('גיליון', 'Sheet'), semanticsId: 'preview_sheet', onPressed: () => showAppSheet<void>(context,
                title: tr('להעביר את רמי ל...', 'Move Rami to...'),
                builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
                  for (final (name, color) in [(tr("קבוצה א'", 'Team A'), TeamColors.a), (tr("קבוצה ב'", 'Team B'), TeamColors.b)])
                    ListTile(contentPadding: EdgeInsetsDirectional.zero,
                      leading: Container(width: 12, height: 12, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                      title: Text(name), onTap: () => Navigator.pop(ctx)),
                ])))),
              const SizedBox(width: AppSpace.s12),
              Expanded(child: SecondaryButton(label: tr('דיאלוג', 'Dialog'), semanticsId: 'preview_dialog', onPressed: () => showDialog<void>(context: context,
                builder: (ctx) => AlertDialog(
                  title: Text(tr('לבטל את ההזמנה?', 'Cancel the booking?')),
                  content: Text(tr('השעה תתפנה לאחרים.', 'The time opens up for others.')),
                  actions: [
                    GhostButton(label: tr('לא', 'No'), onPressed: () => Navigator.pop(ctx)),
                    GhostButton(label: tr('כן, לבטל', 'Yes, cancel'), onPressed: () => Navigator.pop(ctx)),
                  ],
                )))),
            ]),
            const SizedBox(height: AppSpace.s12),
            SecondaryButton(label: tr('הודעה', 'Snack bar'), semanticsId: 'preview_snack', onPressed: () => ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(tr('ההזמנה נשמרה', 'Booking saved'))))),
          ]),
          _section(tr('טעינה וריק', 'Loading & empty'), [
            const Row(children: [
              Skeleton(width: 56, height: 56, radius: AppRadius.md),
              SizedBox(width: AppSpace.s12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Skeleton(width: 160, height: 16),
                SizedBox(height: AppSpace.s8),
                Skeleton(width: 100, height: 12),
              ])),
            ]),
            const SizedBox(height: AppSpace.s12),
            const Skeleton.card(),
            EmptyState(icon: Icons.event_busy_outlined, title: tr('אין הזמנות עדיין', 'No bookings yet'),
              subtitle: tr('כשתזמין מגרש הוא יופיע כאן', 'Courts you book show up here'),
              actionLabel: tr('מצא מגרש', 'Find a court'), onAction: () {}),
          ]),
        ],
      ),
    );
  }
}
