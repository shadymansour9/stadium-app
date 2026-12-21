import 'package:flutter/material.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';

/// DESIGN.md 6: loading blocks in surfaceRaised that breathe slowly; still
/// when the device asks for less motion. Lay them out like the final content.
class Skeleton extends StatefulWidget {
  final double? width;
  final double height;
  final double radius;
  const Skeleton({super.key, this.width, required this.height, this.radius = AppRadius.sm});

  /// A card-shaped block.
  const Skeleton.card({super.key, this.width, this.height = 120}) : radius = AppRadius.md;

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _c.stop();
      _c.value = 1;
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: Tween<double>(begin: 0.45, end: 1).animate(CurvedAnimation(parent: _c, curve: Curves.easeInOut)),
    child: Container(
      width: widget.width,
      height: widget.height,
      decoration: BoxDecoration(color: context.colors.surfaceRaised, borderRadius: BorderRadius.circular(widget.radius)),
    ),
  );
}

/// A page or a list while it loads: a few blocks the size of its rows.
class SkeletonList extends StatelessWidget {
  final int rows;
  final double height;
  final EdgeInsetsGeometry padding;
  const SkeletonList({super.key, this.rows = 4, this.height = 96,
    this.padding = const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.screen, vertical: AppSpace.s16)});

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) => Align(
    alignment: Alignment.topCenter,
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: AppSize.columnFor(box.maxWidth, AppSize.wide)),
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        padding: padding,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < rows; i++) ...[
            if (i > 0) const SizedBox(height: AppSpace.item),
            Skeleton.card(height: height),
          ],
        ]),
      ),
    ),
  ));
}
