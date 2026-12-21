import 'package:flutter/material.dart';

// ==================== NIGHT MATCH: COLOURS ====================
// DESIGN.md section 3. Read them with `context.colors` (lib/theme/app_theme.dart).

/// Team bibs and the drawn pitch: the same in both themes.
abstract final class TeamColors {
  static const a = Color(0xFFC8F169);
  static const b = Color(0xFF6CB4FF);
  /// Team C, the bench.
  static const c = Color(0xFFB39DFF);
  /// Text on a team-coloured circle.
  static const onTeam = Color(0xFF0E0F11);
  static const pitch = Color(0xFF15301F);
}

/// Other companies' colours, only for buttons that open their app
/// (DESIGN.md 6, brand buttons). Logos are in assets/brands.
abstract final class BrandColors {
  static const paybox = Color(0xFF00A3E0);
  static const onPaybox = Color(0xFFFFFFFF);
  /// Apple allows its logo only in black or white.
  static const appleOnLight = Color(0xFF000000);
  static const appleOnDark = Color(0xFFFFFFFF);
}

@immutable
class AppColors extends ThemeExtension<AppColors> {
  final Color bg;
  final Color surface;
  final Color surfaceRaised;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color textDisabled;
  /// Fills: primary buttons, free slots, the active tab.
  final Color accent;
  /// Accent-coloured text and icons (the same as [accent] in dark).
  final Color accentText;
  final Color onAccent;
  final Color accentSoft;
  final Color warning;
  final Color danger;
  final Color info;

  const AppColors({
    required this.bg,
    required this.surface,
    required this.surfaceRaised,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.textDisabled,
    required this.accent,
    required this.accentText,
    required this.onAccent,
    required this.accentSoft,
    required this.warning,
    required this.danger,
    required this.info,
  });

  static const dark = AppColors(
    bg: Color(0xFF0E0F11),
    surface: Color(0xFF17191D),
    surfaceRaised: Color(0xFF1F2227),
    border: Color(0xFF262A30),
    textPrimary: Color(0xFFF5F6F7),
    textSecondary: Color(0xFF8B9098),
    textDisabled: Color(0xFF4A4F57),
    accent: Color(0xFFC8F169),
    accentText: Color(0xFFC8F169),
    onAccent: Color(0xFF0E0F11),
    accentSoft: Color(0x1FC8F169), // 12%
    warning: Color(0xFFF5B841),
    danger: Color(0xFFFF5C5C),
    info: Color(0xFF6CB4FF),
  );

  static const light = AppColors(
    bg: Color(0xFFF5F6F3),
    surface: Color(0xFFFFFFFF),
    surfaceRaised: Color(0xFFEEF0EC),
    border: Color(0xFFE3E5E0),
    textPrimary: Color(0xFF0E0F11),
    textSecondary: Color(0xFF5F656D),
    textDisabled: Color(0xFFA9AEB4),
    accent: Color(0xFFC8F169),
    accentText: Color(0xFF4D7C0F),
    onAccent: Color(0xFF0E0F11),
    accentSoft: Color(0x1FC8F169), // 12%
    warning: Color(0xFFC98A0B),
    danger: Color(0xFFE03E3E),
    info: Color(0xFF2F7DD1),
  );

  /// Status semantics (DESIGN.md 3): free, mine, booked, pending, cancelled.
  Color get free => accent;
  Color get booked => textDisabled;
  Color get pending => warning;
  Color get cancelled => danger;

  @override
  AppColors copyWith({
    Color? bg, Color? surface, Color? surfaceRaised, Color? border,
    Color? textPrimary, Color? textSecondary, Color? textDisabled,
    Color? accent, Color? accentText, Color? onAccent, Color? accentSoft,
    Color? warning, Color? danger, Color? info,
  }) => AppColors(
    bg: bg ?? this.bg,
    surface: surface ?? this.surface,
    surfaceRaised: surfaceRaised ?? this.surfaceRaised,
    border: border ?? this.border,
    textPrimary: textPrimary ?? this.textPrimary,
    textSecondary: textSecondary ?? this.textSecondary,
    textDisabled: textDisabled ?? this.textDisabled,
    accent: accent ?? this.accent,
    accentText: accentText ?? this.accentText,
    onAccent: onAccent ?? this.onAccent,
    accentSoft: accentSoft ?? this.accentSoft,
    warning: warning ?? this.warning,
    danger: danger ?? this.danger,
    info: info ?? this.info,
  );

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
      bg: l(bg, other.bg),
      surface: l(surface, other.surface),
      surfaceRaised: l(surfaceRaised, other.surfaceRaised),
      border: l(border, other.border),
      textPrimary: l(textPrimary, other.textPrimary),
      textSecondary: l(textSecondary, other.textSecondary),
      textDisabled: l(textDisabled, other.textDisabled),
      accent: l(accent, other.accent),
      accentText: l(accentText, other.accentText),
      onAccent: l(onAccent, other.onAccent),
      accentSoft: l(accentSoft, other.accentSoft),
      warning: l(warning, other.warning),
      danger: l(danger, other.danger),
      info: l(info, other.info),
    );
  }
}
