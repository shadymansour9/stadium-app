import 'package:flutter/material.dart';
import '../theme/colors.dart';

// ==================== SPLASH ====================
/// The app's logo (same picture as the launcher icon).
class AppLogo extends StatelessWidget {
  final double size;
  final double radius;
  final bool glow;
  const AppLogo({super.key, required this.size, required this.radius, this.glow = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size, height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: glow
            ? [BoxShadow(color: accentGreen.withValues(alpha: 0.25), blurRadius: 24, offset: const Offset(0, 8))]
            : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Image.asset('assets/icon/logo.png', width: size, height: size, fit: BoxFit.cover,
            filterQuality: FilterQuality.medium),
      ),
    );
  }
}
