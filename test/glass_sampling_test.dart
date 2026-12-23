import 'dart:ui' as ui;

import 'package:Bloomee/screens/widgets/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const _width = 192;
const _height = 320;
const _lineX = 96;
const _dpr = 3.0;

// The Windows test renderer can run the two passes independently, but does
// not expose ImageFilter.shader for a live backdrop. Use the same physical
// sigma and blend order as the Impeller composition.
Future<List<List<int>>> _renderLine({
  required String asset,
  required List<int> rows,
  required double blurSigma,
  required List<double> params,
  bool preserveOriginal = false,
}) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..drawColor(Colors.black, BlendMode.src)
    ..drawRect(Rect.fromLTWH(_lineX - 1, 0, 3, _height.toDouble()),
        Paint()..color = Colors.white);
  final source = recorder.endRecording();
  final original = await source.toImage(_width, _height);
  source.dispose();

  final blurRecorder = ui.PictureRecorder();
  final sigma = blurSigma * _dpr;
  Canvas(blurRecorder).drawImage(
      original,
      Offset.zero,
      Paint()
        ..imageFilter = ui.ImageFilter.blur(
            sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp));
  final blurred = blurRecorder.endRecording();
  final backdrop = await blurred.toImage(_width, _height);
  blurred.dispose();

  final program = await ui.FragmentProgram.fromAsset(asset);
  final shader = program.fragmentShader()..setImageSampler(0, backdrop);
  final uniforms = [_width.toDouble(), _height.toDouble(), ...params];
  for (var i = 0; i < uniforms.length; i++) {
    shader.setFloat(i, uniforms[i]);
  }
  final filteredRecorder = ui.PictureRecorder();
  final canvas = Canvas(filteredRecorder);
  if (preserveOriginal) canvas.drawImage(original, Offset.zero, Paint());
  canvas.drawRect(Rect.fromLTWH(0, 0, _width.toDouble(), _height.toDouble()),
      Paint()..shader = shader);
  final filtered = filteredRecorder.endRecording();
  final image = await filtered.toImage(_width, _height);
  final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  image.dispose();
  filtered.dispose();
  shader.dispose();
  backdrop.dispose();
  original.dispose();
  return [
    for (final y in rows)
      [
        for (var x = _lineX - 30; x <= _lineX + 30; x++)
          bytes.getUint8((y * _width + x) * 4),
      ],
  ];
}

void _expectSingleSoftPeak(List<int> scanline) {
  final center = scanline.length ~/ 2;
  final baseline = scanline.first;
  expect(scanline[center], lessThan(baseline + 80), reason: '$scanline');
  expect(scanline[center + 3], greaterThan(baseline + 3), reason: '$scanline');
  for (var x = center + 1; x < scanline.length; x++) {
    expect(scanline[x], lessThanOrEqualTo(scanline[x - 1] + 2),
        reason: 'A thin line must not reappear as a second peak: $scanline');
  }
}

