import 'package:flutter/material.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';
import 'stadium_card.dart';
import 'status_badge.dart';

/// DESIGN.md 8 (Admin): one big number and what it counts. Only a number
/// that needs attention gets a [tone]; the rest stay textPrimary.
class StatTile extends StatelessWidget {
  final String value;
  final String label;
  final StatusTone tone;
  final VoidCallback? onTap;
  final String? semanticsId;
  const StatTile({super.key, required this.value, required this.label, this.tone = StatusTone.neutral, this.onTap, this.semanticsId});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return StadiumCard(
      onTap: onTap,
      semanticsId: semanticsId,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        // A long value shrinks, but the tile keeps its height.
        SizedBox(height: 36, child: FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: Text(value, maxLines: 1, style: t.display.copyWith(color: switch (tone) {
          StatusTone.accent => c.accentText,
          StatusTone.warning => c.warning,
          StatusTone.danger => c.danger,
          StatusTone.info => c.info,
          StatusTone.neutral => c.textPrimary,
        })))),
        const SizedBox(height: AppSpace.s4),
        Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.label),
      ]),
    );
  }
}
