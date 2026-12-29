import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'app_colors.dart';
import 'app_dimens.dart';
import 'app_text.dart';

// ==================== NIGHT MATCH: THEME ====================
// DESIGN.md section 9. Plain Material widgets already look right with it:
// no elevation, no shadows, 1px borders, Rubik everywhere.

extension AppThemeContext on BuildContext {
  AppColors get colors => Theme.of(this).extension<AppColors>() ?? AppColors.dark;
  AppText get text => Theme.of(this).extension<AppText>() ?? AppText.of(colors);
  bool get isLight => Theme.of(this).brightness == Brightness.light;
}

abstract final class AppTheme {
  static ThemeData dark() => _build(AppColors.dark, Brightness.dark);
  static ThemeData light() => _build(AppColors.light, Brightness.light);

  /// On a tablet or a computer the dialogs and the messages at the bottom
  /// stay 560 wide in the middle: Material stretches them with the window.
  static ThemeData forWidth(ThemeData theme, double width) => width <= AppSize.dialog + 80 ? theme : theme.copyWith(
    dialogTheme: theme.dialogTheme.copyWith(
      insetPadding: EdgeInsets.symmetric(horizontal: (width - AppSize.dialog) / 2, vertical: AppSpace.s24)),
    snackBarTheme: theme.snackBarTheme.copyWith(width: AppSize.dialog),
  );

  /// Android's own bottom bar (back, home, recents) in the app's colors:
  /// light buttons on the dark theme, dark ones on the light theme, and no
  /// grey veil over them. Android 15+ draws the page behind the bar; Android
  /// 14 and older paint the bar itself in [color] (`bg` unless a bottom bar
  /// says otherwise).
  static SystemUiOverlayStyle navBar(BuildContext context, {Color? color}) => SystemUiOverlayStyle(
    systemNavigationBarColor: color ?? context.colors.bg,
    systemNavigationBarIconBrightness: context.isLight ? Brightness.dark : Brightness.light,
    systemNavigationBarContrastEnforced: false,
  );

  /// [child] with Android's bottom bar set to [navBar]. Only the Android app
  /// has that bar: on iPhone and the web (Chrome on Android too) [child] is
  /// returned as it is, so their status bar and page color never change.
  static Widget withNavBar(BuildContext context, Widget child, {Color? color}) =>
    kIsWeb || defaultTargetPlatform != TargetPlatform.android ? child
      : AnnotatedRegion(value: navBar(context, color: color), child: child);

