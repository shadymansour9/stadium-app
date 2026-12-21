import 'package:flutter/material.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';

// DESIGN.md 6: Primary / Secondary / Ghost / Danger buttons.

Widget _tagged(String? id, Widget child) =>
    id == null ? child : Semantics(identifier: id, button: true, container: true, child: child);

Widget _content(BuildContext context, String label, IconData? icon, Color fg, TextStyle style, {Widget? leading}) {
  final text = Text(label, style: style.copyWith(color: fg), maxLines: 1, overflow: TextOverflow.ellipsis);
  if (icon == null && leading == null) return text;
  return Row(mainAxisSize: MainAxisSize.min, children: [
    leading ?? Icon(icon, size: 20, color: fg),
    const SizedBox(width: AppSpace.s8),
    Flexible(child: text),
  ]);
}

/// Full width, 52 high, accent fill. [loading] keeps the size and shows a
/// small spinner; `onPressed: null` is the disabled look.
class PrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool loading;
  /// false: as wide as its content (e.g. side by side in a Row with Expanded).
  final bool expand;
  final String? semanticsId;
  /// Only for a brand's own button (brand_button.dart): its fill and text.
  final Color? fill;
  final Color? onFill;
  const PrimaryButton({super.key, required this.label, required this.onPressed, this.icon,
    this.loading = false, this.expand = true, this.semanticsId, this.fill, this.onFill});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final disabled = onPressed == null && !loading;
    final bg = disabled ? c.surfaceRaised : fill ?? c.accent;
    final fg = disabled ? c.textDisabled : onFill ?? c.onAccent;
    return _tagged(semanticsId, SizedBox(
      width: expand ? double.infinity : null,
      height: AppSize.button,
      child: FilledButton(
        onPressed: loading ? null : onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: bg,
          foregroundColor: fg,
          disabledBackgroundColor: bg,
          disabledForegroundColor: fg,
          elevation: 0,
          padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s20),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
        ),
        child: loading
            ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: fg))
            : _content(context, label, icon, fg, context.text.button),
      ),
    ));
  }
}

class _OutlineButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Widget? leading;
  final bool expand;
  final String? semanticsId;
  final Color fg;
  final Color line;
  const _OutlineButton({required this.label, required this.onPressed, this.icon, this.leading, required this.expand,
    this.semanticsId, required this.fg, required this.line});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = onPressed == null ? c.textDisabled : fg;
    return _tagged(semanticsId, SizedBox(
      width: expand ? double.infinity : null,
      height: AppSize.button,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: color,
          backgroundColor: Colors.transparent,
          side: BorderSide(color: onPressed == null ? c.border : line),
          padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s20),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
        ),
        child: _content(context, label, icon, color, context.text.button, leading: leading),
      ),
    ));
  }
}

/// 52 high, transparent, 1px border, primary text.
class SecondaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  /// Instead of [icon]: a brand's logo.
  final Widget? leading;
  final bool expand;
  final String? semanticsId;
  const SecondaryButton({super.key, required this.label, required this.onPressed, this.icon,
    this.leading, this.expand = true, this.semanticsId});

  @override
  Widget build(BuildContext context) => _OutlineButton(label: label, onPressed: onPressed, icon: icon, leading: leading,
    expand: expand, semanticsId: semanticsId, fg: context.colors.textPrimary, line: context.colors.border);
}

/// Like [SecondaryButton] in danger colours. Never a red fill.
class DangerButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool expand;
  final String? semanticsId;
  const DangerButton({super.key, required this.label, required this.onPressed, this.icon,
    this.expand = true, this.semanticsId});

  @override
  Widget build(BuildContext context) => _OutlineButton(label: label, onPressed: onPressed, icon: icon,
    expand: expand, semanticsId: semanticsId, fg: context.colors.danger, line: context.colors.danger);
}

/// Text link: no border, accent text (dark green on light).
class GhostButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final String? semanticsId;
  const GhostButton({super.key, required this.label, required this.onPressed, this.icon, this.semanticsId});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fg = onPressed == null ? c.textDisabled : c.accentText;
    return _tagged(semanticsId, TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: fg,
        minimumSize: const Size(AppSize.touch, AppSize.touch),
        padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sm)),
      ),
      child: _content(context, label, icon, fg, context.text.label.copyWith(fontWeight: FontWeight.w500)),
    ));
  }
}

/// Round 44px icon button with a 1px border (top bars: back, share).
class CircleIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final String? semanticsId;
  const CircleIconButton({super.key, required this.icon, required this.onPressed, this.tooltip, this.semanticsId});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return _tagged(semanticsId, SizedBox(
      width: AppSize.touch,
      height: AppSize.touch,
      child: Center(child: Material(
        color: Colors.transparent,
        shape: CircleBorder(side: BorderSide(color: c.border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox(width: 44, height: 44,
            child: Icon(icon, size: AppSize.icon, color: c.textPrimary, semanticLabel: tooltip)),
        ),
      )),
    ));
  }
}

/// 44 high, for a row of actions inside a card (call, paid, edit): neutral
/// border and text, or danger. [leading] is a brand's logo.
class CompactButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Widget? leading;
  final bool danger;
  final String? semanticsId;
  const CompactButton({super.key, required this.label, required this.onPressed, this.icon, this.leading,
    this.danger = false, this.semanticsId});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fg = onPressed == null ? c.textDisabled : danger ? c.danger : c.textPrimary;
    return _tagged(semanticsId, SizedBox(height: AppSize.slot, child: OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: fg,
        minimumSize: const Size(0, AppSize.slot),
        side: BorderSide(color: danger && onPressed != null ? c.danger : c.border),
        padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sm)),
      ),
      child: _content(context, label, icon, fg, context.text.label, leading: leading),
    )));
  }
}

/// The label over a group of choices, like the one over a text field.
class FieldLabel extends StatelessWidget {
  final String text;
  const FieldLabel(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(bottom: AppSpace.s8),
    child: Text(text, style: context.text.label),
  );
}

/// On a wide admin page a full-width button stops at 440 and starts where
/// the content does; on a phone it still fills the row. Two buttons side by
/// side get [pair].
class ButtonWidth extends StatelessWidget {
  static const double single = 440;
  static const double pair = 680;
  final Widget child;
  final double maxWidth;
  const ButtonWidth({super.key, required this.child, this.maxWidth = single});

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    heightFactor: 1,
    child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: child),
  );
}
