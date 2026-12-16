import 'package:flutter/material.dart';
import 'app_colors.dart';

// ==================== NIGHT MATCH: TYPE ====================
// DESIGN.md section 4: Rubik (Hebrew + Latin), bundled in assets/fonts.
// Read them with `context.text`; every style already has the theme's
// textPrimary, so only change the colour when the design says so.

/// The one app font (pubspec: Rubik 400/500/600/700).
const String kAppFont = 'Rubik';

/// Tabular figures for times, prices, scores and counts.
const List<FontFeature> kTabular = [FontFeature.tabularFigures()];

@immutable
class AppText extends ThemeExtension<AppText> {
  /// 32/38 bold: big numbers (booking time, countdown).
  final TextStyle display;
  /// 24/30 bold: screen titles.
  final TextStyle h1;
  /// 18/24 semi-bold: section and card titles.
  final TextStyle h2;
  /// 15/22 regular: main text.
  final TextStyle body;
  /// 15/22 semi-bold: emphasised body, list titles.
  final TextStyle bodyStrong;
  /// 13/18 medium: meta, chips, field labels.
  final TextStyle label;
  /// 11/14 medium: badges, tiny meta.
  final TextStyle caption;
  /// 15/20 semi-bold: buttons.
  final TextStyle button;

  const AppText({
    required this.display,
    required this.h1,
    required this.h2,
    required this.body,
    required this.bodyStrong,
    required this.label,
    required this.caption,
    required this.button,
  });

  static TextStyle _s(double size, double line, FontWeight w, Color c) =>
      TextStyle(fontFamily: kAppFont, fontSize: size, height: line / size, fontWeight: w, color: c);

  factory AppText.of(AppColors c) => AppText(
    display: _s(32, 38, FontWeight.w700, c.textPrimary).copyWith(fontFeatures: kTabular),
    h1: _s(24, 30, FontWeight.w700, c.textPrimary),
    h2: _s(18, 24, FontWeight.w600, c.textPrimary),
    body: _s(15, 22, FontWeight.w400, c.textPrimary),
    bodyStrong: _s(15, 22, FontWeight.w600, c.textPrimary),
    label: _s(13, 18, FontWeight.w500, c.textSecondary),
    caption: _s(11, 14, FontWeight.w500, c.textSecondary),
    button: _s(15, 20, FontWeight.w600, c.textPrimary),
  );

  @override
  AppText copyWith({
    TextStyle? display, TextStyle? h1, TextStyle? h2, TextStyle? body,
    TextStyle? bodyStrong, TextStyle? label, TextStyle? caption, TextStyle? button,
  }) => AppText(
    display: display ?? this.display,
    h1: h1 ?? this.h1,
    h2: h2 ?? this.h2,
    body: body ?? this.body,
    bodyStrong: bodyStrong ?? this.bodyStrong,
    label: label ?? this.label,
    caption: caption ?? this.caption,
    button: button ?? this.button,
  );

  @override
  AppText lerp(ThemeExtension<AppText>? other, double t) {
    if (other is! AppText) return this;
    TextStyle l(TextStyle a, TextStyle b) => TextStyle.lerp(a, b, t)!;
    return AppText(
      display: l(display, other.display),
      h1: l(h1, other.h1),
      h2: l(h2, other.h2),
      body: l(body, other.body),
      bodyStrong: l(bodyStrong, other.bodyStrong),
      label: l(label, other.label),
      caption: l(caption, other.caption),
      button: l(button, other.button),
    );
  }
}

extension TabularText on TextStyle {
  /// The same style with tabular figures (times, prices, counts).
  TextStyle get tabular => copyWith(fontFeatures: kTabular);
}
