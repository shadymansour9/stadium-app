import 'package:flutter/material.dart';
import '../../services/lang.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';
import 'buttons.dart';

/// DESIGN.md 6: bg background, no elevation, no divider, h2 title.
/// Inner screens (the route can pop): a round back button at the start and
/// the title centered. Main tab screens: the title (or [titleWidget], e.g.
/// the logo) at the start. The back arrow flips in RTL.
///
/// On wide screens the buttons and the title stay inside the page's content
/// column ([maxWidth], as wide as the page below) instead of the window's edges.
class AppTopBar extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  /// Replaces the title text (main tabs: logo + wordmark).
  final Widget? titleWidget;
  final List<Widget> actions;
  final bool? showBack;
  final double maxWidth;
  /// Under the bar, in the same column (tabs, a segmented control).
  final PreferredSizeWidget? bottom;
  const AppTopBar({super.key, required this.title, this.titleWidget, this.actions = const [], this.showBack,
    this.maxWidth = AppSize.column, this.bottom});

  static const double height = 64;

  @override
  Size get preferredSize => Size.fromHeight(height + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final back = showBack ?? Navigator.of(context).canPop();
    final backTooltip = tr('חזרה', 'Back');
    return LayoutBuilder(builder: (context, box) {
      final column = AppSize.columnFor(box.maxWidth, maxWidth);
      // AppBar keeps clear of a phone's notch on its own (a phone held
      // sideways), so that much of the margin is already there.
      final notch = MediaQuery.paddingOf(context).left;
      final gutter = ((box.maxWidth - column) / 2 - notch).clamp(0.0, double.infinity);
      final under = bottom;
      // Buttons are 48 wide with a 44 circle: 18 puts the circle's edge on
      // the content's 20 padding.
      const edge = AppSpace.screen - (AppSize.touch - 44) / 2;
      return AppBar(
        backgroundColor: c.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        toolbarHeight: height,
        centerTitle: back,
        automaticallyImplyLeading: false,
        titleSpacing: back ? AppSpace.s8 : 0,
        leadingWidth: back ? gutter + edge + AppSize.touch : 0,
        leading: !back ? null : Padding(
          padding: EdgeInsetsDirectional.only(start: gutter + edge),
          child: CircleIconButton(icon: Icons.arrow_back_ios_new_rounded, tooltip: backTooltip, semanticsId: 'top_bar_back',
            onPressed: () => Navigator.maybePop(context)),
        ),
        // Padding, not titleSpacing: that one is taken off both sides, and on
        // a wide window it left no room for the title at all.
        title: Padding(
          padding: EdgeInsetsDirectional.only(start: back ? 0 : gutter + AppSpace.screen),
          child: titleWidget ?? Text(title, style: context.text.h2, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        actions: [...actions, SizedBox(width: gutter + edge)],
        bottom: under == null ? null : PreferredSize(
          preferredSize: under.preferredSize,
          child: Center(child: ConstrainedBox(constraints: BoxConstraints(maxWidth: column), child: under)),
        ),
      );
    });
  }
}
