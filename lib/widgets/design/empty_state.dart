import 'package:flutter/material.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';
import 'buttons.dart';

/// DESIGN.md 6: 48px outline icon, h2 title, body subtitle, optional
/// primary action. No emojis, no colourful illustrations.
class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  /// Instead of [actionLabel]: any other widget under the text.
  final Widget? action;
  final String? semanticsId;
  const EmptyState({super.key, required this.icon, required this.title, this.subtitle, this.actionLabel, this.onAction, this.action, this.semanticsId});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Semantics(
      identifier: semanticsId,
      container: semanticsId != null,
      // Fills a page and centers in it; in a list it takes only its own height.
      child: Center(child: Padding(
        padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.screen, vertical: AppSpace.s32),
        // On a wide window the text and the button keep a readable width.
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440), child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 48, color: c.textSecondary),
          const SizedBox(height: AppSpace.s16),
          Text(title, style: t.h2, textAlign: TextAlign.center),
          if (subtitle != null && subtitle!.isNotEmpty) ...[
            const SizedBox(height: AppSpace.s8),
            Text(subtitle!, style: t.body.copyWith(color: c.textSecondary), textAlign: TextAlign.center),
          ],
          if (actionLabel != null) ...[
            const SizedBox(height: AppSpace.s24),
            PrimaryButton(label: actionLabel!, onPressed: onAction),
          ] else if (action != null) ...[
            const SizedBox(height: AppSpace.s24),
            action!,
          ],
        ])),
      )),
    );
  }
}
