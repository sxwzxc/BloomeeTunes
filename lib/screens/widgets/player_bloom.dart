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
  const PlayerBloom({super.key, this.subdued = false, this.rimRadius});
  final bool subdued;
  final double? rimRadius;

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
                  subdued: subdued, rimRadius: rimRadius))),
    ));
  }
}

class _BloomPainter extends CustomPainter {
  _BloomPainter(this.frame, this.light,
      {this.subdued = false, this.lyrics = false, this.rimRadius})
      : super(repaint: frame);
  final ValueListenable<PlayerLightFrame> frame;
  final bool light, subdued, lyrics;
  final double? rimRadius;

  static final _spillLight = _lighten(1.04, 28);
  static final _rimLight = _lighten(.87, 76);
  static ColorFilter _lighten(double gain, double bias) => ColorFilter.matrix([
        gain, 0, 0, 0, bias, // Red
        0, gain, 0, 0, bias, // Green
        0, 0, gain, 0, bias, // Blue
        0, 0, 0, 1, 0, // Alpha
      ]);

  static const _normals = [
    Offset(0, -1),
    Offset(1, 0),
    Offset(0, 1),
    Offset(-1, 0),
  ];

  // The mesh stretches a narrow strip from just inside each edge outwards.
  // Texture coordinates stay on that edge, so pink can't drift onto a blue side.
  ui.Vertices _spill(double time) {
    const sectors = 12;
    final positions = <Offset>[];
    final samples = <Offset>[];
    final colors = <Color>[];
    final triangles = <int>[];
    void plume(Offset center, Offset tangent, Offset axis, double width,
        double length, double alpha, Offset sample, double sampleWidth) {
      final start = positions.length;
      for (final (ring, (radius, falloff))
          in const [(0.0, 1.0), (.32, .69), (.65, .18), (1.0, 0.0)].indexed) {
        for (var n = 0; n < sectors; n++) {
          final phi = n * 2 * math.pi / sectors;
          final along = math.cos(phi) * radius;
          positions.add(center +
              tangent * (along * width) +
              axis * (math.sin(phi) * radius * length));
          samples.add(sample + tangent * (along * sampleWidth));
          colors.add(Colors.white.withValues(alpha: alpha * falloff));
          if (ring == 0) continue;
          final a = start + (ring - 1) * sectors + n;
          final b = start + (ring - 1) * sectors + (n + 1) % sectors;
          triangles.addAll([a, b, a + sectors, b, b + sectors, a + sectors]);
        }
      }
    }

    for (final (i, normal) in _normals.indexed) {
      final tangent = Offset(-normal.dy, normal.dx);
      final phase = time * (.76 + .09 * i) + i * 1.6 - .8;
      final along = .29 * math.sin(phase);
      final reach = .225 + .088 * math.cos(phase * .87 + 1);
      final pitch = math.sin(phase * .73 + .8) * .49;
      final sample =
          const Offset(96, 96) + normal * 33 + tangent * (along * 96);
      plume(
          normal * (.51 + reach * .32) + tangent * along,
          tangent,
          normal + tangent * pitch,
          .19,
          reach,
          .67 + .25 * math.cos(phase - .9),
          sample,
          12);
      if (subdued) continue;
      for (var j = 0; j < 3; j++) {
        // Fixed, staggered phases keep the dust sparse and prevent random flicker.
        final drift = time * (.36 + j * .045) + i * 2.3 + j * 1.9;
        final x = (j - 1) * .25 + .058 * math.sin(drift);
        final y = .065 + .045 * j + .026 * math.cos(drift + 1);
        final radius = .004 + .0015 * ((i + j) % 3);
        plume(
            normal * (.5 + y) + tangent * x,
            tangent,
            normal,
            radius,
            radius,
            .24 + .18 * math.sin(drift),
            const Offset(96, 96) + normal * 31 + tangent * (x * 96),
            0);
      }
    }
    return ui.Vertices(ui.VertexMode.triangles, positions,
        colors: colors, textureCoordinates: samples, indices: triangles);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final f = frame.value;
    final image = f.bloom;
    if (image == null || size.isEmpty) return;
    final pulse = math.sin(f.time * .7);
    final opacity = (subdued
            ? .31
            : light
                ? .55
                : .82) *
        (.94 + .06 * pulse);
    final side = size.shortestSide * (lyrics ? 1.02 : 1 / 2.5);
    final center = Offset(size.width * .5, size.height * (lyrics ? .44 : .5));
    final rect = Rect.fromCenter(
        center: lyrics
            ? center
            : center +
                Offset(math.sin(f.time * .61), math.sin(f.time * .53)) *
                    (side * .053),
        width: 2 * side * (1.18 + .045 * pulse),
        height: 2 *
            side *
            (1.18 + (lyrics ? .045 * pulse : .053 * math.sin(f.time * .56))));
    final old = f.previousBloom;
    if (old != null) {
      _BloomTexture.draw(canvas, rect, old, opacity * (1 - f.blend));
    }
    _BloomTexture.draw(canvas, rect, image, opacity * f.blend);
    if (lyrics) return;

    final mesh = _spill(f.time);
    final paint = Paint()
      ..filterQuality = FilterQuality.low
      ..colorFilter = _spillLight;
    final radius = rimRadius;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(side);
    void drawSpill(ui.Image image, double mix) {
      if (mix <= 0) return;
      paint
        ..shader = ui.ImageShader(
            image, TileMode.clamp, TileMode.clamp, Matrix4.identity().storage)
        ..color = Colors.white.withValues(
            alpha: mix *
                (subdued
                    ? .35
                    : light
                        ? .62
                        : .94));
      canvas.drawVertices(mesh, BlendMode.modulate, paint);
    }

    void drawRim(ui.Image image, double mix) {
      if (mix <= 0 || radius == null) return;
      const scale = 2 / _BloomTexture._side;
      final mapping = Matrix4.diagonal3Values(scale, scale, 1)
        ..setTranslationRaw(-1, -1, 0);
      final rim = RRect.fromRectAndRadius(
          const Rect.fromLTRB(-.5, -.5, .5, .5).inflate(.8 / side),
          Radius.circular((radius + .8) / side));
      canvas.drawRRect(
          rim,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.2 / side
            ..filterQuality = FilterQuality.low
            ..shader = ui.ImageShader(
                image, TileMode.clamp, TileMode.clamp, mapping.storage)
            ..color = Colors.white.withValues(alpha: mix * (light ? .57 : .98))
            ..colorFilter = _rimLight);
    }

    if (old != null) drawSpill(old, 1 - f.blend);
    drawSpill(image, f.blend);
    if (old != null) drawRim(old, 1 - f.blend);
    drawRim(image, f.blend);
    canvas.restore();
    mesh.dispose();
  }

  @override
  bool shouldRepaint(_BloomPainter old) =>
      frame != old.frame ||
      light != old.light ||
      subdued != old.subdued ||
      lyrics != old.lyrics ||
      rimRadius != old.rimRadius;
}
