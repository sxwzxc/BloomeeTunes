import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/widgets/scroll_edge.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (size, light, top, left) in [
    (const Size(375, 812), false, 47.0, 0.0),
    (const Size(740, 375), true, 24.0, 44.0),
  ]) {
    testWidgets('items can scroll behind clear top chrome at $size',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      tester.view.padding = FakeViewPadding(top: top, left: left, bottom: 21);
      addTearDown(tester.view.reset);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final theme =
          light ? AppTheme().lightThemeData : AppTheme().defaultThemeData;
      const rowColor = Color(0xff4d9bd6);
      final boundary = GlobalKey();
      var pressed = false;
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              disableAnimations: true, textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Builder(
            builder: (context) => RepaintBoundary(
                  key: boundary,
                  child: Scaffold(
                    extendBodyBehindAppBar: true,
                    appBar: ScrollEdgeAppBar(
                      context,
                      title: const Text('Settings'),
                      actions: [
                        IconButton(
                            tooltip: 'Action',
                            onPressed: () => pressed = true,
                            icon: const Icon(Icons.tune))
                      ],
                    ),
                    body: ScrollEdgeBody(
                        builder: (context) => ListView.builder(
                              controller: scroll,
                              padding: EdgeInsets.only(
                                top: ScrollEdgeBody.topInsetOf(context) + 8,
                                left: left,
                                bottom: 21,
                              ),
                              itemCount: 30,
                              itemBuilder: (_, index) => SizedBox(
                                height: 64,
                                child: ColoredBox(
                                  key: ValueKey(index),
                                  color: rowColor,
                                ),
                              ),
                            )),
                  ),
                )),
      ));
      await tester.pumpAndSettle();

      final bar = find.byType(ScrollEdgeAppBar);
      final toolbarBottom = tester.getRect(bar).bottom;
      expect(toolbarBottom, top + kToolbarHeight);
      expect(tester.getRect(find.byType(ListView)).top, 0);
      expect(
          tester.getRect(find.byKey(const ValueKey(0))).top, toolbarBottom + 8);

      scroll.jumpTo(toolbarBottom + 72);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byKey(const ValueKey(1))).dy, 0);
      final pixels = (await tester.runAsync(() async {
        final render = boundary.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        final image = await render.toImage();
        final pixels =
            await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        return pixels;
      }))!;
      int pixel(int y) =>
          pixels.getUint32((y * size.width.toInt() + left.toInt() + 4) * 4);
      final topColor = pixel(8);
      expect(topColor, isNot(pixel(toolbarBottom.toInt() + 30)),
          reason: 'the edge tints the scrolled list only near the toolbar');
      final expected = Color.alphaBlend(
          theme.colorScheme.surface.withValues(alpha: .7), rowColor);
      expect(topColor >> 24, closeTo((expected.r * 255).round(), 2),
          reason: 'the row is visible but tinted behind the status bar');
      expect(
          pixel(toolbarBottom.toInt() + 25), pixel(toolbarBottom.toInt() + 30),
          reason: 'the tint fades all the way to zero');
      await tester.tap(find.byTooltip('Action'));
      expect(pressed, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('shader spreads the samples near the top and not at its end',
      (tester) async {
    final pixels = (await tester.runAsync(() async {
      const size = 100;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawColor(Colors.black, BlendMode.src);
      for (var x = 0; x < size; x += 10) {
        canvas.drawRect(Rect.fromLTWH(x.toDouble(), 0, 5, size.toDouble()),
            Paint()..color = Colors.white);
      }
      final stripes = recorder.endRecording();
      final backdrop = await stripes.toImage(size, size);
      stripes.dispose();
      final program =
          await ui.FragmentProgram.fromAsset('shaders/scroll_edge.frag');
      final shader = program.fragmentShader()
        ..setFloat(0, size.toDouble())
        ..setFloat(1, size.toDouble())
        ..setFloat(2, 20)
        ..setFloat(3, 80)
        ..setFloat(4, 11)
        ..setImageSampler(0, backdrop);
      final resultRecorder = ui.PictureRecorder();
      Canvas(resultRecorder).drawRect(
          const Rect.fromLTWH(0, 0, 100, 100), Paint()..shader = shader);
      final picture = resultRecorder.endRecording();
      final image = await picture.toImage(size, size);
      final ByteData? result =
          await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      picture.dispose();
      shader.dispose();
      backdrop.dispose();
      return result;
    }))!;
    int red(int y) => pixels.getUint8((y * 100 + 42) * 4);
    expect(red(10), inInclusiveRange(45, 215));
    expect(red(78), greaterThan(red(10)));
    expect(red(85), 255);
  });
}
