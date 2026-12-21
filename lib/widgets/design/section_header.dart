import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';
import 'buttons.dart';

/// DESIGN.md 6: h2 title + an optional ghost action at the end ("הכל").
class SectionHeader extends StatelessWidget {
  final String title;
  /// A muted line under the title, e.g. "18 שחקנים · 3 קבוצות".
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  /// Instead of a ghost action (e.g. chips).
  final Widget? trailing;
  final String? semanticsId;
  const SectionHeader({super.key, required this.title, this.subtitle, this.actionLabel, this.onAction, this.trailing, this.semanticsId});

  @override
  Widget build(BuildContext context) {
    Widget head = Text(title, style: context.text.h2);
    if (semanticsId != null) head = Semantics(identifier: semanticsId, container: true, child: head);
    return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        head,
        if (subtitle != null) Text(subtitle!, style: context.text.caption),
      ])),
      if (trailing != null) trailing!
      else if (actionLabel != null) GhostButton(label: actionLabel!, onPressed: onAction),
    ]);
  }
}
