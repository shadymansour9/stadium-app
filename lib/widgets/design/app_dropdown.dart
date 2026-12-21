import 'package:flutter/material.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';

/// One choice out of a longer list, looking like [AppTextField]: the label
/// above, 52 high. For two or three options use AppSegmented.
class AppDropdown<T> extends StatelessWidget {
  final String? label;
  final String? hint;
  final IconData? icon;
  final T? value;
  final List<(T, String)> options;
  final ValueChanged<T?>? onChanged;
  final String? Function(T?)? validator;
  final String? semanticsId;
  const AppDropdown({super.key, this.label, this.hint, this.icon, required this.value, required this.options,
    required this.onChanged, this.validator, this.semanticsId});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    Widget field = DropdownButtonFormField<T>(
      value: value,
      isExpanded: true,
      style: t.body,
      dropdownColor: c.surfaceRaised,
      borderRadius: BorderRadius.circular(AppRadius.md),
      icon: Icon(Icons.keyboard_arrow_down_rounded, color: c.textSecondary),
      validator: validator,
      decoration: InputDecoration(
        hintText: hint,
        prefixIcon: icon == null ? null : Icon(icon, size: AppSize.icon),
        constraints: const BoxConstraints(minHeight: AppSize.field),
        contentPadding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s16, vertical: AppSpace.s12),
      ),
      items: [
        for (final (v, text) in options)
          DropdownMenuItem<T>(value: v, child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis)),
      ],
      onChanged: onChanged,
    );
    if (semanticsId != null) field = Semantics(identifier: semanticsId, container: true, child: field);
    if (label == null) return field;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Text(label!, style: t.label),
      const SizedBox(height: AppSpace.s8),
      field,
    ]);
  }
}