void main() {
  for (final (background, light, maxLift) in [
    (const Color(0xFFF2F5FA), true, 2),
    (const Color(0xFF0E0A1F), false, 10),
  ]) {
    testWidgets('clear glass does not bleach its straight rim (light=$light)',
        (tester) async {
      final samples = (await tester.runAsync(() async {
        const width = 1020;
        const height = 204;
        const rect = Rect.fromLTWH(0, 0, 1020, 204);
        final source = ui.PictureRecorder();
        // A uniform backdrop is unchanged by the Gaussian or by displacement.
        Canvas(source).drawColor(background, BlendMode.src);
        final picture = source.endRecording();
        final backdrop = await picture.toImage(width, height);
        picture.dispose();
        final program =
            await ui.FragmentProgram.fromAsset('shaders/liquid_glass.frag');
        final shader = program.fragmentShader()..setImageSampler(0, backdrop);
        final uniforms = [
          rect.width,
          rect.height,
          0.0,
          0.0,
          rect.width,
          rect.height,
          24 * _dpr,
          20 * _dpr,
          1.25,
          _dpr,
          light ? 1.0 : 0.0,
          0.0,
          0.0,
          0.0,
          0.0,
        ];
        for (var i = 0; i < uniforms.length; i++) {
          shader.setFloat(i, uniforms[i]);
        }
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawRect(rect, Paint()..shader = shader);
        final filtered = recorder.endRecording();
        final image = await filtered.toImage(width, height);
        try {
          final pixels = (await image.toByteData())!;
          int pixelAt(int x, int y) => pixels.getUint32((y * width + x) * 4);
          return (
            columns: [
              for (final x in [width ~/ 4, width ~/ 2, width * 3 ~/ 4])
                [
                  for (final y in [0, 3, 6, 12, 18, height ~/ 2, height - 1])
                    pixelAt(x, y),
                ],
            ],
            corner: pixelAt(21, 21), // Just inside the rounded shoulder.
          );
        } finally {
          image.dispose();
          filtered.dispose();
          shader.dispose();
          backdrop.dispose();
        }
      }))!;
      final argb = background.toARGB32();
      for (final column in samples.columns) {
        final center = column[column.length - 2];
        expect(center, ((argb & 0xffffff) << 8) | (argb >> 24));
        for (final pixel in column) {
          expect(pixel & 0xff, 255);
          for (final shift in [24, 16, 8]) {
            final baseline = (center >> shift) & 0xff;
            expect((pixel >> shift) & 0xff,
                inInclusiveRange(baseline, baseline + maxLift),
                reason: 'the rim should reflect softly, not clip to white');
          }
        }
      }
      if (!light) {
        expect((samples.corner >> 24) - ((argb >> 16) & 0xff),
            inInclusiveRange(12, 35),
            reason: 'a small reflection remains on the curved shoulder');
      }
    });

    testWidgets('clear blur fallback keeps a quiet outline (light=$light)',
        (tester) async {
      final capture = GlobalKey();
      await tester.pumpWidget(MaterialApp(
        home: RepaintBoundary(
          key: capture,
          child: ColoredBox(
            color: background,
            child: Center(
              child: LiquidGlassSurface(
                brightness: light ? Brightness.light : Brightness.dark,
                borderRadius: 24,
                fallbackBlurSigma: 20,
                tintColor: Colors.transparent,
                child: const SizedBox(width: 340, height: 68),
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final bounds = tester.getRect(find.byType(BackdropFilter));
      final boundary =
          tester.renderObject<RenderRepaintBoundary>(find.byKey(capture));
      final pixels = (await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final bytes = (await image.toByteData())!;
          return [
            for (final offset in [-2.0, .5, 1.5, 2.5, 12.0])
              bytes.getUint32(((bounds.top + offset).floor() * image.width +
                      bounds.center.dx.floor()) *
                  4),
          ];
        } finally {
          image.dispose();
        }
      }))!;
      expect(pixels.last, pixels.first, reason: 'the face stays clear');
      expect(pixels[1], isNot(pixels.first), reason: 'the outline is visible');
      for (final edge in pixels.skip(1).take(3)) {
        for (final shift in [24, 16, 8]) {
          final lift =
              ((edge >> shift) & 0xff) - ((pixels.first >> shift) & 0xff);
          expect(lift, lessThanOrEqualTo(light ? 2 : 30),
              reason: 'there should be no bright inner stroke');
        }
      }
    }, skip: ui.ImageFilter.isShaderFilterSupported);
  }

  testWidgets('clear glass has no face tint or sheen at 3x DPR',
      (tester) async {
    final samples = await tester.runAsync(() => _renderLine(
          asset: 'shaders/liquid_glass.frag',
          rows: [48, _height ~/ 2],
          blurSigma: 8,
          params: [
            0,
            0,
            _width.toDouble(),
            _height.toDouble(),
            26 * _dpr,
            20 * _dpr,
            1.25,
            _dpr,
            0,
            0,
            0,
            0,
            0
          ],
        ));
    final [upper, center] = samples!;
    expect(upper, orderedEquals(center));
    _expectSingleSoftPeak(center);
  });

  testWidgets('the top edge does not duplicate a narrow text stroke at 3x DPR',
      (tester) async {
    final samples = await tester.runAsync(() => _renderLine(
          asset: 'shaders/scroll_edge.frag',
          rows: [24, 120, 170],
          blurSigma: 7,
          params: [80, 160],
          preserveOriginal: true,
        ));
    final [blurred, transition, sharp] = samples!;
    _expectSingleSoftPeak(blurred);
    const center = 30;
    expect(
        transition[center], inExclusiveRange(blurred[center], sharp[center]));
    expect(transition[center + 3], inExclusiveRange(0, blurred[center + 3]));
    expect(sharp[center], 255);
    expect(sharp[center + 3], 0);
  });
}
