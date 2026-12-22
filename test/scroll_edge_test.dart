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
}
