import 'package:flutter/material.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';

class AppSegment<T> {
  final T value;
  final String label;
  final String? semanticsId;
  const AppSegment(this.value, this.label, {this.semanticsId});
}

/// DESIGN.md 6: one choice out of two or three (RSVP, Upcoming / Past). A
/// surface track, 52 high; the selected segment has the accent fill.
class AppSegmented<T> extends StatelessWidget {
  final List<AppSegment<T>> segments;
  /// null: nothing picked yet.
  final T? selected;
  /// null: waiting (saving), no taps.
  final ValueChanged<T>? onChanged;
  const AppSegmented({super.key, required this.segments, required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Container(
      height: AppSize.button,
      padding: const EdgeInsetsDirectional.all(AppSpace.s4),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: c.border),
      ),
      child: Row(children: [
        for (final s in segments)
          Expanded(child: Semantics(
            identifier: s.semanticsId,
            container: true,
            button: true,
            selected: s.value == selected,
            child: InkWell(
              onTap: onChanged == null ? null : () => onChanged!(s.value),
              borderRadius: BorderRadius.circular(AppSpace.s12),
              child: AnimatedContainer(
                duration: AppMotion.fast,
                curve: AppMotion.curve,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: s.value == selected ? c.accent : Colors.transparent,
                  borderRadius: BorderRadius.circular(AppSpace.s12),
                ),
                child: Text(s.label, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: t.button.copyWith(color: s.value == selected ? c.onAccent : c.textSecondary)),
              ),
            ),
          )),
      ]),
    );
  }
}

/// [AppSegmented] from (value, label) pairs, for forms. Each option's
/// identifier is `choice_<value>`.
class AppChoice<T> extends StatelessWidget {
  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T> onPick;
  const AppChoice(this.options, this.selected, this.onPick, {super.key});

  @override
  Widget build(BuildContext context) => AppSegmented<T>(
    segments: [for (final (v, label) in options) AppSegment(v, label, semanticsId: 'choice_$v')],
    selected: selected,
    onChanged: onPick,
  );
}
