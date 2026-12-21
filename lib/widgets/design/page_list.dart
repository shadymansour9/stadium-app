import 'package:flutter/material.dart';
import '../../theme/app_dimens.dart';

/// A scrolling page: its children in one centered column with the 20 px
/// screen padding, as wide as the page's top bar ([maxWidth]). The scroll
/// bar and the drag area stay as wide as the window.
class PageList extends StatelessWidget {
  final List<Widget> children;
  final double maxWidth;
  final double top;
  final ScrollController? controller;
  const PageList({super.key, required this.children, this.maxWidth = AppSize.column, this.top = AppSpace.s8, this.controller});

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final gutter = (box.maxWidth - AppSize.columnFor(box.maxWidth, maxWidth)) / 2;
    return ListView(
      controller: controller,
      // Also a short page can be pulled down to refresh.
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsetsDirectional.fromSTEB(gutter + AppSpace.screen, top, gutter + AppSpace.screen, AppSpace.section),
      children: children,
    );
  });
}

/// The same centered column for what isn't a scrolling page: a search field
/// or a row of chips above a list. [child] keeps its own side padding.
class PageColumn extends StatelessWidget {
  final Widget child;
  final double maxWidth;
  const PageColumn({super.key, required this.child, this.maxWidth = AppSize.wide});

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) => Center(heightFactor: 1, child: ConstrainedBox(
    constraints: BoxConstraints(maxWidth: AppSize.columnFor(box.maxWidth, maxWidth)),
    child: child,
  )));
}
