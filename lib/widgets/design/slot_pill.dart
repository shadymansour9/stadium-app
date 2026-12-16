import 'package:flutter/material.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_text.dart';
import '../../theme/app_theme.dart';

enum SlotState { free, selected, booked, mine }

/// DESIGN.md 6: a time slot. Height 44, radius sm, the time in bodyStrong
/// with tabular figures and a small status dot. Selecting it scales
/// 0.97 -> 1 with a colour fade.
class SlotPill extends StatefulWidget {
  /// The time, e.g. "20:00" (always shown left to right).
  final String time;
  final SlotState state;
  final VoidCallback? onTap;
  /// Shown after the time, e.g. a waitlist bell on a booked slot.
  final Widget? trailing;
  final String? semanticsId;
  const SlotPill({super.key, required this.time, required this.state, this.onTap, this.trailing, this.semanticsId});

  @override
  State<SlotPill> createState() => _SlotPillState();
}

class _SlotPillState extends State<SlotPill> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final (Color bg, Color line, double width, Color fg, Color dot) = switch (widget.state) {
      SlotState.free => (c.surface, c.border, 1.0, c.textPrimary, c.accent),
      SlotState.selected => (c.accent, c.accent, 1.0, c.onAccent, c.onAccent),
      SlotState.booked => (c.bg, c.border, 1.0, c.textDisabled, c.textDisabled),
      // The outline is accentText: in light mode lime is for fills only.
      SlotState.mine => (c.surface, c.accentText, 1.5, c.accentText, c.accent),
    };
    final pill = AnimatedScale(
      scale: _down ? 0.97 : 1,
      duration: AppMotion.fast,
      curve: AppMotion.curve,
      child: AnimatedContainer(
        duration: AppMotion.fast,
        curve: AppMotion.curve,
        height: AppSize.slot,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: Border.all(color: line, width: width),
        ),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Container(width: 6, height: 6, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
          const SizedBox(width: AppSpace.s8),
          Flexible(child: Text(widget.time, textDirection: TextDirection.ltr, maxLines: 1,
            style: t.bodyStrong.tabular.copyWith(color: fg))),
          if (widget.state == SlotState.mine) ...[
            const SizedBox(width: AppSpace.s8),
            Text(rtl ? 'שלך' : 'Yours', style: t.caption.copyWith(color: c.accentText)),
          ],
          if (widget.trailing != null) ...[
            const SizedBox(width: AppSpace.s4),
            widget.trailing!,
          ],
        ]),
      ),
    );
    return Semantics(
      identifier: widget.semanticsId,
      container: widget.semanticsId != null,
      button: widget.onTap != null,
      selected: widget.state == SlotState.selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onTapDown: widget.onTap == null ? null : (_) => setState(() => _down = true),
        onTapUp: widget.onTap == null ? null : (_) => setState(() => _down = false),
        onTapCancel: widget.onTap == null ? null : () => setState(() => _down = false),
        child: MouseRegion(cursor: widget.onTap == null ? MouseCursor.defer : SystemMouseCursors.click, child: pill),
      ),
    );
  }
}
