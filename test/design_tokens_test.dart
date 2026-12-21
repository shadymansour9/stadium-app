// Night Match tokens must match DESIGN.md exactly, and the old colour
// names must follow them.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/theme/app_colors.dart';
import 'package:stadium_app/theme/app_dimens.dart';
import 'package:stadium_app/theme/app_text.dart';
import 'package:stadium_app/theme/app_theme.dart';
import 'package:stadium_app/theme/colors.dart' as legacy;

int rgb(Color c) => c.toARGB32() & 0xFFFFFF;

void main() {
  group('DESIGN.md 3: colours', () {
    test('dark tokens', () {
      const c = AppColors.dark;
      expect(rgb(c.bg), 0x0E0F11);
      expect(rgb(c.surface), 0x17191D);
      expect(rgb(c.surfaceRaised), 0x1F2227);
      expect(rgb(c.border), 0x262A30);
      expect(rgb(c.textPrimary), 0xF5F6F7);
      expect(rgb(c.textSecondary), 0x8B9098);
      expect(rgb(c.textDisabled), 0x4A4F57);
      expect(rgb(c.accent), 0xC8F169);
      expect(rgb(c.onAccent), 0x0E0F11);
      expect(rgb(c.accentSoft), 0xC8F169);
      expect(c.accentSoft.a, closeTo(0.12, 0.005));
      expect(rgb(c.warning), 0xF5B841);
      expect(rgb(c.danger), 0xFF5C5C);
      expect(rgb(c.info), 0x6CB4FF);
    });

    test('light tokens', () {
      const c = AppColors.light;
      expect(rgb(c.bg), 0xF5F6F3);
      expect(rgb(c.surface), 0xFFFFFF);
      expect(rgb(c.surfaceRaised), 0xEEF0EC);
      expect(rgb(c.border), 0xE3E5E0);
      expect(rgb(c.textPrimary), 0x0E0F11);
      expect(rgb(c.textSecondary), 0x5F656D);
      expect(rgb(c.textDisabled), 0xA9AEB4);
      expect(rgb(c.accent), 0xC8F169);
      expect(rgb(c.accentText), 0x4D7C0F);
      expect(rgb(c.onAccent), 0x0E0F11);
      expect(rgb(c.warning), 0xC98A0B);
      expect(rgb(c.danger), 0xE03E3E);
      expect(rgb(c.info), 0x2F7DD1);
    });

    test('team colours are the same in both themes', () {
      expect(rgb(TeamColors.a), 0xC8F169);
      expect(rgb(TeamColors.b), 0x6CB4FF);
      expect(rgb(TeamColors.c), 0xB39DFF);
      expect(rgb(TeamColors.onTeam), 0x0E0F11);
      expect(rgb(TeamColors.pitch), 0x15301F);
    });

    test('lerp reaches the other theme', () {
      expect(AppColors.dark.lerp(AppColors.light, 1).bg, AppColors.light.bg);
      expect(AppColors.dark.lerp(AppColors.light, 0).bg, AppColors.dark.bg);
    });
  });

  group('DESIGN.md 4: type', () {
    test('sizes, line heights and weights', () {
      final t = AppText.of(AppColors.dark);
      void check(TextStyle s, double size, double line, FontWeight w) {
        expect(s.fontFamily, 'Rubik');
        expect(s.fontSize, size);
        expect(s.height! * size, closeTo(line, 0.01));
        expect(s.fontWeight, w);
      }
      check(t.display, 32, 38, FontWeight.w700);
      check(t.h1, 24, 30, FontWeight.w700);
      check(t.h2, 18, 24, FontWeight.w600);
      check(t.body, 15, 22, FontWeight.w400);
      check(t.bodyStrong, 15, 22, FontWeight.w600);
      check(t.label, 13, 18, FontWeight.w500);
      check(t.caption, 11, 14, FontWeight.w500);
      check(t.button, 15, 20, FontWeight.w600);
      expect(t.display.fontFeatures, kTabular);
      expect(t.body.tabular.fontFeatures, kTabular);
    });
  });

  group('DESIGN.md 5: spacing and radius', () {
    test('values', () {
      expect([AppSpace.s4, AppSpace.s8, AppSpace.s12, AppSpace.s16, AppSpace.s20, AppSpace.s24, AppSpace.s32, AppSpace.s48],
        [4, 8, 12, 16, 20, 24, 32, 48]);
      expect([AppSpace.screen, AppSpace.section, AppSpace.card, AppSpace.item], [20, 32, 16, 12]);
      expect([AppRadius.sm, AppRadius.md, AppRadius.lg], [10, 16, 24]);
    });
  });

  group('DESIGN.md 9: ThemeData', () {
    for (final (name, theme, colors) in [('dark', AppTheme.dark(), AppColors.dark), ('light', AppTheme.light(), AppColors.light)]) {
      test('$name: tokens wired, no elevation', () {
        expect(theme.useMaterial3, isTrue);
        expect(theme.scaffoldBackgroundColor, colors.bg);
        expect(theme.extension<AppColors>(), colors);
        expect(theme.extension<AppText>(), isNotNull);
        expect(theme.colorScheme.primary, colors.accent);
        expect(theme.colorScheme.onPrimary, colors.onAccent);
        expect(theme.colorScheme.surface, colors.surface);
        expect(theme.colorScheme.error, colors.danger);
        expect(theme.appBarTheme.elevation, 0);
        expect(theme.appBarTheme.scrolledUnderElevation, 0);
        expect(theme.cardTheme.elevation, 0);
        expect(theme.dialogTheme.elevation, 0);
        expect(theme.bottomSheetTheme.elevation, 0);
        expect(theme.navigationBarTheme.elevation, 0);
        expect(theme.snackBarTheme.elevation, 0);
        expect(theme.elevatedButtonTheme.style!.elevation!.resolve({}), 0);
        expect(theme.filledButtonTheme.style!.elevation!.resolve({}), 0);
        expect(theme.textTheme.bodyMedium!.fontFamily, 'Rubik');
        expect(theme.dividerTheme.color, colors.border);
      });
    }
  });

  group('legacy names follow the new tokens', () {
    tearDown(() => legacy.isLightMode = false);

    test('dark', () {
      legacy.isLightMode = false;
      const c = AppColors.dark;
      expect(legacy.bgColor, c.bg);
      expect(legacy.cardColor, c.surface);
      expect(legacy.borderColor, c.border);
      expect(legacy.textPrimary, c.textPrimary);
      expect(legacy.textSecondary, c.textSecondary);
      expect(legacy.accentGreen, c.accent);
      expect(legacy.onAccent, c.onAccent);
      expect(legacy.colorError, c.danger);
      expect(legacy.colorWarning, c.warning);
      expect(legacy.colorInfo, c.info);
      expect(legacy.appThemeData().scaffoldBackgroundColor, c.bg);
    });

    test('light: accent as text is the dark green', () {
      legacy.isLightMode = true;
      const c = AppColors.light;
      expect(legacy.bgColor, c.bg);
      expect(legacy.cardColor, c.surface);
      expect(legacy.accentGreen, c.accentText);
      expect(legacy.onAccent, Colors.white);
      expect(legacy.appThemeData().scaffoldBackgroundColor, c.bg);
    });
  });
}
