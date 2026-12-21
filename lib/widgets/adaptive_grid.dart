import 'package:flutter/material.dart';
import '../theme/app_dimens.dart';

/// Cards one under the other on a phone; two (or three) per row on a
/// computer or a tablet, so admin pages use the screen instead of a phone-width strip.
/// The grid keeps the space between the cards: they need no margin.
class AdaptiveGrid extends StatelessWidget {
  final List<Widget> children;
  final double minItemWidth;
  final double gap;
  final int maxColumns;
  /// Every card in a row as tall as the tallest (number tiles).
  final bool equalHeights;
  const AdaptiveGrid({super.key, required this.children, this.minItemWidth = 400, this.gap = AppSpace.item, this.maxColumns = 3, this.equalHeights = false});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final cols = (box.maxWidth / minItemWidth).floor().clamp(1, maxColumns);
      Widget row(int i) {
        final r = Row(crossAxisAlignment: equalHeights ? CrossAxisAlignment.stretch : CrossAxisAlignment.start, children: [
          for (var j = 0; j < cols; j++) ...[
            if (j > 0) SizedBox(width: gap),
            Expanded(child: i + j < children.length ? children[i + j] : const SizedBox()),
          ],
        ]);
        return equalHeights ? IntrinsicHeight(child: r) : r;
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < children.length; i += cols) ...[
          if (i > 0) SizedBox(height: gap),
          cols == 1 || children.length < 2 ? children[i] : row(i),
        ],
      ]);
    });
  }
}
