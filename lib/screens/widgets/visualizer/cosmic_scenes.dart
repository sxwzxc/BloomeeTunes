part of 'visualizer_painter.dart';

extension _CosmicScenes on VisualizerPainter {
  double get _beat => reduced ? 0 : motion.beat;
  double get _light => .13 + .87 * motion.light;
  double get _upper => motion.treble;

  void _cosmic(Canvas canvas, Rect r) {
    final s = r.shortestSide;
    if (!transparentBackground) {
      canvas.drawRect(r, Paint()..color = const Color(0xFF030612));
    }
    _haze(canvas, _coverAperture?.centerFor(r) ?? r.center, s * .84, ink.base,
        .045 + .16 * motion.light);
    switch (profile.style) {
      case VisualStyle.tunnel:
        _tunnel(canvas, r);
      case VisualStyle.kaleidoscope:
        _kaleidoscope(canvas, r);
      case VisualStyle.plasma:
        _plasma(canvas, r);
      case VisualStyle.warp:
        _warp(canvas, r);
      case VisualStyle.blackHole:
        _blackHole(canvas, r);
      case VisualStyle.constellation:
        _constellation(canvas, r);
      default:
        break;
    }
  }

  void _haze(
      Canvas canvas, Offset center, double radius, Color color, double alpha) {
    final bounds = Rect.fromCircle(center: center, radius: radius);
    canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              color.withValues(alpha: alpha),
              color.withValues(alpha: 0)
            ],
          ).createShader(bounds));
  }

  // Two wider, faint strokes give the bright filaments a penumbra without
  // allocating a full-screen blur for each ring or each mirrored sector.
  void _strand(
      Canvas canvas, Path path, Paint pen, double width, double alpha) {
    if (glow) {
      for (final spread in [8.0, 3.0]) {
        canvas.drawPath(
            path,
            pen
              ..strokeWidth = width * spread
              ..color = Colors.white.withValues(alpha: alpha * .45 / spread));
      }
    }
    canvas.drawPath(
        path,
        pen
          ..strokeWidth = width
          ..color = Colors.white.withValues(alpha: alpha));
  }

  void _tunnel(Canvas canvas, Rect r) {
    final center = r.center;
    final s = r.shortestSide;
    final aperture = _coverAperture;
    final mouth = aperture == null ? null : aperture.radiusFor(r) + s * .022;
    final reach = r.size.bottomRight(Offset.zero).distance * .56;
    final width = (s / 320).clamp(.65, 3.0);
    final rays = Path();
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..shader = SweepGradient(
              colors: [ink.base, ink.high, ink.base, ink.mid, ink.base])
          .createShader(r);
    final directions = List.generate(
        8,
        (i) => Offset.fromDirection(
            (aperture?.rotation ?? math.pi / 8) + i * _tau / 8));
    for (final dir in directions) {
      final a = center + dir * (mouth ?? s * .045);
      final b = center + dir * reach;
      rays
        ..moveTo(a.dx, a.dy)
        ..lineTo(b.dx, b.dy);
    }
    canvas.drawPath(
        rays,
        pen
          ..strokeWidth = width * .8
          ..color = Colors.white.withValues(alpha: .35 * _light));
    if (aperture != null && mouth != null) {
      _strand(canvas, aperture.outline(center, mouth), pen, width * 1.8,
          .30 + .60 * _light);
    }
    final count = (14 + reach / s * 4).round().clamp(14, 32);
    for (var i = 0; i < count; i++) {
      final z = (i / count + phase * .105) % 1;
      final depth = z * z * z;
      final pulse =
          .055 * bass + .09 * _beat + .022 * _upper * math.sin(i + phase * 4);
      final radius = mouth == null
          ? (s * .04 + depth * reach) * (1 + pulse)
          : mouth + s * .025 + depth * reach * (1 + pulse);
      final fade = math.min(1.0, math.min(z * 6, (1 - z) * 10));
      final alpha = fade * _light * (.36 + .42 * _upper + .2 * _beat);
      final ring = Path()
        ..addPolygon([for (final d in directions) center + d * radius], true);
      _strand(canvas, ring, pen, width * (.4 + 1.65 * z), alpha);
      if (i.isEven) {
        canvas.drawPath(
            ring,
            pen
              ..color = Colors.white.withValues(alpha: alpha * .6)
              ..strokeWidth = width * .5);
        final glints = Path();
        for (final d in directions) {
          final start = center + d * radius;
          final end = center + d * (radius + s * (.003 + .024 * depth));
          glints
            ..moveTo(start.dx, start.dy)
            ..lineTo(end.dx, end.dy);
        }
        canvas.drawPath(
            glints,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = width * 1.45
              ..color = ink.peak.withValues(alpha: alpha));
      }
    }
    if (glow) {
      _haze(canvas, center, s * ((mouth == null ? .17 : .38) + .11 * _beat),
          ink.high, _light * (.28 + .35 * _beat));
    }
  }

  void _kaleidoscope(Canvas canvas, Rect r) {
    final s = r.shortestSide;
    final width = (s / 370).clamp(.55, 2.7);
    final pulse = _beat;
    final aperture = _coverAperture;
    final blend = aperture != null;
    final radius = s *
        (blend
            ? .55 + bass * .025 + pulse * .035
            : .45 + bass * .035 + pulse * .085);
    // Keep the wider petals and their glints inside the available square.
    final reach = blend ? (s * .49 - width * 2.6) / radius : double.infinity;
    final rim = aperture == null ? 0.0 : aperture.radiusFor(r) + s * .018;
    final root = aperture == null ? 0.0 : (rim + width * 2) / radius;
    const wedge = _tau / 8;
    final mid = Color.lerp(ink.mid, ink.high, pulse)!;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..shader = RadialGradient(
              colors: [ink.peak, mid, ink.base, ink.high, mid, ink.base],
              stops: const [0, .2, .36, .58, .78, 1])
          .createShader(Rect.fromCircle(center: r.center, radius: radius));
    final nodes = Path();
    if (aperture != null) {
      _strand(canvas, aperture.outline(r.center, rim), pen, width * 1.65,
          .28 + .6 * _light);
    }
    for (var layer = 0; layer < 5; layer++) {
      final path = Path();
      final t = phase * .77 + layer * 1.35;
      final spread = (.25 + .21 * math.cos(t)) * wedge;
      final inner = blend
          ? root + .038 * layer + .014 * math.sin(2 * t)
          : .055 + .11 * layer + .04 * math.sin(2 * t);
      final tip = math.min(reach,
          inner + (blend ? .21 : .32) + .13 * math.sin(t) + _upper * .09);
      for (var k = 0; k < 8; k++) {
        for (final mirror in [-1, 1]) {
          Offset point(double angle, double distance) =>
              r.center +
              Offset.fromDirection(
                  k * wedge + phase * .14 + mirror * angle, distance * radius);
          final a = point(0, inner);
          final b = point(spread, tip);
          final c = point(wedge * .5, inner + .09);
          final d = point(wedge * .5 - spread,
              blend ? inner + (tip - inner) * .58 : tip * .75);
          path
            ..moveTo(a.dx, a.dy)
            ..lineTo(b.dx, b.dy)
            ..lineTo(c.dx, c.dy)
            ..quadraticBezierTo(d.dx, d.dy, a.dx, a.dy);
          nodes.addOval(
              Rect.fromCircle(center: b, radius: width * (1.2 + _upper * 1.4)));
        }
      }
      _strand(canvas, path, pen, width * (1.35 - layer * .13),
          _light * (.94 - layer * .11));
    }
    canvas.drawPath(
        nodes, Paint()..color = ink.peak.withValues(alpha: _light * .9));
    if (pulse > 0) {
      final wave = Path()
        ..addOval(Rect.fromCircle(
            center: r.center, radius: radius * math.min(reach, 1.12 - pulse)));
      _strand(canvas, wave, pen, width * (1 + pulse * 2), pulse * .9);
    }
  }

  void _plasma(Canvas canvas, Rect r) {
    final shader = plasmaShader;
    if (shader == null) {
      // The canvas path is also used while the GPU program is loading.
      for (var i = 0; i < 5; i++) {
        final t = phase * .48 + i * 2.4;
        final point = r.center +
            Offset(math.cos(t) * r.width * .35,
                math.sin(t * 1.8) * r.height * .39);
        _haze(canvas, point, r.shortestSide * (.4 + energy * .36),
            ink.colors[i % 3], _light * (.48 + _beat * .3));
      }
      return;
    }
    shader
      ..setFloat(0, r.width)
      ..setFloat(1, r.height)
      ..setFloat(2, phase)
      ..setFloat(3, energy)
      ..setFloat(4, _beat)
      ..setFloat(5, _light)
      ..setFloat(6, glow ? 1 : 0);
    var index = 7;
    for (final color in ink.colors) {
      shader
        ..setFloat(index++, color.r)
        ..setFloat(index++, color.g)
        ..setFloat(index++, color.b);
    }
    shader.setFloat(index, transparentBackground ? 1 : 0);
    canvas.drawRect(r, Paint()..shader = shader);
  }

  void _warp(Canvas canvas, Rect r) {
    final s = r.shortestSide;
    final center = r.center;
    final scale = (s / 450).clamp(.45, 2.0);
    final surge = (.45 * bass * bass + .65 * energy * energy + .8 * _beat)
        .clamp(0.0, 1.0);
    if (glow) {
      _haze(canvas, center, s * (.21 + .52 * surge), ink.mid, .36 * _light);
      _haze(canvas, center, s * (.055 + .2 * surge), ink.peak, .76 * _light);
    }
    final colors = [ink.base, ink.mid, ink.high, ink.peak];
    final pen = Paint()..strokeCap = StrokeCap.round;
    for (var i = 0; i < 560; i++) {
      final dir = Offset.fromDirection(i * 2.399963);
      final z = (i * .75487766 + phase * (.16 + .025 * (i % 5))) % 1;
      final depth = z * z;
      final offset =
          Offset(dir.dx * r.width, dir.dy * r.height) * (.013 + .77 * depth);
      final head = center + offset;
      final length = .008 + depth * (.028 + surge * (.22 + (i % 7) * .065));
      final alpha = _light * math.min(1.0, z * 5) * (.26 + .7 * depth);
      final color = colors[i % colors.length];
      final width = scale * (.74 + depth * 2.1);
      canvas.drawLine(
          head - offset * length,
          head,
          pen
            ..strokeWidth = width
            ..color = color.withValues(alpha: alpha));
      if (glow && i.isEven) {
        canvas.drawLine(
            head - offset * (length * .18),
            head,
            pen
              ..strokeWidth = width * 1.3
              ..color = ink.peak.withValues(alpha: alpha));
      }
    }
  }

  void _blackHole(Canvas canvas, Rect r) {
    final s = r.shortestSide;
    final aperture = _coverAperture;
    final center = aperture?.centerFor(r) ?? r.center;
    final horizon = aperture == null
        ? s * (.145 + .023 * bass + .018 * _beat)
        : aperture.radiusFor(r) + s * (.016 + .010 * bass + .008 * _beat);
    final width = (s / 400).clamp(.58, 3.5);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-.16);
    if (glow) {
      _haze(canvas, Offset.zero, horizon * 2, ink.mid, .5 * _light);
      canvas.save();
      canvas.scale(1, .22);
      _haze(canvas, Offset.zero, s * .86, ink.base, .74 * _light);
      canvas.restore();
    }
    final brush = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    // Distant (back) orbits are pulled into a high arc above the horizon;
    // the near side remains a thin, foreshortened disk.
    for (var i = 0; i < 72; i++) {
      final d = (i * .618033989) % 1;
      final radius = horizon * (1.06 + 3.7 * d * d);
      final path = Path();
      final angle = i * 2.4 + phase * (2.3 - d * 1.7);
      final span = .65 + (i % 9) * .61;
      for (var j = 0; j <= 72; j++) {
        final a = angle + span * j / 72;
        final x = radius * math.cos(a);
        final bend = math.max(0.0, 1 - x * x / (horizon * horizon * 3.4));
        final y = math.sin(a) *
            (radius * .17 +
                (math.sin(a) < 0 ? horizon * bend * (.95 + .24 * d) : 0));
        if (j == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      final hot = Color.lerp(ink.high, ink.mid, d)!;
      final color = Color.lerp(hot, ink.base, d * d)!;
      canvas.drawPath(
          path,
          brush
            ..color = color.withValues(
                alpha: _light * (.16 + .45 * (1 - d) + .2 * _upper))
            ..strokeWidth = width * (.6 + (i % 5) * .47));
    }
    final dots = Paint();
    for (var i = 0; i < 320; i++) {
      final d = (i * .75487766) % 1;
      final a = i * 2.4 + phase * (2.5 - 1.8 * d);
      final radius = horizon * (1.12 + 3.4 * d);
      final point = Offset(radius * math.cos(a),
          radius * math.sin(a) * .18 + s * .041 * math.sin(i * 7.1));
      canvas.drawCircle(
          point,
          width * (.38 + i % 4 * .22),
          dots
            ..color = (i.isEven ? ink.peak : ink.mid)
                .withValues(alpha: _light * (.3 + .55 * _upper)));
    }
    if (glow) {
      canvas.drawCircle(
          Offset.zero,
          horizon,
          brush
            ..color = ink.mid.withValues(alpha: _light * .85)
            ..strokeWidth = width * (6 + 8 * _beat)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, width * 5));
    }
    if (aperture == null) {
      canvas.drawCircle(
          Offset.zero,
          horizon,
          Paint()
            ..color = Colors.black
                .withValues(alpha: transparentBackground ? .35 : 1));
    }
    canvas.drawCircle(
        Offset.zero,
        horizon,
        brush
          ..maskFilter = null
          ..strokeWidth = width * (1.35 + .95 * bass + 2 * _beat)
          ..color = ink.peak.withValues(
              alpha: aperture == null ? _light : .25 + .75 * _light));
    canvas.drawArc(
        Rect.fromCircle(center: Offset.zero, radius: horizon * 1.07),
        .05,
        math.pi - .1,
        false,
        brush
          ..strokeWidth = width
          ..color = ink.high.withValues(alpha: .78 * _light));
    canvas.restore();
  }

  void _constellation(Canvas canvas, Rect r) {
    final s = r.shortestSide;
    final scale = (s / 380).clamp(.6, 2.1);
    final count = (80 * r.longestSide / s).round().clamp(80, 160);
    if (glow) {
      _haze(canvas, r.centerLeft + Offset(r.width * .24, -s * .27), s * .61,
          ink.mid, .12 * _light);
      _haze(canvas, r.centerRight + Offset(-r.width * .16, s * .26), s * .75,
          ink.base, .19 * _light);
    }
    final points = <Offset>[];
    final pen = Paint()..strokeWidth = .7 * scale;
    final limit = math.sqrt(r.width * r.height / count) * (.65 + 1.35 * energy);
    final limitSquared = limit * limit;
    for (var i = 0; i < count; i++) {
      final t = phase * (.15 + i % 4 * .05) + i;
      final point = Offset(r.width * ((i * .754877666) % 1),
              r.height * ((i * .569840291) % 1)) +
          Offset(math.sin(t), math.cos(t * 1.37)) * (s * .074);
      if (energy > 0) {
        for (final neighbor in points) {
          final distance = (neighbor - point).distanceSquared;
          if (distance >= limitSquared) continue;
          final opacity =
              (1 - distance / limitSquared) * energy * (.65 + .35 * _beat);
          canvas.drawLine(point, neighbor,
              pen..color = ink.high.withValues(alpha: opacity));
        }
      }
      points.add(point);
      final bright = .48 + .23 * math.sin(t * 3) + (i % 5) * .07;
      final radius = scale * (.65 + (i % 5) * .29 + .62 * _upper);
      if (glow && i % 4 == 0) {
        _haze(canvas, point, radius * 5, ink.mid, _light * bright * .54);
      }
      canvas.drawCircle(
          point,
          radius,
          pen
            ..color = (i.isEven ? ink.peak : ink.high)
                .withValues(alpha: _light * bright));
    }
  }
}
