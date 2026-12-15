import 'package:flutter/material.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/lang.dart';

Widget choiceLabel(String text) => Padding(
  padding: const EdgeInsets.only(bottom: 6),
  child: Text(text, style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w800)),
);

/// Big tap targets in one row; the chosen one is filled green.
Widget choiceRow<T>(List<(T, String)> options, T selected, ValueChanged<T> onPick) {
  return Row(children: [
    for (var i = 0; i < options.length; i++) ...[
      if (i > 0) const SizedBox(width: spaceSm),
      Expanded(child: Semantics(
        identifier: 'choice_${options[i].$1}',
        button: true,
        selected: options[i].$1 == selected,
        child: InkWell(
          borderRadius: BorderRadius.circular(radiusMd),
          onTap: () => onPick(options[i].$1),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            height: 50,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: options[i].$1 == selected ? accentGreen.withValues(alpha: 0.18) : cardColor,
              borderRadius: BorderRadius.circular(radiusMd),
              border: Border.all(
                color: options[i].$1 == selected ? accentGreen : borderColor,
                width: options[i].$1 == selected ? 2 : 1,
              ),
            ),
            child: Text(options[i].$2,
              style: TextStyle(
                color: options[i].$1 == selected ? accentGreen : textPrimary,
                fontSize: 14, fontWeight: FontWeight.w800)),
          ),
        ),
      )),
    ],
  ]);
}


Widget adminActionButton(String id, IconData icon, String label, Color color, VoidCallback onTap) => Semantics(
      identifier: id,
      button: true,
      container: true,
      child: OutlinedButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 18, color: color),
        label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(color: color, fontSize: 13, fontWeight: FontWeight.w800)),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
          side: BorderSide(color: color.withValues(alpha: 0.45)),
          backgroundColor: color.withValues(alpha: 0.06),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
        ),
      ),
    );

Widget adminStatTile(String value, String label, IconData icon, Color color) => Container(
      padding: const EdgeInsets.all(spaceMd),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(radiusLg),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(children: [
        Icon(icon, color: color, size: 28),
        const SizedBox(width: spaceSm),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(value, style: TextStyle(color: textPrimary, fontSize: 22, fontWeight: FontWeight.w900)),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w600)),
          ]),
        ),
      ]),
    );

/// A short line under a tab's title that says, in plain words, what it is for.
Widget adminHint(String text) => Container(
      padding: const EdgeInsets.all(spaceSm),
      decoration: BoxDecoration(
        color: colorInfo.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(radiusMd),
        border: Border.all(color: colorInfo.withValues(alpha: 0.25)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.lightbulb_outline, color: colorInfo, size: 18),
        const SizedBox(width: spaceXs),
        Expanded(child: Text(text, style: TextStyle(color: textPrimary, fontSize: 13, height: 1.4))),
      ]),
    );

Widget secTitle(String t) => Text(t, style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 3));

Widget errBox(String msg) => Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: Colors.red.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.red.withValues(alpha: 0.3))),
  child: Row(children: [const Icon(Icons.error_outline, color: Colors.red, size: 16), const SizedBox(width: 8), Expanded(child: Text(msg, style: const TextStyle(color: Colors.red, fontSize: 13)))]));