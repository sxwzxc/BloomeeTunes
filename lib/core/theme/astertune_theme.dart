import 'package:flutter/material.dart';

@immutable
class AsterTuneGlass {
  const AsterTuneGlass({
    required this.tint,
    required this.opaque,
    required this.edge,
    required this.sigma,
  });

  final Color tint;
  final Color opaque;
  final Color edge;
  final double sigma;

  static AsterTuneGlass lerp(AsterTuneGlass a, AsterTuneGlass b, double t) =>
      AsterTuneGlass(
        tint: Color.lerp(a.tint, b.tint, t)!,
        opaque: Color.lerp(a.opaque, b.opaque, t)!,
        edge: Color.lerp(a.edge, b.edge, t)!,
        sigma: a.sigma + (b.sigma - a.sigma) * t,
      );
}

/// App chrome tokens. The artwork-led player and lyrics use their own theme.
@immutable
class AsterTuneTheme extends ThemeExtension<AsterTuneTheme> {
  const AsterTuneTheme({
    required this.colors,
    required this.ambient,
    required this.accent,
    required this.cardShadow,
    required this.floatingShadow,
    required this.accentGlow,
    required this.card,
    required this.navigation,
    required this.miniPlayer,
    required this.navigationIdle,
    required this.miniTitle,
    required this.miniSubtitle,
    required this.modalBarrier,
  });

  final ColorScheme colors;
  final LinearGradient ambient;
  final LinearGradient accent;
  final BoxShadow cardShadow;
  final BoxShadow floatingShadow;
  final BoxShadow accentGlow;
  final AsterTuneGlass card;
  final AsterTuneGlass navigation;
  final AsterTuneGlass miniPlayer;
  final Color navigationIdle;
  final Color miniTitle;
  final Color miniSubtitle;
  final Color modalBarrier;

  static const cardRadius = 18.0;
  static const dialogRadius = 20.0;
  static const miniRadius = 24.0;

  bool get isDark => colors.brightness == Brightness.dark;
  Color get navigationSelectedLabel =>
      isDark ? colors.onPrimaryContainer : colors.onSurface;
  Color get selectionFill => colors.primary.withValues(alpha: .08);
  Color get selectionEdge =>
      colors.primary.withValues(alpha: isDark ? .45 : .20);

