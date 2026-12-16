import 'package:flutter/material.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/lang.dart';

Widget appPrimaryButton({
  required String label,
  required VoidCallback? onPressed,
  IconData? icon,
  String? identifier,
}) {
  final button = SizedBox(
    width: double.infinity,
    height: 52,
    child: ElevatedButton.icon(
      onPressed: onPressed,
      icon: icon != null ? Icon(icon, size: 20) : const SizedBox.shrink(),
      label: Text(
        label,
        style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14, letterSpacing: isHebrew ? 0 : 1),
      ),
      style: ElevatedButton.styleFrom(
        backgroundColor: accentGreen,
        foregroundColor: bgColor, iconColor: bgColor,
        disabledBackgroundColor: borderColor,
        disabledForegroundColor: textTertiary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusLg)),
        elevation: 0,
      ),
    ),
  );
  return identifier == null ? button : Semantics(identifier: identifier, child: button);
}

Widget appToolButton({
  required IconData icon,
  required String label,
  VoidCallback? onTap,
}) {
  final enabled = onTap != null;
  return InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(radiusLg),
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(radiusLg),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: enabled ? accentGreen : textTertiary, size: 22),
          const SizedBox(height: spaceXs),
          Text(
            label,
            style: TextStyle(
              color: enabled ? textPrimary : textTertiary,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    ),
  );
}

Widget appStatCell(String value, String label, {Color? valueColor}) {
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        value,
        style: TextStyle(
          color: valueColor ?? accentGreen,
          fontSize: 28,
          fontWeight: FontWeight.w900,
        ),
      ),
      const SizedBox(height: spaceMicro),
      Text(
        label,
        style: TextStyle(
          color: textSecondary,
          fontSize: 10,
          letterSpacing: isHebrew ? 0 : 2,
          fontWeight: FontWeight.w700,
        ),
      ),
    ],
  );
}

Widget appCard({required Widget child, EdgeInsets? padding}) {
  return Container(
    padding: padding ?? const EdgeInsets.all(spaceMd),
    decoration: BoxDecoration(
      color: cardColor,
      borderRadius: BorderRadius.circular(radiusXl),
      border: Border.all(color: borderColor),
    ),
    child: child,
  );
}

Widget appBadge(String text, Color color) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.15),
      borderRadius: BorderRadius.circular(radiusXs),
      border: Border.all(color: color.withValues(alpha: 0.3)),
    ),
    child: Text(
      text,
      style: TextStyle(
        color: color,
        fontSize: 10,
        fontWeight: FontWeight.w800,
        letterSpacing: isHebrew ? 0 : 1,
      ),
    ),
  );
}

// ====================================================
// SECONDARY BUTTON (outlined green)
// ====================================================
Widget appSecondaryButton({
  required String label,
  required VoidCallback? onPressed,
  IconData? icon,
}) {
  return SizedBox(
    width: double.infinity,
    height: 48,
    child: OutlinedButton.icon(
      onPressed: onPressed,
      icon: icon != null ? Icon(icon, size: 18, color: accentGreen) : const SizedBox.shrink(),
      label: Text(
        label,
        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, letterSpacing: isHebrew ? 0 : 0.5, color: accentGreen),
      ),
      style: OutlinedButton.styleFrom(
        side: BorderSide(color: accentGreen, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusLg)),
        backgroundColor: cardColor,
      ),
    ),
  );
}

// ====================================================
// TERTIARY BUTTON (subtle, gray border)
// ====================================================
Widget appTertiaryButton({
  required String label,
  required VoidCallback? onPressed,
  IconData? icon,
}) {
  return SizedBox(
    width: double.infinity,
    height: 44,
    child: OutlinedButton.icon(
      onPressed: onPressed,
      icon: icon != null ? Icon(icon, size: 16, color: textSecondary) : const SizedBox.shrink(),
      label: Text(
        label,
        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: textPrimary),
      ),
      style: OutlinedButton.styleFrom(
        side: BorderSide(color: borderColor),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
        backgroundColor: bgSecondary,
      ),
    ),
  );
}

// ====================================================
// INPUT FIELD (text input with icon)
// ====================================================
Widget appTextField({
  required TextEditingController controller,
  required String label,
  String? hint,
  IconData? icon,
  bool obscure = false,
  TextInputType keyboardType = TextInputType.text,
  String? Function(String?)? validator,
  VoidCallback? onTap,
  bool readOnly = false,
  String? identifier,
  TextInputAction? textInputAction,
  ValueChanged<String>? onSubmitted,
}) {
  final field = TextFormField(
    controller: controller,
    obscureText: obscure,
    textInputAction: textInputAction,
    onFieldSubmitted: onSubmitted,
    keyboardType: keyboardType,
    textDirection: obscure || keyboardType == TextInputType.emailAddress || keyboardType == TextInputType.phone
        ? TextDirection.ltr
        : null,
    validator: validator,
    onTap: onTap,
    readOnly: readOnly,
    style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w500),
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: icon != null ? Icon(icon, color: textSecondary, size: 20) : null,
      labelStyle: TextStyle(color: textSecondary, fontSize: 13),
      hintStyle: TextStyle(color: textTertiary, fontSize: 13),
      filled: true,
      fillColor: cardColor,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(radiusMd),
        borderSide: BorderSide(color: borderColor),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(radiusMd),
        borderSide: BorderSide(color: borderColor),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(radiusMd),
        borderSide: BorderSide(color: accentGreen, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(radiusMd),
        borderSide: BorderSide(color: colorError),
      ),
    ),
  );
  return identifier == null
      ? field
      : Semantics(identifier: identifier, container: true, child: field);
}

