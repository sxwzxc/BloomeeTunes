part of 'player_flow.dart';

/// A transparent, overscanned copy of the sleeve, pre-blurred once per track.
/// At a 350 dp cover size the 11 texel sigma corresponds to about 45 dp.
class _BloomTexture {
  static const _side = 192;
  static const _bounds = Rect.fromLTWH(0, 0, 192, 192);
  static const _source = Rect.fromLTWH(48, 48, 96, 96);

  static ui.Image _record(void Function(Canvas) draw) {
    final recorder = ui.PictureRecorder();
    draw(Canvas(recorder));
    final picture = recorder.endRecording();
    final result = picture.toImageSync(_side, _side);
    picture.dispose();
    return result;
  }

  static ui.Image bake(ByteData? pixels, FlowColors palette) =>
      _record((canvas) {
        canvas.saveLayer(
            _bounds,
            Paint()
              ..imageFilter = ui.ImageFilter.blur(
                  sigmaX: 11, sigmaY: 11, tileMode: TileMode.decal));
        final paint = Paint()..isAntiAlias = false;
        if (pixels == null) {
          canvas.drawRect(
              _source,
              paint
                ..shader = ui.Gradient.linear(
                    _source.topCenter,
                    _source.bottomCenter,
                    [palette.$1, palette.$2, palette.$3],
                    const [.12, .5, .88]));
        } else {
          // Keep the two-dimensional sample intact: opposite edges of a sleeve
          // can have the same hue histogram but must cast opposite light.
          const n = ArtworkGlowColor.sampleSize;
          const step = 96.0 / n;
          for (var i = 0; i < n * n; i++) {
            final rgba = pixels.getUint32(i * 4);
            if ((rgba & 255) < 128) continue;
            final pixel = HSLColor.fromColor(Color(0xff000000 | (rgba >> 8)));
            final saturation = (pixel.saturation * 1.45).clamp(0.0, 1.0);
            paint.color = pixel
                .withSaturation(saturation)
                .withLightness(
                    (pixel.lightness * .82 + .12 * saturation).clamp(.07, .58))
                .toColor();
            canvas.drawRect(
                Rect.fromLTWH(
                    48 + (i % n) * step, 48 + (i ~/ n) * step, step, step),
                paint);
          }
        }
        canvas.restore();
      });

  static void draw(Canvas canvas, Rect rect, ui.Image texture, double alpha) {
    if (alpha <= 0) return;
    canvas.drawImageRect(
        texture,
        _bounds,
        rect,
        Paint()
          ..filterQuality = FilterQuality.low
          ..color = Colors.white.withValues(alpha: alpha));
  }

  static ui.Image snapshot(PlayerLightFrame frame) => _record((canvas) {
        draw(canvas, _bounds, frame.previousBloom!, 1 - frame.blend);
        draw(canvas, _bounds, frame.bloom!, frame.blend);
      });
}

/// The parent supplies the actual visible artwork bounds, not a screen fraction.
class PlayerBloom extends StatelessWidget {
  const PlayerBloom({super.key, this.subdued = false});
  final bool subdued;

  @override
  Widget build(BuildContext context) {
    final frame = PlayerLighting.maybeOf(context);
    if (frame == null ||
        PlayerLighting.modeOf(context) != PlayerFlowMode.bloom) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
        child: FractionallySizedBox(
      widthFactor: 2.5,
      heightFactor: 2.5,
      child: RepaintBoundary(
          child: CustomPaint(
              painter: _BloomPainter(frame, PlayerColors.of(context).light,
                  subdued: subdued))),
    ));
  }
}

class _BloomPainter extends CustomPainter {
  _BloomPainter(this.frame, this.light,
      {this.subdued = false, this.lyrics = false})
      : super(repaint: frame);
  final ValueListenable<PlayerLightFrame> frame;
  final bool light, subdued, lyrics;

  @override
  void paint(Canvas canvas, Size size) {
    final f = frame.value;
    final image = f.bloom;
    if (image == null || size.isEmpty) return;
    final pulse = math.sin(f.time * .7);
    final opacity = (subdued
            ? .31
            : light
                ? .48
                : .75) *
        (.94 + .06 * pulse);
    final side = size.shortestSide * (lyrics ? 1.02 : 1 / 2.5);
    final rect = Rect.fromCenter(
        center: Offset(size.width * .5, size.height * (lyrics ? .44 : .5)),
        width: 2 * side * (1.18 + .045 * pulse),
        height: 2 * side * (1.18 + .045 * pulse));
    if (f.previousBloom case final old?) {
      _BloomTexture.draw(canvas, rect, old, opacity * (1 - f.blend));
    }
    _BloomTexture.draw(canvas, rect, image, opacity * f.blend);
  }

  @override
  bool shouldRepaint(_BloomPainter old) =>
      frame != old.frame ||
      light != old.light ||
      subdued != old.subdued ||
      lyrics != old.lyrics;
}