  static AsterTuneTheme of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<AsterTuneTheme>() ??
        (theme.brightness == Brightness.dark ? twilightNebula : liquidFrost);
  }

  static const twilightNebula = AsterTuneTheme(
    colors: ColorScheme.dark(
      primary: Color(0xFFCFACFF),
      onPrimary: Color(0xFF150D28),
      primaryContainer: Color(0xFF372453),
      onPrimaryContainer: Color(0xFFEAD8FF),
      secondary: Color(0xFF60A5FA),
      onSecondary: Color(0xFF0D1830),
      secondaryContainer: Color(0xFF223659),
      onSecondaryContainer: Color(0xFFD7E8FF),
      tertiary: Color(0xFFFFA7CF),
      onTertiary: Color(0xFF43102E),
      tertiaryContainer: Color(0xFF472240),
      onTertiaryContainer: Color(0xFFFFCEE4),
      surface: Color(0xFF0E0A1F),
      surfaceContainerLowest: Color(0xFF0B0818),
      surfaceContainerLow: Color(0xFF1A1433),
      surfaceContainer: Color(0xFF201837),
      surfaceContainerHigh: Color(0xFF241C3D),
      surfaceContainerHighest: Color(0xFF30274A),
      onSurface: Colors.white,
      onSurfaceVariant: Color(0xFFB4ACD0),
      outline: Color(0xFF9488B1),
      outlineVariant: Color(0xFF443A5E),
      error: Color(0xFFFFA2AE),
      onError: Color(0xFF390B18),
      errorContainer: Color(0xFF60162D),
      onErrorContainer: Color(0xFFFFDADB),
      inverseSurface: Color(0xFFEEE9FC),
      onInverseSurface: Color(0xFF21182F),
      inversePrimary: Color(0xFF5A32A0),
    ),
    ambient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomCenter,
      colors: [Color(0x3D1A2B6D), Color(0x1EC84B89), Color(0x00C84B89)],
      stops: [0, .31, .80],
    ),
    accent: LinearGradient(colors: [Color(0xFFA855F7), Color(0xFFEC4899)]),
    cardShadow: BoxShadow(
      color: Color(0x59000000),
      blurRadius: 20,
      spreadRadius: -6,
      offset: Offset(0, 8),
    ),
    floatingShadow: BoxShadow(
      color: Color(0x66000000),
      blurRadius: 20,
      spreadRadius: -4,
      offset: Offset(0, 6),
    ),
    accentGlow: BoxShadow(
      color: Color(0x47EC4899),
      blurRadius: 18,
      spreadRadius: -2,
    ),
    card: AsterTuneGlass(
      tint: Color(0x8C261C48),
      opaque: Color(0xFF1A1433),
      edge: Color(0x14FFFFFF),
      sigma: 20,
    ),
    navigation: AsterTuneGlass(
      tint: Color(0xAD0E0A1F),
      opaque: Color(0xFF0E0A1F),
      edge: Color(0x1AFFFFFF),
      sigma: 24,
    ),
    miniPlayer: AsterTuneGlass(
      tint: Color(0xBF261C48),
      opaque: Color(0xFF1A1433),
      edge: Color(0x26FFFFFF),
      sigma: 20,
    ),
    navigationIdle: Color(0xFFDDD4EE),
    miniTitle: Colors.white,
    miniSubtitle: Color(0xFFDFD6F3),
    modalBarrier: Color(0xA60A0718),
  );

  static const liquidFrost = AsterTuneTheme(
    colors: ColorScheme.light(
      primary: Color(0xFF4F46E5),
      onPrimary: Colors.white,
      primaryContainer: Color(0xFFE7E6FF),
      onPrimaryContainer: Color(0xFF302491),
      secondary: Color(0xFFB42364),
      onSecondary: Colors.white,
      secondaryContainer: Color(0xFFFCE4F1),
      onSecondaryContainer: Color(0xFF831448),
      tertiary: Color(0xFF1D5E94),
      onTertiary: Colors.white,
      tertiaryContainer: Color(0xFFDDEEFF),
      onTertiaryContainer: Color(0xFF174573),
      surface: Color(0xFFF2F5FA),
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: Color(0xFFFBFCFF),
      surfaceContainer: Color(0xFFF0F3FA),
      surfaceContainerHigh: Color(0xFFF7F9FE),
      surfaceContainerHighest: Color(0xFFE8EDF7),
      onSurface: Color(0xFF0F172A),
      onSurfaceVariant: Color(0xFF516078),
      outline: Color(0xFF6C7D95),
      outlineVariant: Color(0xFFD5DFEE),
      error: Color(0xFFB42332),
      onError: Colors.white,
      errorContainer: Color(0xFFFDE4E6),
      onErrorContainer: Color(0xFF801323),
      inverseSurface: Color(0xFF272D3E),
      onInverseSurface: Color(0xFFF2F5FA),
      inversePrimary: Color(0xFFC7BFFF),
    ),
    ambient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomCenter,
      colors: [Color(0x1D60A5FA), Color(0x13EC4899), Color(0x00EC4899)],
      stops: [0, .31, .80],
    ),
    accent: LinearGradient(colors: [Color(0xFF4F46E5), Color(0xFFEC4899)]),
    cardShadow: BoxShadow(
      color: Color(0x0F0F172A),
      blurRadius: 24,
      spreadRadius: -6,
      offset: Offset(0, 8),
    ),
    floatingShadow: BoxShadow(
      color: Color(0x140F172A),
      blurRadius: 20,
      spreadRadius: -3,
      offset: Offset(0, 6),
    ),
    accentGlow: BoxShadow(
      color: Color(0x224F46E5),
      blurRadius: 14,
      spreadRadius: -2,
    ),
    card: AsterTuneGlass(
      tint: Color(0xC7FFFFFF),
      opaque: Color(0xFFFBFCFF),
      edge: Color(0xE6FFFFFF),
      sigma: 20,
    ),
    navigation: AsterTuneGlass(
      tint: Color(0xA3FFFFFF),
      opaque: Color(0xFFF7F9FE),
      edge: Color(0x0F0F172A),
      sigma: 24,
    ),
    miniPlayer: AsterTuneGlass(
      tint: Color(0xD9FFFFFF),
      opaque: Color(0xFFFBFCFF),
      edge: Color(0xF2FFFFFF),
      sigma: 20,
    ),
    navigationIdle: Color(0xFF28364D),
    miniTitle: Color(0xFF4A41DE),
    miniSubtitle: Color(0xFF4C5B70),
    modalBarrier: Color(0x600F172A),
  );

  @override
  AsterTuneTheme copyWith({
    ColorScheme? colors,
    LinearGradient? ambient,
    LinearGradient? accent,
    BoxShadow? cardShadow,
    BoxShadow? floatingShadow,
    BoxShadow? accentGlow,
    AsterTuneGlass? card,
    AsterTuneGlass? navigation,
    AsterTuneGlass? miniPlayer,
    Color? navigationIdle,
    Color? miniTitle,
    Color? miniSubtitle,
    Color? modalBarrier,
  }) =>
      AsterTuneTheme(
        colors: colors ?? this.colors,
        ambient: ambient ?? this.ambient,
        accent: accent ?? this.accent,
        cardShadow: cardShadow ?? this.cardShadow,
        floatingShadow: floatingShadow ?? this.floatingShadow,
        accentGlow: accentGlow ?? this.accentGlow,
        card: card ?? this.card,
        navigation: navigation ?? this.navigation,
        miniPlayer: miniPlayer ?? this.miniPlayer,
        navigationIdle: navigationIdle ?? this.navigationIdle,
        miniTitle: miniTitle ?? this.miniTitle,
        miniSubtitle: miniSubtitle ?? this.miniSubtitle,
        modalBarrier: modalBarrier ?? this.modalBarrier,
      );

  @override
  AsterTuneTheme lerp(covariant AsterTuneTheme? other, double t) {
    if (other == null || identical(this, other) || t == 0) return this;
    if (t == 1) return other;
    return AsterTuneTheme(
      colors: ColorScheme.lerp(colors, other.colors, t),
      ambient: LinearGradient.lerp(ambient, other.ambient, t)!,
      accent: LinearGradient.lerp(accent, other.accent, t)!,
      cardShadow: BoxShadow.lerp(cardShadow, other.cardShadow, t)!,
      floatingShadow: BoxShadow.lerp(floatingShadow, other.floatingShadow, t)!,
      accentGlow: BoxShadow.lerp(accentGlow, other.accentGlow, t)!,
      card: AsterTuneGlass.lerp(card, other.card, t),
      navigation: AsterTuneGlass.lerp(navigation, other.navigation, t),
      miniPlayer: AsterTuneGlass.lerp(miniPlayer, other.miniPlayer, t),
      navigationIdle: Color.lerp(navigationIdle, other.navigationIdle, t)!,
      miniTitle: Color.lerp(miniTitle, other.miniTitle, t)!,
      miniSubtitle: Color.lerp(miniSubtitle, other.miniSubtitle, t)!,
      modalBarrier: Color.lerp(modalBarrier, other.modalBarrier, t)!,
    );
  }
}
