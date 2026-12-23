import 'package:Bloomee/core/theme/astertune_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/services.dart';

/// Canonical app theme.
///
/// Use [AppTheme] in new code. The [Default_Theme] typedef at the bottom of
/// this file provides backward-compatible access for existing callers while
/// imports are being migrated.
class AppTheme {
  // ── Text Styles ─────────────────────────────────────────────────────────────
  static const primaryTextStyle = TextStyle(fontFamily: "Fjalla");
  static const secondoryTextStyle = TextStyle(fontFamily: "Gilroy");
  static const secondoryTextStyleMedium =
      TextStyle(fontFamily: "Gilroy", fontWeight: FontWeight.w700);
  static const tertiaryTextStyle = TextStyle(fontFamily: "CodePro");
  static const fontAwesomeRegularFont =
      TextStyle(fontFamily: "FontAwesome-Regular");
  static const fontAwesomeSolidFont =
      TextStyle(fontFamily: "FontAwesome-Solids");

  // ── Colors ──────────────────────────────────────────────────────────────────
  static const themeColor = Color(0xFF0A040C);
  static const primaryColor1 = Color(0xFFDAEAF7);
  static const primaryColor2 = Color.fromARGB(255, 242, 231, 240);
  static const accentColor1 = Color(0xFF0EA5E0);
  static const accentColor1light = Color(0xFF18C9ED);
  static const accentColor2 = Color(0xFFFE385E);
  static const successColor = Color(0xFF5EFF43);

  static ColorScheme colorsOf(BuildContext context) =>
      Theme.of(context).colorScheme;

  static final _light = _materialTheme(AsterTuneTheme.liquidFrost.colors,
      appearance: AsterTuneTheme.liquidFrost);
  static final _dark = _materialTheme(AsterTuneTheme.twilightNebula.colors,
      appearance: AsterTuneTheme.twilightNebula);

  ThemeData get lightThemeData => _light;
  ThemeData get defaultThemeData => _dark;

  /// Keep the original Material colors for artwork-led playback surfaces.
  static ThemeData playbackThemeOf(BuildContext context) {
    final inherited = Theme.of(context);
    if (inherited.extension<AsterTuneTheme>() == null) return inherited;
    final playback = inherited.brightness == Brightness.light
        ? _playbackLight
        : playbackDarkTheme;
    return playback.platform == inherited.platform
        ? playback
        : playback.copyWith(platform: inherited.platform);
  }

  static final _playbackLight = _materialTheme(const ColorScheme.light(
    primary: Color(0xFFA41646),
    onPrimary: Colors.white,
    secondary: Color(0xFF00647C),
    onSecondary: Colors.white,
    surface: Color(0xFFFCFAFD),
    surfaceContainerLowest: Colors.white,
    surfaceContainerLow: Color(0xFFF4EFF5),
    surfaceContainer: Color(0xFFF1EBF2),
    surfaceContainerHigh: Color(0xFFEEE7F0),
    surfaceContainerHighest: Color(0xFFEAE3EC),
    onSurface: Color(0xFF211A25),
    onSurfaceVariant: Color(0xFF4D4251),
    outline: Color(0xFF77697C),
    outlineVariant: Color(0xFFD5CBD9),
    error: Color(0xFFB42332),
    inverseSurface: Color(0xFF342A37),
    onInverseSurface: Color(0xFFF8F0F8),
  ));

  static final playbackDarkTheme = _materialTheme(const ColorScheme.dark(
    primary: Color(0xFFFF7999),
    secondary: Color(0xFF7CC9E3),
    surface: themeColor,
    surfaceContainerLowest: Color(0xFF08040A),
    surfaceContainerLow: Color(0xFF171219),
    surfaceContainer: Color(0xFF1D1720),
    surfaceContainerHigh: Color(0xFF251D28),
    surfaceContainerHighest: Color(0xFF2D2430),
    onPrimary: Color(0xFF300C19),
    onSecondary: Color(0xFF061923),
    onSurface: primaryColor1,
    onSurfaceVariant: Color(0xFFC9C1CF),
    outline: Color(0xFF95899B),
    outlineVariant: Color(0xFF514657),
    error: Color(0xFFFFA2AE),
    onError: Color(0xFF390B18),
    inverseSurface: Color(0xFFF1E8F2),
    onInverseSurface: Color(0xFF342A37),
  ));

  static ThemeData _materialTheme(ColorScheme scheme,
      {AsterTuneTheme? appearance}) {
    final dark = scheme.brightness == Brightness.dark;
    final appChrome = appearance != null;
    final dialogShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AsterTuneTheme.dialogRadius),
      side: BorderSide(color: scheme.outlineVariant),
    );
    return ThemeData(
      useMaterial3: true,
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
      }),
      colorScheme: scheme,
      extensions: [if (appearance != null) appearance],
      scaffoldBackgroundColor: scheme.surface,
      fontFamily: 'Gilroy',
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStateProperty.all(scheme.outline),
        interactive: true,
        radius: const Radius.circular(10),
        thickness: WidgetStateProperty.all(5),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: appChrome ? 0 : null,
        systemOverlayStyle:
            (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
                .copyWith(
          systemNavigationBarColor: scheme.surface,
          systemNavigationBarIconBrightness:
              dark ? Brightness.light : Brightness.dark,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: appChrome ? dialogShape : null,
        elevation: appChrome ? 8 : null,
        shadowColor: appearance?.floatingShadow.color,
        barrierColor: appearance?.modalBarrier,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        modalBackgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        modalBarrierColor: appearance?.modalBarrier,
        shadowColor: appearance?.floatingShadow.color,
        shape: appChrome
            ? const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(AsterTuneTheme.dialogRadius),
                ),
              )
            : null,
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        contentTextStyle:
            secondoryTextStyle.copyWith(color: scheme.onSurface, fontSize: 16),
        actionTextColor: scheme.primary,
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: scheme.primary,
        selectionColor: scheme.primary.withValues(alpha: .27),
        selectionHandleColor: scheme.primary,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
      ),
      dropdownMenuTheme: DropdownMenuThemeData(
        menuStyle: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
        ),
        textStyle: TextStyle(color: scheme.onSurface),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
        ),
      ),
      cardTheme: CardThemeData(
        color: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        shadowColor: appearance?.cardShadow.color,
        shape: appChrome
            ? RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AsterTuneTheme.cardRadius),
                side: BorderSide(color: scheme.outlineVariant),
              )
            : null,
      ),
    );
  }
}

/// Backward-compat alias for [AppTheme].
/// Prefer importing from [core/theme/app_theme.dart] and using [AppTheme] directly.
// ignore: camel_case_types
typedef Default_Theme = AppTheme;
