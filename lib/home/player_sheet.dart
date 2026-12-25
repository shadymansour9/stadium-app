import 'package:flutter/material.dart';
import '../services/lang.dart';
import '../widgets/design/design.dart';
import 'match_pitch.dart';
import 'match_teams.dart';
import 'player_card.dart';
import 'player_stats.dart';

/// What the organizer picked in the sheet, besides a team to move to.
const String kSheetRemove = 'remove';
const String kSheetMissed = 'missed';
const String kSheetNotMissed = 'not_missed';
/// Anyone about another player: report, block, unblock.
const String kSheetReport = 'report';
const String kSheetBlock = 'block';
const String kSheetUnblock = 'unblock';

/// Tapping a player in the match room: who they are, their answer, the games
/// you played together (your own: all your games) and, for the booker, the
/// teams they can move to, taking them out of the game and, after it,
/// "didn't come"; for anyone about another player, report and block. Pops
/// with the picked team or one of the kSheet actions.
class PlayerSheet extends StatelessWidget {
  final String name;
  final bool isYou;
  final bool isBooker;
  final StatusBadge status;
  final String? team;
  final List<String> moveTo;
  final Future<PlayerStats>? stats;
  /// The organizer can take this player out of the game.
  final bool canRemove;
  /// After the game, the organizer marks them: null (can't), true (marked
  /// "didn't come"), false (not marked).
  final bool? missed;
  /// Report and block: null hides them (yourself, a guest); true when you
  /// already blocked this player ("בטל חסימה").
  final bool? blocked;
  const PlayerSheet({super.key, required this.name, required this.status, this.isYou = false, this.isBooker = false,
    this.team, this.moveTo = const [], this.stats, this.canRemove = false, this.missed, this.blocked});

  @override
  Widget build(BuildContext context) {
    final t = context.text;
    return SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        AppAvatar(name: name, size: AppSize.touch, color: team == null ? null : teamColor(team!)),
        const SizedBox(width: AppSpace.s12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('$name${isYou ? tr(' (אתה)', ' (you)') : ''}', style: t.h2, maxLines: 1, overflow: TextOverflow.ellipsis),
          if (team != null || isBooker)
            Text([if (team != null) teamName(team!), if (isBooker) tr('הזמין את המגרש', 'Booked the court')].join(' · '), style: t.label),
        ])),
        const SizedBox(width: AppSpace.s8),
        status,
      ]),
      if (stats != null) ...[
        const SizedBox(height: AppSpace.s20),
        Text(isYou ? tr('המשחקים שלך', 'Your games') : tr('משחקים ששיחקתם ביחד', 'Games you played together'), style: t.bodyStrong),
        const SizedBox(height: AppSpace.s12),
        FutureBuilder<PlayerStats>(
          future: stats,
          builder: (context, snap) => PlayerStatsView(stats: snap.data, failed: snap.hasError, together: !isYou)),
      ],
      if (moveTo.isNotEmpty) ...[
        const SizedBox(height: AppSpace.s20),
        Text(tr('להעביר ל...', 'Move to...'), style: t.label),
        for (final to in moveTo)
          Semantics(identifier: 'move_to_$to', button: true, container: true, child: ListTile(
            contentPadding: EdgeInsetsDirectional.zero,
            title: TeamDot(color: teamColor(to), label: to == kTeamC ? '${teamName(to)} · ${tr('הספסל', 'the bench')}' : teamName(to)),
            onTap: () => Navigator.pop(context, to),
          )),
      ],
      if (missed != null || canRemove) ...[
        const SizedBox(height: AppSpace.s20),
        Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
          if (missed == false)
            CompactButton(label: tr('לא הגיע', "Didn't come"), icon: Icons.person_off_outlined, danger: true,
              semanticsId: 'sheet_missed', onPressed: () => Navigator.pop(context, kSheetMissed)),
          if (missed == true)
            CompactButton(label: tr('ביטול הסימון "לא הגיע"', 'Undo "didn\'t come"'), icon: Icons.undo_rounded,
              semanticsId: 'sheet_not_missed', onPressed: () => Navigator.pop(context, kSheetNotMissed)),
          if (canRemove)
            CompactButton(label: tr('הוצא מהמשחק', 'Remove from the game'), icon: Icons.person_remove_outlined, danger: true,
              semanticsId: 'sheet_remove', onPressed: () => Navigator.pop(context, kSheetRemove)),
        ]),
      ],
      if (blocked != null && !isYou) ...[
        const SizedBox(height: AppSpace.s20),
        Divider(height: 1, color: context.colors.border),
        const SizedBox(height: AppSpace.s12),
        Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
          CompactButton(label: tr('דווח', 'Report'), icon: Icons.flag_outlined,
            semanticsId: 'sheet_report', onPressed: () => Navigator.pop(context, kSheetReport)),
          blocked!
              ? CompactButton(label: tr('בטל חסימה', 'Unblock'), icon: Icons.undo_rounded,
                  semanticsId: 'sheet_unblock', onPressed: () => Navigator.pop(context, kSheetUnblock))
              : CompactButton(label: tr('חסום', 'Block'), icon: Icons.block_rounded, danger: true,
                  semanticsId: 'sheet_block', onPressed: () => Navigator.pop(context, kSheetBlock)),
        ]),
      ],
    ]));
  }
}
