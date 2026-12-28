import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:flutter/material.dart';

import 'visualizer_cover_aperture.dart';
import 'visualizer_motion.dart';

part 'cosmic_scenes.dart';

const _tau = math.pi * 2;

class VisualInks {
  const VisualInks(this.base, this.mid, this.high, this.peak);
  final Color base, mid, high, peak;

  factory VisualInks.forPalette(VisualPalette palette, Color? artwork) {
    final cover = HSLColor.fromColor(artwork ?? AppTheme.accentColor1light);
    return switch (palette) {
      VisualPalette.classic => const VisualInks(Color(0xFF10A478),
          Color(0xFFDA8800), Color(0xFFE23A59), Color(0xFFFFFDEB)),
      VisualPalette.cyan => const VisualInks(Color(0xFF00BB9D),
          Color(0xFF3EF4DA), Color(0xFF83F9FF), Color(0xFFF2FFFF)),
      VisualPalette.amber => const VisualInks(Color(0xFFFFB951),
          Color(0xFFFF8739), Color(0xFFFF5935), Color(0xFFFFF2C1)),
      VisualPalette.bloom => const VisualInks(Color(0xFF9686FF),
          Color(0xFFFF6DB3), Color(0xFFFFAD83), Color(0xFFFFF5F8)),
      VisualPalette.ice => const VisualInks(Color(0xFF305BFF),
          Color(0xFF39BEFF), Color(0xFF85F9FF), Color(0xFFF2FEFF)),
      VisualPalette.neon => const VisualInks(Color(0xFF7044FF),
          Color(0xFFFF429F), Color(0xFF27F9FA), Color(0xFFFFF2FA)),
      VisualPalette.gold => const VisualInks(Color(0xFFE44920),
          Color(0xFFFF983C), Color(0xFFFFDC78), Color(0xFFFFFAD9)),
      VisualPalette.violet => const VisualInks(Color(0xFF5535DE),
          Color(0xFFAC5BFF), Color(0xFFFF83D9), Color(0xFFFFF2FF)),
      VisualPalette.artwork => VisualInks(
          cover.withHue((cover.hue + 322) % 360).withLightness(0.6).toColor(),
          cover.withLightness(0.65).toColor(),
          cover.withHue((cover.hue + 30) % 360).withLightness(0.78).toColor(),
          cover.withLightness(0.95).toColor(),
        ),
    };
  }

  List<Color> get colors => [base, mid, high];
}

class VisualizerPainter extends CustomPainter {
  VisualizerPainter(this.motion, this.profile, this.artwork, this.reduced,
      {this.edgeToEdge = false,
      this.transparentBackground = false,
      this.plasmaShader})
      : ink = VisualInks.forPalette(profile.params.palette, artwork),
        super(repaint: motion);

