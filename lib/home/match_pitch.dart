import 'package:flutter/material.dart';
import '../services/lang.dart';
import '../widgets/design/design.dart';
import 'match_teams.dart';

// ==================== MATCH PITCH ====================
// DESIGN.md 8: a drawn pitch, about 280 high. Team A stands on the start
// half (the right one in Hebrew), team B mirrored on the other. A small ball
// passes between the players; it rests on the centre spot when the device
// asks for less motion.

class MatchPitch extends StatefulWidget {
  /// Player ids in formation order (the first is the goalkeeper).
  final List<String> a;
  final List<String> b;
  /// id -> the short name under the circle.
  final Map<String, String> names;
  /// Voted MVP of the game (more than one on a tie).
  final List<String> mvp;
  final ValueChanged<String>? onPlayer;
  /// On the empty pitch, before the teams are drawn.
  final String? emptyText;
  /// The player looking: "אתה" on an accent pill instead of their name.
  final String? me;
  const MatchPitch({super.key, required this.a, required this.b, required this.names, this.mvp = const [],
    this.onPlayer, this.emptyText, this.me});

  static const double height = 280;

  @override
  State<MatchPitch> createState() => _MatchPitchState();
}

class _MatchPitchState extends State<MatchPitch> with SingleTickerProviderStateMixin {
  static const _pass = Duration(milliseconds: 1400);
  late final AnimationController _ball = AnimationController(vsync: this, duration: _pass);
  bool _still = false;

  /// Who the ball goes through: a few passes in one team, then the other.
  List<Offset> _route = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    _run();
  }

  @override
  void didUpdateWidget(MatchPitch old) {
    super.didUpdateWidget(old);
    _run();
  }

  void _run() {
    final n = widget.a.length + widget.b.length;
    if (_still || n < 2) {
      _ball.stop();
      _ball.value = 0;
      return;
    }
    final d = _pass * n;
    if (_ball.duration != d || !_ball.isAnimating) {
      _ball.duration = d;
      _ball.repeat();
    }
  }

  @override
  void dispose() {
    _ball.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.text;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Semantics(
      identifier: 'match_pitch',
      container: true,
      explicitChildNodes: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: SizedBox(height: MatchPitch.height, child: LayoutBuilder(builder: (context, box) {
          final w = box.maxWidth;
          // On its own half: A at the start side, B mirrored.
          Offset at(({double x, double y}) p, bool teamA) {
            final fromLeft = teamA == rtl ? 1 - p.x : p.x;
            return Offset(fromLeft * w, p.y * MatchPitch.height);
          }
          final spots = <(String, Offset, Color, double)>[];
          for (final (ids, teamA, color) in [(widget.a, true, TeamColors.a), (widget.b, false, TeamColors.b)]) {
            final f = formation(ids.length);
            for (var i = 0; i < ids.length; i++) {
              // Forwards of both teams meet at the halfway line: their names
              // get the room that's there.
              final room = f[i].x > 0.38 ? (1 - 2 * f[i].x) * w - 2 : 68.0;
              spots.add((ids[i], at(f[i], teamA), color, room.clamp(44.0, 68.0)));
            }
          }
          _route = [for (final s in spots) s.$2];
          return Stack(clipBehavior: Clip.none, children: [
            const Positioned.fill(child: MiniPitch(margin: AppSpace.s12)),
            if (spots.length >= 2)
              Positioned.fill(child: IgnorePointer(child: RepaintBoundary(child: CustomPaint(
                painter: _BallPainter(_ball, _route, still: _still))))),
            for (final (id, at, color, room) in spots)
              Positioned(
                left: at.dx - 34, top: at.dy - 24, width: 68,
                child: _Player(
                  name: widget.names[id] ?? '',
                  color: color,
                  mvp: widget.mvp.contains(id),
                  you: id == widget.me,
                  room: room,
                  onTap: widget.onPlayer == null ? null : () => widget.onPlayer!(id),
                ),
              ),
            if (widget.mvp.isNotEmpty)
              PositionedDirectional(top: AppSpace.s16, start: AppSpace.s16, child: Container(
                padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s8, vertical: AppSpace.s4),
                decoration: BoxDecoration(color: TeamColors.a, borderRadius: BorderRadius.circular(AppRadius.sm)),
                child: Text('MVP · ${widget.mvp.map((id) => widget.names[id] ?? '').join(', ')}',
                  style: t.caption.copyWith(color: TeamColors.onTeam)),
              )),
            if (spots.isEmpty && widget.emptyText != null)
              Positioned.fill(child: Center(child: Container(
                margin: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s32),
                padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s16, vertical: AppSpace.s12),
                decoration: BoxDecoration(color: AppColors.dark.bg.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(AppRadius.sm)),
                child: Text(widget.emptyText!, textAlign: TextAlign.center,
                  style: t.label.copyWith(color: AppColors.dark.textPrimary)),
              ))),
          ]);
        })),
      ),
    );
  }
}

