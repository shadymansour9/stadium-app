import 'package:flutter/material.dart';
import '../services/catalog.dart';
import '../services/lang.dart';
import '../widgets/design/design.dart';
import 'player_stats.dart';

// ==================== PLAYER CARD ====================
// DESIGN.md 6. Who a player is and what they've played, from the games the
// app already has. Profile shows the full card; the match room shows the
// same numbers for the games you played together.

/// The full card: the player in the centre circle of a pitch, then the
/// numbers. [stats] is null while they load; [failed] when they can't.
class PlayerCard extends StatelessWidget {
  final String name;
  final String? photoUrl;
  final String city;
  final PlayerStats? stats;
  final bool failed;
  final Widget? badge;
  const PlayerCard({super.key, required this.name, this.photoUrl, this.city = '', this.stats, this.failed = false, this.badge});

  @override
  Widget build(BuildContext context) {
    final t = context.text;
    final about = [if (city.isNotEmpty) city, for (final s in stats?.sports ?? const <String>[]) sportLabel(s)].join(' · ');
    return StadiumCard(
      semanticsId: 'player_card',
      padding: EdgeInsetsDirectional.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(height: 128, child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.md)),
          child: Stack(alignment: Alignment.center, children: [
            const Positioned.fill(child: MiniPitch(margin: AppSpace.s12)),
            AppAvatar(name: name, size: 80, photoUrl: photoUrl),
          ]),
        )),
        Padding(padding: const EdgeInsetsDirectional.fromSTEB(AppSpace.card, AppSpace.s16, AppSpace.card, 0), child: Column(children: [
          Text(name, style: t.h1, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis),
          if (about.isNotEmpty) Text(about, style: t.label, textAlign: TextAlign.center),
          if (badge != null) ...[const SizedBox(height: AppSpace.s12), badge!],
        ])),
        Padding(padding: const EdgeInsetsDirectional.all(AppSpace.card), child: PlayerStatsView(stats: stats, failed: failed)),
      ]),
    );
  }
}

/// Games, MVP and attendance in one row, then the favorite court and who
/// they play with most.
class PlayerStatsView extends StatelessWidget {
  final PlayerStats? stats;
  final bool failed;
  /// The numbers are about games you and this player were both in.
  final bool together;
  const PlayerStatsView({super.key, required this.stats, this.failed = false, this.together = false});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    if (failed) {
      return Text(tr('הנתונים לא נטענו. נסה שוב מאוחר יותר.', "The numbers didn't load. Try again later."),
        style: t.label, textAlign: TextAlign.center);
    }
    final s = stats;
    if (s == null) return const Skeleton.card(height: 64);
    if (together && s.games == 0 && s.promised == 0) {
      return Text(tr('עוד לא סיימתם משחק ביחד.', "You haven't finished a game together yet."), style: t.label);
    }
    Widget number(String id, String value, String label) => Expanded(child: Semantics(
      identifier: id,
      container: true,
      child: Column(children: [
        Text(value, style: t.display.tabular, textDirection: TextDirection.ltr),
        Text(label, style: t.label, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis),
      ]),
    ));
    final line = SizedBox(height: AppSpace.s32, child: VerticalDivider(width: 1, thickness: 1, color: c.border));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        number('stat_games', '${s.games}', together ? tr('משחקים ביחד', 'Together') : tr('משחקים', 'Games')),
        line,
        number('stat_mvp', s.mvp == null ? '—' : '${s.mvp}', 'MVP'),
        line,
        number('stat_attendance', s.attendance == null ? '—' : '${s.attendance}%', tr('הגעה', 'Attendance')),
      ]),
      if (s.venue != null) ...[
        const SizedBox(height: AppSpace.s16),
        Divider(height: 1, thickness: 1, color: c.border),
        const SizedBox(height: AppSpace.s16),
        Row(children: [
          Text(tr('מגרש מועדף', 'Favorite court'), style: t.label),
          const SizedBox(width: AppSpace.s12),
          Expanded(child: Text(s.venue!, style: t.bodyStrong, textAlign: TextAlign.end, maxLines: 1, overflow: TextOverflow.ellipsis)),
        ]),
      ],
      if (s.teammates.isNotEmpty) ...[
        const SizedBox(height: AppSpace.s16),
        Text(together ? tr('הכי הרבה איתכם', 'Most often with you') : tr('הכי הרבה משחקים איתך', 'Plays with you most'), style: t.label),
        const SizedBox(height: AppSpace.s12),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < 3; i++)
            Expanded(child: i >= s.teammates.length ? const SizedBox.shrink() : Column(children: [
              AppAvatar(name: s.teammates[i].$1),
              const SizedBox(height: AppSpace.s4),
              Text(s.teammates[i].$1, style: t.label.copyWith(color: c.textPrimary), maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(s.teammates[i].$2 == 1 ? tr('משחק אחד', '1 game') : tr('${s.teammates[i].$2} משחקים', '${s.teammates[i].$2} games'),
                style: t.caption),
            ])),
        ]),
      ],
      const SizedBox(height: AppSpace.s16),
      Text(!together && s.games == 0
          ? tr('הכרטיס יתמלא אחרי המשחק הראשון שלך.', 'Your card fills up after your first game.')
          : s.attendance == null
              ? tr('אחוז ההגעה יופיע אחרי ${PlayerStats.minPromised} משחקים שאושרה בהם הגעה.', 'Attendance shows after ${PlayerStats.minPromised} games with a "coming" answer.')
              : tr('הגעה: מתוך המשחקים שאושרה בהם הגעה.', 'Attendance: out of the games answered "coming".'),
        style: t.caption, textAlign: TextAlign.center),
    ]);
  }
}
