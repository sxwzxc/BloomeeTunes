import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/utils/artwork_glow_color.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

typedef PlayerLightFrame = ({
  double time,
  FlowColors palette,
  double artworkMix
});

/// Shares the backdrop's phase and cross-fading palette with transport paints,
/// without rebuilding the foreground on every animation frame.
class PlayerLighting extends InheritedWidget {
  const PlayerLighting({super.key, required this.frame, required super.child});

  final ValueListenable<PlayerLightFrame> frame;

  static ValueListenable<PlayerLightFrame>? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlayerLighting>()?.frame;

  @override
  bool updateShouldNotify(PlayerLighting oldWidget) => frame != oldWidget.frame;
}

Color transportTint(Color art, PlayerColors tone) => Color.lerp(
      art,
      tone.light ? tone.ink : const Color(0xFFF4F7FF),
      tone.light ? .42 : .29,
    )!;
