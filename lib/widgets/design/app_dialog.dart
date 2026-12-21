import 'package:flutter/material.dart';
import '../../services/lang.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';
import 'app_notice.dart';
import 'buttons.dart';
import 'status_badge.dart';

/// DESIGN.md 6: a form in a dialog. The title and the buttons stay in view
/// and the fields between them scroll. A failed save shows in [error], in
/// the dialog itself.
class AppFormDialog extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> children;
  final String submitLabel;
  final IconData? submitIcon;
  /// null: not ready to save yet.
  final VoidCallback? onSubmit;
  final bool busy;
  final String? error;
  final String? errorId;
  final String? submitId;
  final double maxWidth;
  const AppFormDialog({super.key, required this.title, this.subtitle, required this.children, required this.submitLabel,
    this.submitIcon, required this.onSubmit, this.busy = false, this.error, this.errorId, this.submitId, this.maxWidth = 460});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: AppSpace.s16, vertical: AppSpace.s24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(
          padding: const EdgeInsetsDirectional.symmetric(vertical: AppSpace.s20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: t.h2),
                if (subtitle != null) Text(subtitle!, style: t.label),
              ]),
            ),
            const SizedBox(height: AppSpace.s16),
            Flexible(child: SingleChildScrollView(
              padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: children),
            )),
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(AppSpace.s20, AppSpace.s16, AppSpace.s20, 0),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (error != null && error!.isNotEmpty) ...[
                  AppNotice(text: error!, tone: StatusTone.danger, icon: Icons.error_outline_rounded, semanticsId: errorId),
                  const SizedBox(height: AppSpace.s12),
                ],
                Row(children: [
                  Expanded(child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    style: TextButton.styleFrom(minimumSize: const Size(0, AppSize.button)),
                    child: Text(tr('ביטול', 'Cancel'), style: t.button.copyWith(color: c.textSecondary)),
                  )),
                  const SizedBox(width: AppSpace.s12),
                  Expanded(flex: 2, child: PrimaryButton(label: submitLabel, icon: submitIcon, loading: busy, onPressed: onSubmit, semanticsId: submitId)),
                ]),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
