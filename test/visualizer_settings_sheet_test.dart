import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/core/models/visualizer_frame.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/custom_switch.dart';
import 'package:Bloomee/screens/screen/player_views/visualizer_settings_sheet.dart';
import 'package:Bloomee/screens/widgets/visualizer/music_visualizer.dart';
import 'package:Bloomee/screens/widgets/visualizer/visualizer_painter.dart';
import 'package:Bloomee/services/player/visualizer_audio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/player_test_fixture.dart';

const _preview = String.fromEnvironment('VISUALIZER_PREVIEW');

void main() {
  Future<(VisualizerCubit, TestPlayerEngine, GlobalKey)> mount(
      WidgetTester tester,
      {Locale locale = const Locale('en'),
      Size size = const Size(390, 844),
      double scale = 1,
      ThemeMode mode = ThemeMode.dark,
      bool reduced = false}) async {
    final player = TestMusicPlayer();
    player.mediaItem.add(player.mediaItem.value!.copyWith(artUri: null));
    final cubit = BloomeePlayerCubit(player);
    final settings = VisualizerCubit(null);
    final preview = GlobalKey();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await cubit.close();
      await player.closeStreams();
    });
    await tester.pumpWidget(MultiBlocProvider(
      providers: [
        BlocProvider.value(value: cubit),
        BlocProvider(create: (_) => settings)
      ],
      child: MaterialApp(
        theme: AppTheme().lightThemeData,
        darkTheme: AppTheme().defaultThemeData,
        themeMode: mode,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: locale,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale), disableAnimations: reduced),
          child: RepaintBoundary(key: preview, child: child!),
        ),
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                      onPressed: () =>
                          showVisualizerSettings(context, VisualSurface.player),
                      child: const Text('Open'),
                    ))),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    return (settings, player.engine as TestPlayerEngine, preview);
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets(
      'style memory, real-time slider, surface switches and targeted reset',
      (tester) async {
    final (cubit, engine, _) = await mount(tester);
    const player = VisualSurface.player;
    final l = await AppLocalizations.delegate.load(const Locale('en'));
    expect(engine.signals.hasListener, isTrue);
    expect(find.text(l.visualizerNoSignal), findsOneWidget);
    await tap(tester, find.text(l.visualizerCover));
    expect(cubit.state[player].playerMode, PlayerVisualMode.cover);
    await tap(tester, find.text(l.visualizerBoth));
    expect(cubit.state[player].playerMode, PlayerVisualMode.both);
    await tap(tester, find.byTooltip(l.visualizerAmber));
    await tap(tester, find.text(l.visualizerSolid));
    expect(cubit.state[player].params.segmented, isFalse);
    expect(find.text(l.visualizerGrid), findsNothing);
    final bands = find.descendant(
        of: find.byKey(ValueKey(l.visualizerBands)),
        matching: find.byType(Slider));
    await tester.ensureVisible(bands);
    await tester.pumpAndSettle();
    final rect = tester.getRect(bands);
    final drag = await tester.startGesture(rect.center);
    await drag.moveTo(rect.centerRight);
    await tester.pump();
    expect(cubit.state[player].params.bands, 48);
    await drag.up();
    await tester.pumpAndSettle();
    await tap(tester, find.text(l.visualizerStars));
    expect(find.text(l.visualizerDensity), findsOneWidget);
    await tap(tester, find.byTooltip(l.visualizerCyan));
    await tap(tester, find.text(l.visualizerRetro));
    expect(cubit.state[player].params.palette, VisualPalette.amber);
    expect(cubit.state[player].params.bands, 48);
    await tap(tester, find.text(l.visualizerResetStyle));
    expect(cubit.state[player].params, const VisualParams());
    expect(cubit.state[player].playerMode, PlayerVisualMode.both);
    await tap(tester, find.text(l.visualizerOnly));
    expect(cubit.state[player].playerMode, PlayerVisualMode.visualizer);
    await tap(tester, find.text(l.visualizerStars));
    expect(cubit.state[player].params.palette, VisualPalette.cyan);
    await tap(tester, find.text(l.lyricsTitle));
    expect(tester.widget<MusicVisualizer>(find.byType(MusicVisualizer)).surface,
        VisualSurface.lyrics);
    await tap(tester, find.byType(BloomeeSwitch).first);
    expect(cubit.state[VisualSurface.lyrics].enabled, isFalse);
    await tap(tester, find.text(l.visualizerStageTitle));
    await tap(tester, find.byType(BloomeeSwitch).first);
    expect(cubit.state[VisualSurface.stage].showLyrics, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(engine.signals.hasListener, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('shared color and intensity, crossfade and cover-only preview',
      (tester) async {
    final (cubit, engine, _) = await mount(tester, size: const Size(375, 812));
    final l = await AppLocalizations.delegate.load(const Locale('en'));
    final paint = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is VisualizerPainter);
    await tap(tester, find.text(l.visualizerCover));
    expect(find.byType(PlayerCover), findsOneWidget);
    expect(paint, findsNothing);
    expect(engine.signals.hasListener, isFalse);
    await tap(tester, find.text(l.visualizerBoth));
    await tap(tester, find.text(l.visualizerTunnel));
    expect(find.byType(PlayerCover), findsOneWidget);
    expect(engine.signals.hasListener, isTrue);
    await tap(tester, find.byTooltip(l.visualizerGold));
    final slider = find.descendant(
        of: find.byKey(ValueKey(l.visualizerIntensity)),
        matching: find.byType(Slider));
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    await tester
        .tapAt(tester.getRect(slider).centerRight - const Offset(20, 0));
    await tester.pumpAndSettle();
    expect(cubit.state.intensity, greaterThan(150));
    final warp = find.text(l.visualizerWarp);
    await tester.ensureVisible(warp);
    await tester.pumpAndSettle();
    final previous =
        (tester.widget<CustomPaint>(paint).painter! as VisualizerPainter)
            .motion;
    await tester.tap(warp);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(paint, findsNWidgets(2));
    await tester.pumpAndSettle();
    final next =
        tester.widget<CustomPaint>(paint).painter! as VisualizerPainter;
    expect(next.motion, same(previous));
    expect(next.motion.intensity, cubit.state.intensity);
    expect(next.profile.style, VisualStyle.warp);
    expect(next.profile.params.palette, VisualPalette.gold);
    await tap(tester, find.text(l.visualizerStyleColors));
    expect(cubit.state.cosmicPalette, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
        'sheet contrast, mode labels and reduced motion with explicit $mode',
        (tester) async {
      final dispatcher = tester.binding.platformDispatcher;
      dispatcher.platformBrightnessTestValue =
          mode == ThemeMode.dark ? Brightness.light : Brightness.dark;
      addTearDown(dispatcher.clearPlatformBrightnessTestValue);
      final (cubit, _, _) = await mount(tester,
          mode: mode,
          reduced: true,
          size: const Size(375, 812),
          locale: const Locale('zh'));
      final expected = (mode == ThemeMode.light
              ? AppTheme().lightThemeData
              : AppTheme().defaultThemeData)
          .colorScheme;
      final title = find.text('音乐可视化');
      final sheet = tester.widget<Material>(
          find.ancestor(of: title, matching: find.byType(Material)).first);
      expect(sheet.color, expected.surface);
      double contrast(Color a, Color b) {
        final first = a.computeLuminance() + .05,
            second = b.computeLuminance() + .05;
        return first > second ? first / second : second / first;
      }

      expect(contrast(sheet.color!, tester.widget<Text>(title).style!.color!),
          greaterThanOrEqualTo(4.5));
      for (final name in ['专辑封面', '音频可视化', '共存']) {
        final button = find.widgetWithText(TextButton, name);
        expect(tester.getSize(button).shortestSide, greaterThanOrEqualTo(48));
      }
      await tap(tester, find.text('共存'));
      final blackHole = find.text('黑洞吸积盘');
      await tester.ensureVisible(blackHole);
      await tester.pumpAndSettle();
      await tester.tap(blackHole);
      await tester.pump();
      expect(cubit.state[VisualSurface.player].style, VisualStyle.blackHole);
      expect(
          find.byWidgetPredicate(
              (w) => w is CustomPaint && w.painter is VisualizerPainter),
          findsOneWidget);
      expect(find.byType(PlayerCover), findsOneWidget);
      await tester.pumpAndSettle();
      final ink = DefaultTextStyle.of(tester.element(blackHole)).style.color!;
      final style = tester
          .widget<TextButton>(find.widgetWithText(TextButton, '黑洞吸积盘'))
          .style!;
      final background =
          Color.alphaBlend(style.backgroundColor!.resolve({})!, sheet.color!);
      expect(contrast(ink, background), greaterThanOrEqualTo(4.5));
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets(
        '${locale.languageCode} preview remains usable at large text and short heights',
        (tester) async {
      final (_, engine, _) = await mount(tester,
          locale: locale,
          size: const Size(320, 650),
          scale: 1.65,
          reduced: true);
      final l = await AppLocalizations.delegate.load(locale);
      expect(find.text(l.visualizerReducedMotion), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tap(tester, find.text(l.visualizerScope));
      expect(find.text(l.visualizerScopeGrid), findsOneWidget);
      expect(find.text(l.visualizerGrid), findsNothing);
      await tap(tester, find.text(l.visualizerResetStyle));
      tester.view.physicalSize = const Size(660, 320);
      await tester.pumpAndSettle();
      await tap(tester, find.text(l.visualizerRetro));
      await tap(tester, find.text(l.visualizerSolid));
      engine.signals.add(const VisualizerFrame(SignalState.unavailable));
      await tester.pumpAndSettle();
      expect(find.text(l.visualizerUnavailable), findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('desktop preview actions retain full-size targets',
      (tester) async {
    await mount(tester, size: const Size(1200, 800));
    final l = await AppLocalizations.delegate.load(const Locale('en'));
    for (final target in [
      find.byType(CloseButton),
      for (final label in [l.visualizerOpenStage, l.visualizerCyan])
        find.ancestor(
            of: find.byTooltip(label), matching: find.byType(IconButton)),
      find.widgetWithText(TextButton, l.visualizerStageTitle),
    ]) {
      expect(tester.getSize(target).shortestSide, greaterThanOrEqualTo(48),
          reason: target.toString());
    }
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('the band slider announces its name and supports small steps',
      (tester) async {
    final (cubit, _, _) = await mount(tester);
    final l = await AppLocalizations.delegate.load(const Locale('en'));
    final slider = find.descendant(
        of: find.byKey(ValueKey(l.visualizerBands)),
        matching: find.byType(Slider));
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    final bandCount = find.semantics.byValue('32');
    final node = bandCount.evaluate().single;
    expect(node.getSemanticsData().label, l.visualizerBands);
    expect(node.rect.height, greaterThanOrEqualTo(48));
    tester.semantics.increase(bandCount);
    await tester.pumpAndSettle();
    expect(cubit.state[VisualSurface.player].params.bands, 33);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('changing bands reuses the current sound but never a paused one',
      (tester) async {
    final (cubit, engine, _) = await mount(tester, reduced: true);
    final paint = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is VisualizerPainter);
    final motion =
        (tester.widget<CustomPaint>(paint).painter! as VisualizerPainter)
            .motion;
    const surface = VisualSurface.player;
    void resize(int count) {
      final profile = cubit.state[surface];
      cubit.update(surface,
          profile.copyWith(params: profile.params.copyWith(bands: count)));
    }

    engine.signals.add(
        VisualizerFrame.live(Float32List(48)..[47] = .75, Float32List(128)));
    await tester.pump();
    expect(motion.bars[31], .75);
    resize(12);
    await tester.pump();
    expect(motion.bars[11], .75);
    expect(motion.bars[31], 0);
    engine.signals.add(const VisualizerFrame(SignalState.quiet));
    await tester.pump();
    resize(48);
    await tester.pump();
    expect(motion.bars, everyElement(0));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('hiding the app drops the tap and its old frame', (tester) async {
    final (_, engine, _) = await mount(tester);
    final paint = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is VisualizerPainter);
    final motion =
        (tester.widget<CustomPaint>(paint).painter! as VisualizerPainter)
            .motion;
    engine.signals
        .add(VisualizerFrame.live(Float32List(48)..[2] = 1, Float32List(128)));
    await tester.pump();
    expect(motion.moving, isTrue);
    final lifecycle = tester.binding.handleAppLifecycleStateChanged;
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.hidden);
    await tester.pump();
    expect(engine.signals.hasListener, isFalse);
    expect(motion.moving, isFalse);
    expect(motion.peaks, everyElement(0));
    engine.signals.add(const VisualizerFrame(SignalState.quiet));
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(engine.signals.hasListener, isTrue);
    expect(motion.bars, everyElement(0));
    expect(find.text('No audio signal'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reduced motion accepts the first transient after a pause',
      (tester) async {
    final (_, engine, _) = await mount(tester, reduced: true);
    final paint = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is VisualizerPainter);
    final painter =
        tester.widget<CustomPaint>(paint).painter! as VisualizerPainter;
    final levels = Float32List(48)..[0] = 1;
    final transient = VisualizerFrame.live(levels, Float32List(128));
    for (int i = 0; i < 2; i++) {
      engine.signals.add(transient);
      await tester.pump();
      expect(painter.motion.bars.first, 1);
      engine.signals.add(const VisualizerFrame(SignalState.quiet));
      await tester.pump();
      expect(painter.motion.bars.first, 0);
    }
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'visible preview responds to audio and falls back to the quiet grid',
      (tester) async {
    Uint8List? measured;
    if (_preview.isNotEmpty) {
      measured = await tester.runAsync(() async {
        await (FontLoader('Gilroy')
              ..addFont(
                  rootBundle.load('assets/fonts/Gilroy/Gilroy-Regular.ttf'))
              ..addFont(rootBundle.load('assets/fonts/Gilroy/Gilroy-Bold.ttf')))
            .load();
        await (FontLoader('MaterialIcons')
              ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
            .load();
        return File('$_preview/signal.bin').readAsBytes();
      });
    }
    final (_, engine, key) = await mount(tester);
    final paint = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is VisualizerPainter);
    final painter =
        tester.widget<CustomPaint>(paint).painter! as VisualizerPainter;
    for (var i = 0; i < 60; i++) {
      const n = VisualizerFrame.byteCount;
      final data = measured == null
          ? (Uint8List(n)
            ..[5] = 200
            ..fillRange(48, n, 128))
          : Uint8List.sublistView(measured, i * n, (i + 1) * n);
      engine.signals.add(mixDeckSignals([(bytes: data, gain: 1.0)]));
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(painter.motion.moving, isTrue);
    if (_preview.isNotEmpty) {
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$_preview/settings.png')
            .writeAsBytes(png!.buffer.asUint8List());
        image.dispose();
      });
    }
    engine.signals.add(const VisualizerFrame(SignalState.quiet));
    await tester.pumpAndSettle();
    expect(painter.motion.moving, isFalse);
    expect(painter.motion.bars, everyElement(0));
    expect(painter.motion.peaks, everyElement(0));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
