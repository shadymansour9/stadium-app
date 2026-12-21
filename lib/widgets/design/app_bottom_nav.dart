import 'package:flutter/material.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';

class AppNavItem {
  final int index;
  final String semanticsId;
  final IconData icon;
  final String label;
  const AppNavItem(this.index, this.semanticsId, this.icon, this.label);
}

/// DESIGN.md 6: bg with a 1px top border; the active icon and label in
/// accent, the others textSecondary; no indicator pill. The bar is as wide as
/// the window, the tabs stay together in a centered column of 720.
class AppBottomNav extends StatelessWidget {
  final List<AppNavItem> items;
  final int current;
  final ValueChanged<int> onSelect;
  const AppBottomNav({super.key, required this.items, required this.current, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(color: c.bg, border: Border(top: BorderSide(color: c.border))),
      child: SafeArea(top: false, child: Center(heightFactor: 1, child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: AppSize.column),
        child: Row(children: [
        for (final it in items)
          Expanded(child: Semantics(
            identifier: it.semanticsId,
            button: true,
            selected: it.index == current,
            container: true,
            child: InkWell(
              onTap: () => onSelect(it.index),
              splashFactory: NoSplash.splashFactory,
              highlightColor: Colors.transparent,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 60),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
                  Icon(it.icon, size: AppSize.icon, color: it.index == current ? c.accentText : c.textSecondary),
                  const SizedBox(height: AppSpace.s4),
                  Text(it.label, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: context.text.caption.copyWith(color: it.index == current ? c.accentText : c.textSecondary)),
                ]),
              ),
            ),
          )),
        ]),
      ))),
    );
  }
}
