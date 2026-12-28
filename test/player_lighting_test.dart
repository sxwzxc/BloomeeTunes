import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/screens/widgets/gradient_progress_bar.dart';
import 'package:Bloomee/screens/widgets/play_pause_widget.dart';
import 'package:Bloomee/screens/widgets/player_flow.dart';
import 'package:Bloomee/screens/widgets/player_lighting.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('played rail keeps a distinct cover accent and tones it for the player',
      () {
    // The second swatch is another blue; the pink should still reach the tip.
    const palette = (
      Color(0xff155bbe),
      Color(0xff2878d5),
      Color(0xffe55ca6),
      Color(0xff162042),
    );
    for (final light in [false, true]) {
      final tone = PlayerColors(light);
      final background = tone.fitArtwork(palette.$1);
      final (:start, :middle, :tip) = progressRailColors(palette, tone);
      final startHue = HSLColor.fromColor(start).hue;
      final middleHue = HSLColor.fromColor(middle).hue;
      final tipHue = HSLColor.fromColor(tip).hue;

      expect(startHue, inInclusiveRange(205, 225));
      expect(middleHue, inExclusiveRange(startHue + 30, tipHue - 30));
      expect(tipHue, inInclusiveRange(315, 338));
      for (final color in [start, middle, tip]) {
        final rail = color.computeLuminance() + .05;
        final bed = background.computeLuminance() + .05;
        expect(light ? bed / rail : rail / bed, greaterThan(3));
      }
    }
  });

  test('rail phase runs slower than the shared backdrop phase', () {
    const tone = PlayerColors(false);
    final frame = PlayerLightFrame(
      palette: tone.defaults,
      artworkMix: 0,
      rail: progressRailColors(tone.defaults, tone),
      time: 10,
    );
    expect(frame.railTime, closeTo(7.8, .001));
  });

  testWidgets('played light feathers across the thumb and past the rail edge',
      (tester) async {
    const tone = PlayerColors(false);
    final lighting = ValueNotifier(PlayerLightFrame(
      palette: tone.defaults,
      artworkMix: 0,
      rail: progressRailColors(tone.defaults, tone),
    ));
    addTearDown(lighting.dispose);
    final key = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: RepaintBoundary(
          key: key,
          child: SizedBox(
            width: 260,
            height: 72,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Center(
                child: PlayerColorScope(
                  colors: tone,
                  child: PlayerLighting(
                    frame: lighting,
                    mode: PlayerFlowMode.classic,
                    child: const GradientProgressBar(
                      progress: Duration(seconds: 30),
                      total: Duration(minutes: 1),
                      showTimeLabels: false,
                      thumbRadius: 4,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ));

    final rgba = (await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      try {
        return await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      } finally {
        image.dispose();
      }
    }))!;
    int alpha(int x, int y) => rgba.getUint8((y * 260 + x) * 4 + 3);
    expect(alpha(20, 38), greaterThan(alpha(16, 38)));
    expect(alpha(16, 38), greaterThan(0));
    expect(alpha(2, 38), 0);
    expect(alpha(140, 41), greaterThan(8),
        reason: 'the leading light reaches beyond the thin thumb halo');
    expect(alpha(148, 41), 0,
        reason: 'the unplayed half beyond the local glow stays clear');
  });

  testWidgets('a center control fits between the times and keeps semantics',
      (tester) async {
    const centerKey = ValueKey('time-label-center');
    var presses = 0;
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: SizedBox(
          width: 200,
          child: GradientProgressBar(
            progress: const Duration(seconds: 62),
            total: const Duration(minutes: 20),
            timeLabelStyle: const TextStyle(fontSize: 30),
            timeLabelCenter: Semantics(
              label: 'Audio mode',
              button: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => presses++,
                child: const SizedBox(key: centerKey, width: 112, height: 48),
              ),
            ),
          ),
        ),
      ),
    ));

    final center = tester.getRect(find.byKey(centerKey));
    expect(center.size, const Size(100, 48));
    expect(tester.getRect(find.text('1:02')).right, center.left);
    expect(tester.getRect(find.text('20:00')).left, center.right);
    expect(find.bySemanticsLabel('Audio mode'), findsOneWidget);
    expect(find.bySemanticsLabel('1:02'), findsNothing);
    await tester.tapAt(center.center);
    expect(presses, 1);
  });

  for (final light in [false, true]) {
    testWidgets('local light stays within the controls in light=$light',
        (tester) async {
      const width = 320;
      const railWidth = 272.0;
      const railOrigin = Offset(24, 32);
      const playCenter = Offset(160, 107);
      final tone = PlayerColors(light);
      final playerIntensity = light ? 1.0 : .45;
      final key = GlobalKey();
      Duration? seek;
      var plays = 0;

      Future<void> mount({
        required bool playing,
        bool reduced = false,
        double? glowIntensity,
        List<int> colors = const [0x137662, 0x276cce, 0x695293],
      }) async {
        await tester.pumpWidget(MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: PlayerColorScope(
              colors: tone,
              child: PlayerFlow(
                playing: playing,
                imageUrl: '',
                theme: PlayerTheme.defaults.copyWith(
                  tone: light ? PlayerTone.light : PlayerTone.dark,
                  source: PlayerBackgroundSource.custom,
                  colors: colors,
                ),
                child: Center(
                  child: SizedBox(
                    width: width.toDouble(),
                    height: 168,
                    child: RepaintBoundary(
                      key: key,
                      child: ColoredBox(
                        color: tone.base,
                        child: Stack(children: [
                          Positioned(
                            left: railOrigin.dx,
                            width: railWidth,
                            top: railOrigin.dy - 24,
                            child: GradientProgressBar(
                              progress: const Duration(seconds: 48),
                              total: const Duration(minutes: 2),
                              onSeek: (value) => seek = value,
                              isPlaying: playing,
                              showTimeLabels: false,
                              inactiveTrackColor:
                                  tone.ink.withValues(alpha: .19),
                            ),
                          ),
                          Positioned(
                            left: playCenter.dx - 35,
                            top: playCenter.dy - 35,
                            child: PlayPauseButton(
                              size: 70,
                              isPlaying: playing,
                              glowIntensity: glowIntensity ?? playerIntensity,
                              onPlay: () => plays++,
                            ),
                          ),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ));
      }

      Future<ByteData> capture() async => (await tester.runAsync(() async {
            final boundary = key.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
            final image = await boundary.toImage();
            final data =
                await image.toByteData(format: ui.ImageByteFormat.rawRgba);
            image.dispose();
            return data;
          }))!;
      int pixel(ByteData frame, int x, int y) =>
          frame.getUint32((y * width + x) * 4);
      int colorDelta(int first, int second) => [24, 16, 8]
          .map((shift) =>
              (((first >> shift) & 0xff) - ((second >> shift) & 0xff)).abs())
          .reduce(math.max);
      Future<void> frames(int count) async {
        for (var i = 0; i < count; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      }

      await mount(playing: true);
      final before = await capture();
      final background = pixel(before, 55, 107);
      expect(colorDelta(pixel(before, 81, 38), background),
          greaterThanOrEqualTo(9),
          reason: 'the rail glow is visible off-track');
      expect(colorDelta(pixel(before, 115, 107), background),
          light ? greaterThanOrEqualTo(28) : inInclusiveRange(16, 30),
          reason: 'the halo stays visible but soft in dark mode');
      await frames(90);
      final after = await capture();
      expect(pixel(after, 81, 32), isNot(pixel(before, 81, 32)));
      expect(pixel(after, 220, 32), pixel(before, 220, 32));
      final haloSamples = [(115, 107), (205, 107), (160, 62), (160, 152)];
      int strength(ByteData frame, (int, int) sample) =>
          colorDelta(pixel(frame, sample.$1, sample.$2), background);
      List<int> shift(ByteData frame) => [
            for (final sample in haloSamples)
              strength(frame, sample) - strength(before, sample),
          ];
      expect(
        shift(after).any((delta) => delta.abs() >= 6),
        isTrue,
        reason: 'motion is visible within the first seconds of playback',
      );
      final phases = [after];
      for (var i = 0; i < 3; i++) {
        await frames(90);
        phases.add(await capture());
      }
      expect(
        phases.map(shift).any((deltas) =>
            deltas.any((d) => d >= 6) && deltas.any((d) => d <= -6)),
        isTrue,
        reason: 'one side brightens while another recedes',
      );
      expect(pixel(after, 55, 107), pixel(before, 55, 107));
      expect(pixel(after, 160, 82), pixel(before, 160, 82),
          reason: 'breathing moves the light, not the button');

      await mount(playing: false);
      await frames(48);
      final stopped = await capture();
      int blueMinusRed(int rgba) => ((rgba >> 8) & 0xff) - (rgba >> 24);
      expect(blueMinusRed(pixel(before, 115, 107)),
          greaterThan(blueMinusRed(pixel(stopped, 115, 107))),
          reason: 'the halo shifts from cool blue to the paused button hue');
      await tester.pump(const Duration(seconds: 2));
      expect(
          (await capture()).buffer.asUint8List(), stopped.buffer.asUint8List());

      final origin = tester.getTopLeft(find.byKey(key));
      final sameRatio = origin + railOrigin + const Offset(railWidth * .4, 0);
      final drag = await tester.startGesture(sameRatio);
      await drag.moveBy(const Offset(26, 0));
      await drag.moveTo(sameRatio);
      await tester.pump();
      final dragging = await capture();
      expect(pixel(dragging, 83, 38), isNot(pixel(stopped, 83, 38)));
      expect(pixel(dragging, 220, 32), pixel(stopped, 220, 32));
      await drag.up();
      expect(seek?.inMilliseconds, closeTo(48000, 5));

      await tester.tapAt(origin + Offset(115, playCenter.dy));
      expect(plays, 0);
      await tester.tapAt(origin + playCenter);
      expect(plays, 1);

      await mount(playing: true, reduced: true);
      await tester.pumpAndSettle();
      final staticFrame = await capture();
      await tester.pump(const Duration(seconds: 2));
      expect((await capture()).buffer.asUint8List(),
          staticFrame.buffer.asUint8List());

      await mount(
          playing: true,
          reduced: true,
          colors: const [0xb62938, 0xe49b45, 0xd0526d]);
      final newPalette = await capture();
      for (final (x, y) in haloSamples) {
        expect(pixel(newPalette, x, y), pixel(staticFrame, x, y),
            reason: 'the backdrop palette does not tint the button halo');
      }
      expect(pixel(newPalette, 81, 32), isNot(pixel(staticFrame, 81, 32)),
          reason: 'the played track still follows the backdrop palette');

      if (!light) {
        await mount(playing: true, reduced: true, glowIntensity: 1);
        await tester.pumpAndSettle();
        final full = await capture();
        expect(strength(full, (115, 107)),
            greaterThan(strength(staticFrame, (115, 107))));
        expect(pixel(full, 160, 82), pixel(staticFrame, 160, 82),
            reason: 'reducing the halo does not dim the button');
      }
    });
  }
}
