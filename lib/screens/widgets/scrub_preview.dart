import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Decorative candidate feedback. The actual value remains owned by the
/// scrubber, including its commit and cancellation behavior.
class ScrubPreviewBadge extends StatelessWidget {
  const ScrubPreviewBadge(
      {super.key,
      required this.position,
      required this.time,
      this.lyric,
      required this.child});
  final double? position;
  final String time;
  final String? lyric;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final p = position;
        final line = lyric?.trim();
        final show = p != null &&
            line != null &&
            line.isNotEmpty &&
            box.maxWidth >= 260 &&
            MediaQuery.sizeOf(context).height >= 650 &&
            MediaQuery.textScalerOf(context).scale(13) <= 19;
        final color = Theme.of(context).colorScheme;
        final width = math.min(200.0, box.maxWidth);
        final center = (p ?? 0.0).clamp(0.0, 1.0) * box.maxWidth;
        return Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              child,
              if (show)
                Positioned(
                  left: (center - width / 2).clamp(0.0, box.maxWidth - width),
                  bottom: 42,
                  width: width,
                  child: IgnorePointer(
                      child: ExcludeSemantics(
                          child: Material(
                    key: const ValueKey('scrub-preview-badge'),
                    color: color.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 5),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(time,
                            maxLines: 1,
                            style: TextStyle(
                                color: color.onSurface,
                                fontWeight: FontWeight.bold)),
                        Text(line,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: color.onSurfaceVariant, fontSize: 12)),
                      ]),
                    ),
                  ))),
                ),
            ]);
      });
}

class ScrubPositionTick extends CustomPainter {
  const ScrubPositionTick(
      {required this.fraction,
      required this.color,
      this.inset = 0,
      this.vertical = false});
  final double fraction;
  final Color color;
  final double inset;
  final bool vertical;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    if (vertical) {
      final y = size.height -
          inset -
          math.max(0.0, size.height - inset * 2) * fraction.clamp(0.0, 1.0);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    } else {
      final x = inset +
          math.max(0.0, size.width - inset * 2) * fraction.clamp(0.0, 1.0);
      canvas.drawLine(Offset(x, size.height / 2 - 6),
          Offset(x, size.height / 2 + 6), paint);
    }
  }

  @override
  bool shouldRepaint(ScrubPositionTick old) =>
      fraction != old.fraction ||
      color != old.color ||
      inset != old.inset ||
      vertical != old.vertical;
}
