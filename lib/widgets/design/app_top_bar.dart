import 'package:flutter/material.dart';
import '../../services/lang.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';
import 'buttons.dart';

/// DESIGN.md 6: bg background, no elevation, no divider, h2 title.
/// Inner screens (the route can pop): a round back button at the start and
/// the title centered. Main tab screens: the title (or [titleWidget], e.g.
/// the logo) at the start. The back arrow flips in RTL.
class AppTopBar extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  /// Replaces the title text (main tabs: logo + wordmark).
  final Widget? titleWidget;
  final List<Widget> actions;
  final bool? showBack;
  const AppTopBar({super.key, required this.title, this.titleWidget, this.actions = const [], this.showBack});

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final back = showBack ?? Navigator.of(context).canPop();
    final backTooltip = tr('חזרה', 'Back');
    return AppBar(
      backgroundColor: c.bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 64,
      centerTitle: back,
      automaticallyImplyLeading: false,
      titleSpacing: back ? AppSpace.s8 : AppSpace.screen,
      leadingWidth: back ? AppSpace.screen + AppSize.touch : 0,
      leading: !back ? null : Padding(
        padding: const EdgeInsetsDirectional.only(start: AppSpace.s12),
        child: CircleIconButton(icon: Icons.arrow_back_ios_new_rounded, tooltip: backTooltip, semanticsId: 'top_bar_back',
          onPressed: () => Navigator.maybePop(context)),
      ),
      title: titleWidget ?? Text(title, style: context.text.h2, maxLines: 1, overflow: TextOverflow.ellipsis),
      actions: [...actions, const SizedBox(width: AppSpace.s12)],
    );
  }
}
