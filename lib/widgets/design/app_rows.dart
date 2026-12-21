import 'package:flutter/material.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_text.dart';
import '../../theme/app_theme.dart';
import 'stadium_card.dart';

/// DESIGN.md 6: several rows (details, menu items, switches) in one card,
/// a 1px line between them. Nulls are skipped: `phone.isEmpty ? null : …`.
class RowGroup extends StatelessWidget {
  final List<Widget?> children;
  const RowGroup({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    final rows = children.whereType<Widget>().toList();
    if (rows.isEmpty) return const SizedBox.shrink();
    return StadiumCard(padding: EdgeInsetsDirectional.zero, child: ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.md - 1),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) Divider(height: 1, thickness: 1, color: context.colors.border),
          rows[i],
        ],
      ]),
    ));
  }
}

/// One row of a [RowGroup]: icon, title, an optional second line and an
/// end widget. With [onTap] it shows the "go in" arrow (it flips in RTL).
class AppRow extends StatelessWidget {
  final IconData? icon;
  /// Instead of [icon]: an avatar, a logo, a picture.
  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool danger;
  final String? semanticsId;
  const AppRow({super.key, this.icon, this.leading, required this.title, this.subtitle, this.trailing, this.onTap,
    this.danger = false, this.semanticsId});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final fg = danger ? c.danger : c.textPrimary;
    final row = InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: AppSize.button),
        child: Padding(
          padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.card, vertical: AppSpace.s12),
          child: Row(children: [
            if (leading != null) ...[leading!, const SizedBox(width: AppSpace.s12)]
            else if (icon != null) ...[
              Icon(icon, size: AppSize.icon, color: danger ? c.danger : c.textSecondary),
              const SizedBox(width: AppSpace.s12),
            ],
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(title, style: t.bodyStrong.copyWith(color: fg)),
              if (subtitle != null && subtitle!.isNotEmpty) Text(subtitle!, style: t.label),
            ])),
            if (trailing != null) ...[const SizedBox(width: AppSpace.s8), trailing!]
            else if (onTap != null && !danger) ...[
              const SizedBox(width: AppSpace.s8),
              Icon(Icons.arrow_forward_ios_rounded, size: 14, color: c.textSecondary),
            ],
          ]),
        ),
      ),
    );
    final material = Material(type: MaterialType.transparency, child: row);
    return semanticsId == null ? material
        : Semantics(identifier: semanticsId, container: true, button: onTap != null, child: material);
  }
}

/// "Phone  050-…": the label on one side, the value on the other. Values
/// that read left to right (phone, email) keep their order in Hebrew.
class InfoRow extends StatelessWidget {
  final String label;
  final String value;
  final IconData? icon;
  final bool ltr;
  const InfoRow({super.key, required this.label, required this.value, this.icon, this.ltr = false});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: AppSize.touch),
      child: Padding(
        padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.card, vertical: AppSpace.s12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (icon != null) ...[
            Icon(icon, size: AppSize.icon, color: c.textSecondary),
            const SizedBox(width: AppSpace.s12),
          ],
          Text(label, style: t.body.copyWith(color: c.textSecondary)),
          const SizedBox(width: AppSpace.s16),
          Expanded(child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Text(value, style: t.bodyStrong.tabular, textAlign: TextAlign.end,
              textDirection: ltr ? TextDirection.ltr : null),
          )),
        ]),
      ),
    );
  }
}

/// A setting that is on or off.
class SwitchRow extends StatelessWidget {
  final String title;
  final String? subtitle;
  final IconData? icon;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticsId;
  const SwitchRow({super.key, required this.title, this.subtitle, this.icon, required this.value, required this.onChanged,
    this.semanticsId});

  @override
  Widget build(BuildContext context) {
    final row = AppRow(icon: icon, title: title, subtitle: subtitle,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      trailing: Switch(value: value, onChanged: onChanged));
    return semanticsId == null ? row : Semantics(identifier: semanticsId, container: true, toggled: value, child: row);
  }
}
