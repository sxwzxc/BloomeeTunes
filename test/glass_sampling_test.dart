import 'dart:ui' as ui;

import 'package:flutter/material.dart';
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
