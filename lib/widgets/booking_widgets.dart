import 'package:flutter/material.dart';
import '../services/catalog.dart' show bookingNotWithCourt, isOwnGame, notBookedLabel;
import '../services/lang.dart';
import 'design/design.dart';

// ==================== BOOKING PIECES ====================
// DESIGN.md 8 (Venue / booking). Data in, widgets out: the booking screen
// (screens/booking_screen.dart) and the design preview fixture build the
// same widgets.

/// What a player sees on a time: free, picked, taken, or their own booking.
/// Why a time is taken (booking, training, fixed slot, closed) is the
/// court admin's business, so every other status is just "booked".
SlotState slotStateFor({required String status, required bool selected, required bool mine}) {
  if (mine) return SlotState.mine;
  if (status != 'available') return SlotState.booked;
  return selected ? SlotState.selected : SlotState.free;
}

/// "לא הוזמן מול המגרש" on a game nobody booked with the court: the player's
/// own game, or an older booking / fixed slot (in warning: whoever made it
/// may think the court is taken for them). Null when it was booked.
Widget? notBookedBadge(Map<String, dynamic> b) => !bookingNotWithCourt(b) ? null
    : Semantics(identifier: 'not_booked_label', container: true, child: StatusBadge(label: notBookedLabel,
        tone: isOwnGame(b) ? StatusTone.neutral : StatusTone.warning, icon: Icons.info_outline_rounded));

/// "20:00–21:30" (always left to right).
String slotRange(Map<String, String> slot) => '${slot['start']}–${slot['end']}';

/// The days to book: weekday on top, day number below; the picked day has
/// the accent fill. Seven tiles fill the width; the rest scroll.
class DateStrip extends StatefulWidget {
  final List<DateTime> days;
  final int selected;
  final ValueChanged<int> onSelect;
  const DateStrip({super.key, required this.days, required this.selected, required this.onSelect});

  static const double height = 64;

  @override
  State<DateStrip> createState() => _DateStripState();
}

class _DateStripState extends State<DateStrip> {
  final _scroll = ScrollController();
  double _tile = 48;

  @override
  void initState() {
    super.initState();
    // A day past the first week (e.g. after switching courts): show it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients || widget.selected < 7) return;
      _scroll.jumpTo((widget.selected - 6) * (_tile + AppSpace.s8));
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return LayoutBuilder(builder: (context, box) {
      // Exactly seven tiles across, on phones and wide screens alike.
      _tile = ((box.maxWidth - AppSpace.s8 * 6) / 7).clamp(36.0, double.infinity);
      return SizedBox(
        height: DateStrip.height,
        child: ListView.separated(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          itemCount: widget.days.length,
          separatorBuilder: (_, __) => const SizedBox(width: AppSpace.s8),
          itemBuilder: (context, i) {
            final d = widget.days[i];
            final sel = i == widget.selected;
            final fg = sel ? c.onAccent : c.textPrimary;
            return Semantics(
              identifier: 'booking_day_$i',
              button: true,
              selected: sel,
              container: true,
              child: InkWell(
                onTap: () => widget.onSelect(i),
                borderRadius: BorderRadius.circular(AppRadius.sm),
                child: AnimatedContainer(
                  duration: AppMotion.fast,
                  curve: AppMotion.curve,
                  width: _tile,
                  decoration: BoxDecoration(
                    color: sel ? c.accent : c.surface,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    border: Border.all(color: sel ? c.accent : c.border),
                  ),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text(hebrewWeekday(d.weekday, isHebrew), maxLines: 1,
                      style: t.caption.copyWith(color: sel ? c.onAccent : c.textSecondary)),
                    const SizedBox(height: AppSpace.s4),
                    Text('${d.day}', style: t.h2.tabular.copyWith(color: fg, fontWeight: FontWeight.w700)),
                  ]),
                ),
              ),
            );
          },
        ),
      );
    });
  }
}

