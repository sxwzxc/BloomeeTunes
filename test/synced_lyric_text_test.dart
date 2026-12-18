import 'dart:ui' as ui;

import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:Bloomee/screens/screen/player_views/synced_lyric_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
      'a timed lyric sweeps across the actual glyphs and resets on seek',
      (tester) async {
    final line = ParsedLyrics(
      syncedLyrics: '[00:01]<00:01>LLLL<00:03> RRRR<00:05>',
      duration: '',
    ).lyrics.single;
    final clock = ValueNotifier(1000.0);
    addTearDown(clock.dispose);
    final capture = GlobalKey();

    Future<void> show({bool reducedMotion = false}) => tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: RepaintBoundary(
                key: capture,
                child: ColoredBox(
                  color: Colors.black,
                  child: SizedBox(
                    width: 320,
                    child: SyncedLyricLine(
                      line: line,
                      textStyle:
                          const TextStyle(fontSize: 24, fontFamily: 'Ahem'),
                      clock: clock,
                      nextStart: null,
                      active: true,
                      distance: 0,
                      following: true,
                      reducedMotion: reducedMotion,
                      highContrast: false,
                      onSeek: () {},
                      onCopy: () {},
                      copyHint: 'Copy',
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

    Future<(int, int)> pixelsAt(double position) async {
      clock.value = position;
      await tester.pump();
      final boundary =
          tester.renderObject<RenderRepaintBoundary>(find.byKey(capture));
      return (await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final rgba =
              (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          var left = 0;
          var right = 0;
          for (var y = 0; y < image.height; y++) {
            for (var x = 0; x < image.width; x++) {
              if (rgba.getUint8((y * image.width + x) * 4) < 205) continue;
              if (x < 125) {
                left++;
              } else {
                right++;
              }
            }
          }
          return (left, right);
        } finally {
          image.dispose();
        }
      }))!;
    }

    await show();
    expect(find.text('LLLL RRRR'), findsOneWidget);
    expect(await pixelsAt(1000), (0, 0));
    final (partial, unstarted) = await pixelsAt(2000);
    final (complete, nextUnstarted) = await pixelsAt(3000);
    expect(partial, greaterThan(0));
    expect(complete, greaterThan(partial));
    expect((unstarted, nextUnstarted), (0, 0));
    final (first, second) = await pixelsAt(4500);
    expect(first, complete);
    expect(second, greaterThan(0));
    expect(await pixelsAt(1000), (0, 0));

    await show(reducedMotion: true);
    final (immediate, pending) = await pixelsAt(1000);
    expect(immediate, greaterThan(partial));
    expect(pending, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
