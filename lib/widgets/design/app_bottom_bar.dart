import 'package:flutter/material.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';

/// DESIGN.md 6: a sticky bar with the page's main action, on surface with a
/// 1px line above it, inside the content column.
class AppBottomBar extends StatelessWidget {
  final Widget child;
  final double maxWidth;
  const AppBottomBar({super.key, required this.child, this.maxWidth = AppSize.column});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    // Android's own bar below it takes the same surface (AppTheme.navBar).
    return LayoutBuilder(builder: (context, box) => AppTheme.withNavBar(context, color: c.surface, DecoratedBox(
      decoration: BoxDecoration(color: c.surface, border: Border(top: BorderSide(color: c.border))),
      child: SafeArea(top: false, child: Padding(
        padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.screen, vertical: AppSpace.s12),
        child: Center(heightFactor: 1, child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: AppSize.columnFor(box.maxWidth, maxWidth) - AppSpace.screen * 2), child: child)),
      )),
    )));
  }
}
