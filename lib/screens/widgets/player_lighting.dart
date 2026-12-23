import 'dart:ui' as ui;

import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/utils/artwork_glow_color.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

class PlayerLightFrame {
  const PlayerLightFrame({
    required this.palette,
    required this.artworkMix,
    this.time = 0,
    this.bass = 0,
    this.railAccent,
    this.bloom,
    this.previousBloom,
    this.blend = 1,
  });

  final Color? railAccent;
  final FlowColors palette;
  final double artworkMix, time, bass, blend;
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

Color transportTint(Color art, PlayerColors tone) => Color.lerp(
      art,
      tone.light ? tone.ink : const Color(0xFFF4F7FF),
      tone.light ? .42 : .29,
    )!;