/// A 34px circle with the initial and the name on a dark pill under it;
/// [you]: "אתה" on an accent pill.
class _Player extends StatelessWidget {
  final String name;
  final Color color;
  final bool mvp;
  final bool you;
  final double room;
  final VoidCallback? onTap;
  const _Player({required this.name, required this.color, required this.mvp, required this.room, this.you = false, this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
    button: onTap != null,
    label: [name, if (you) tr('אתה', 'you'), if (mvp) 'MVP'].join(', '),
    excludeSemantics: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        // A little air above the circle: a 48px target.
        SizedBox(height: 48, child: Center(child: AppAvatar(name: name, color: color, ring: mvp, size: mvp ? 40 : AppSize.avatar))),
        Transform.translate(offset: const Offset(0, -AppSpace.s4), child: Container(
          constraints: BoxConstraints(maxWidth: room),
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.s4, vertical: 1),
          decoration: BoxDecoration(color: you ? TeamColors.a : AppColors.dark.bg.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(6)),
          child: Text(you ? tr('אתה', 'You') : name, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: context.text.caption.copyWith(color: you ? TeamColors.onTeam : AppColors.dark.textPrimary)),
        )),
      ]),
    ),
  );
}

class _BallPainter extends CustomPainter {
  final Animation<double> t;
  final List<Offset> route;
  final bool still;
  _BallPainter(this.t, this.route, {required this.still}) : super(repaint: t);

  @override
  void paint(Canvas canvas, Size size) {
    var at = size.center(Offset.zero);
    if (!still && route.length > 1) {
      final pos = t.value * route.length;
      final step = pos.floor().clamp(0, route.length - 1);
      // It rests at a player's feet, then rolls to the next one.
      final k = Curves.easeInOutCubic.transform(((pos - step) / 0.7).clamp(0.0, 1.0));
      // Beside the circle, on the side of the pitch centre: never on a name.
      Offset feet(Offset p) => p + Offset(p.dx < size.width / 2 ? 22 : -22, 8);
      at = Offset.lerp(feet(route[step]), feet(route[(step + 1) % route.length]), k)!;
    }
    canvas.drawCircle(at, 4, Paint()..color = AppColors.dark.textPrimary);
    canvas.drawCircle(at, 4, Paint()
      ..color = AppColors.dark.bg
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1);
  }

  @override
  bool shouldRepaint(_BallPainter old) => old.route != route || old.still != still;
}

/// Above the pitch: Team A · "on the pitch" · Team B.
class PitchLegend extends StatelessWidget {
  const PitchLegend({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.text;
    return Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Flexible(child: TeamDot(color: TeamColors.a, label: teamName(kTeamA))),
      Expanded(child: Text(tr('על המגרש', 'On the pitch'), textAlign: TextAlign.center, style: t.caption)),
      Flexible(child: TeamDot(color: TeamColors.b, label: teamName(kTeamB))),
    ]);
  }
}

class TeamDot extends StatelessWidget {
  final Color color;
  final String label;
  const TeamDot({super.key, required this.color, required this.label});

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
    Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
    const SizedBox(width: AppSpace.s8),
    Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
      style: context.text.label.copyWith(color: context.colors.textPrimary))),
  ]);
}

String teamName(String t) => switch (t) {
  kTeamA => tr('קבוצה א׳', 'Team A'),
  kTeamB => tr('קבוצה ב׳', 'Team B'),
  _ => tr('קבוצה ג׳', 'Team C'),
};

Color teamColor(String t) => switch (t) {
  kTeamA => TeamColors.a,
  kTeamB => TeamColors.b,
  _ => TeamColors.c,
};
