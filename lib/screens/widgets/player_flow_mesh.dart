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
  static final _uWide = _columnWave(2.1);
  static final _uFine = _columnWave(-4.2);
  static final _vWide = _columnWave(4.6);
  static final _vFine = _columnWave(6.2);

  static List<(double, double)> _columnWave(double frequency) =>
      List.generate(_side, (column) {
        final phase = frequency * (column / _cells - .5);
        return (math.sin(phase), math.cos(phase));
      }, growable: false);

  static double _wave((double, double) column, double sinRow, double cosRow) =>
      column.$1 * cosRow + column.$2 * sinRow;

  final _pixels = Int32List(_side * _side);
  final _paint = Paint();
  static const _transferSteps = 2048;
  static final _srgb = Uint8List.fromList([
    for (var i = 0; i <= _transferSteps; i++)
      (_encode(i / _transferSteps) * 255).round(),
  ]);
  static double _encode(double c) =>
      c <= .0031308 ? c * 12.92 : 1.055 * math.pow(c, 1 / 2.4) - .055;
  static double _linear(double c) =>
      c <= .04045 ? c / 12.92 : math.pow((c + .055) / 1.055, 2.4).toDouble();
  static (double, double, double) _linearRgb(Color color) =>
      (_linear(color.r), _linear(color.g), _linear(color.b));
  late final _grainPaint = Paint()
    ..shader = ui.ImageShader(
      _grainTile,
      TileMode.repeated,
      TileMode.repeated,
      Matrix4.diagonal3Values(1 / devicePixelRatio, 1 / devicePixelRatio, 1)
          .storage,
      // Linear sampling keeps the 1-device-pixel grain stable when a
      // fractional DPR or offset lands it between raster pixels.
      filterQuality: FilterQuality.low,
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
    final PlayerLightFrame(palette: (a, b, c, d), time: t, :artworkMix) =
        frame.value;
    final (ar, ag, ab) = _linearRgb(a);
    final (br, bg, bb) = _linearRgb(b);
    final (cr, cg, cb) = _linearRgb(c);
    final (dr, dg, db) = _linearRgb(d);
    final bed = Color.lerp(base, a, artworkMix)!;
    final (vr, vg, vb) = _linearRgb(bed);
    final primaryGain = 1 + .36 * artworkMix;
    final primaryWash = .23 * artworkMix;
    final accentGain = .93 + 1.05 * artworkMix;
    final washGain = .88 + .04 * artworkMix;
    final shadowGain = .74 - .40 * artworkMix;
    final aspect = math.sqrt((size.width / size.height).clamp(.4, 2.5));
    final sx = math.max(1.0, aspect);
    final sy = math.max(1.0, 1 / aspect);
    final primary = _FlowLobe(
        -.30 + .22 * artworkMix + .24 * math.sin(t * .51 + .4),
        -.27 + .53 * artworkMix + .18 * math.cos(t * .43 + .8),
        .38 + .17 * artworkMix + .05 * math.sin(t * .33),
        .27 + .19 * artworkMix,
        .64 + t * .16);
    final accent = _FlowLobe(
        .29 - .76 * artworkMix + .17 * math.sin(t * .39 + 1.8),
        .06 - .55 * artworkMix + .29 * math.cos(t * .46 + 1.7),
        .35 + .20 * artworkMix,
        .23 + .18 * artworkMix + .04 * math.cos(t * .37),
        -.59 - t * .13);
    final wash = _FlowLobe(
        -.15 + .58 * artworkMix + .29 * math.sin(t * .44 - .4),
        .33 - .38 * artworkMix + .19 * math.cos(t * .31 + 2.9),
        .44 + .08 * artworkMix + .04 * math.cos(t * .29),
        .26 + .08 * artworkMix,
        -.11 + t * .11);
    final shadow = _FlowLobe(.24 + .20 * math.sin(t * .34 + 2.1),
        -.30 + .23 * math.cos(t * .41 + .5), .44, .33, .84 - t * .10);

    // Overlap broad Gaussian lobes in a warped field, rather than drawing and
    // blurring separate circles. The GPU interpolates only this coarse mesh.
    for (var row = 0, i = 0; row < _side; row++) {
      final y = row / _cells - .5;
      // Split each warp phase by axis so trig is evaluated per row, not vertex.
      final uWide = 5.3 * y - t * .36;
      final uFine = 7.2 * y + t * .23;
      final vWide = -2.7 * y + t * .32 + math.pi / 2;
      final vFine = 5.1 * y - t * .27;
      final sinUWide = math.sin(uWide), cosUWide = math.cos(uWide);
      final sinUFine = math.sin(uFine), cosUFine = math.cos(uFine);
      final sinVWide = math.sin(vWide), cosVWide = math.cos(vWide);
      final sinVFine = math.sin(vFine), cosVFine = math.cos(vFine);
      for (var column = 0; column < _side; column++, i++) {
        final x = column / _cells - .5;
        final u = (x +
                .13 * _wave(_uWide[column], sinUWide, cosUWide) +
                .04 * _wave(_uFine[column], sinUFine, cosUFine)) *
            sx;
        final v = (y +
                .11 * _wave(_vWide[column], sinVWide, cosVWide) +
                .05 * _wave(_vFine[column], sinVFine, cosVFine)) *
            sy;
        // Nonlinear weights give each pigment a recognizable core without
        // hard boundaries. Mix in linear light to avoid a muddy overlap.
        double shape(double weight) => weight * (1 - artworkMix * (1 - weight));
        final wa = shape(primary.weight(u, v)) * primaryGain + primaryWash;
        final wb = shape(accent.weight(u, v)) * accentGain;
        final wc = shape(wash.weight(u, v)) * washGain;
        final wd = shadow.weight(u, v) * shadowGain + .12 - .09 * artworkMix;
        final veil = (.11 + .62 * x * x + .42 * y * y + .07 * y) *
            (1 - .58 * artworkMix);
        final blend = (1 - veil) / (wa + wb + wc + wd);
        double mix(double a, double b, double c, double d, double bed) =>
            blend * (wa * a + wb * b + wc * c + wd * d) + veil * bed;
        int channel(double a, double b, double c, double d, double bed,
            double la, double lb, double lc, double ld, double lbed) {
          if (artworkMix == 0) return (mix(a, b, c, d, bed) * 255).round();
          final pigment =
              _srgb[(mix(la, lb, lc, ld, lbed) * _transferSteps).round()];
          if (artworkMix == 1) return pigment;
          return ui
              .lerpDouble(mix(a, b, c, d, bed) * 255, pigment, artworkMix)!
              .round();
        }

        _pixels[i] = 0xff000000 |
            (channel(a.r, b.r, c.r, d.r, bed.r, ar, br, cr, dr, vr) << 16) |
            (channel(a.g, b.g, c.g, d.g, bed.g, ag, bg, cg, dg, vg) << 8) |
            channel(a.b, b.b, c.b, d.b, bed.b, ab, bb, cb, db, vb);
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
