import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'app_colors.dart';
import 'app_text.dart';
import 'app_theme.dart';

// ==================== LEGACY COLOUR NAMES ====================
// Night Match (DESIGN.md) replaced the old palettes. These names are kept as
// aliases of the new tokens so screens not redesigned yet follow the theme;
// new code uses `context.colors` / `context.text` instead. Each screen drops
// them as it is redesigned, then this file goes away.

/// Light is one tap away and the choice is saved per device; dark is the default.
bool isLightMode = false;

AppColors get _c => isLightMode ? AppColors.light : AppColors.dark;

Color get bgColor => _c.bg;
Color get bgSecondary => _c.surface;
Color get cardColor => _c.surface;
Color get borderColor => _c.border;
Color get borderActive => _c.textDisabled;

/// Accent text, icons and outlines. In light mode lime only works as a fill,
/// so the old name gives the dark-green accent text colour there.
Color get accentGreen => _c.accentText;
Color get accentGreenSoft => _c.accentSoft;
/// Text and icons on top of [accentGreen]: dark on lime, white on the light
/// theme's dark green.
Color get onAccent => isLightMode ? Colors.white : _c.onAccent;

/// Cover for courts without a photo (flat: no gradients).
List<Color> get coverGradient => [_c.surfaceRaised, _c.surfaceRaised];

Color get textPrimary => _c.textPrimary;
Color get textSecondary => _c.textSecondary;
Color get textTertiary => _c.textSecondary;

Color get colorError => _c.danger;
Color get colorWarning => _c.warning;
Color get colorInfo => _c.info;
Color get accentAmber => _c.warning;
Color get accentOrange => _c.warning;
Color get accentTeal => _c.info;
Color get mutedIcon => _c.textDisabled;
Color get bgMuted => _c.surfaceRaised;
Color get gradientEnd => _c.surface;

/// The type tokens (AppText) for the current mode, where there is no context
/// at hand: helpers, dialogs opened after a save. `context.text` elsewhere.
final AppText _darkText = AppText.of(AppColors.dark);
final AppText _lightText = AppText.of(AppColors.light);
AppText get uiText => isLightMode ? _lightText : _darkText;

/// The theme for the current mode; also wrapped around date pickers, which
/// are shown outside the screens' own colours.
ThemeData appThemeData() => isLightMode ? AppTheme.light() : AppTheme.dark();

/// Switches light/dark everywhere at once, including screens further back in
/// the navigation stack, and remembers the choice on this device.
void toggleAppTheme() {
  isLightMode = !isLightMode;
  void rebuild(Element e) {
    e.markNeedsBuild();
    e.visitChildren(rebuild);
  }
  WidgetsBinding.instance.rootElement?.visitChildren(rebuild);
  SharedPreferences.getInstance().then((p) => p.setBool('lightMode', isLightMode)).catchError((_) => false);
}
