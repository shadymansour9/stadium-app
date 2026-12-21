import 'package:flutter/material.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_text.dart';
import '../../theme/app_theme.dart';

/// A small number with minus and plus (players per booking, quantity).
class AppStepper extends StatelessWidget {
  final int value;
  final int min;
  final int max;
  /// Next to the number, e.g. "14 שחקנים".
  final String Function(int value)? label;
  final ValueChanged<int>? onChanged;
  final String? semanticsId;
  const AppStepper({super.key, required this.value, this.min = 0, this.max = 99, this.label, required this.onChanged, this.semanticsId});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget button(IconData icon, int next, bool on) => IconButton(
      onPressed: on && onChanged != null ? () => onChanged!(next) : null,
      icon: Icon(icon, size: AppSize.icon, color: on && onChanged != null ? c.accentText : c.textDisabled),
      constraints: const BoxConstraints.tightFor(width: AppSize.touch, height: AppSize.touch),
    );
    return Semantics(identifier: semanticsId, container: semanticsId != null, child: Container(
      height: AppSize.field,
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: c.border),
      ),
      child: Row(children: [
        button(Icons.remove_rounded, value - 1, value > min),
        Expanded(child: Text(label?.call(value) ?? '$value', textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: context.text.bodyStrong.tabular)),
        button(Icons.add_rounded, value + 1, value < max),
      ]),
    ));
  }
}
