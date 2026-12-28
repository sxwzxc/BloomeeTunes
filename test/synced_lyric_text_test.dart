import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:Bloomee/screens/screen/player_views/synced_lyric_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('distant lyric ink spreads further than neighboring lyric ink',
      (tester) async {
    final clock = ValueNotifier(0.0);
    addTearDown(clock.dispose);
    final capture = GlobalKey();

    Future<Uint8List> pixels(int distance, {bool following = true}) async {
      await tester.pumpWidget(MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: capture,
            child: SizedBox(
              width: 300,
              child: SyncedLyricLine(
                line: const ParsedLyric(text: 'TEST', start: Duration.zero),
                textStyle: const TextStyle(fontSize: 32, fontFamily: 'Ahem'),
                clock: clock,
                nextStart: null,
                active: false,
                distance: distance,
                following: following,
                reducedMotion: false,
                highContrast: false,
                onSeek: () {},
                onCopy: () {},
                copyHint: 'Copy',
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final boundary =
          tester.renderObject<RenderRepaintBoundary>(find.byKey(capture));
      return (await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final data =
              await image.toByteData(format: ui.ImageByteFormat.rawRgba);
          return data!.buffer.asUint8List();
        } finally {
          image.dispose();
        }
      }))!;
    }

    final sharp = await pixels(1, following: false);
    int spreadOutsideGlyphs(Uint8List blurred) {
      expect(blurred.length, sharp.length);
      var count = 0;
      for (var i = 3; i < sharp.length; i += 4) {
        if (sharp[i] == 0 && blurred[i] > 3) count++;
      }
      return count;
    }

    final near = spreadOutsideGlyphs(await pixels(1));
    final far = spreadOutsideGlyphs(await pixels(6));
    expect(near, greaterThan(0), reason: 'dimming alone does not spread ink');
    expect(far, greaterThan(near));
  });

  for (final direction in TextDirection.values) {
    testWidgets('focus scale keeps the $direction leading edge fixed',
        (tester) async {
      const text = 'A short lyric line';
      final clock = ValueNotifier(0.0);
      addTearDown(clock.dispose);

      Future<void> show(bool active) => tester.pumpWidget(MaterialApp(
            home: Directionality(
              textDirection: direction,
              child: Center(
                child: SizedBox(
                  width: 330,
                  child: SyncedLyricLine(
                    line: const ParsedLyric(text: text, start: Duration.zero),
                    textStyle: const TextStyle(fontSize: 16),
                    clock: clock,
                    nextStart: null,
                    active: active,
                    distance: 1,
                    following: true,
                    reducedMotion: false,
                    highContrast: false,
                    onSeek: () {},
                    onCopy: () {},
                    copyHint: 'Copy',
                  ),
                ),
              ),
            ),
          ));

      final lyric = find.text(text);
      double leadingEdge(Rect rect) =>
          direction == TextDirection.ltr ? rect.left : rect.right;

      await show(false);
      final inactive = tester.getRect(lyric);
      await show(true);
      await tester.pump(const Duration(milliseconds: 100));
      expect(leadingEdge(tester.getRect(lyric)),
          closeTo(leadingEdge(inactive), .01));
      await tester.pumpAndSettle();
      final active = tester.getRect(lyric);
      expect(leadingEdge(active), closeTo(leadingEdge(inactive), .01));
      expect(active.width, closeTo(inactive.width * 1.08, .01));
    });
  }

  testWidgets(
      'ruby centers above each base at large type and stays stable with word timing',
      (tester) async {
    const text = 'XX\u661f X\nYY\u6708 Y';
    final star = text.indexOf('\u661f');
    final moon = text.indexOf('\u6708');
    final line = ParsedLyric(
      text: text,
      start: const Duration(seconds: 1),
      ruby: [
        ParsedLyricRuby(textStart: star, textEnd: star + 1, reading: 'hoshi'),
        ParsedLyricRuby(textStart: moon, textEnd: moon + 1, reading: 'tsuki'),
      ],
      words: [
        ParsedLyricWord(
            textStart: star,
            textEnd: star + 1,
            start: const Duration(seconds: 1),
            end: const Duration(seconds: 2))
      ],
      supplements: const [
        LyricSupplement(LyricSupplementKind.translation, 'Star and moon')
      ],
    );
    final clock = ValueNotifier(1500.0);
    addTearDown(clock.dispose);

    Future<void> show({required bool wordByWord}) async {
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Center(
            child: SizedBox(
                width: 300,
                child: SyncedLyricLine(
                  line: line,
                  textStyle: const TextStyle(fontSize: 30, height: 1.2),
                  clock: clock,
                  nextStart: null,
                  active: true,
                  distance: 0,
                  following: true,
                  reducedMotion: true,
                  highContrast: false,
                  wordByWord: wordByWord,
                  onSeek: () {},
                  onCopy: () {},
                  copyHint: 'Copy',
                ))),
      ));
      await tester.pumpAndSettle();
    }

    Rect glyphBox(int index) {
      final main = tester.renderObject<RenderParagraph>(find.text(text));
      final local = main
          .getBoxesForSelection(
              TextSelection(baseOffset: index, extentOffset: index + 1))
          .single
          .toRect();
      return local.shift(main.localToGlobal(Offset.zero));
    }

    await show(wordByWord: true);
    final starReading = find.text('hoshi');
    final moonReading = find.text('tsuki');
    final a = tester.getRect(starReading);
    final b = tester.getRect(moonReading);
    expect(tester.widget<Text>(starReading).style!.fontSize, 12);
    expect(a.center.dx, closeTo(glyphBox(star).center.dx, 1));
    expect(b.center.dx, closeTo(glyphBox(moon).center.dx, 1));
    expect(a.bottom, lessThan(glyphBox(star).top));
    expect(b.bottom, lessThan(glyphBox(moon).top));
    expect(b.top, greaterThanOrEqualTo(glyphBox(star).bottom));
    final translation = find.text('Star and moon');
    expect(tester.widget<Text>(translation).style!.fontSize, 16);
    expect(
        tester.getTopLeft(translation).dy -
            tester.getBottomLeft(find.text(text)).dy,
        3);

    await show(wordByWord: false);
    expect(tester.getRect(starReading), a);
    expect(tester.getRect(moonReading), b);
    await tester.pumpWidget(const SizedBox());
  });

  Future<void> checkWipe(WidgetTester tester, bool byWord) async {
    final line = ParsedLyrics(
      syncedLyrics:
          byWord ? '[00:01]<00:01>LLLL<00:03> RRRR<00:05>' : '[00:01]LLLL RRRR',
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
                      nextStart: const Duration(seconds: 5),
                      active: true,
                      distance: 0,
                      // Measure the word mask without resampling the glyphs.
                      following: false,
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

    ByteData? unhighlighted;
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
          // Compare with this renderer's unsung glyphs, not a fixed threshold.
          final baseline = unhighlighted ??= rgba;
          var left = 0;
          var right = 0;
          for (var y = 0; y < image.height; y++) {
            for (var x = 0; x < image.width; x++) {
              final pixel = (y * image.width + x) * 4;
              if (rgba.getUint8(pixel) - baseline.getUint8(pixel) < 30) {
                continue;
              }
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
    // The soft front of the line sweep can still cover a few edge pixels
    // of the first word right at the midpoint.
    expect(first, closeTo(complete, byWord ? 0 : complete * .01));
    expect(second, greaterThan(0));
    expect(await pixelsAt(1000), (0, 0));

    await show(reducedMotion: true);
    final (immediate, pending) = await pixelsAt(1000);
    expect(immediate, greaterThan(partial));
    if (byWord) {
      expect(pending, 0);
    } else {
      expect(pending, greaterThan(0));
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }

  for (final byWord in [true, false]) {
    testWidgets(
        'a timed lyric sweeps and resets on seek (authored words: $byWord)',
        (tester) => checkWipe(tester, byWord));
  }
}
