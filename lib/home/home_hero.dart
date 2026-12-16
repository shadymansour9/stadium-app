import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/lang.dart';

// ==================== HOME HERO ====================
// The top of the player's home: a pitch drawn in code where a ball moves
// between players (light, no video), the headline and "find a court".
// Nothing here is real data: no "live" scores, just the mood.

class HomeHero extends StatelessWidget {
  final String? firstName;
  final VoidCallback onFind;
  const HomeHero({super.key, this.firstName, required this.onFind});

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final mobile = width < 700;
    final hour = DateTime.now().hour;
    final evening = hour >= 17 || hour < 4;
    final name = (firstName ?? '').trim();
    return Semantics(
      identifier: 'home_hero',
      container: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: SizedBox(
          height: mobile ? 310 : 330,
          child: Stack(fit: StackFit.expand, children: [
            const RepaintBoundary(child: AnimatedPitch()),
            // Darker at the bottom so the text reads on any frame.
            DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
              begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [Colors.black.withValues(alpha: 0), Colors.black.withValues(alpha: 0.55)],
              stops: const [0.5, 1],
            ))),
            Padding(
              padding: EdgeInsets.all(mobile ? spaceMd : spaceLg),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (name.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(20)),
                    child: Text(tr('היי $name', 'Hi $name'),
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                  ),
                const Spacer(),
                Text(evening ? tr('הערב משחקים.', 'Tonight we play.') : tr('היום משחקים.', 'Today we play.'),
                  style: TextStyle(color: Colors.white, fontSize: mobile ? 30 : 38, fontWeight: FontWeight.w900, height: 1.1)),
                const SizedBox(height: 4),
                Text(tr('המגרש שלך. הקבוצה שלך. המשחק שלך.', 'Your pitch. Your team. Your game.'),
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: spaceSm),
                Semantics(
                  identifier: 'home_find_court',
                  button: true,
                  container: true,
                  child: SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      onPressed: onFind,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accentGreen,
                        foregroundColor: onAccent,
                        elevation: 0,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      child: Text(tr('מצא מגרש עכשיו', 'Find a court now'),
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                    ),
                  ),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// The hero's lime: the brand accent of the dark look, also in light mode
/// (the hero is always a night pitch).
const Color kBrandLime = TeamColors.a;

/// A night pitch where the ball is passed around. Still when the device
/// asks for less motion.
class AnimatedPitch extends StatefulWidget {
  const AnimatedPitch({super.key});
  @override
  State<AnimatedPitch> createState() => _AnimatedPitchState();
}

class _AnimatedPitchState extends State<AnimatedPitch> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 16));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _c.stop();
      _c.value = 0.3;
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _PitchPainter(_c));
}

class _PitchPainter extends CustomPainter {
  final Animation<double> t;
  _PitchPainter(this.t) : super(repaint: t);

  // Where the passes go (0..1 of the pitch): the lime team plays it around
  // and finishes in the goal on the right, then it starts again.
  static const _team = [
    Offset(0.10, 0.50), Offset(0.27, 0.28), Offset(0.30, 0.74), Offset(0.48, 0.45),
    Offset(0.62, 0.22), Offset(0.70, 0.70), Offset(0.84, 0.40),
  ];
  static const _others = [
    Offset(0.90, 0.50), Offset(0.74, 0.30), Offset(0.76, 0.62), Offset(0.58, 0.55),
    Offset(0.42, 0.20), Offset(0.40, 0.80),
  ];
  static const _route = [0, 1, 3, 2, 3, 4, 6, 5, 6];

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final v = t.value;

    // Grass with mowing stripes.
    canvas.drawRect(Offset.zero & size, Paint()..shader = const LinearGradient(
      begin: Alignment.topCenter, end: Alignment.bottomCenter,
      colors: [Color(0xFF0C1A10), Color(0xFF15301C)],
    ).createShader(Offset.zero & size));
    final stripe = Paint()..color = Colors.white.withValues(alpha: 0.025);
    const bands = 10;
    for (var i = 0; i < bands; i += 2) {
      canvas.drawRect(Rect.fromLTWH(w * i / bands, 0, w / bands, h), stripe);
    }

