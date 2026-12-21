import 'package:flutter/material.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';

/// DESIGN.md 6: surface, 1px border, radius md, padding 16, no shadow.
/// With [onTap] the card turns surfaceRaised while pressed.
class StadiumCard extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  /// Selected state: 1.5px accent border.
  final bool selected;
  final String? semanticsId;
  const StadiumCard({super.key, required this.child, this.onTap, this.padding = const EdgeInsetsDirectional.all(AppSpace.card),
    this.selected = false, this.semanticsId});

  @override
  State<StadiumCard> createState() => _StadiumCardState();
}

class _StadiumCardState extends State<StadiumCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final radius = BorderRadius.circular(AppRadius.md);
    Widget card = AnimatedContainer(
      duration: AppMotion.fast,
      curve: AppMotion.curve,
      decoration: BoxDecoration(
        color: _pressed ? c.surfaceRaised : c.surface,
        borderRadius: radius,
        // Outlines use accentText: in light mode lime is for fills only.
        border: Border.all(color: widget.selected ? c.accentText : c.border, width: widget.selected ? 1.5 : 1),
      ),
      child: Padding(padding: widget.padding, child: widget.child),
    );
    if (widget.onTap != null) {
      card = Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          onHighlightChanged: (v) => setState(() => _pressed = v),
          borderRadius: radius,
          splashFactory: NoSplash.splashFactory,
          highlightColor: Colors.transparent,
          child: card,
        ),
      );
    }
    if (widget.semanticsId == null) return card;
    return Semantics(identifier: widget.semanticsId, container: true, button: widget.onTap != null, child: card);
  }
}
