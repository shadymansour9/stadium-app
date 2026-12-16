import 'package:flutter/material.dart';

/// Cards one under the other on a phone; two (or three) per row on a
/// computer, so admin pages use the screen instead of a phone-width strip.
class AdaptiveGrid extends StatelessWidget {
  final List<Widget> children;
  final double minItemWidth;
  final double gap;
  const AdaptiveGrid({super.key, required this.children, this.minItemWidth = 460, this.gap = 12});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final cols = (box.maxWidth / minItemWidth).floor().clamp(1, 3);
      if (cols == 1 || children.length < 2) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < children.length; i += cols)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (var j = 0; j < cols; j++) ...[
              if (j > 0) SizedBox(width: gap),
              Expanded(child: i + j < children.length ? children[i + j] : const SizedBox()),
            ],
          ]),
      ]);
    });
  }
}
