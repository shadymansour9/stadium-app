import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../games/games_logic.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../theme/text_styles.dart';
import '../services/lang.dart';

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

  Widget _step(String id, IconData icon, VoidCallback? onTap) => Semantics(
    identifier: id,
    button: true,
    container: true,
    child: Material(
      color: onTap == null ? Colors.transparent : accentGreen.withValues(alpha: 0.12),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(width: 40, height: 40,
          child: Icon(icon, size: 20, color: onTap == null ? textTertiary : accentGreen)),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final each = splitPrice(widget.total, _n);
    return Semantics(
      identifier: 'price_split',
      container: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: spaceSm, vertical: 8),
        decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusMd), border: Border.all(color: borderColor)),
        child: Row(children: [
          Icon(Icons.groups_rounded, color: accentGreen, size: 22),
          const SizedBox(width: 8),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(tr('מחיר לשחקן', 'Price per player'), style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w700)),
            Text('₪$each', style: TextStyle(color: textPrimary, fontSize: 24, fontWeight: FontWeight.w700,
              fontFamily: kNumberFont, fontFamilyFallback: kNumberFontFallback, fontVariations: kNumberWeight, height: 1.1)),
          ])),
          _step('price_split_less', Icons.remove_rounded, _n > 1 ? () => setState(() => _n--) : null),
          SizedBox(width: 64, child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('$_n', textAlign: TextAlign.center, style: TextStyle(color: textPrimary, fontSize: 18, fontWeight: FontWeight.w900)),
            Text(tr('שחקנים', 'players'), textAlign: TextAlign.center, style: TextStyle(color: textSecondary, fontSize: 11)),
          ])),
          _step('price_split_more', Icons.add_rounded, _n < widget.maxPlayers ? () => setState(() => _n++) : null),
        ]),
      ),
    );
  }
}

/// Who's in a booking at a glance: a bar, "8/14 · 6 missing", and each
/// player's share once everyone comes (when the price is known).
Widget playersFill({required int have, required int max, int amount = 0}) {
  final missing = math.max(0, max - have);
  final share = splitPrice(amount, max);
  return Semantics(
    identifier: 'players_fill',
    container: true,
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        Text('$have/$max ${tr('שחקנים', 'players')}', style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w800)),
        const SizedBox(width: 6),
        Text(missing == 0 ? tr('· מלא ✓', '· full ✓') : tr('· חסרים $missing', '· $missing missing'),
          style: TextStyle(color: missing == 0 ? accentGreen : accentAmber, fontSize: 13, fontWeight: FontWeight.w800)),
        const Spacer(),
        if (share > 0)
          Text(tr('₪$share לשחקן', '₪$share a player'), style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w700)),
      ]),
      const SizedBox(height: 6),
      ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: LinearProgressIndicator(
          value: max <= 0 ? 0 : (have / max).clamp(0.0, 1.0),
          minHeight: 6,
          backgroundColor: borderColor,
          color: accentGreen,
        ),
      ),
    ]),
  );
}