    // Floodlights, breathing slowly.
    final glow = 0.16 + 0.05 * math.sin(v * math.pi * 4);
    for (final x in [0.12, 0.88]) {
      canvas.drawCircle(Offset(w * x, -h * 0.05), h * 0.9, Paint()..shader = RadialGradient(
        colors: [Colors.white.withValues(alpha: glow), Colors.white.withValues(alpha: 0)],
      ).createShader(Rect.fromCircle(center: Offset(w * x, -h * 0.05), radius: h * 0.9)));
    }

    // Lines.
    final line = Paint()
      ..color = Colors.white.withValues(alpha: 0.22)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    // The pitch takes the top part; the headline sits on the grass below.
    final m = h * 0.06;
    var field = Rect.fromLTRB(m * 1.6, m, w - m * 1.6, h * 0.54);
    // On a wide screen keep the pitch's shape, centred.
    final maxW = field.height * 2.3;
    if (field.width > maxW) field = Rect.fromCenter(center: field.center, width: maxW, height: field.height);
    final c = field.center;
    final fh = field.height;
    canvas.drawRect(field, line);
    canvas.drawLine(Offset(w / 2, field.top), Offset(w / 2, field.bottom), line);
    canvas.drawCircle(c, fh * 0.2, line);
    canvas.drawCircle(c, 2, Paint()..color = Colors.white.withValues(alpha: 0.3));
    final boxH = fh * 0.56, boxW = field.width * 0.10;
    canvas.drawRect(Rect.fromLTWH(field.left, c.dy - boxH / 2, boxW, boxH), line);
    canvas.drawRect(Rect.fromLTWH(field.right - boxW, c.dy - boxH / 2, boxW, boxH), line);
    final goalH = fh * 0.24, goalD = m * 0.7;
    canvas.drawRect(Rect.fromLTWH(field.right, c.dy - goalH / 2, goalD, goalH), line);
    canvas.drawRect(Rect.fromLTWH(field.left - goalD, c.dy - goalH / 2, goalD, goalH), line);

    Offset at(Offset p) => Offset(field.left + p.dx * field.width, field.top + p.dy * field.height);
    final bob = math.sin(v * math.pi * 8);

    // Players: the lime team and the others, moving a little.
    for (var i = 0; i < _others.length; i++) {
      final p = at(_others[i]) + Offset(0, bob * 2 * (i.isEven ? 1 : -1));
      canvas.drawCircle(p, 5, Paint()..color = Colors.white.withValues(alpha: 0.35));
    }
    for (var i = 0; i < _team.length; i++) {
      final p = at(_team[i]) + Offset(0, bob * 2 * (i.isEven ? -1 : 1));
      canvas.drawCircle(p, 9, Paint()..color = kBrandLime.withValues(alpha: 0.12));
      canvas.drawCircle(p, 5, Paint()..color = kBrandLime.withValues(alpha: 0.85));
    }

    // The ball: one pass per step, easing in and out, then a shot.
    final steps = _route.length; // the last step is the shot into the goal
    final pos = v * steps;
    final step = pos.floor().clamp(0, steps - 1);
    final k = Curves.easeInOutCubic.transform(pos - step);
    final from = at(_team[_route[step]]);
    final to = step == steps - 1 ? Offset(field.right + goalD * 0.6, c.dy) : at(_team[_route[step + 1]]);
    final ball = Offset.lerp(from, to, k)!;

    // A short lime trail behind it.
    final trail = Paint()
      ..shader = LinearGradient(colors: [kBrandLime.withValues(alpha: 0), kBrandLime.withValues(alpha: 0.55)])
          .createShader(Rect.fromPoints(from, ball))
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    final tail = Offset.lerp(from, ball, 0.55)!;
    if ((ball - tail).distance > 2) canvas.drawLine(tail, ball, trail);

    canvas.drawCircle(ball + const Offset(1.5, 2.5), 5.5, Paint()..color = Colors.black.withValues(alpha: 0.35));
    canvas.drawCircle(ball, 5.5, Paint()..color = Colors.white);
    final spin = v * math.pi * 40;
    final seam = Paint()..color = const Color(0xFF1B1E1B);
    canvas.drawCircle(ball + Offset(math.cos(spin), math.sin(spin)) * 2.2, 1.5, seam);
    canvas.drawCircle(ball + Offset(math.cos(spin + 2.4), math.sin(spin + 2.4)) * 2.6, 1.1, seam);
  }

  @override
  bool shouldRepaint(_PitchPainter old) => false;
}
