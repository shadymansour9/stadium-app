import 'package:flutter/material.dart';
import '../../theme/app_colors.dart';

/// A drawn pitch (DESIGN.md 8: #15301F, white lines at 22%, faint vertical
/// stripes): the cover for courts without a photo. [boxes] adds the
/// penalty boxes; small thumbnails can leave them out.
class MiniPitch extends StatelessWidget {
  final bool boxes;
  /// Between the edge and the side lines; by default a tenth of the height.
  final double? margin;
  const MiniPitch({super.key, this.boxes = true, this.margin});

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _MiniPitchPainter(boxes, margin), child: const SizedBox.expand());
}

class _MiniPitchPainter extends CustomPainter {
  final bool boxes;
  final double? margin;
  const _MiniPitchPainter(this.boxes, this.margin);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    canvas.drawRect(Offset.zero & size, Paint()..color = TeamColors.pitch);
    final stripe = Paint()..color = Colors.white.withValues(alpha: 0.025);
    const bands = 8;
    for (var i = 0; i < bands; i += 2) {
      canvas.drawRect(Rect.fromLTWH(w * i / bands, 0, w / bands, h), stripe);
    }
    final line = Paint()
      ..color = Colors.white.withValues(alpha: 0.22)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final m = margin ?? (w < h ? w : h) * 0.1;
    final field = Rect.fromLTRB(m, m, w - m, h - m);
    canvas.drawRect(field, line);
    // Portrait thumbnails run the pitch top to bottom.
    final portrait = h > w * 1.1;
    final c = field.center;
    if (portrait) {
      canvas.drawLine(Offset(field.left, c.dy), Offset(field.right, c.dy), line);
    } else {
      canvas.drawLine(Offset(c.dx, field.top), Offset(c.dx, field.bottom), line);
    }
    canvas.drawCircle(c, (portrait ? field.width : field.height) * 0.2, line);
    if (!boxes) return;
    if (portrait) {
      final bw = field.width * 0.5, bh = field.height * 0.12;
      canvas.drawRect(Rect.fromLTWH(c.dx - bw / 2, field.top, bw, bh), line);
      canvas.drawRect(Rect.fromLTWH(c.dx - bw / 2, field.bottom - bh, bw, bh), line);
    } else {
      final bh = field.height * 0.5, bw = field.width * 0.1;
      canvas.drawRect(Rect.fromLTWH(field.left, c.dy - bh / 2, bw, bh), line);
      canvas.drawRect(Rect.fromLTWH(field.right - bw, c.dy - bh / 2, bw, bh), line);
    }
  }

  @override
  bool shouldRepaint(_MiniPitchPainter old) => old.boxes != boxes || old.margin != margin;
}
