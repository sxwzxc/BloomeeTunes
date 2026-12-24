import 'dart:math' as math;

class MinimalLyricsLayout {
  static const gutter = 28.0;
  static const maxTextWidth = 772.0;
  static const maxWidth = maxTextWidth + 2 * gutter;

  static double textInset(double width) =>
      math.max(gutter, (width - maxTextWidth) / 2);

  static double fadeStart(double height) =>
      height > 0 ? (1 - 48 / height).clamp(.4, .95) : .95;
}
