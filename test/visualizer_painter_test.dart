import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:Bloomee/core/models/visualizer_frame.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/screens/widgets/visualizer/visualizer_cover_aperture.dart';
import 'package:Bloomee/screens/widgets/visualizer/visualizer_motion.dart';
import 'package:Bloomee/screens/widgets/visualizer/visualizer_painter.dart';
import 'package:Bloomee/services/player/visualizer_audio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _preview = String.fromEnvironment('VISUALIZER_PREVIEW');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ui.FragmentShader plasma;
  setUpAll(() async {
    final program =
        await ui.FragmentProgram.fromAsset('shaders/liquid_plasma.frag');
    plasma = program.fragmentShader();
  });
  tearDownAll(() => plasma.dispose());

  Future<Uint8List> render(VisualizerMotion motion, VisualizerProfile profile,
      {Size size = const Size(360, 220),
      bool reduced = false,
      bool edgeToEdge = false,
      bool transparentBackground = false,
      String? name}) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    if (!transparentBackground) {
      canvas.drawColor(const Color(0xff100e17), BlendMode.src);
    }
    VisualizerPainter(motion, profile, const Color(0xff26c5da), reduced,
            edgeToEdge: edgeToEdge,
            transparentBackground: transparentBackground,
            plasmaShader: plasma)
        .paint(canvas, size);
    final picture = recorder.endRecording();
    final image =
        await picture.toImage(size.width.toInt(), size.height.toInt());
    try {
      if (name != null && _preview.isNotEmpty) {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$_preview/$name.png')
            .writeAsBytes(png!.buffer.asUint8List());
      }
      return (await image.toByteData())!.buffer.asUint8List();
    } finally {
      image.dispose();
      picture.dispose();
    }
  }

  test('cover inks follow the sleeve without changing fixed palettes', () {
    const green = Color(0xFF1AA535);
    const pink = Color(0xFFE93399);
    for (final palette in VisualPalette.values) {
      final a = VisualInks.forPalette(palette, green);
      final b = VisualInks.forPalette(palette, pink);
      if (palette == VisualPalette.artwork) {
        expect(HSLColor.fromColor(a.mid).hue,
            closeTo(HSLColor.fromColor(green).hue, 1));
        expect(HSLColor.fromColor(b.mid).hue,
            closeTo(HSLColor.fromColor(pink).hue, 1));
        expect(a.colors, isNot(equals(b.colors)));
      } else {
        expect(a.colors, orderedEquals(b.colors));
      }
      expect(a.colors, isNot(contains(a.peak)));
    }
  });

  test('only the edge-to-edge waves reach both sides of the canvas', () async {
    const size = Size(375, 280);
    final motion = VisualizerMotion();
    addTearDown(motion.dispose);

    List<int> pixel(Uint8List pixels, int x) {
      final index = (size.height ~/ 2 * size.width.toInt() + x) * 4;
      return pixels.sublist(index, index + 4);
    }

    for (final style in [VisualStyle.aurora, VisualStyle.scope]) {
      final profile = VisualizerProfile(style);
      final inset = await render(motion, profile, size: size, reduced: true);
      final bleed = await render(motion, profile,
          size: size, reduced: true, edgeToEdge: true);
      for (final x in [0, size.width.toInt() - 1]) {
        expect(pixel(inset, x), const [0x10, 0x0e, 0x17, 0xff]);
        expect(pixel(bleed, x), isNot(equals(pixel(inset, x))),
            reason: '${style.name} at x=$x');
      }
    }
  });

  test('aurora changes its contour beyond the old harmonic cycle', () async {
    const profile = VisualizerProfile(VisualStyle.aurora);
    final motion = VisualizerMotion();
    addTearDown(motion.dispose);
    motion.accept(
      VisualizerFrame.live(
        Float32List(48)..fillRange(0, 48, .65),
        Float32List(128),
      ),
      profile,
      reduced: true,
    );
    const size = Size(480, 100);
    final initial = await render(motion, profile, size: size);
    final staticInitial = await render(motion, profile, size: size, reduced: true);

    // At this offset the previous pair of sinusoids both repeat exactly.
    motion.phase = 100 * math.pi / 3;
    final later = await render(motion, profile, size: size);
    expect(later, isNot(equals(initial)));
    expect(await render(motion, profile, size: size), orderedEquals(later),
        reason: 'repainting the same phase does not generate fresh noise');
    expect(await render(motion, profile, size: size, reduced: true),
        orderedEquals(staticInitial));
  });

  test('all embedded styles preserve background pixels with a live signal',
      () async {
    final frame = VisualizerFrame.live(
        Float32List.fromList(List.generate(48, (i) => .55 + .35 * math.sin(i))),
        Float32List.fromList(List.generate(128, (i) => .4 * math.sin(i / 5))));
    for (final style in VisualStyle.values) {
      final profile = VisualizerProfile(style);
      final motion = VisualizerMotion();
      addTearDown(motion.dispose);
      for (var i = 0; i < 12; i++) {
        motion.accept(frame, profile);
        motion.advance(.025, profile);
      }
      for (final size in [const Size(375, 280), const Size(480, 100)]) {
        final pixels = await render(motion, profile,
            size: size,
            edgeToEdge: size.height == 280,
            transparentBackground: true);
        var lowAlpha = 0;
        var maxAlpha = 0;
        for (var i = 3; i < pixels.length; i += 4) {
          if (pixels[i] < 64) lowAlpha++;
          maxAlpha = math.max(maxAlpha, pixels[i]);
        }
        expect(lowAlpha, greaterThan(pixels.length ~/ 32),
            reason: '${style.name} at $size covers the page background');
        expect(maxAlpha, greaterThan(32),
            reason: '${style.name} at $size remains visible');
      }
    }
  });

  test('coexistence effects leave all four fitted cover faces clear', () async {
    final motion = VisualizerMotion();
    addTearDown(motion.dispose);
    final frame = VisualizerFrame.live(
        Float32List(48)..fillRange(0, 48, .7), Float32List(128));
    for (final style in [
      VisualStyle.halo,
      VisualStyle.tunnel,
      VisualStyle.kaleidoscope,
      VisualStyle.blackHole,
    ]) {
      final profile = VisualizerProfile(style, blendCover: true);
      final aperture = VisualizerCoverAperture.forStyle(style)!;
      motion.accept(frame, profile, reduced: true);
      for (final size in [const Size(375, 440), const Size(480, 236)]) {
        final scene = Offset.zero & size;
        final safeInterior = aperture.outline(
            aperture.centerFor(scene), aperture.radiusFor(scene) - 2);
        final rgba = await render(motion, profile,
            size: size, reduced: true, transparentBackground: true);
        var inside = 0;
        var outside = 0;
        for (var y = 0; y < size.height; y += 2) {
          for (var x = 0; x < size.width; x += 2) {
            final a = rgba[(y * size.width.toInt() + x) * 4 + 3];
            if (safeInterior.contains(Offset(x + .5, y + .5))) {
              if (a != 0) inside++;
            } else if (a > 100) {
              outside++;
            }
          }
        }
        expect(inside, 0, reason: '${style.name} at $size');
        expect(outside, greaterThan(10), reason: '${style.name} at $size');
      }
    }
  });

  test('coexistence extends the corona and kaleidoscope within the frame',
      () async {
    const size = Size.square(360);
    final motion = VisualizerMotion();
    addTearDown(motion.dispose);
    final frame = VisualizerFrame.live(
        Float32List.fromList(List.generate(48, (i) => .48 + .20 * math.sin(i))),
        Float32List(128));
    double reach(Uint8List pixels) {
      var radius = 0.0;
      for (var y = 0; y < size.height; y++) {
        for (var x = 0; x < size.width; x++) {
          final alpha = pixels[(y * size.width.toInt() + x) * 4 + 3];
          if (alpha > 100) {
            radius = math.max(
                radius,
                (Offset(x.toDouble(), y.toDouble()) - size.center(Offset.zero))
                    .distance);
          }
        }
      }
      return radius;
    }

    for (final style in [VisualStyle.halo, VisualStyle.kaleidoscope]) {
      final profile = VisualizerProfile(style);
      motion.accept(frame, profile, reduced: true);
      final solo = await render(motion, profile,
          size: size, reduced: true, transparentBackground: true);
      final both = await render(
          motion, profile.copyWith(playerMode: PlayerVisualMode.both),
          size: size, reduced: true, transparentBackground: true);
      expect(reach(both), greaterThan(reach(solo) + 8), reason: style.name);
      expect(reach(both), lessThan(size.width / 2), reason: style.name);
    }
  });

  test('all styles react at strip, square and full-window sizes', () async {
    final measured = _preview.isEmpty
        ? null
        : await File('$_preview/signal.bin').readAsBytes();
    const stride = VisualizerFrame.byteCount;
    for (final style in VisualStyle.values) {
      final profile = VisualizerProfile(style);
      final motion = VisualizerMotion();
      addTearDown(motion.dispose);
      final idle = await render(motion, profile);
      for (int i = 0; i < 60; i++) {
        final frame = measured == null
            ? VisualizerFrame.live(
                Float32List.fromList(
                    List.generate(48, (j) => .5 + .4 * math.sin(i * .1 + j))),
                Float32List.fromList(
                    List.generate(128, (j) => .4 * math.sin(i * .2 + j * .05))),
              )
            : mixDeckSignals([
                (
                  bytes: Uint8List.sublistView(
                      measured, i * stride, (i + 1) * stride),
                  gain: 1.0
                )
              ]);
        motion.accept(frame, profile);
        motion.advance(.025, profile);
      }
      final active = await render(motion, profile);
      expect(active, isNot(equals(idle)), reason: style.name);
      await render(motion, profile, size: const Size(480, 48), reduced: true);
      await render(motion, profile, size: const Size(376, 376));
      await render(motion, profile,
          size: const Size(800, 480), name: style.name);
      if (style == VisualStyle.ridges) {
        await render(motion,
            profile.copyWith(params: profile.params.copyWith(trails: 1)));
      }
      if (style == VisualStyle.retro) {
        for (final palette in VisualPalette.values) {
          final solid = profile.copyWith(
              params:
                  profile.params.copyWith(palette: palette, segmented: false));
          await render(motion, solid,
              size: const Size(800, 480), name: 'solid-${palette.name}');
        }
      }
      motion.accept(const VisualizerFrame(SignalState.quiet), profile);
      for (int i = 0; i < 120; i++) {
        motion.advance(1 / 60, profile);
      }
      if (style.isCosmic) {
        final resting = await render(motion, profile);
        int luminance(Uint8List pixels) {
          var total = 0;
          for (var i = 0; i < pixels.length; i += 4) {
            total += pixels[i] + pixels[i + 1] + pixels[i + 2];
          }
          return total;
        }

        expect(motion.moving, isFalse);
        expect(luminance(resting), lessThan(luminance(active) * .8),
            reason: style.name);
        motion.advance(.1, profile);
        expect(await render(motion, profile), orderedEquals(resting),
            reason: style.name);
      } else {
        expect(await render(motion, profile), orderedEquals(idle),
            reason: style.name);
      }
    }
  });

  test(
      'resting retro grid is faint, disappears when disabled, no solid ghost bars',
      () async {
    final motion = VisualizerMotion();
    addTearDown(motion.dispose);
    const profile = VisualizerProfile(VisualStyle.retro);
    final grid = await render(motion, profile, name: 'idle');
    final off = await render(
        motion, profile.copyWith(params: profile.params.copyWith(grid: false)));
    final solid = await render(motion,
        profile.copyWith(params: profile.params.copyWith(segmented: false)));
    expect(off, orderedEquals(solid));
    var lit = 0;
    var maxDifference = 0;
    for (int i = 0; i < grid.length; i += 4) {
      if (grid[i] != off[i]) lit++;
      for (int channel = 0; channel < 3; channel++) {
        maxDifference = math.max(
            maxDifference, (grid[i + channel] - off[i + channel]).abs());
      }
    }
    expect(lit, greaterThan(1000));
    expect(maxDifference, inInclusiveRange(5, 35));
  });
}
