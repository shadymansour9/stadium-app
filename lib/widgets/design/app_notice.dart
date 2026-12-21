import 'package:flutter/material.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';
import 'status_badge.dart';

/// DESIGN.md 6: a short note about something on the page (a limit, a pending
/// request): the tone's icon and body text on surface.
class AppNotice extends StatelessWidget {
  final String text;
  final StatusTone tone;
  final IconData icon;
  final String? semanticsId;
  const AppNotice({super.key, required this.text, this.tone = StatusTone.warning, this.icon = Icons.info_outline_rounded,
    this.semanticsId});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = switch (tone) {
      StatusTone.accent => c.accentText,
      StatusTone.warning => c.warning,
      StatusTone.danger => c.danger,
      StatusTone.info => c.info,
      StatusTone.neutral => c.textSecondary,
    };
    return Semantics(identifier: semanticsId, container: semanticsId != null, child: Container(
      padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s12, vertical: AppSpace.s12),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: c.border),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: AppSpace.s8),
        Expanded(child: Text(text, style: context.text.label.copyWith(color: c.textPrimary))),
      ]),
    ));
  }
}