  static ThemeData _build(AppColors c, Brightness brightness) {
    final t = AppText.of(c);
    final light = brightness == Brightness.light;
    final scheme = ColorScheme(
      brightness: brightness,
      primary: c.accent,
      onPrimary: c.onAccent,
      primaryContainer: c.accentSoft,
      onPrimaryContainer: c.accentText,
      secondary: c.accentText,
      onSecondary: c.onAccent,
      tertiary: c.info,
      onTertiary: c.onAccent,
      error: c.danger,
      onError: light ? Colors.white : c.onAccent,
      surface: c.surface,
      onSurface: c.textPrimary,
      onSurfaceVariant: c.textSecondary,
      surfaceContainerLowest: c.bg,
      surfaceContainerLow: c.surface,
      surfaceContainer: c.surface,
      surfaceContainerHigh: c.surfaceRaised,
      surfaceContainerHighest: c.surfaceRaised,
      surfaceTint: Colors.transparent,
      outline: c.border,
      outlineVariant: c.border,
      shadow: Colors.transparent,
      scrim: Colors.black54,
      inverseSurface: c.textPrimary,
      onInverseSurface: c.bg,
      inversePrimary: c.accentText,
    );

    final md = RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md));
    final buttonSize = WidgetStateProperty.all(const Size(AppSize.touch, AppSize.button));
    OutlineInputBorder field(Color color, double width) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.md),
      borderSide: BorderSide(color: color, width: width),
    );

    final textTheme = TextTheme(
      displayLarge: t.display,
      displayMedium: t.display,
      displaySmall: t.display,
      headlineLarge: t.h1,
      headlineMedium: t.h1,
      headlineSmall: t.h1,
      titleLarge: t.h2,
      titleMedium: t.bodyStrong,
      titleSmall: t.label.copyWith(color: c.textPrimary),
      bodyLarge: t.body,
      bodyMedium: t.body,
      bodySmall: t.label,
      labelLarge: t.button,
      labelMedium: t.label,
      labelSmall: t.caption,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: kAppFont,
      textTheme: textTheme,
      primaryTextTheme: textTheme,
      scaffoldBackgroundColor: c.bg,
      canvasColor: c.bg,
      cardColor: c.surface,
      dividerColor: c.border,
      splashFactory: InkSparkle.splashFactory,
      highlightColor: c.surfaceRaised,
      splashColor: c.surfaceRaised,
      shadowColor: Colors.transparent,
      extensions: [c, t],
      appBarTheme: AppBarTheme(
        backgroundColor: c.bg,
        foregroundColor: c.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: t.h2,
        iconTheme: IconThemeData(color: c.textSecondary, size: AppSize.icon),
        actionsIconTheme: IconThemeData(color: c.textSecondary, size: AppSize.icon),
      ),
      iconTheme: IconThemeData(color: c.textSecondary, size: AppSize.icon),
      cardTheme: CardThemeData(
        color: c.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md), side: BorderSide(color: c.border)),
      ),
      filledButtonTheme: FilledButtonThemeData(style: ButtonStyle(
        minimumSize: buttonSize,
        elevation: WidgetStateProperty.all(0),
        shape: WidgetStateProperty.all(md),
        textStyle: WidgetStateProperty.all(t.button),
        backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? c.surfaceRaised : c.accent),
        foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? c.textDisabled : c.onAccent),
      )),
      elevatedButtonTheme: ElevatedButtonThemeData(style: ButtonStyle(
        minimumSize: buttonSize,
        elevation: WidgetStateProperty.all(0),
        shadowColor: WidgetStateProperty.all(Colors.transparent),
        shape: WidgetStateProperty.all(md),
        textStyle: WidgetStateProperty.all(t.button),
        backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? c.surfaceRaised : c.accent),
        foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? c.textDisabled : c.onAccent),
      )),
      outlinedButtonTheme: OutlinedButtonThemeData(style: ButtonStyle(
        minimumSize: buttonSize,
        shape: WidgetStateProperty.all(md),
        textStyle: WidgetStateProperty.all(t.button),
        side: WidgetStateProperty.all(BorderSide(color: c.border)),
        foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? c.textDisabled : c.textPrimary),
      )),
      textButtonTheme: TextButtonThemeData(style: ButtonStyle(
        minimumSize: WidgetStateProperty.all(const Size(AppSize.touch, AppSize.touch)),
        shape: WidgetStateProperty.all(md),
        textStyle: WidgetStateProperty.all(t.button),
        foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? c.textDisabled : c.accentText),
      )),
      iconButtonTheme: IconButtonThemeData(style: ButtonStyle(
        minimumSize: WidgetStateProperty.all(const Size(AppSize.touch, AppSize.touch)),
        foregroundColor: WidgetStateProperty.all(c.textSecondary),
        iconSize: WidgetStateProperty.all(AppSize.icon),
      )),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.surface,
        contentPadding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s16, vertical: AppSpace.s16),
        hintStyle: t.body.copyWith(color: c.textDisabled),
        labelStyle: t.label,
        floatingLabelStyle: t.label,
        helperStyle: t.label,
        errorStyle: t.label.copyWith(color: c.danger),
        prefixIconColor: c.textSecondary,
        suffixIconColor: c.textSecondary,
        border: field(c.border, 1),
        enabledBorder: field(c.border, 1),
        disabledBorder: field(c.border, 1),
        focusedBorder: field(c.accentText, 1.5),
        errorBorder: field(c.danger, 1),
        focusedErrorBorder: field(c.danger, 1.5),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: c.surface,
        selectedColor: c.accentSoft,
        disabledColor: c.surface,
        side: BorderSide(color: c.border),
        shape: const StadiumBorder(),
        labelStyle: t.label.copyWith(color: c.textPrimary),
        secondaryLabelStyle: t.label.copyWith(color: c.accentText),
        checkmarkColor: c.accentText,
        elevation: 0,
        pressElevation: 0,
        padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s12),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.surface,
        modalBackgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        modalElevation: 0,
        showDragHandle: true,
        dragHandleColor: c.border,
        dragHandleSize: const Size(36, 4),
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.lg))),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg), side: BorderSide(color: c.border)),
        titleTextStyle: t.h2,
        contentTextStyle: t.body,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: c.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        indicatorColor: Colors.transparent,
        iconTheme: WidgetStateProperty.resolveWith((s) =>
          IconThemeData(size: AppSize.icon, color: s.contains(WidgetState.selected) ? c.accentText : c.textSecondary)),
        labelTextStyle: WidgetStateProperty.resolveWith((s) =>
          t.caption.copyWith(color: s.contains(WidgetState.selected) ? c.accentText : c.textSecondary)),
      ),
      dividerTheme: DividerThemeData(color: c.border, thickness: 1, space: 1),
      // Inverse (light on dark, dark on light). Older screens put snack bars
      // on accent / warning / danger; bg-coloured text reads on all of them.
      snackBarTheme: SnackBarThemeData(
        backgroundColor: c.textPrimary,
        contentTextStyle: t.bodyStrong.copyWith(color: c.bg),
        actionTextColor: light ? c.accent : AppColors.light.accentText,
        elevation: 0,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: c.accentText, linearTrackColor: c.surfaceRaised),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.onAccent : c.textSecondary),
        trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.accent : c.surfaceRaised),
        trackOutlineColor: WidgetStateProperty.all(c.border),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.accent : Colors.transparent),
        checkColor: WidgetStateProperty.all(c.onAccent),
        side: BorderSide(color: c.textSecondary, width: 1.5),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.accentText : c.textSecondary),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: c.textSecondary,
        textColor: c.textPrimary,
        titleTextStyle: t.bodyStrong,
        subtitleTextStyle: t.label,
        minVerticalPadding: AppSpace.s12,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: c.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        textStyle: t.body,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md), side: BorderSide(color: c.border)),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: c.accentText,
        unselectedLabelColor: c.textSecondary,
        indicatorColor: c.accent,
        dividerColor: c.border,
        labelStyle: t.bodyStrong,
        unselectedLabelStyle: t.body,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(color: c.surfaceRaised, borderRadius: BorderRadius.circular(AppRadius.sm), border: Border.all(color: c.border)),
        textStyle: t.label.copyWith(color: c.textPrimary),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        headerBackgroundColor: c.surface,
        headerForegroundColor: c.textPrimary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
      ),
      timePickerTheme: TimePickerThemeData(
        backgroundColor: c.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.linux: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.macOS: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
      }),
    );
  }
}