/// Under the slots: free · taken · your booking.
class SlotLegend extends StatelessWidget {
  const SlotLegend({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    Widget item(Widget mark, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
      mark,
      const SizedBox(width: AppSpace.s4),
      Text(label, style: t.caption),
    ]);
    Widget dot(Color color) => Container(width: 6, height: 6, decoration: BoxDecoration(color: color, shape: BoxShape.circle));
    return Wrap(spacing: AppSpace.s16, runSpacing: AppSpace.s8, children: [
      item(dot(c.accentText), tr('פנוי', 'Free')),
      item(dot(c.textDisabled), tr('תפוס', 'Taken')),
      item(Container(width: 10, height: 10, decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(3), border: Border.all(color: c.accentText, width: 1.5))),
        tr('ההזמנה שלך', 'Your booking')),
    ]);
  }
}

/// The sticky bar at the bottom: "continue" and the price with the time
/// (just the time where there's no price).
/// Until a time is picked the button waits and the line asks for one.
class BookBar extends StatelessWidget {
  /// "₪350"; null where there's no price (a court that isn't connected).
  final String? price;
  /// On the button; "continue to booking" when null.
  final String? label;
  final String semanticsId;
  /// "20:00–21:30", or null before a time is picked.
  final String? range;
  final bool loading;
  final VoidCallback onBook;
  const BookBar({super.key, this.price, this.label, this.semanticsId = 'book_now', required this.range, required this.onBook, this.loading = false});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final r = range;
    // Android's own bar below it takes the same surface (AppTheme.navBar).
    return AppTheme.withNavBar(context, color: c.surface, DecoratedBox(
      decoration: BoxDecoration(color: c.surface, border: Border(top: BorderSide(color: c.border))),
      child: SafeArea(top: false, child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(AppSpace.screen, AppSpace.s12, AppSpace.screen, AppSpace.s12),
        child: Center(heightFactor: 1, child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: BookingLayout.maxWidth - AppSpace.screen * 2),
          child: Row(children: [
            Expanded(child: PrimaryButton(
              label: label ?? tr('המשך להזמנה', 'Continue'),
              semanticsId: semanticsId,
              loading: loading,
              onPressed: r == null || loading ? null : onBook,
            )),
            const SizedBox(width: AppSpace.s16),
            Semantics(identifier: 'book_bar_price', container: true, child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                if (price != null) Text(price!, style: t.h1.tabular, textDirection: TextDirection.ltr),
                // Alone in the bar, the picked time is what matters.
                Text(r ?? tr('בחר שעה', 'Pick a time'),
                  style: price == null && r != null ? t.bodyStrong.tabular : t.label.tabular.copyWith(color: c.textSecondary),
                  textDirection: r == null ? null : TextDirection.ltr),
              ])),
          ]),
        )),
      )),
    ));
  }
}

/// The booking page: the court's picture, name and place, then the days,
/// the times and what's under them, in one centred column.
class BookingLayout extends StatelessWidget {
  /// 16:9 photo (or drawn pitch), radius md, at most 300 high.
  final Widget cover;
  /// The most it takes: less for a drawn pitch, so the times come sooner.
  final double coverHeight;
  final String name;
  /// Beside the name ("לא מחובר").
  final Widget? badge;
  /// "חיפה · כדורגל · דשא סינתטי".
  final String place;
  final String address;
  /// Navigate buttons, the venue's courts, the store: under the name.
  final List<Widget> extras;
  final Widget dateStrip;
  /// Booking types, when the court has more than one.
  final Widget? types;
  /// "משחק של 90 דק'".
  final String minutesLabel;
  /// Over the times; "שעות פנויות" when null.
  final String? slotsTitle;
  /// What the dots mean: only where a time can be taken.
  final bool legend;
  final List<Widget> slots;
  /// Instead of the slots (nothing left today, loading).
  final Widget? slotsEmpty;
  /// Price per player, the weekly-slot request.
  final List<Widget> below;
  const BookingLayout({super.key, required this.cover, this.coverHeight = maxCoverHeight, required this.name, this.badge, required this.place, this.address = '',
    this.extras = const [], required this.dateStrip, this.types, required this.minutesLabel, this.slotsTitle, this.legend = true, this.slots = const [],
    this.slotsEmpty, this.below = const []});

