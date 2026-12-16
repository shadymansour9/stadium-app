import 'package:flutter/material.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';
import 'buttons.dart';

/// DESIGN.md 6: bg background, no elevation, no divider, h2 title at the
/// start. A back button shows when the route can pop; it flips in RTL.
class AppTopBar extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  final List<Widget> actions;
  /// Round bordered back / action buttons (Booking, Match room).
  final bool circleButtons;
  final bool centerTitle;
  final bool? showBack;
  const AppTopBar({super.key, required this.title, this.actions = const [], this.circleButtons = false,
    this.centerTitle = false, this.showBack});

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final back = showBack ?? Navigator.of(context).canPop();
    final backTooltip = MaterialLocalizations.of(context).backButtonTooltip;
    return AppBar(
      backgroundColor: c.bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 64,
      centerTitle: centerTitle,
      automaticallyImplyLeading: false,
      titleSpacing: back ? AppSpace.s4 : AppSpace.screen,
      leadingWidth: back ? AppSpace.screen + AppSize.touch : 0,
      leading: !back ? null : Padding(
        padding: const EdgeInsetsDirectional.only(start: AppSpace.s12),
        child: circleButtons
            ? CircleIconButton(icon: Icons.arrow_back_ios_new_rounded, tooltip: backTooltip, onPressed: () => Navigator.maybePop(context))
            : IconButton(icon: const Icon(Icons.arrow_back_rounded), tooltip: backTooltip, color: c.textSecondary,
                onPressed: () => Navigator.maybePop(context)),
      ),
      title: Text(title, style: context.text.h2, maxLines: 1, overflow: TextOverflow.ellipsis),
      actions: [...actions, const SizedBox(width: AppSpace.s12)],
    );
  }
}
