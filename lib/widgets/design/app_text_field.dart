import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../services/lang.dart';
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
  /// Opens something else on tap (a date, a city) instead of typing.
  final bool readOnly;
  final VoidCallback? onTap;
  final IconData? prefixIcon;
  final Widget? suffix;
  final int maxLines;
  final List<TextInputFormatter>? inputFormatters;
  final Iterable<String>? autofillHints;
  /// Also read left to right in Hebrew (links, codes); emails, phones and
  /// passwords always are.
  final bool forceLtr;
  final FocusNode? focusNode;
  final VoidCallback? onEditingComplete;
  final int? maxLength;
  final String? semanticsId;
  const AppTextField({super.key, this.label, this.hint, this.controller, this.errorText, this.validator,
    this.onChanged, this.onSubmitted, this.keyboardType, this.textInputAction, this.obscureText = false,
    this.enabled = true, this.readOnly = false, this.onTap, this.prefixIcon, this.suffix, this.maxLines = 1, this.inputFormatters,
    this.autofillHints, this.forceLtr = false, this.focusNode, this.onEditingComplete, this.maxLength, this.semanticsId});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    Widget field = TextFormField(
      controller: controller,
      validator: validator,
      focusNode: focusNode,
      onEditingComplete: onEditingComplete,
      maxLength: maxLength,
      onChanged: onChanged,
      onFieldSubmitted: onSubmitted,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      obscureText: obscureText,
      enabled: enabled,
      readOnly: readOnly,
      onTap: onTap,
      // Emails, phones and passwords read left to right in Hebrew too.
      textDirection: forceLtr || obscureText || keyboardType == TextInputType.emailAddress || keyboardType == TextInputType.phone
          ? TextDirection.ltr : null,
      textAlign: Directionality.of(context) == TextDirection.rtl ? TextAlign.right : TextAlign.left,
      maxLines: maxLines,
      inputFormatters: inputFormatters,
      autofillHints: autofillHints,
      cursorColor: c.accentText,
      style: t.body.copyWith(color: enabled ? c.textPrimary : c.textDisabled),
      decoration: InputDecoration(
        hintText: hint,
        counterText: maxLength == null ? null : '',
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

/// A password: hidden, with an eye button that shows it.
class AppPasswordField extends StatefulWidget {
  final String label;
  final TextEditingController controller;
  final String? Function(String?)? validator;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final Iterable<String>? autofillHints;
  final String? semanticsId;
  const AppPasswordField({super.key, required this.label, required this.controller, this.validator, this.textInputAction,
    this.onSubmitted, this.autofillHints, this.semanticsId});

  @override
  State<AppPasswordField> createState() => _AppPasswordFieldState();
}

class _AppPasswordFieldState extends State<AppPasswordField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) => AppTextField(
    label: widget.label,
    controller: widget.controller,
    validator: widget.validator,
    textInputAction: widget.textInputAction,
    onSubmitted: widget.onSubmitted,
    autofillHints: widget.autofillHints,
    semanticsId: widget.semanticsId,
    obscureText: _hidden,
    forceLtr: true,
    prefixIcon: Icons.lock_outline_rounded,
    suffix: IconButton(
      tooltip: _hidden ? tr('הצג סיסמה', 'Show password') : tr('הסתר סיסמה', 'Hide password'),
      onPressed: () => setState(() => _hidden = !_hidden),
      icon: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: AppSize.icon),
    ),
  );
}
