import 'dart:math' as math;
import 'dart:ui';

import 'package:Bloomee/core/models/visualizer_settings.dart';

/// The same opening positions the artwork and keeps effect ink off its face.
class VisualizerCoverAperture {
  const VisualizerCoverAperture._(this._radius,
      {this.sides = 0, this.rotation = 0, double rise = 0})
      : _rise = rise;

  final double _radius;
  final double _rise;
  final int sides;
  final double rotation;

  static VisualizerCoverAperture? forStyle(VisualStyle style) =>
      switch (style) {
        VisualStyle.halo => const VisualizerCoverAperture._(.28),
        VisualStyle.tunnel => const VisualizerCoverAperture._(.235,
            sides: 8, rotation: math.pi / 8),
        VisualStyle.kaleidoscope =>
          const VisualizerCoverAperture._(.244, sides: 8),
        VisualStyle.blackHole =>
          const VisualizerCoverAperture._(.212, rise: .035),
        _ => null,
      };

  Offset centerFor(Rect scene) =>
      scene.center - Offset(0, _rise * scene.shortestSide);

  double radiusFor(Rect scene) => _radius * scene.shortestSide;

  Rect boundsFor(Rect scene) =>
      Rect.fromCircle(center: centerFor(scene), radius: radiusFor(scene));

  Path outline(Offset center, double radius) => sides == 0
      ? (Path()..addOval(Rect.fromCircle(center: center, radius: radius)))
      : (Path()
        ..addPolygon([
          for (var i = 0; i < sides; i++)
            center +
                Offset.fromDirection(
                    rotation + 2 * math.pi * i / sides, radius),
        ], true));
}
