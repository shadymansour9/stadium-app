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
    final gutter = box.maxWidth > maxWidth ? (box.maxWidth - maxWidth) / 2 : 0.0;
    return ListView(
      controller: controller,
      // Also a short page can be pulled down to refresh.
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsetsDirectional.fromSTEB(gutter + AppSpace.screen, top, gutter + AppSpace.screen, AppSpace.section),
      children: children,
    );
  });
}
