import 'package:flutter/material.dart';
import '../services/lang.dart';
import '../widgets/design/design.dart';
import 'match_pitch.dart';
import 'match_teams.dart';
import 'player_card.dart';
import 'player_stats.dart';

/// Tapping a player in the match room: who they are, their answer, the games
/// you played together (your own: all your games) and, for the booker, the
/// teams they can move to. Pops with the picked team.
class PlayerSheet extends StatelessWidget {
  final String name;
  final bool isYou;
  final bool isBooker;
  final StatusBadge status;
  final String? team;
  final List<String> moveTo;
  final Future<PlayerStats>? stats;
  const PlayerSheet({super.key, required this.name, required this.status, this.isYou = false, this.isBooker = false,
    this.team, this.moveTo = const [], this.stats});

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
    ]));
  }
}
