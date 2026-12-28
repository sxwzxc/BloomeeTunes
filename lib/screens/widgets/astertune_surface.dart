import 'dart:ui' as ui;

import 'package:Bloomee/core/theme/astertune_theme.dart';
import 'package:flutter/material.dart';

/// A continuous, static color wash behind the main tabs. No offscreen filter.
class AsterTuneBackdrop extends StatelessWidget {
  const AsterTuneBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = AsterTuneTheme.of(context);
    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: MediaQuery.highContrastOf(context)
          ? child
          : DecoratedBox(
              decoration: BoxDecoration(gradient: theme.ambient),
              child: child,
            ),
    );
  }
}

/// Clips the filtered pixels to the panel, leaving ink and controls unfiltered.
class AsterTuneGlassPanel extends StatelessWidget {
  const AsterTuneGlassPanel({
    super.key,
    required this.glass,
    required this.child,
    this.radius = 0,
    this.shadow,
    this.edge,
    this.topEdgeOnly = false,
    this.blur = true,
    this.solid = false,
    this.lightweight = false,
  });

  final AsterTuneGlass glass;
  final double radius;
  final BoxShadow? shadow;
  final Color? edge;
  final bool topEdgeOnly;
  final bool blur;
  final bool solid;
  /// Keeps the translucent tint and rim without sampling the moving backdrop.
  final bool lightweight;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final highContrast = MediaQuery.highContrastOf(context);
    final rim = highContrast
        ? Theme.of(context).colorScheme.outline
        : edge ?? glass.edge;
    final radii = BorderRadius.circular(radius);
    final useOpaqueFill = solid || highContrast;
    final fill = useOpaqueFill ? glass.opaque : glass.tint;
    Widget panel = DecoratedBox(
      decoration: BoxDecoration(color: fill),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: topEdgeOnly ? null : radii,
          border: topEdgeOnly
              ? Border(
                  top: BorderSide(color: rim, width: highContrast ? 1 : .5))
              : Border.all(color: rim),
        ),
        child: Material(type: MaterialType.transparency, child: child),
      ),
    );
    if (blur && !useOpaqueFill && !lightweight) {
      panel = BackdropFilter(
        filter: ui.ImageFilter.blur(
          sigmaX: glass.sigma,
          sigmaY: glass.sigma,
          tileMode: ui.TileMode.clamp,
        ),
        child: panel,
      );
    }
    panel = radius == 0
        ? ClipRect(child: panel)
        : ClipRRect(borderRadius: radii, child: panel);
    if (shadow == null || highContrast) return panel;
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: radii, boxShadow: [shadow!]),
      child: panel,
    );
  }
}
