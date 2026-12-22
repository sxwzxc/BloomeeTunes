part of 'player_flow.dart';

class _FlowPainter extends CustomPainter {
  _FlowPainter(this.frame, this.base, this.devicePixelRatio)
      : super(repaint: frame);

  final ValueNotifier<PlayerLightFrame> frame;
  final Color base;
  final double devicePixelRatio;
  static const _cells = 32;
  static const _side = _cells + 1;
  static final _positions = Float32List.fromList([
    for (var y = 0; y <= _cells; y++)
      for (var x = 0; x <= _cells; x++) ...[x / _cells, y / _cells],
  ]);
  static final _indices = Uint16List.fromList([
    for (var i = 0; i < _side * _cells; i++)
      if (i % _side != _cells) ...[
        i,
        i + 1,
        i + _side,
        i + 1,
        i + _side + 1,
        i + _side,
      ],
  ]);
  final _pixels = Int32List(_side * _side);
  final _paint = Paint();
  late final _grainPaint = Paint()
    ..shader = ui.ImageShader(
      _grainTile,
      TileMode.repeated,
      TileMode.repeated,
      Matrix4.diagonal3Values(1 / devicePixelRatio, 1 / devicePixelRatio, 1)
          .storage,
      filterQuality: FilterQuality.none,
    );

  // Tile at device-pixel scale after interpolation. Stable grain breaks up
  // quantization bands without shimmering or adding a second animated buffer.
  static final _grainTile = _makeGrain();
  static ui.Image _makeGrain() {
    const side = 64;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final random = math.Random(149);
    final paint = Paint()..isAntiAlias = false;
    for (var y = 0; y < side; y++) {
      for (var x = 0; x < side; x++) {
        paint.color = Color(
            (random.nextInt(5) << 24) | (random.nextBool() ? 0xffffff : 0));
        canvas.drawRect(Rect.fromLTWH(x.toDouble(), y.toDouble(), 1, 1), paint);
      }
    }
    final picture = recorder.endRecording();
    final tile = picture.toImageSync(side, side);
    picture.dispose();
    return tile;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final (palette: (a, b, c, d), time: t, :artworkMix) = frame.value;
    final bed = Color.lerp(base, d, .78 * artworkMix)!;
    final primaryGain = 1 + .32 * artworkMix;
    final primaryWash = .16 * artworkMix;
    final shadowGain = .74 - .22 * artworkMix;
    final aspect = math.sqrt((size.width / size.height).clamp(.4, 2.5));
    final sx = math.max(1.0, aspect);
    final sy = math.max(1.0, 1 / aspect);
    final primary = _FlowLobe(
        -.30 + .24 * math.sin(t * .51 + .4),
        -.27 + .18 * math.cos(t * .43 + .8),
        .38 + .05 * math.sin(t * .33),
        .27,
        .64 + t * .16);
    final accent = _FlowLobe(
        .29 + .17 * math.sin(t * .39 + 1.8),
        .06 + .29 * math.cos(t * .46 + 1.7),
        .35,
        .23 + .04 * math.cos(t * .37),
        -.59 - t * .13);
    final wash = _FlowLobe(
        -.15 + .29 * math.sin(t * .44 - .4),
        .33 + .19 * math.cos(t * .31 + 2.9),
        .44 + .04 * math.cos(t * .29),
        .26,
        -.11 + t * .11);
    final shadow = _FlowLobe(.24 + .20 * math.sin(t * .34 + 2.1),
        -.30 + .23 * math.cos(t * .41 + .5), .44, .33, .84 - t * .10);

    // Overlap broad Gaussian lobes in a warped field, rather than drawing and
    // blurring separate circles. The GPU interpolates only this coarse mesh.
    for (var row = 0, i = 0; row < _side; row++) {
      final y = row / _cells - .5;
      for (var column = 0; column < _side; column++, i++) {
        final x = column / _cells - .5;
        final u = (x +
                .13 * math.sin(5.3 * y + 2.1 * x - t * .36) +
                .04 * math.sin(7.2 * y - 4.2 * x + t * .23)) *
            sx;
        final v = (y +
                .11 * math.cos(4.6 * x - 2.7 * y + t * .32) +
                .05 * math.sin(6.2 * x + 5.1 * y - t * .27)) *
            sy;
        final wa = primary.weight(u, v) * primaryGain + primaryWash;
        final wb = accent.weight(u, v) * .93;
        final wc = wash.weight(u, v) * .88;
        final wd = shadow.weight(u, v) * shadowGain + .12;
        final veil = .11 + .62 * x * x + .42 * y * y + .07 * y;
        final blend = (1 - veil) / (wa + wb + wc + wd);
        int channel(double a, double b, double c, double d, double bed) =>
            ((blend * (wa * a + wb * b + wc * c + wd * d) + veil * bed) * 255)
                .round();
        _pixels[i] = 0xff000000 |
            (channel(a.r, b.r, c.r, d.r, bed.r) << 16) |
            (channel(a.g, b.g, c.g, d.g, bed.g) << 8) |
            channel(a.b, b.b, c.b, d.b, bed.b);
      }
    }
    final mesh = ui.Vertices.raw(ui.VertexMode.triangles, _positions,
        colors: _pixels, indices: _indices);
    canvas.save();
    canvas.scale(size.width, size.height);
    canvas.drawVertices(mesh, BlendMode.dst, _paint);
    canvas.restore();
    mesh.dispose();
    canvas.drawRect(Offset.zero & size, _grainPaint);
  }

  @override
  bool shouldRepaint(_FlowPainter oldDelegate) =>
      frame != oldDelegate.frame ||
      base != oldDelegate.base ||
      devicePixelRatio != oldDelegate.devicePixelRatio;
}

class _FlowLobe {
  _FlowLobe(this.x, this.y, double width, double height, double angle)
      : ux = math.cos(angle) / width,
        uy = math.sin(angle) / width,
        vx = -math.sin(angle) / height,
        vy = math.cos(angle) / height;

  final double x, y, ux, uy, vx, vy;

  double weight(double u, double v) {
    final dx = u - x;
    final dy = v - y;
    final major = dx * ux + dy * uy;
    final minor = dx * vx + dy * vy;
    return math.exp(-major * major - minor * minor);
  }
}
