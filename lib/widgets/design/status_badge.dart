import 'package:flutter/material.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';

enum StatusTone { accent, warning, danger, info, neutral }

/// DESIGN.md 6: caption text on the status colour at 14%, radius sm.
class StatusBadge extends StatelessWidget {
  final String label;
  final StatusTone tone;
  final IconData? icon;
  const StatusBadge({super.key, required this.label, this.tone = StatusTone.accent, this.icon});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final (Color fill, Color fg) = switch (tone) {
      StatusTone.accent => (c.accent, c.accentText),
      StatusTone.warning => (c.warning, c.warning),
      StatusTone.danger => (c.danger, c.danger),
      StatusTone.info => (c.info, c.info),
      StatusTone.neutral => (c.textSecondary, c.textSecondary),
    };
    return Container(
      padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s8, vertical: AppSpace.s4),
      decoration: BoxDecoration(color: fill.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(AppRadius.sm)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[
          Icon(icon, size: 12, color: fg),
          const SizedBox(width: AppSpace.s4),
        ],
        Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: context.text.caption.copyWith(color: fg))),
      ]),
    );
  }
}
