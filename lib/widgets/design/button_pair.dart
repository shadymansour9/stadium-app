import 'dart:math' as math;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import '../../theme/app_dimens.dart';

/// Two buttons side by side, equally wide, 12 apart, the first at the start;
/// one under the other (the first on top) when either label would be cut
/// (a narrow phone, large text). Put it in a [ButtonWidth] with
/// `maxWidth: ButtonWidth.pair`.
///
/// It decides while laying out, from each button's natural width, so it
/// also works inside Home's equal-height rows (IntrinsicHeight), where a
/// LayoutBuilder throws.
class ButtonPair extends MultiChildRenderObjectWidget {
  ButtonPair({super.key, required Widget first, required Widget second}) : super(children: [first, second]);

  @override
  RenderObject createRenderObject(BuildContext context) => RenderButtonPair(textDirection: Directionality.of(context));

  @override
  void updateRenderObject(BuildContext context, RenderButtonPair renderObject) {
    renderObject.textDirection = Directionality.of(context);
  }
}

class _PairData extends ContainerBoxParentData<RenderBox> {}

class RenderButtonPair extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _PairData>, RenderBoxContainerDefaultsMixin<RenderBox, _PairData> {
  RenderButtonPair({required TextDirection textDirection}) : _textDirection = textDirection;

  static const double gap = AppSpace.s12;

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  RenderBox get _first => firstChild!;
  RenderBox get _second => childAfter(firstChild!)!;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _PairData) child.parentData = _PairData();
  }

  /// The width both buttons need to show their labels whole.
  double get _natural => math.max(_first.getMaxIntrinsicWidth(double.infinity), _second.getMaxIntrinsicWidth(double.infinity));

  double _widthFor(BoxConstraints c) => c.hasBoundedWidth ? c.maxWidth : _natural * 2 + gap;

  /// Side by side in [width] only when both labels fit in half of it.
  bool sideBySide(double width) => _natural <= (width - gap) / 2;

  @override
  double computeMinIntrinsicWidth(double height) =>
      math.max(_first.getMinIntrinsicWidth(height), _second.getMinIntrinsicWidth(height));

  @override
  double computeMaxIntrinsicWidth(double height) => _natural * 2 + gap;

  double _height(double width, double Function(RenderBox child, double width) of) {
    if (!width.isFinite) width = _natural * 2 + gap;
    if (sideBySide(width)) {
      final half = (width - gap) / 2;
      return math.max(of(_first, half), of(_second, half));
    }
    return of(_first, width) + gap + of(_second, width);
  }

  @override
  double computeMinIntrinsicHeight(double width) => _height(width, (c, w) => c.getMinIntrinsicHeight(w));

  @override
  double computeMaxIntrinsicHeight(double width) => _height(width, (c, w) => c.getMaxIntrinsicHeight(w));

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final width = _widthFor(constraints);
    if (sideBySide(width)) {
      final c = BoxConstraints.tightFor(width: (width - gap) / 2);
      return constraints.constrain(Size(width, math.max(_first.getDryLayout(c).height, _second.getDryLayout(c).height)));
    }
    final c = BoxConstraints.tightFor(width: width);
    return constraints.constrain(Size(width, _first.getDryLayout(c).height + gap + _second.getDryLayout(c).height));
  }

  @override
  void performLayout() {
    final width = _widthFor(constraints);
    final first = _first, second = _second;
    final a = first.parentData! as _PairData, b = second.parentData! as _PairData;
    if (sideBySide(width)) {
      final half = (width - gap) / 2;
      final c = BoxConstraints.tightFor(width: half);
      first.layout(c, parentUsesSize: true);
      second.layout(c, parentUsesSize: true);
      final rtl = _textDirection == TextDirection.rtl;
      a.offset = Offset(rtl ? width - half : 0, 0);
      b.offset = Offset(rtl ? 0 : width - half, 0);
      size = constraints.constrain(Size(width, math.max(first.size.height, second.size.height)));
    } else {
      final c = BoxConstraints.tightFor(width: width);
      first.layout(c, parentUsesSize: true);
      second.layout(c, parentUsesSize: true);
      a.offset = Offset.zero;
      b.offset = Offset(0, first.size.height + gap);
      size = constraints.constrain(Size(width, first.size.height + gap + second.size.height));
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);
}