  final VisualizerMotion motion;
  final VisualizerProfile profile;
  final Color? artwork;
  final bool reduced;
  final bool edgeToEdge;
  final bool transparentBackground;
  final ui.FragmentShader? plasmaShader;
  final VisualInks ink;
  late final _coverAperture = profile.blendCover
      ? VisualizerCoverAperture.forStyle(profile.style)
      : null;
  Size? _coverClipSize;
  Path? _coverClip;
  late final _auroraSpectrum = Float64List(motion.bars.length);
  late final _auroraNodes = Float64List(motion.bars.length * 2 + 1);
  VisualParams get p => profile.params;
  double get phase => reduced ? 0 : motion.phase;
  double get energy => motion.energy;
  double get bass => motion.bass;
  bool get glow => !reduced && p.glow;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.shortestSide < 2) return;
    canvas.save();
    final scene = Offset.zero & size;
    if (_coverAperture case final aperture?) {
      if (_coverClipSize != size) {
        _coverClipSize = size;
        _coverClip = Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(scene)
          ..addPath(
              aperture.outline(
                  aperture.centerFor(scene), aperture.radiusFor(scene)),
              Offset.zero);
      }
      canvas.clipPath(_coverClip!);
    } else {
      canvas.clipRect(scene);
    }
    final margin =
        size.shortestSide * (profile.style == VisualStyle.retro ? .06 : .035);
    final horizontal = edgeToEdge ? 0.0 : margin;
    final bottomAligned = profile.style == VisualStyle.retro ||
        profile.style == VisualStyle.ridges;
    final rect = Rect.fromLTRB(
        horizontal,
        profile.blendCover && bottomAligned ? size.height * .48 : margin,
        size.width - horizontal,
        size.height - margin);
    final dim = !profile.style.isCosmic &&
        profile.style != VisualStyle.retro &&
        motion.light < 1;
    if (dim) {
      canvas.saveLayer(
          Offset.zero & size,
          Paint()
            ..color = Colors.white.withValues(alpha: .14 + .86 * motion.light));
    }
    switch (profile.style) {
      case VisualStyle.retro:
        _retro(canvas, rect);
      case VisualStyle.halo:
        _halo(canvas, rect, scene);
      case VisualStyle.aurora:
        _aurora(canvas, rect);
      case VisualStyle.scope:
        _scope(canvas, rect);
      case VisualStyle.ridges:
        _ridges(canvas, rect);
      case VisualStyle.stars:
        _stars(canvas, rect);
      case VisualStyle.tunnel:
      case VisualStyle.kaleidoscope:
      case VisualStyle.plasma:
      case VisualStyle.warp:
      case VisualStyle.blackHole:
      case VisualStyle.constellation:
        _cosmic(canvas, scene);
    }
    if (dim) canvas.restore();
    canvas.restore();
  }

  void _retro(Canvas canvas, Rect area) {
    final count = p.bands;
    final width = area.width / count;
    final gap = math.min(width * .25, math.max(1.0, width * .14));
    final rows = (area.height / 7).round().clamp(12, 56);
    final pitch = area.height / (rows + 1);
    final line = pitch * .70;
    final cap = math.min(pitch * .55, math.max(1.5, area.height * .008));
    final bottom = area.bottom - pitch * .15;
    final height = rows * pitch;
    final classic = p.palette == VisualPalette.classic;
    final gradient = LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      colors: classic
          ? [ink.base, ink.base, ink.mid, ink.mid, ink.high, ink.high]
          : ink.colors,
      stops: classic ? const [0, .60, .60, .83, .83, 1] : null,
    ).createShader(
        Rect.fromLTWH(area.left, bottom - height, area.width, height));
    final lit = Path();
    final grid = Path();
    final peaks = Path();
    final light = Path();
    for (var band = 0; band < count; band++) {
      final x = area.left + band * width + gap / 2;
      final bar = width - gap;
      final level = motion.bars[band];
      final steps = (level * rows).round();
      if (p.segmented) {
        for (var i = 0; i < (p.grid ? rows : steps); i++) {
          final cell = Rect.fromLTWH(x, bottom - i * pitch - line, bar, line);
          (i < steps ? lit : grid).addRect(cell);
        }
      } else if (level > 0) {
        lit.addRect(
            Rect.fromLTWH(x, bottom - height * level, bar, height * level));
      }
      final peak = motion.peaks[band];
      if (peak > 0) {
        final y = bottom -
            (p.segmented
                ? math.max(steps * pitch, peak * height)
                : peak * height);
        peaks.addRect(Rect.fromLTWH(x, y - cap - pitch * .16, bar, cap));
      }
      if (glow && level > 0) {
        light.addRect(
            Rect.fromLTWH(x, bottom - height * level, bar, height * level));
      }
    }
    if (p.segmented && p.grid) {
      canvas.drawPath(
          grid,
          Paint()
            ..shader = gradient
            ..color = Colors.white.withValues(alpha: .115));
    }
    if (glow && motion.moving) {
      // Blur complete silhouettes, never each cell of the display.
      canvas.drawPath(
          light,
          Paint()
            ..shader = gradient
            ..color = Colors.white.withValues(alpha: .28)
            ..maskFilter =
                MaskFilter.blur(BlurStyle.normal, pitch.clamp(2.0, 8.0)));
      canvas.drawPath(
          peaks,
          Paint()
            ..color = ink.peak.withValues(alpha: .74)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, cap * 1.55));
    }
    canvas.drawPath(lit, Paint()..shader = gradient);
    if (classic && glow) {
      canvas.drawPath(
          lit,
          Paint()
            ..shader = gradient
            ..blendMode = BlendMode.plus
            ..color = Colors.white.withValues(alpha: .43));
    }
    canvas.drawPath(peaks, Paint()..color = ink.peak);
  }

  double _sample(List<double> levels, double t) {
    final index = t.clamp(0.0, 1.0) * (p.bands - 1);
    final i = index.floor();
    return ui.lerpDouble(
        levels[i], levels[math.min(i + 1, p.bands - 1)], index - i)!;
  }

  void _halo(Canvas canvas, Rect r, Rect scene) {
    final core = _coverAperture?.radiusFor(scene);
    final radius =
        core != null ? scene.shortestSide * .49 : r.shortestSide * .48;
    final center = r.center;
    final inner = core != null
        ? core + radius * (.075 + bass * .048)
        : radius * (.42 + bass * .082);
    final rayReach = core != null ? .27 : .46;
    final colors = [...ink.colors, ink.mid, ink.base];
    final sweep =
        SweepGradient(colors: colors, transform: GradientRotation(phase * .4))
            .createShader(r);
    if (glow) {
      canvas.drawCircle(
          center,
          radius,
          Paint()
            ..shader = RadialGradient(
              colors: [
                Colors.transparent,
                ink.mid.withValues(alpha: .08 + .19 * energy),
                Colors.transparent
              ],
              stops: [0, inner / radius, 1],
            ).createShader(Rect.fromCircle(center: center, radius: radius)));
    }
    final count = p.bands * 4;
    final rays = Float32List(count * 4);
    final outline = Path();
    final lineWidth = (inner * _tau / count * .62).clamp(.65, 4.0);
    for (var i = 0; i < count; i++) {
      final t = i / count;
      final direction =
          Offset.fromDirection(t * _tau + math.pi / 2 + phase * .12);
      final level = _sample(motion.bars, 1 - (2 * t - 1).abs());
      final a = center + direction * inner;
      final b =
          center + direction * (inner + radius * (.015 + rayReach * level));
      rays[i * 4] = a.dx;
      rays[i * 4 + 1] = a.dy;
      rays[i * 4 + 2] = b.dx;
      rays[i * 4 + 3] = b.dy;
      if (i == 0) {
        outline.moveTo(b.dx, b.dy);
      } else {
        outline.lineTo(b.dx, b.dy);
      }
    }
    outline.close();
    final brush = Paint()
      ..shader = sweep
      ..strokeWidth = lineWidth
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    canvas.drawRawPoints(ui.PointMode.lines, rays, brush);
    canvas.drawPath(
        outline,
        brush
          ..strokeWidth = lineWidth * .46
          ..color = Colors.white.withValues(alpha: .6));
    canvas.drawCircle(
        center,
        core == null ? inner * .93 : core + (inner - core) * .42,
        brush
          ..strokeWidth = lineWidth * .66
          ..color = Colors.white);
    for (var i = 0; i < 3; i++) {
      canvas.drawArc(
          Rect.fromCircle(
              center: center,
              radius: core == null
                  ? inner * (.76 - i * .08)
                  : inner + radius * (.04 + i * .045)),
          i * _tau / 3 - phase * (i + 1) * .55,
          .35 + bass * 1.6,
          false,
          brush..color = Colors.white.withValues(alpha: .28 + .42 * bass));
    }
  }

  // Seeded keyframes vary the shape even for a steady spectrum. Interpolation
  // makes the drift continuous and keeps painting a pure function of phase.
  static double _auroraDrift(double position, int seed) {
    double key(int i) {
      var bits = (i * 374761393 + seed * 668265263) & 0xffffffff;
      bits = ((bits ^ (bits >>> 13)) * 15401) & 0xffffffff;
      return ((bits ^ (bits >>> 16)) & 0xffff) / 32767.5 - 1;
    }

    final i = position.floor();
    final t = position - i;
    final smooth = t * t * t * (t * (6 * t - 15) + 10);
    return ui.lerpDouble(key(i), key(i + 1), smooth)!;
  }

  double _auroraLevel(double fraction) {
    final last = p.bands - 1;
    final index = fraction * last;
    final i = index.floor();
    final t = index - i;
    final a = _auroraSpectrum[math.max(0, i - 1)];
    final b = _auroraSpectrum[i];
    final c = _auroraSpectrum[math.min(last, i + 1)];
    final d = _auroraSpectrum[math.min(last, i + 2)];
    // Cubic B-spline: preserve the spectrum envelope without the slopes
    // changing abruptly at band boundaries or overshooting the band range.
    return (a + 4 * b + c +
            t * (3 * (c - a) +
                t * (3 * (a - 2 * b + c) + t * (-a + 3 * b - 3 * c + d)))) /
        6;
  }

  void _aurora(Canvas canvas, Rect r) {
    final count = 2 + (p.density / 20).round();
    final shader = LinearGradient(colors: ink.colors).createShader(r);
    final brush = Paint()
      ..shader = shader
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final width = (r.height * .006).clamp(1.0, 2.5);
    final points = math.max(64, p.bands * 2);
    final lastBand = p.bands - 1;
    final bars = motion.bars;
    for (var i = 0; i <= lastBand; i++) {
      _auroraSpectrum[i] = (bars[math.max(0, i - 2)] +
              2 * bars[math.max(0, i - 1)] +
              3 * bars[i] +
              2 * bars[math.min(lastBand, i + 1)] +
              bars[math.min(lastBand, i + 2)]) /
          9;
    }
    const fold = .025;
    final foldScale = .91 / (math.sqrt(.25 + fold * fold) - fold);
    final step = r.width / points;
    final clock = phase;
    final nodes = _auroraNodes;
    for (var layer = count; layer >= 0; layer--) {
      final depth = layer / count;
      final seed = layer * 4;
      final frequency = (1.4 + depth * .52 +
              .24 * _auroraDrift(clock * .48, seed)) *
          _tau;
      final travel = clock * 2.1 + depth * 3.3;
      final warp = .82 * _auroraDrift(clock * .69, seed + 1);
      final overtone = .13 + .055 * _auroraDrift(clock * .62, seed + 2);
      final skew = .95 * _auroraDrift(clock * .86, seed + 3);
      nodes[0] = nodes[points] = r.center.dy;
      for (var i = 1; i < points; i++) {
        final t = i / points;
        final x = t - .5;
        final f = (math.sqrt(x * x + fold * fold) - fold) * foldScale +
            depth * .085;
        final taper = math.sin(t * math.pi);
        final envelope = taper * taper * (.18 * bass + .82 * _auroraLevel(f));
        final phi = t * frequency + travel + warp * taper;
        nodes[i] = r.center.dy +
            r.height *
                envelope *
                (.31 * math.sin(phi) +
                    overtone * math.sin(phi * 2.2 - clock * 3 + skew));
      }

      // Shared tangents keep the joins smooth; the tapered ends meet the
      // baseline horizontally instead of ending with a straight segment.
      final path = Path()..moveTo(r.left, nodes[0]);
      var outgoing = 0.0;
      for (var i = 1; i <= points; i++) {
        final x = r.left + i * step;
        final incoming = i == points ? 0.0 : (nodes[i + 1] - nodes[i - 1]) / 6;
        path.cubicTo(x - step * 2 / 3, nodes[i - 1] + outgoing,
            x - step / 3, nodes[i] - incoming, x, nodes[i]);
        outgoing = incoming;
      }
      if (glow && layer == 0) {
        canvas.drawPath(
            path,
            Paint()
              ..shader = shader
              ..style = PaintingStyle.stroke
              ..strokeWidth = width * 4
              ..maskFilter = MaskFilter.blur(BlurStyle.normal, width * 3));
      }
      canvas.drawPath(
          path,
          brush
            ..strokeWidth = width * (1.2 - depth * .65)
            ..color = Colors.white.withValues(alpha: .82 - depth * .60));
      path.close();
      canvas.drawPath(
          path,
          Paint()
            ..shader = shader
            ..color = Colors.white.withValues(alpha: .14 - depth * .09));
    }
  }

  void _scope(Canvas canvas, Rect r) {
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    if (p.grid) {
      final grid = Path();
      final interval = r.shortestSide / 8;
      for (double x = r.center.dx; x <= r.right; x += interval) {
        grid
          ..moveTo(x, r.top)
          ..lineTo(x, r.bottom)
          ..moveTo(r.center.dx * 2 - x, r.top)
          ..lineTo(r.center.dx * 2 - x, r.bottom);
      }
      for (double y = r.center.dy; y <= r.bottom; y += interval) {
        grid
          ..moveTo(r.left, y)
          ..lineTo(r.right, y)
          ..moveTo(r.left, r.center.dy * 2 - y)
          ..lineTo(r.right, r.center.dy * 2 - y);
      }
      canvas.drawPath(grid, pen..color = ink.mid.withValues(alpha: .095));
    }
    final width = (r.height * .006).clamp(1.25, 3.0);
    final shader = LinearGradient(colors: ink.colors).createShader(r);
    for (int i = motion.history.length; i >= 0; i--) {
      final wave = i == 0 ? motion.wave : motion.history[i - 1];
      final path = Path();
      for (int j = 0; j < wave.length; j++) {
        final x = r.left + r.width * j / (wave.length - 1);
        final y = r.center.dy - wave[j] * r.height * .47;
        if (j == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      if (i == 0 && glow) {
        canvas.drawPath(
            path,
            Paint()
              ..shader = shader
              ..strokeWidth = width * 3
              ..style = PaintingStyle.stroke
              ..maskFilter = MaskFilter.blur(BlurStyle.normal, width * 2));
      }
      final opacity =
          i == 0 ? 1.0 : .35 * (1 - i / (motion.history.length + 1));
      canvas.drawPath(
          path,
          pen
            ..shader = shader
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = width
            ..color = Colors.white.withValues(alpha: opacity));
    }
  }

  void _ridges(Canvas canvas, Rect r) {
    final count = math.min(p.trails, motion.history.length);
    final brush = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    for (var layer = count; layer >= 0; layer--) {
      final depth = layer / p.trails;
      final levels = layer == 0 ? motion.bars : motion.history[layer - 1];
      final bottom = r.bottom - r.height * (.06 + depth * .54);
      final width = r.width * (1 - .27 * depth);
      final ridge = Path();
      for (int i = 0; i < p.bands; i++) {
        final t = i / (p.bands - 1);
        final y = bottom -
            levels[i] *
                r.height *
                (.54 - .18 * depth) *
                (.35 + .65 * math.sin(t * math.pi));
        final x = r.center.dx + width * (t - .5);
        if (i == 0) {
          ridge.moveTo(x, y);
        } else {
          ridge.lineTo(x, y);
        }
      }
      final inkLine = Color.lerp(ink.high, ink.base, depth)!;
      final face = Path.from(ridge)
        ..lineTo(r.center.dx + width / 2, r.bottom)
        ..lineTo(r.center.dx - width / 2, r.bottom)
        ..close();
      canvas.drawPath(
          face,
          Paint()
            ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  inkLine.withValues(alpha: glow ? .64 : .24),
                  transparentBackground
                      ? inkLine.withValues(alpha: 0)
                      : AppTheme.themeColor.withValues(alpha: .94)
                ]).createShader(Rect.fromLTRB(r.left, bottom - .48 * r.height,
                r.right, transparentBackground ? r.bottom : bottom)));
      canvas.drawPath(
          ridge,
          brush
            ..color = inkLine.withValues(alpha: 1 - depth * .55)
            ..strokeWidth = 2.2 - depth * 1.3);
    }
  }

  void _stars(Canvas canvas, Rect r) {
    final count = p.density * 5;
    final center = r.center;
    final radius = r.longestSide * .68;
    final stroke = Paint()..strokeCap = StrokeCap.round;
    final colors = ink.colors;
    if (glow) {
      final core = r.shortestSide * (.2 + .23 * bass);
      canvas.drawCircle(
          center,
          core,
          Paint()
            ..shader = RadialGradient(
              colors: [
                ink.peak.withValues(alpha: .38 * bass),
                ink.mid.withValues(alpha: .14 * energy),
                Colors.transparent
              ],
            ).createShader(Rect.fromCircle(center: center, radius: core)));
    }
    // A fixed low-discrepancy constellation keeps star identities stable
    // through resizes. Only measured energy propels it through the tunnel.
    for (var i = 0; i < count; i++) {
      final level = motion.bars[i % p.bands];
      final z = (.41421356237 * i + phase * (.27 + (i % 3) * .06)) % 1;
      final distance = z * z;
      final direction =
          Offset.fromDirection(i * 2.399963 + phase * .09 + distance * .6);
      final end =
          center + direction * (r.shortestSide * .035 + distance * radius);
      final trail = (1.1 + distance * (3 + level * 25)) *
          (r.shortestSide / 410).clamp(.5, 1.8);
      final fade = (.22 + .78 * level) *
          math.min(1.0, z * 6) *
          math.min(1.0, (1 - z) * 8);
      canvas.drawLine(
          end - direction * trail,
          end,
          stroke
            ..color = colors[i % 3].withValues(alpha: fade)
            ..strokeWidth = .7 + distance * 2.1 + level);
    }
  }

  @override
  bool shouldRepaint(VisualizerPainter old) =>
      old.motion != motion ||
      old.profile != profile ||
      old.artwork != artwork ||
      old.reduced != reduced ||
      old.plasmaShader != plasmaShader ||
      old.transparentBackground != transparentBackground ||
      old.edgeToEdge != edgeToEdge;
}
