import 'package:flutter/animation.dart';

// ==================== NIGHT MATCH: SPACING, RADIUS, MOTION ====================
// DESIGN.md sections 5 and 7. Only these values: nothing in between.

abstract final class AppSpace {
  static const double s4 = 4;
  static const double s8 = 8;
  static const double s12 = 12;
  static const double s16 = 16;
  static const double s20 = 20;
  static const double s24 = 24;
  static const double s32 = 32;
  static const double s48 = 48;

  /// Horizontal screen padding.
  static const double screen = s20;
  /// Between sections.
  static const double section = s32;
  /// Inside cards.
  static const double card = s16;
  /// Between list items.
  static const double item = s12;
}

abstract final class AppRadius {
  /// Chips, badges, slot pills.
  static const double sm = 10;
  /// Cards, inputs, buttons.
  static const double md = 16;
  /// Bottom sheets, dialogs.
  static const double lg = 24;
  /// Avatars, dots, round chips.
  static const double full = 999;
}

abstract final class AppSize {
  static const double button = 52;
  static const double field = 52;
  static const double slot = 44;
  static const double chip = 36;
  static const double touch = 48;
  static const double icon = 22;
  static const double avatar = 34;
  /// Widest content column on inner screens; the top bar's buttons sit in it.
  static const double column = 720;
  /// Widest content on Home, grids and admin screens.
  static const double wide = 1100;
}

abstract final class AppMotion {
  /// Press, toggle.
  static const fast = Duration(milliseconds: 150);
  /// Page, sheet.
  static const normal = Duration(milliseconds: 250);
  static const curve = Curves.easeOutCubic;
}