  static const double maxWidth = AppSize.column;
  static const double maxCoverHeight = 300;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return LayoutBuilder(builder: (context, box) {
      final width = (box.maxWidth > maxWidth ? maxWidth : box.maxWidth) - AppSpace.screen * 2;
      final cols = width < 520 ? 3 : 4;
      final pillW = (width - AppSpace.s8 * (cols - 1)) / cols;
      return ListView(padding: const EdgeInsetsDirectional.only(top: AppSpace.s8, bottom: AppSpace.section), children: [
        Center(child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: maxWidth),
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.screen),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              // 16:9, but never taller than [coverHeight] on wide screens
              // (the times stay in view).
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.md),
                child: SizedBox(height: width * 9 / 16 > coverHeight ? coverHeight : width * 9 / 16, child: cover),
              ),
              const SizedBox(height: AppSpace.s16),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Text(name, style: t.h1, maxLines: 2, overflow: TextOverflow.ellipsis)),
                if (badge != null) ...[const SizedBox(width: AppSpace.s8), badge!],
              ]),
              if (place.isNotEmpty) ...[
                const SizedBox(height: AppSpace.s4),
                Text(place, style: t.label, maxLines: 2, overflow: TextOverflow.ellipsis),
              ],
              if (address.isNotEmpty) ...[
                const SizedBox(height: AppSpace.s4),
                Row(children: [
                  Icon(Icons.place_outlined, size: 16, color: c.textSecondary),
                  const SizedBox(width: AppSpace.s4),
                  Expanded(child: Text(address, style: t.label, maxLines: 1, overflow: TextOverflow.ellipsis)),
                ]),
              ],
              for (final e in extras) ...[
                const SizedBox(height: AppSpace.s16),
                e,
              ],
              const SizedBox(height: AppSpace.s24),
              dateStrip,
              if (types != null) ...[
                const SizedBox(height: AppSpace.s16),
                types!,
              ],
              const SizedBox(height: AppSpace.section),
              Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                Expanded(child: Text(slotsTitle ?? tr('שעות פנויות', 'Available times'), style: t.h2)),
                Text(minutesLabel, style: t.label),
              ]),
              const SizedBox(height: AppSpace.s12),
              if (slotsEmpty != null)
                slotsEmpty!
              else ...[
                Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
                  for (final s in slots) SizedBox(width: pillW, child: s),
                ]),
                if (legend) ...[const SizedBox(height: AppSpace.s12), const SlotLegend()],
              ],
              for (final b in below) ...[
                const SizedBox(height: AppSpace.s24),
                b,
              ],
            ]),
          ),
        )),
      ]);
    });
  }
}

/// Swipeable court photos with page dots, or the drawn pitch without any.
class CourtCover extends StatefulWidget {
  final List<String> photos;
  final Widget Function(String src) photo;
  const CourtCover({super.key, required this.photos, required this.photo});

  @override
  State<CourtCover> createState() => _CourtCoverState();
}

class _CourtCoverState extends State<CourtCover> {
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final photos = widget.photos;
    if (photos.isEmpty) return const MiniPitch();
    return Stack(fit: StackFit.expand, children: [
      PageView.builder(
        itemCount: photos.length,
        onPageChanged: (i) => setState(() => _page = i),
        itemBuilder: (_, i) => widget.photo(photos[i]),
      ),
      if (photos.length > 1)
        PositionedDirectional(bottom: AppSpace.s12, start: 0, end: 0, child: IgnorePointer(child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < photos.length; i++)
              AnimatedContainer(
                duration: AppMotion.fast,
                margin: const EdgeInsetsDirectional.symmetric(horizontal: 3),
                width: i == _page ? 16 : 6, height: 6,
                // On the photo itself: white, as over the hero video.
                decoration: BoxDecoration(
                  color: AppColors.dark.textPrimary.withValues(alpha: i == _page ? 1 : 0.6),
                  borderRadius: BorderRadius.circular(AppRadius.full)),
              ),
          ],
        ))),
    ]);
  }
}