// ====================================================
// SCREEN HEADER (page title with back button)
// ====================================================
Widget appScreenHeader(BuildContext context, String title, {String? subtitle, List<Widget>? actions}) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: spaceMd, vertical: spaceMd),
    decoration: BoxDecoration(
      color: bgColor,
      border: Border(bottom: BorderSide(color: borderColor)),
    ),
    child: Row(children: [
      IconButton(
        onPressed: () => Navigator.pop(context),
        icon: Icon(Icons.arrow_back, color: textPrimary, size: 22),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(),
      ),
      const SizedBox(width: spaceSm),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: TextStyle(color: textPrimary, fontSize: 18, fontWeight: FontWeight.w800)),
            if (subtitle != null) ...[
              const SizedBox(height: 2),
              Text(subtitle, style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w500)),
            ],
          ],
        ),
      ),
      if (actions != null) ...actions,
    ]),
  );
}

// ====================================================
// SECTION TITLE (section header with optional action)
// ====================================================
Widget appSectionTitle(String title, {String? action, VoidCallback? onActionTap, String? identifier}) {
  final widget = Padding(
    padding: const EdgeInsets.symmetric(horizontal: spaceXs, vertical: spaceSm),
    child: Row(children: [
      Expanded(
        child: Text(title, style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: isHebrew ? 0 : 1.5)),
      ),
      if (action != null)
        TextButton(
          onPressed: onActionTap,
          style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(50, 24)),
          child: Text(action, style: TextStyle(color: accentGreen, fontSize: 12, fontWeight: FontWeight.w700)),
        ),
    ]),
  );
  return identifier == null
      ? widget
      : Semantics(identifier: identifier, container: true, child: widget);
}

// ====================================================
// EMPTY STATE (when nothing to show)
// ====================================================
Widget appEmptyState({required IconData icon, required String title, String? subtitle, Widget? action}) {
  return Center(
    child: Padding(
      padding: const EdgeInsets.all(spaceXl),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 72, height: 72,
            decoration: BoxDecoration(
              color: cardColor,
              borderRadius: BorderRadius.circular(36),
              border: Border.all(color: borderColor),
            ),
            child: Icon(icon, color: textSecondary, size: 32),
          ),
          const SizedBox(height: spaceMd),
          Text(title, style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w700), textAlign: TextAlign.center),
          if (subtitle != null) ...[
            const SizedBox(height: spaceXs),
            Text(subtitle, style: TextStyle(color: textSecondary, fontSize: 13), textAlign: TextAlign.center),
          ],
          if (action != null) ...[
            const SizedBox(height: spaceLg),
            action,
          ],
        ],
      ),
    ),
  );
}

// ====================================================
// LIST TILE (list item, professional style)
// ====================================================
Widget appListTile({
  required IconData icon,
  required String title,
  String? subtitle,
  Widget? trailing,
  VoidCallback? onTap,
  Color? iconColor,
}) {
  return InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(radiusLg),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: spaceMd, vertical: spaceSm + 2),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(radiusLg),
        border: Border.all(color: borderColor),
      ),
      child: Row(children: [
        Container(
          width: 40, height: 40,
          decoration: BoxDecoration(
            color: (iconColor ?? accentGreen).withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: iconColor ?? accentGreen, size: 20),
        ),
        const SizedBox(width: spaceSm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w700)),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(subtitle, style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w500)),
              ],
            ],
          ),
        ),
        if (trailing != null) trailing,
      ]),
    ),
  );
}

// ====================================================
// CHIP (small filter/tag chip)
// ====================================================
Widget appChip(String label, {bool active = false, VoidCallback? onTap, IconData? icon}) {
  return InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(radiusXs),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: active ? accentGreen : cardColor,
        borderRadius: BorderRadius.circular(radiusXs),
        border: Border.all(color: active ? accentGreen : borderColor),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[
          Icon(icon, size: 14, color: active ? bgColor : textSecondary),
          const SizedBox(width: 5),
        ],
        Text(
          label,
          style: TextStyle(
            color: active ? bgColor : textPrimary,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ]),
    ),
  );
}

// ====================================================
// LOADING STATE
// ====================================================
Widget appLoading({String? message}) {
  return Center(
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        CircularProgressIndicator(color: accentGreen, strokeWidth: 2.5),
        if (message != null) ...[
          const SizedBox(height: spaceMd),
          Text(message, style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
        ],
      ],
    ),
  );
}
