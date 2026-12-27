import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../games/games_logic.dart';
import '../services/lang.dart';
import '../widgets/design/design.dart';

// ==================== PRICE PER PLAYER ====================
// "₪400 for 14 players = ₪29 each": a calculator only, nobody is charged.

class PriceSplitRow extends StatefulWidget {
  final int total;
  final int players;
  final int maxPlayers;
  const PriceSplitRow({super.key, required this.total, required this.players, required this.maxPlayers});

  @override
  State<PriceSplitRow> createState() => _PriceSplitRowState();
}

class _PriceSplitRowState extends State<PriceSplitRow> {
  late int _n = widget.players.clamp(1, math.max(1, widget.maxPlayers));

  @override
  void didUpdateWidget(PriceSplitRow old) {
    super.didUpdateWidget(old);
    if (old.maxPlayers != widget.maxPlayers) _n = _n.clamp(1, math.max(1, widget.maxPlayers));
  }

  Widget _step(String id, IconData icon, VoidCallback? onTap) {
    final c = context.colors;
    return Semantics(
      identifier: id,
      button: true,
      container: true,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: 40, height: 40,
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: c.border)),
          child: Icon(icon, size: 20, color: onTap == null ? c.textDisabled : c.textPrimary),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.text;
    final each = splitPrice(widget.total, _n);
    return Semantics(
      identifier: 'price_split',
      container: true,
      child: StadiumCard(
        padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s16, vertical: AppSpace.s12),
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(tr('מחיר לשחקן', 'Price per player'), style: t.label),
            Text('₪$each', style: t.h1.tabular),
          ])),
          _step('price_split_less', Icons.remove_rounded, _n > 1 ? () => setState(() => _n--) : null),
          SizedBox(width: 64, child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('$_n', textAlign: TextAlign.center, style: t.h2.tabular),
            Text(tr('שחקנים', 'players'), textAlign: TextAlign.center, style: t.caption),
          ])),
          _step('price_split_more', Icons.add_rounded, _n < widget.maxPlayers ? () => setState(() => _n++) : null),
        ]),
      ),
    );
  }
}

/// Who's in a booking at a glance: a bar, "8/14 · 6 missing", and each
/// player's share once everyone comes (when the price is known).
/// Once the game is [over] nobody is "missing" any more. With players
/// [waiting] for a spot, every spot is held: "3 waiting" instead.
Widget playersFill({required int have, required int max, int amount = 0, bool over = false, int waiting = 0}) {
  final missing = math.max(0, max - have);
  final share = splitPrice(amount, max);
  return Builder(builder: (context) {
  final c = context.colors;
  final t = context.text;
  return Semantics(
    identifier: 'players_fill',
    container: true,
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        Expanded(child: Text.rich(TextSpan(children: [
          TextSpan(text: '$have/$max ${tr('שחקנים', 'players')}', style: t.label.tabular.copyWith(color: c.textPrimary)),
          if (!over && waiting > 0)
            TextSpan(text: tr(' · $waiting בהמתנה', ' · $waiting waiting'), style: t.label.copyWith(color: c.warning))
          else if (!over) TextSpan(text: missing == 0 ? tr(' · מלא', ' · full') : tr(' · חסרים $missing', ' · $missing missing'),
            style: t.label.copyWith(color: missing == 0 ? c.accentText : c.warning)),
        ]))),
        if (share > 0) Text(tr('₪$share לשחקן', '₪$share a player'), style: t.label.tabular),
      ]),
      const SizedBox(height: AppSpace.s8),
      ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.full),
        child: LinearProgressIndicator(
          value: max <= 0 ? 0 : (have / max).clamp(0.0, 1.0),
          minHeight: 4,
          backgroundColor: c.surfaceRaised,
          color: c.accentText,
        ),
      ),
    ]),
  );
  });
}
