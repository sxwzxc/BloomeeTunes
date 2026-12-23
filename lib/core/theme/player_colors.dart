import 'dart:math' as math;

import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Only foregrounds over the player backdrop use these inks. Menus, queue
/// panels and the separate visualizer stage keep their own dark surfaces.
class PlayerColors {
  final bool light;
  const PlayerColors(this.light);

  factory PlayerColors.resolve(BuildContext context, PlayerTone tone) =>
      PlayerColors(tone == PlayerTone.light ||
          (tone == PlayerTone.system &&
              Theme.of(context).brightness == Brightness.light));

  static PlayerColors of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlayerColorScope>()?.colors ??
      const PlayerColors(false);

  Color get ink => light ? const Color(0xFF141428) : Colors.white;
  Color get secondary => ink.withValues(alpha: .84);
  Color get accent =>
      light ? const Color(0xFF005687) : AppTheme.accentColor1light;
  Color get rose => light ? const Color(0xFFA31045) : const Color(0xFFFF7999);
  Color get base => light ? const Color(0xFFFFF6EC) : const Color(0xFF0B0D24);
  Color get panel =>
      (light ? Colors.white : Colors.black).withValues(alpha: .22);
  Color get wallpaperScrim =>
      light ? const Color(0xC7FCF9FF) : const Color(0xB0040512);
  SystemUiOverlayStyle get overlay =>
      light ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light;

  (Color, Color, Color, Color) get defaults => light
      ? const (
          Color(0xFFFFAE88),
          Color(0xFFBE9CFD),
          Color(0xFF58D1E0),
          Color(0xFFE5DEED),
        )
      : const (
          Color(0xFF5941BD),
          Color(0xFF008499),
          Color(0xFFBC285E),
          Color(0xFF21263B),
        );

  (Color, Color, Color, Color) get artworkFallback => light
      ? const (
          Color(0xFFC1D4DD),
          Color(0xFFE5CABB),
          Color(0xFFD2C5D7),
          Color(0xFFE1E2EB),
        )
      : const (
          Color(0xFF435C70),
          Color(0xFF80594F),
          Color(0xFF604C6A),
          Color(0xFF252938),
        );

  // A common luminance bound keeps even a user-picked white or black behind
  // the text readable. Preserve the original hue as far as possible.
  Color fit(Color color) => _fit(color, light ? .52 : .095, light: light);

  Color fitArtwork(Color color) {
    if (!light) return _fit(color, .122, light: false);
    // Raise the pigment's value before adding any neutral light. This keeps
    // vivid greens and blues more colorful than a direct interpolation to white.
    const floor = .39;
    if (color.computeLuminance() >= floor) return color;
    final value = math.max(color.r, math.max(color.g, color.b));
    if (value == 0) return _fit(color, floor, light: true);
    Color scale(double gain) => color.withValues(
        red: color.r * gain, green: color.g * gain, blue: color.b * gain);
    final ceiling = 1 / value;
    final bright = scale(ceiling);
    if (bright.computeLuminance() < floor) {
      return _fit(bright, floor, light: true);
    }
    var lo = 1.0, hi = ceiling;
    for (var i = 0; i < 8; i++) {
      final mid = (lo + hi) / 2;
      if (scale(mid).computeLuminance() >= floor) {
        hi = mid;
      } else {
        lo = mid;
      }
    }
    return scale(hi);
  }

  static Color _fit(Color color, double limit, {required bool light}) {
    bool fits(Color c) =>
        light ? c.computeLuminance() >= limit : c.computeLuminance() <= limit;
    if (fits(color)) return color;
    final end = light ? Colors.white : Colors.black;
    double lo = 0, hi = 1;
    for (var i = 0; i < 8; i++) {
      final mid = (lo + hi) / 2;
      if (fits(Color.lerp(color, end, mid)!)) {
        hi = mid;
      } else {
        lo = mid;
      }
    }
    return Color.lerp(color, end, hi)!;
  }
}

class PlayerColorScope extends InheritedWidget {
  const PlayerColorScope(
      {super.key, required this.colors, required super.child});
  final PlayerColors colors;

  @override
  bool updateShouldNotify(PlayerColorScope oldWidget) =>
      colors.light != oldWidget.colors.light;
}
