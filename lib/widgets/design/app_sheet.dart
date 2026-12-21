import 'package:flutter/material.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';

/// DESIGN.md 6: a bottom sheet on surface, radius lg on the top corners,
/// a 4x36 grab handle in border. [title] adds an h2 at the start.
Future<T?> showAppSheet<T>(BuildContext context, {String? title, required WidgetBuilder builder}) {
  final c = context.colors;
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    // The handle's colour and 4x36 size come from the theme (bottomSheetTheme).
    backgroundColor: c.surface,
    elevation: 0,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.lg))),
    builder: (ctx) => SafeArea(top: false, child: Padding(
      padding: EdgeInsetsDirectional.fromSTEB(AppSpace.screen, 0, AppSpace.screen,
        AppSpace.s20 + MediaQuery.of(ctx).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (title != null) ...[
          Text(title, style: ctx.text.h2),
          const SizedBox(height: AppSpace.s16),
        ],
        Flexible(child: builder(ctx)),
      ]),
    )),
  );
}
