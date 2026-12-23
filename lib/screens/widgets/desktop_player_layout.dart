import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Desktop composition: sleeve and existing player controls sit side by side
/// as soon as the stage has room for both, independently of the queue width.
class DesktopPlayerLayout extends StatelessWidget {
  final Widget artwork;
  final Widget controls;
  final bool compactLandscape;

  const DesktopPlayerLayout({
    super.key,
    required this.artwork,
    required this.controls,
    this.compactLandscape = false,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final gap = compactLandscape
          ? 16.0
          : constraints.maxWidth >= 900
              ? 48.0
              : 32.0;
      final controlArea = ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: controls,
      );
      if (constraints.maxWidth >= (compactLandscape ? 500 : 680)) {
        // Keep the five transport columns usable before sizing the artwork.
        final artWidth = math.min(
            constraints.maxWidth * .48, constraints.maxWidth - gap - 272);
        final artSize =
            math.min(constraints.maxHeight * .86, math.min(artWidth, 640.0));
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox.square(dimension: artSize, child: artwork),
            SizedBox(width: gap),
            Flexible(
              // Start at the transport controls when large text needs a scroll.
              child: SingleChildScrollView(
                reverse: compactLandscape,
                child: controlArea,
              ),
            ),
          ],
        );
      }

      final artSize = math.min(
        constraints.maxWidth,
        (constraints.maxHeight - 300).clamp(200.0, 360.0),
      );
      return SingleChildScrollView(
        reverse: compactLandscape,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: constraints.maxWidth,
                height: artSize,
                child: artwork,
              ),
              SizedBox(height: compactLandscape ? 16 : 24),
              controlArea,
            ],
          ),
        ),
      );
    });
  }
}
