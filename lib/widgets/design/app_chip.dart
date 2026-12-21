import 'package:flutter/material.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';

/// DESIGN.md 6: filter / sport / team-size chip. 36 high, fully round;
/// selected = accentSoft fill + accent text.
class AppChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final IconData? icon;
  final String? semanticsId;
  /// Less side padding, for a short row that shares its line with a title.
  final bool dense;
  const AppChip({super.key, required this.label, this.selected = false, this.onTap, this.icon, this.semanticsId, this.dense = false});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fg = selected ? c.accentText : c.textPrimary;
    final radius = BorderRadius.circular(AppRadius.full);
    return Semantics(
      identifier: semanticsId,
      container: semanticsId != null,
      button: onTap != null,
      selected: selected,
      // 48px touch target around the 36px chip.
      child: SizedBox(height: AppSize.touch, child: Center(widthFactor: 1, child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: AnimatedContainer(
            duration: AppMotion.fast,
            curve: AppMotion.curve,
            height: AppSize.chip,
            padding: EdgeInsetsDirectional.symmetric(horizontal: dense ? AppSpace.s12 : AppSpace.s16),
            decoration: BoxDecoration(
              color: selected ? c.accentSoft : c.surface,
              borderRadius: radius,
              border: Border.all(color: selected ? c.accentSoft : c.border),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[
                Icon(icon, size: 18, color: fg),
                const SizedBox(width: AppSpace.s8),
              ],
              Text(label, style: context.text.label.copyWith(color: fg)),
            ]),
          ),
        ),
      ))),
    );
  }
}
