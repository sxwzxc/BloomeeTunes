import 'dart:ui' as ui;

import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/utils/artwork_glow_color.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

typedef ProgressRailColors = ({Color start, Color middle, Color tip});

class PlayerLightFrame {
  const PlayerLightFrame({
    required this.palette,
    required this.artworkMix,
    required this.rail,
    this.time = 0,
    this.motion = 0,
    this.bass = 0,
    this.bloom,
    this.previousBloom,
    this.blend = 1,
  });

  final FlowColors palette;
  final ProgressRailColors rail;
  final double artworkMix, time, bass, blend;
  final double motion;
  double get railTime => time * .78;
  // Borrowed handles. The flow owns both textures until the crossfade ends.
  final ui.Image? bloom, previousBloom;
}

/// Shares the backdrop's phase and cross-fading palette with transport paints,
/// without rebuilding the foreground on every animation frame.
class PlayerLighting extends InheritedWidget {
  const PlayerLighting(
      {super.key,
      required this.frame,
      required this.mode,
      required super.child});

  final ValueListenable<PlayerLightFrame> frame;
  final PlayerFlowMode mode;

  static ValueListenable<PlayerLightFrame>? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlayerLighting>()?.frame;

  static PlayerFlowMode modeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlayerLighting>()?.mode ??
      PlayerFlowMode.classic;

  @override
  bool updateShouldNotify(PlayerLighting oldWidget) =>
      frame != oldWidget.frame || mode != oldWidget.mode;
}

ProgressRailColors progressRailColors(FlowColors palette, PlayerColors tone,
    {Color? signatureAccent}) {
  final primary = HSLColor.fromColor(palette.$1);
  final secondary = HSLColor.fromColor(palette.$2);
  final tertiary = HSLColor.fromColor(palette.$3);
  final anchor = primary.saturation >= .14
      ? primary.hue
      : secondary.saturation >= .14
          ? secondary.hue
          : HSLColor.fromColor(tone.accent).hue;
  double distance(double hue) => (hue - anchor + 180) % 360 - 180;
  final accent = signatureAccent != null
      ? HSLColor.fromColor(signatureAccent)
      : secondary.saturation >= .16 && distance(secondary.hue).abs() >= 24
          ? secondary
          : tertiary.saturation >= .16 && distance(tertiary.hue).abs() >= 24
              ? tertiary
              : secondary;
  final offset = accent.saturation < .16 ? 0.0 : distance(accent.hue);
  final tipOffset = offset.abs() < 16 ? (offset < 0 ? -18.0 : 18.0) : offset;
  final bridge = distance(tertiary.hue) / tipOffset;
  final middleOffset = tipOffset *
      (tertiary.saturation >= .16 && bridge >= .2 && bridge <= .8
          ? .48 * .65 + bridge * .35
          : .48);

  // Lift dark artwork and deepen light artwork without washing out its hue.
  // This runs when choosing a new palette, not on animation ticks or scrubs.
  Color swatch(double shift, double saturation, double luminance) {
    final hsl = HSLColor.fromAHSL(
        1, (anchor + shift) % 360, .49 + .39 * saturation, .5);
    var lo = 0.0, hi = 1.0;
    for (var i = 0; i < 10; i++) {
      final mid = (lo + hi) / 2;
      if (hsl.withLightness(mid).toColor().computeLuminance() < luminance) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return hsl.withLightness((lo + hi) / 2).toColor();
  }

  return (
    start: swatch(0, primary.saturation, tone.light ? .074 : .49),
    middle: swatch(middleOffset, (primary.saturation + accent.saturation) / 2,
        tone.light ? .094 : .57),
    tip: swatch(tipOffset, accent.saturation, tone.light ? .084 : .535),
  );
}
