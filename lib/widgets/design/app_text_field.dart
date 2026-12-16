import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';

/// DESIGN.md 6: the label above the field, 52 high, surface + 1px border,
/// focus = 1.5px accent, errors in danger under the field.
class AppTextField extends StatelessWidget {
  final String? label;
  final String? hint;
  final TextEditingController? controller;
  final String? errorText;
  final String? Function(String?)? validator;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final bool obscureText;
  final bool enabled;
  final IconData? prefixIcon;
  final Widget? suffix;
  final int maxLines;
  final List<TextInputFormatter>? inputFormatters;
  final Iterable<String>? autofillHints;
  final String? semanticsId;
  const AppTextField({super.key, this.label, this.hint, this.controller, this.errorText, this.validator,
    this.onChanged, this.onSubmitted, this.keyboardType, this.textInputAction, this.obscureText = false,
    this.enabled = true, this.prefixIcon, this.suffix, this.maxLines = 1, this.inputFormatters,
    this.autofillHints, this.semanticsId});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    Widget field = TextFormField(
      controller: controller,
      validator: validator,
      onChanged: onChanged,
      onFieldSubmitted: onSubmitted,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      obscureText: obscureText,
      enabled: enabled,
      maxLines: maxLines,
      inputFormatters: inputFormatters,
      autofillHints: autofillHints,
      cursorColor: c.accentText,
      style: t.body.copyWith(color: enabled ? c.textPrimary : c.textDisabled),
      decoration: InputDecoration(
        hintText: hint,
        errorText: errorText,
        prefixIcon: prefixIcon == null ? null : Icon(prefixIcon, size: AppSize.icon),
        suffixIcon: suffix,
        constraints: maxLines == 1 ? const BoxConstraints(minHeight: AppSize.field) : null,
        contentPadding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s16, vertical: 15),
      ),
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
