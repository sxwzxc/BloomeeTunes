import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/blocs/lyrics/lyrics_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/screens/widgets/visualizer/music_visualizer.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/core/models/visualizer_frame.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/routes/direct_back_route.dart';
import 'package:Bloomee/src/rust/api/plugin/models.dart'
    show Track, Artwork, ImageLayout;
import 'package:Bloomee/screens/screen/player_views/fullscreen_lyrics_view.dart';
import 'package:Bloomee/screens/screen/player_views/minimal_lyrics_transport.dart';
import 'package:Bloomee/screens/screen/player_views/synced_lyric_text.dart';
import 'package:Bloomee/screens/widgets/player_flow.dart';
import 'package:Bloomee/screens/widgets/gradient_progress_bar.dart';
import 'package:Bloomee/screens/widgets/liquid_glass.dart';
import 'package:Bloomee/screens/widgets/play_pause_widget.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/screens/widgets/scroll_edge.dart';
import 'package:Bloomee/screens/widgets/up_next_panel.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:Bloomee/screens/widgets/player_progress_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import 'support/clipboard_test_fixture.dart';
import 'support/lyrics_test_documents.dart';
import 'support/player_test_fixture.dart';

class _Lyrics extends Cubit<LyricsState> implements LyricsCubit {
  _Lyrics(super.initialState);
  int? savedOffset;
  bool failSave = false;
  void replace(LyricsState state) => emit(state);

  @override
  Future<void> setLyricsToDB(Lyrics lyrics, String mediaID,
      {int? offset}) async {
    if (failSave) throw StateError('test storage failure');
    savedOffset = offset;
    emit(LyricsLoaded(lyrics.copyWith(offset: offset), state.track));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TransportPlayer extends TestMusicPlayer {
  int pauses = 0;

  @override
  Future<void> pause() async {
    pauses++;
  }
}

Lyrics _document({int offset = 0, bool plain = false, String? synced}) =>
    Lyrics(
      id: 'fixture',
      artist: 'Artist',
      title: 'Song',
      mediaID: 'current',
      provider: LyricsProvider.plugin,
      lyricsPlain: 'First line\nSecond line\nThird line',
      lyricsSynced: plain
          ? ''
          : synced ??
              List.generate(
                      24,
                      (i) =>
                          '[${((i + 1) * 10 ~/ 60).toString().padLeft(2, '0')}:${((i + 1) * 10 % 60).toString().padLeft(2, '0')}.00]Line ${i + 1}')
                  .join('\n'),
      offset: offset,
    );

void main() {
  Future<(TestMusicPlayer, _Lyrics)> mount(WidgetTester tester,
      {int position = 0,
      int offset = 0,
      bool plain = false,
      String? synced,
      bool reducedMotion = false,
      Locale locale = const Locale('en'),
      Size size = const Size(1280, 800),
      PlayerTone tone = PlayerTone.system,
      LyricsTransportStyle transport = LyricsTransportStyle.liquidGlass,
      bool wordByWord = true,
      double? backDirection,
      TestMusicPlayer? testPlayer,
      double pixelRatio = 1,
      double textScale = 1}) async {
    final player = testPlayer ?? TestMusicPlayer();
    (player.engine as TestPlayerEngine)
        .positions
        .add(Duration(seconds: position));
    final cubit = BloomeePlayerCubit(player);
    final mini = MiniPlayerCubit(playerCubit: cubit);
    final lyrics = _Lyrics(LyricsLoaded(
        _document(offset: offset, plain: plain, synced: synced),
        player.currentTrackInfo));
    tester.view.devicePixelRatio = pixelRatio;
    tester.view.physicalSize = size * pixelRatio;
    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await lyrics.close();
      await mini.close();
      await cubit.close();
      await player.closeStreams();
    });
    await tester.pumpWidget(MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => VisualizerCubit(null)),
        BlocProvider<SettingsCubit>(
          create: (_) => TestSettingsCubit(
            theme: PlayerTheme.defaults.copyWith(
              tone: tone,
              source: tone == PlayerTone.light
                  ? PlayerBackgroundSource.preset
                  : PlayerTheme.defaults.source,
              animated: false,
              lyricsTransportStyle: transport,
              lyricsWordByWord: wordByWord,
            ),
          ),
        ),
        BlocProvider.value(value: cubit),
        BlocProvider.value(value: mini),
        BlocProvider<LyricsCubit>.value(value: lyrics),
      ],
      child: MaterialApp(
        locale: locale,
        scaffoldMessengerKey: SnackbarService.messengerKey,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              disableAnimations: reducedMotion,
              textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        theme: AppTheme().defaultThemeData,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: backDirection == null
            ? const FullscreenLyricsView()
            : Scaffold(body: Builder(builder: (context) {
                return Center(
                  child: TextButton(
                    onPressed: () =>
                        Navigator.of(context).push(DirectBackRoute<void>(
                      bodyGesture: false,
                      instantEntrance: true,
                      backDirection: backDirection,
                      builder: (_) => const FullscreenLyricsView(),
                    )),
                    child: const Text('Open test lyrics'),
                  ),
                );
              })),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    return (player, lyrics);
  }

  Finder selectedLines() => find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.selected == true);

  Finder lyricRow(String line) => find.byWidgetPredicate(
      (widget) => widget is SyncedLyricLine && widget.line.text == line);

  double lyricAlpha(WidgetTester tester, String line) => tester
      .widget<Text>(
          find.descendant(of: lyricRow(line), matching: find.text(line)))
      .style!
      .color!
      .a;

  void expectUnlayered(WidgetTester tester, String line) {
    expect(
        find.descendant(
            of: lyricRow(line), matching: find.byType(ImageFiltered)),
        findsNothing);
    expect(find.descendant(of: lyricRow(line), matching: find.byType(Opacity)),
        findsNothing);
  }

  testWidgets('only the lyrics header drags back along the entry direction',
      (tester) async {
    await mount(tester,
        backDirection: 1, position: 25, size: const Size(375, 812));
    await tester.tap(find.text('Open test lyrics'));
    await tester.pumpAndSettle();
    final page = find.byType(FullscreenLyricsView);
    final arrow = find.byType(BackButtonIcon);
    expect(arrow, findsOneWidget);
    final header =
        tester.getRect(find.byKey(const ValueKey('lyrics-back-swipe')));
    final origin = Offset(header.center.dx, header.bottom - 3);
    final list = find.byType(ScrollablePositionedList);
    await tester.drag(list, const Offset(100, 0));
    await tester.pumpAndSettle();
    expect(page, findsOneWidget);
    await tester.dragFrom(origin, const Offset(-95, 0));
    await tester.pumpAndSettle();
    expect(page, findsOneWidget);

    final cancelled = await tester.startGesture(origin);
    await cancelled.moveBy(const Offset(55, 0));
    await tester.pump();
    expect(tester.getTopLeft(page).dx, closeTo(55, 1));
    await cancelled.cancel();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(page).dx, closeTo(0, 1));

    await tester.dragFrom(origin, const Offset(100, 0));
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(find.text('Open test lyrics').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  for (final plain in [false, true]) {
    testWidgets('changes and remembers text size (plain: $plain)',
        (tester) async {
      await mount(tester,
          plain: plain,
          position: 25,
          size: const Size(375, 812),
          reducedMotion: true);
      final lyric =
          find.text(plain ? 'First line\nSecond line\nThird line' : 'Line 2');
      final original = tester.widget<Text>(lyric).style!.fontSize!;
      final page = find.byType(FullscreenLyricsView);
      final settings = tester.element(page).read<SettingsCubit>();
      final menu = find.byKey(const ValueKey('lyrics-menu-surface'));
      final slider = find.byKey(const ValueKey('lyrics-text-size'));

      Future<void> open() async {
        await tester.tap(find.byTooltip('More Options'));
        await tester.pumpAndSettle();
        expect(menu, findsOneWidget);
        await tester.ensureVisible(slider);
      }

      await open();
      tester.widget<Slider>(slider).onChanged!(130);
      await tester.pump();
      expect(tester.widget<Slider>(slider).value, 130);
      expect(settings.state.playerTheme.lyricsTextSize, 100);
      tester.widget<Slider>(slider).onChangeEnd!(130);
      await tester.pumpAndSettle();
      expect(settings.state.playerTheme.lyricsTextSize, 130);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(lyric).style!.fontSize,
          closeTo(original * 1.3, .001));
      await open();
      expect(tester.widget<Slider>(slider).value, 130);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
      'minimal keys shrink on press and commit feedback once on release',
      (tester) async {
    final feedback = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') feedback.add(call.arguments);
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final player = _TransportPlayer();
    await mount(tester,
        size: const Size(375, 812),
        position: 25,
        transport: LyricsTransportStyle.minimal,
        testPlayer: player);
    final scales = find.descendant(
        of: find.byType(MinimalLyricsTransport),
        matching: find.byType(AnimatedScale));
    expect(scales, findsNWidgets(3));
    double scaleAt(int i) => tester.widget<AnimatedScale>(scales.at(i)).scale;

    final cancelled = await tester.startGesture(tester.getCenter(scales.first));
    await tester.pump(const Duration(milliseconds: 120));
    expect(scaleAt(0), .88);
    await cancelled.cancel();
    await tester.pumpAndSettle();
    expect(scaleAt(0), 1);
    expect(player.previousCommands, 0);

    final gesture = await tester.startGesture(tester.getCenter(scales.at(1)));
    await tester.pump(const Duration(milliseconds: 120));
    expect(scaleAt(1), .92);
    expect(feedback, isEmpty);
    expect(player.pauses, 0);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(scaleAt(1), 1);
    expect(feedback, ['HapticFeedbackType.lightImpact']);
    expect(player.pauses, 1);
    await tester.pumpWidget(const SizedBox());
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets('lyrics options keep timing and persist each transport style',
      (tester) async {
    const size = Size(375, 812);
    const insets = FakeViewPadding(top: 47, bottom: 34);
    tester.view.padding = insets;
    tester.view.viewPadding = insets;
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    final (player, _) = await mount(tester,
        position: 25, size: size, textScale: 2, reducedMotion: true);
    final screen = find.byType(FullscreenLyricsView);
    final settings = tester.element(screen).read<SettingsCubit>();
    final progress = find.byType(PlayerProgressBar);
    final selector = find.byType(SegmentedButton<LyricsTransportStyle>);
    final visualizer = find.byType(MusicVisualizer);
    final visualizerElement = tester.element(visualizer);
    final originalStrip = tester.getRect(visualizer);
    final syncedState = tester.state(find.byType(FullscreenSyncedLyrics));
    final list = find.byType(ScrollablePositionedList);
    final follow = find.byTooltip('Follow playback');
    await tester.sendEventToBinding(PointerScrollEvent(
      position: tester.getCenter(list),
      scrollDelta: const Offset(0, 220),
    ));
    await tester.pumpAndSettle();
    expect(follow, findsOneWidget);

    Future<void> openOptions() async {
      await tester.tap(find.byTooltip('More Options'));
      await tester.pumpAndSettle();
    }

    Future<void> closeOptions() async {
      Navigator.of(tester.element(selector)).pop();
      await tester.pumpAndSettle();
    }

    Future<void> choose(String label, LyricsTransportStyle style) async {
      final option = find.descendant(of: selector, matching: find.text(label));
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(settings.state.playerTheme.lyricsTransportStyle, style);
      expect(
          tester
              .widget<SegmentedButton<LyricsTransportStyle>>(selector)
              .selected,
          {style});
    }

    await openOptions();
    expect(find.text('Save Offline'), findsNothing);
    expect(find.text('Delete Saved Lyrics'), findsNothing);
    expect(find.text('Adjust Sync (Delay/Offset)'), findsOneWidget);
    expect(find.text('Controls Style'), findsOneWidget);
    expect(
        tester.widget<SegmentedButton<LyricsTransportStyle>>(selector).selected,
        {LyricsTransportStyle.liquidGlass});

    await choose('None', LyricsTransportStyle.none);
    await closeOptions();
    expect(progress, findsNothing);
    expect(find.byType(ScrollEdgeAppBar), findsOneWidget);
    expect(visualizer, findsOneWidget);
    expect(tester.element(visualizer), same(visualizerElement));
    final footer = tester.getRect(visualizer);
    expect(footer.bottom, closeTo(size.height - insets.bottom, .01));
    expect(footer.bottom, greaterThan(originalStrip.bottom));
    expect(tester.getRect(list).bottom, closeTo(footer.top, .01));
    expect(follow, findsOneWidget);
    expect(
        tester.state(find.byType(FullscreenSyncedLyrics)), same(syncedState));

    await tester.tap(find.byTooltip('Fullscreen lyrics'));
    await tester.pumpAndSettle();
    expect(visualizer, findsNothing);
    expect(
        tester.getRect(list).bottom, closeTo(size.height - insets.bottom, .01));
    await tester.tap(find.byTooltip('Exit fullscreen'));
    await tester.pumpAndSettle();
    expect(tester.getRect(visualizer), footer);
    final restoredVisualizer = tester.element(visualizer);
    expect(progress, findsNothing);
    expect(follow, findsOneWidget);

    await openOptions();
    expect(
        tester.widget<SegmentedButton<LyricsTransportStyle>>(selector).selected,
        {LyricsTransportStyle.none});
    await choose('Minimal', LyricsTransportStyle.minimal);
    await closeOptions();
    expect(find.byType(MinimalLyricsTransport), findsOneWidget);
    expect(tester.widget<PlayerProgressBar>(progress).minimalLyrics, isTrue);
    expect(visualizer, findsOneWidget);
    expect(tester.element(visualizer), same(restoredVisualizer));
    await tester.tap(find.byTooltip('Fullscreen lyrics'));
    await tester.pumpAndSettle();
    expect(progress, findsNothing);
    expect(visualizer, findsNothing);
    await tester.tap(find.byTooltip('Exit fullscreen'));
    await tester.pumpAndSettle();
    expect(find.byType(MinimalLyricsTransport), findsOneWidget);
    expect(visualizer, findsOneWidget);

    await openOptions();
    await choose('Liquid Glass', LyricsTransportStyle.liquidGlass);
    await closeOptions();
    expect(tester.widget<PlayerProgressBar>(progress).minimalLyrics, isFalse);
    expect(find.byType(LiquidGlassSurface), findsOneWidget);
    expect(tester.getRect(visualizer), originalStrip);
    expect(player.lastSeek, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'word-by-word option leaves translation, timing and layout intact',
      (tester) async {
    final (player, _) = await mount(tester,
        position: 10,
        synced: annotatedTtml,
        size: const Size(375, 812),
        textScale: 1.5,
        reducedMotion: true);
    final lyrics = find.byType(FullscreenSyncedLyrics);
    final original = find.text('\u7a7a\u3068\u661f');
    final pronunciation = find.text('sora to hoshi');
    final translation = find.text('The sky & stars');
    final paint = find.descendant(
        of: lyricRow('\u7a7a\u3068\u661f'),
        matching: find.byWidgetPredicate(
            (w) => w is CustomPaint && w.foregroundPainter != null));
    final state = tester.state(lyrics);
    final translationRect = tester.getRect(translation);
    expect(tester.getRect(original).bottom,
        lessThan(tester.getRect(pronunciation).top));
    expect(tester.getRect(pronunciation).bottom, lessThan(translationRect.top));
    expect(tester.widget<Text>(translation).style!.fontSize,
        lessThan(tester.widget<Text>(original).style!.fontSize!));
    expect(find.text('Une traduction'), findsNothing);
    expect(paint, findsOneWidget);

    Future<void> toggle({required bool wasEnabled}) async {
      await tester.tap(find.byTooltip('More Options'));
      await tester.pumpAndSettle();
      final tile = find.widgetWithText(SwitchListTile, 'Word-by-word lyrics');
      await tester.ensureVisible(tile);
      expect(tester.widget<SwitchListTile>(tile).value, wasEnabled);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(tile).value, !wasEnabled);
      Navigator.of(tester.element(tile)).pop();
      await tester.pumpAndSettle();
    }

    await toggle(wasEnabled: true);
    expect(paint, findsNothing);
    expect(tester.state(lyrics), same(state));
    expect(tester.getRect(translation), translationRect);
    expect(find.descendant(of: selectedLines(), matching: original),
        findsOneWidget);
    await tester.tap(translation);
    await tester.pumpAndSettle();
    expect(player.lastSeek, const Duration(seconds: 10));

    await toggle(wasEnabled: false);
    expect(paint, findsOneWidget);
    expect(translation, findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'pronunciation setting hides readings but keeps lyrics and translation',
      (tester) async {
    final (player, _) = await mount(tester,
        position: 10,
        synced: annotatedTtml,
        size: const Size(375, 812),
        textScale: 1.5,
        reducedMotion: true);
    final translation = find.text('The sky & stars');
    final reading = find.text('sora to hoshi');
    final ruby = find.text('yoru');
    final synced = find.byType(FullscreenSyncedLyrics);
    final state = tester.state(synced);
    final settings = tester.element(synced).read<SettingsCubit>();
    expect(translation, findsOneWidget);
    expect(reading, findsOneWidget);
    expect(ruby, findsOneWidget);

    Future<void> toggle(bool prior) async {
      await tester.tap(find.byTooltip('More Options'));
      await tester.pumpAndSettle();
      final switchTile =
          find.widgetWithText(SwitchListTile, 'Lyric pronunciation');
      await tester.ensureVisible(switchTile);
      expect(tester.widget<SwitchListTile>(switchTile).value, prior);
      await tester.tap(switchTile);
      await tester.pumpAndSettle();
      expect(settings.state.playerTheme.lyricsShowPronunciation, !prior);
      Navigator.of(tester.element(switchTile)).pop();
      await tester.pumpAndSettle();
    }

    await toggle(true);
    expect(translation, findsOneWidget);
    expect(reading, findsNothing);
    expect(ruby, findsNothing);
    expect(tester.state(synced), same(state));
    await tester.tap(translation);
    await tester.pumpAndSettle();
    expect(player.lastSeek, const Duration(seconds: 10));
    await toggle(false);
    expect(reading, findsOneWidget);
    expect(ruby, findsOneWidget);
    expect(translation, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('untimed annotations are readable in plain lyrics',
      (tester) async {
    await mount(tester,
        synced: untimedTtml,
        size: const Size(740, 375),
        textScale: 2,
        tone: PlayerTone.light);
    final original = tester.widget<Text>(find.text('Original without time'));
    final translation =
        tester.widget<Text>(find.text('Translation without time'));
    expect(translation.style!.fontSize, lessThan(original.style!.fontSize!));
    expect(find.text('Reading'), findsOneWidget);
    expect(find.byType(FullscreenSyncedLyrics), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (size, tone, plain) in [
    (const Size(375, 812), PlayerTone.dark, false),
    (const Size(740, 375), PlayerTone.light, false),
    (const Size(1280, 800), PlayerTone.dark, true),
  ]) {
    testWidgets('minimal transport is frameless and aligned at $size',
        (tester) async {
      const inset = 24.0;
      tester.view.padding = const FakeViewPadding(bottom: inset);
      tester.view.viewPadding = const FakeViewPadding(bottom: inset);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      final player = _TransportPlayer();
      await mount(tester,
          position: 25,
          size: size,
          tone: tone,
          plain: plain,
          textScale: 1.5,
          reducedMotion: true,
          transport: LyricsTransportStyle.minimal,
          testPlayer: player);

      final controls = find.byType(MinimalLyricsTransport);
      final bar = find.byType(GradientProgressBar);
      final lens = find.byType(LiquidGlassSurface);
      final frame = tester.getRect(controls);
      final progress = tester.getRect(bar);
      final center = tester.getRect(lens);
      expect(center.size, const Size(54, 54));
      expect(progress.height, 48);
      expect(frame.height - inset, inInclusiveRange(96, 110));
      expect(frame.bottom, closeTo(size.height, .01));
      expect(center.top - progress.center.dy, inInclusiveRange(20, 24));
      expect(tester.widget<GradientProgressBar>(bar).showTimeLabels, isFalse);
      final lyric =
          find.text(plain ? 'First line\nSecond line\nThird line' : 'Line 2');
      expect(progress.left, closeTo(tester.getRect(lyric).left, .01));
      final visualizer = find.byType(MusicVisualizer);
      final shortLandscape = size.height < 400;
      if (shortLandscape) {
        expect(visualizer, findsNothing);
      } else {
        final strip = tester.getRect(visualizer);
        expect(strip.left, closeTo(progress.left, .01));
        expect(strip.right, closeTo(progress.right, .01));
        expect(strip.height, inInclusiveRange(48, 64));
        expect(strip.bottom, closeTo(frame.top - 16, .01));
      }
      if (!plain) {
        final list = tester.getRect(find.byType(ScrollablePositionedList));
        final contentBottom =
            shortLandscape ? frame.top - 16 : tester.getRect(visualizer).top;
        expect(list.bottom, closeTo(contentBottom, .01));
      }
      expect(find.byType(PlayerControlHalo), findsNothing,
          reason: 'reduce motion omits the decorative halo');

      final buttons =
          find.descendant(of: controls, matching: find.byType(InkWell));
      expect(buttons, findsNWidgets(3));
      for (var i = 0; i < 3; i++) {
        expect(tester.getSize(buttons.at(i)).shortestSide,
            greaterThanOrEqualTo(48));
        await tester.tap(buttons.at(i));
        await tester.pump();
      }
      expect((player.previousCommands, player.pauses, player.nextCommands),
          (1, 1, 1));
      await tester.tapAt(progress.center);
      await tester.pumpAndSettle();
      expect(player.lastSeek, const Duration(seconds: 90));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('minimal visualizer paints live audio and reclaims its space',
      (tester) async {
    final (player, _) = await mount(tester,
        position: 25,
        size: const Size(375, 812),
        transport: LyricsTransportStyle.minimal,
        reducedMotion: true);
    final strip = find.byType(MusicVisualizer);
    final list = find.byType(ScrollablePositionedList);
    final controls = find.byType(MinimalLyricsTransport);
    final cubit = tester.element(list).read<VisualizerCubit>();
    final profile = cubit.state[VisualSurface.lyrics];
    final controlFrame = tester.getRect(controls);
    final stripFrame = tester.getRect(strip);

    cubit.update(VisualSurface.lyrics, profile.copyWith(enabled: false));
    await tester.pumpAndSettle();
    expect(strip, findsNothing);
    expect(tester.getRect(list).bottom, closeTo(stripFrame.bottom, .01));
    expect(tester.getRect(controls), controlFrame);
    cubit.update(VisualSurface.lyrics, profile.copyWith(enabled: true));
    await tester.pumpAndSettle();
    expect(tester.getRect(strip), stripFrame);

    Future<Uint8List> pixels() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.descendant(of: strip, matching: find.byType(RepaintBoundary)));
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

    final quiet = await pixels();
    (player.engine as TestPlayerEngine).signals.add(VisualizerFrame.live(
        Float32List(VisualizerFrame.bands)
          ..fillRange(0, VisualizerFrame.bands, .8),
        Float32List(VisualizerFrame.samples)));
    await tester.pumpAndSettle();
    final live = await pixels();
    expect(live.length, quiet.length);
    var changed = 0;
    for (var i = 3; i < live.length; i += 4) {
      if (live[i] > quiet[i]) changed++;
    }
    expect(changed, greaterThan(100), reason: 'audio draws visible pixels');
    expect(tester.getRect(controls), controlFrame);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (size, insets, tone) in [
    (
      const Size(375, 812),
      const FakeViewPadding(top: 47, bottom: 34),
      PlayerTone.dark
    ),
    (
      const Size(740, 375),
      const FakeViewPadding(left: 44, right: 44, bottom: 21),
      PlayerTone.light,
    ),
    (const Size(1280, 800), const FakeViewPadding(), PlayerTone.dark),
  ]) {
    testWidgets(
        'the transport floats in liquid glass and keeps controls safe at $size',
        (tester) async {
      tester.view.padding = insets;
      tester.view.viewPadding = insets;
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      await mount(tester, position: 25, size: size, tone: tone, textScale: 1.5);
      final edge = find.byType(ScrollEdgeBody);
      expect(tester.widget<ScrollEdgeBody>(edge).tint, isNull,
          reason:
              'the regular lyrics toolbar must not wash out the background');

      final progress = find.byType(PlayerProgressBar);
      final panel = find.ancestor(
        of: progress,
        matching: find.byType(LiquidGlassSurface),
      );
      expect(panel, findsOneWidget);
      final glass = tester.widget<LiquidGlassSurface>(panel);
      expect(
        glass.brightness,
        tone == PlayerTone.light ? Brightness.light : Brightness.dark,
      );
      final panelRect = tester.getRect(panel);
      expect(panelRect.left, greaterThanOrEqualTo(insets.left + 12));
      expect(
          panelRect.right, lessThanOrEqualTo(size.width - insets.right - 12));
      expect(
          panelRect.bottom,
          closeTo(
              size.height - insets.bottom.clamp(12.0, double.infinity), 0.01));
      final scrubber = tester.getRect(progress);
      expect(scrubber.left, greaterThanOrEqualTo(insets.left + 24));
      expect(scrubber.right, lessThanOrEqualTo(size.width - insets.right - 24));
      final play = tester.getRect(find.byType(PlayPauseButton));
      expect(play.size, const Size(48, 48));
      expect(play.bottom, lessThanOrEqualTo(panelRect.bottom));

      await tester.tap(find.byTooltip('Fullscreen lyrics'));
      await tester.pumpAndSettle();
      expect(progress, findsNothing);
      expect(find.byType(LiquidGlassSurface), findsNothing);
      expect(tester.widget<ScrollEdgeBody>(edge).tint, isNull,
          reason: 'pure lyrics use blur without a color wash');
      expect(tester.getRect(find.byType(ScrollablePositionedList)).bottom,
          size.height - insets.bottom);
      expect(tester.getRect(find.byType(ScrollablePositionedList)).top, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('lyric groups keep a 34-pixel gap when the active row changes',
      (tester) async {
    final (player, _) = await mount(tester,
        position: 25, size: const Size(375, 800), reducedMotion: true);
    double gapAfter(int line) =>
        tester.getTopLeft(find.text('Line ${line + 1}')).dy -
        tester.getBottomLeft(find.text('Line $line')).dy;

    expect(gapAfter(1), closeTo(34, .01));
    expect(gapAfter(2), closeTo(34, .01));
    expect(gapAfter(3), closeTo(34, .01));
    final touchTarget =
        find.descendant(of: lyricRow('Line 2'), matching: find.byType(InkWell));
    expect(tester.getSize(touchTarget).height, greaterThanOrEqualTo(48));

    (player.engine as TestPlayerEngine)
        .positions
        .add(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(gapAfter(1), closeTo(34, .01));
    expect(gapAfter(2), closeTo(34, .01));
    expect(gapAfter(3), closeTo(34, .01));
    expect(gapAfter(4), closeTo(34, .01));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('translated groups have wider gaps, without moving the anchor',
      (tester) async {
    const synced = '''
<tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata">
  <body><div begin="0.0" end="6.0">
    <p begin="1.0" end="2.0">First</p>
    <p begin="2.0" end="3.0">Second</p>
    <p begin="3.0" end="4.0">Third<span ttm:role="x-roman">\u3055\u3093</span><span ttm:role="x-translation">Translation</span></p>
    <p begin="4.0" end="5.0">Fourth</p>
  </div></body>
</tt>''';
    final (player, _) = await mount(tester,
        position: 2,
        synced: synced,
        size: const Size(375, 812),
        reducedMotion: true);
    Rect rect(String text) => tester.getRect(find.text(text));
    final viewport = tester.getRect(find.byType(ScrollablePositionedList));
    final toolbar = tester.getRect(find.byType(ScrollEdgeAppBar)).bottom;
    final anchor = toolbar + (viewport.bottom - toolbar) * .31;
    expect(rect('Second').center.dy, closeTo(anchor, 1));
    expect(rect('Second').top - rect('First').bottom, closeTo(34, .01));
    expect(rect('Third').top - rect('Second').bottom, closeTo(42, .01));
    expect(rect('san').top - rect('Third').bottom, closeTo(3, .01));
    expect(rect('Translation').top - rect('san').bottom, closeTo(3, .01));
    expect(rect('Fourth').top - rect('Translation').bottom, closeTo(42, .01));

    (player.engine as TestPlayerEngine)
        .positions
        .add(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect((rect('Third').top + rect('Translation').bottom) / 2,
        closeTo(anchor, 1));
    expect(rect('Fourth').top - rect('Translation').bottom, closeTo(42, .01));
    await tester.pumpWidget(const SizedBox());
  });

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets(
        '${locale.toLanguageTag()} lyrics timing works on narrow screens',
        (tester) async {
      final (_, lyrics) = await mount(tester,
          locale: locale, size: const Size(360, 800), textScale: 1.3);
      final l10n = await AppLocalizations.delegate.load(locale);
      await tester.tap(find.byTooltip(l10n.tooltipMoreOptions));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.lyricsSettingsSyncTitle));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text(l10n.lyricsTimingEarlier));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.lyricsTimingSave));
      await tester.pumpAndSettle();
      expect(lyrics.savedOffset, 50);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
      'lyrics fullscreen hides controls and Escape restores the same lyrics',
      (tester) async {
    final (player, _) = await mount(tester, position: 25);
    final lyricsState = tester.state(find.byType(FullscreenSyncedLyrics));
    expect(find.byType(MusicVisualizer), findsOneWidget);
    expect(find.byType(PlayerProgressBar), findsOneWidget);
    await tester.tap(find.byTooltip('Fullscreen lyrics'));
    await tester.pumpAndSettle();
    expect(find.byType(MusicVisualizer), findsNothing);
    expect(find.byType(PlayerProgressBar), findsNothing);
    expect(find.byType(AppBar), findsNothing);
    expect(find.byType(IconButton), findsOneWidget);
    expect(find.byTooltip('Exit fullscreen'), findsOneWidget);
    expect(
        tester.state(find.byType(FullscreenSyncedLyrics)), same(lyricsState));
    (player.engine as TestPlayerEngine)
        .positions
        .add(const Duration(seconds: 35));
    await tester.pumpAndSettle();
    expect(find.descendant(of: selectedLines(), matching: find.text('Line 3')),
        findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(PlayerProgressBar), findsOneWidget);
    expect(
        tester.state(find.byType(FullscreenSyncedLyrics)), same(lyricsState));
    await tester.tap(find.byTooltip('Fullscreen lyrics'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Exit fullscreen'));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerProgressBar), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'shared ambient, persistent controls, and correct pre-roll highlight',
      (tester) async {
    final (player, _) = await mount(tester);
    expect(find.byType(PlayerFlow), findsOneWidget);
    expect(find.byType(GradientProgressBar), findsOneWidget);
    expect(selectedLines(), findsNothing);
    (player.engine as TestPlayerEngine)
        .positions
        .add(const Duration(seconds: 20));
    await tester.pumpAndSettle();
    expect(selectedLines(), findsOneWidget);
    (player.engine as TestPlayerEngine).positions.add(Duration.zero);
    await tester.pumpAndSettle();
    expect(selectedLines(), findsNothing);
    await tester.pump(const Duration(seconds: 6));
    expect(find.byTooltip('More Options').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('mouse scrolling suspends following until explicitly resumed',
      (tester) async {
    final (player, _) = await mount(tester, position: 15);
    await tester.sendEventToBinding(PointerScrollEvent(
      position: tester.getCenter(find.byType(ScrollablePositionedList)),
      scrollDelta: const Offset(0, 220),
    ));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Follow playback'), findsOneWidget);
    expectUnlayered(tester, 'Line 4');
    expect(lyricAlpha(tester, 'Line 4'), closeTo(.86, .001));
    final browsed = tester.getTopLeft(lyricRow('Line 4'));
    (player.engine as TestPlayerEngine)
        .positions
        .add(const Duration(seconds: 25));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
    expect(find.byTooltip('Follow playback'), findsOneWidget);
    expect(tester.getTopLeft(lyricRow('Line 4')), browsed);
    await tester.tap(find.byTooltip('Follow playback'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Follow playback'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('following scales the current line and blurs by distance',
      (tester) async {
    await mount(tester,
        position: 25,
        size: const Size(375, 1000),
        transport: LyricsTransportStyle.none,
        pixelRatio: 1.25,
        wordByWord: false);
    final activeScale = find.descendant(
        of: lyricRow('Line 2'), matching: find.byType(Transform));
    expect(activeScale, findsOneWidget);
    expect(tester.widget<Transform>(activeScale).transform.getMaxScaleOnAxis(),
        closeTo(1.08, .001));
    expectUnlayered(tester, 'Line 2');
    expect(lyricAlpha(tester, 'Line 2'), 1);
    for (final (name, opacity, sigma) in [
      ('Line 1', .79, 1.0),
      ('Line 3', .79, 1.0),
      ('Line 4', .64, 1.9),
      ('Line 6', .35, 4.2),
      ('Line 8', .18, 5.6),
    ]) {
      final filter = find.descendant(
          of: lyricRow(name), matching: find.byType(ImageFiltered));
      expect(filter, findsOneWidget, reason: name);
      expect(tester.widget<ImageFiltered>(filter).imageFilter,
          ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma));
      expect(lyricAlpha(tester, name), closeTo(opacity, .001));
      expect(
          find.descendant(of: lyricRow(name), matching: find.byType(Opacity)),
          findsNothing);
    }
    await tester.pumpWidget(const SizedBox());
  },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.windows,
      }));

  testWidgets('first and last rows center on the 31 percent reading anchor',
      (tester) async {
    const last =
        'The last line is long enough to wrap and still center as a group';
    final (player, _) = await mount(tester,
        position: 1,
        size: const Size(375, 812),
        reducedMotion: true,
        synced: '[00:01]First line\n[00:02]Middle\n[00:03]$last');
    final viewport = tester.getRect(find.byType(ScrollablePositionedList));
    final toolbar = tester.getRect(find.byType(ScrollEdgeAppBar)).bottom;
    final anchor = toolbar + (viewport.bottom - toolbar) * .31;
    expect(tester.getCenter(lyricRow('First line')).dy, closeTo(anchor, 2));
    (player.engine as TestPlayerEngine)
        .positions
        .add(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.text(last)).height, greaterThan(60));
    final lastRow = tester.getRect(lyricRow(last));
    final clampedAnchor = math.max(anchor, toolbar + lastRow.height / 2);
    expect(lastRow.center.dy, closeTo(clampedAnchor, 2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('following advances the active line ahead of upcoming rows',
      (tester) async {
    final (player, _) = await mount(tester, position: 19);
    final positions = (player.engine as TestPlayerEngine).positions;
    positions.add(const Duration(milliseconds: 19950));
    await tester.pumpAndSettle();
    final active = lyricRow('Line 2');
    final upcoming = lyricRow('Line 4');
    final focusY = tester.getTopLeft(lyricRow('Line 1')).dy;

    positions.add(const Duration(seconds: 20));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    // Measure both rows while the follow wave is in progress.
    final activeY = tester.getTopLeft(active).dy;
    final upcomingY = tester.getTopLeft(upcoming).dy;
    await tester.pump(const Duration(milliseconds: 135));
    final activeTravel = activeY - tester.getTopLeft(active).dy;
    final upcomingTravel = upcomingY - tester.getTopLeft(upcoming).dy;
    expect(activeTravel, greaterThan(20));
    expect(activeTravel - upcomingTravel, greaterThan(10));
    await tester.pumpAndSettle();
    expect(upcomingY - tester.getTopLeft(upcoming).dy,
        closeTo(activeY - tester.getTopLeft(active).dy, 1));
    expect(tester.getTopLeft(active).dy, closeTo(focusY, 1));
    expect(find.descendant(of: selectedLines(), matching: find.text('Line 2')),
        findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('rapid lyric transitions keep the latest target anchored',
      (tester) async {
    final (player, _) = await mount(
      tester,
      position: 1,
      synced: '[00:01.00]One\n[00:01.30]Two\n[00:01.60]Three\n[00:01.90]Four',
      size: const Size(375, 812),
    );
    final positions = (player.engine as TestPlayerEngine).positions;
    positions.add(const Duration(milliseconds: 1300));
    await tester.pump();
    positions.add(const Duration(milliseconds: 1600));
    await tester.pump();
    positions.add(const Duration(milliseconds: 1900));
    await tester.pump();
    await tester.pumpAndSettle();
    final viewport = tester.getRect(find.byType(ScrollablePositionedList));
    final toolbar = tester.getRect(find.byType(ScrollEdgeAppBar)).bottom;
    final anchor = toolbar + (viewport.bottom - toolbar) * .31;
    expect(tester.getCenter(lyricRow('Four')).dy, closeTo(anchor, 2));
    expect(find.descendant(of: selectedLines(), matching: find.text('Four')),
        findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reduced motion snaps to the focus and keeps wrapped text sharp',
      (tester) async {
    const verse = 'A longer phrase that wraps with the largest text size';
    final (player, _) = await mount(tester,
        position: 11,
        synced: '[00:10]$verse\n[00:20]Following line\n[00:30]Third line',
        reducedMotion: true,
        size: const Size(375, 800),
        textScale: 2);
    expect(tester.getSize(find.text(verse)).height, greaterThan(90));
    tester.view.physicalSize = const Size(800, 375);
    await tester.pumpAndSettle();
    (player.engine as TestPlayerEngine)
        .positions
        .add(const Duration(seconds: 20));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    final viewport = tester.getRect(find.byType(ScrollablePositionedList));
    final current = lyricRow('Following line');
    final toolbarBottom = tester.getRect(find.byType(ScrollEdgeAppBar)).bottom;
    final row = tester.getRect(current);
    final readableHeight = viewport.bottom - toolbarBottom;
    if (row.height > readableHeight) {
      expect(row.top, closeTo(toolbarBottom, 2),
          reason: 'an oversized row begins below the toolbar');
    } else {
      final anchor = toolbarBottom + readableHeight * .31;
      final expectedTop = (anchor - row.height / 2)
          .clamp(toolbarBottom, viewport.bottom - row.height);
      expect(row.top, closeTo(expectedTop, 2));
    }
    expect(find.descendant(of: current, matching: find.byType(ImageFiltered)),
        findsNothing);
    final transform =
        find.descendant(of: current, matching: find.byType(Transform));
    expect(
        tester.widget<Transform>(transform.first).transform.getMaxScaleOnAxis(),
        1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the strip leaves room to read the current line in landscape',
      (tester) async {
    await mount(tester, position: 25, size: const Size(800, 375), textScale: 2);
    expect(find.byType(MusicVisualizer), findsNothing);
    final viewport = tester.getRect(find.byType(ScrollablePositionedList));
    final current = tester.getRect(find.text('Line 2'));
    expect(current.top, greaterThanOrEqualTo(viewport.top));
    expect(current.bottom, lessThanOrEqualTo(viewport.bottom));
    tester.view.physicalSize = const Size(375, 800);
    await tester.pumpAndSettle();
    expect(find.byType(MusicVisualizer), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the footer shrinks or yields its space when controls are hidden',
      (tester) async {
    const size = Size(740, 375);
    const insets = FakeViewPadding(left: 44, right: 44, bottom: 21);
    tester.view.padding = insets;
    tester.view.viewPadding = insets;
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    await mount(tester,
        position: 25,
        size: size,
        textScale: 2,
        reducedMotion: true,
        transport: LyricsTransportStyle.none);
    final visualizer = find.byType(MusicVisualizer);
    final toolbar = find.byType(ScrollEdgeAppBar);
    final list = find.byType(ScrollablePositionedList);
    final cubit = tester.element(list).read<VisualizerCubit>();
    final profile = cubit.state[VisualSurface.lyrics];
    final footer = tester.getRect(visualizer);
    expect(footer.height, inInclusiveRange(48.0, 111.0));
    expect(footer.left, greaterThanOrEqualTo(insets.left));
    expect(footer.right, lessThanOrEqualTo(size.width - insets.right));
    expect(footer.bottom, closeTo(size.height - insets.bottom, .01));
    expect(footer.top - tester.getRect(toolbar).bottom,
        greaterThanOrEqualTo(216)); // Three 72 dp line heights.

    const short = Size(740, 300);
    tester.view.physicalSize = short;
    await tester.pumpAndSettle();
    expect(visualizer, findsNothing);
    final viewport = tester.getRect(list);
    expect(viewport.bottom, closeTo(short.height - insets.bottom, .01));
    final current = tester.getRect(find.text('Line 2'));
    expect(current.top, greaterThanOrEqualTo(tester.getRect(toolbar).bottom));
    expect(current.bottom, lessThanOrEqualTo(viewport.bottom));
    expect(cubit.state[VisualSurface.lyrics].enabled, isTrue);

    tester.view.physicalSize = size;
    await tester.pumpAndSettle();
    expect(tester.getRect(visualizer), footer);
    cubit.update(VisualSurface.lyrics, profile.copyWith(enabled: false));
    await tester.pumpAndSettle();
    expect(visualizer, findsNothing);
    expect(
        tester.getRect(list).bottom, closeTo(size.height - insets.bottom, .01));
    expect(find.byType(PlayerProgressBar), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('dots run for the intro and explicit interludes, not LRC gaps',
      (tester) async {
    final (player, _) = await mount(
      tester,
      position: 2,
      synced:
          '[00:03]\n[00:06]<00:06>Opening<00:07>\n[00:15]Next verse\n[00:35]Last verse',
    );
    final dots = find.byType(LyricInterludeDots);
    expect(dots.hitTestable(), findsOneWidget);
    expect(selectedLines(), findsNothing);

    Future<void> at(int seconds) async {
      (player.engine as TestPlayerEngine)
          .positions
          .add(Duration(seconds: seconds));
      await tester.pumpAndSettle();
    }

    await at(6);
    expect(dots, findsNothing);
    expect(find.descendant(of: selectedLines(), matching: find.text('Opening')),
        findsOneWidget);
    await at(8);
    expect(dots.hitTestable(), findsOneWidget);
    expect(selectedLines(), findsNothing);
    await at(23);
    expect(dots, findsNothing);
    expect(
        find.descendant(of: selectedLines(), matching: find.text('Next verse')),
        findsOneWidget);
    await at(2);
    expect(dots.hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'lyric taps clamp seeks and timing supports cancel, failure, and save',
      (tester) async {
    final (player, lyrics) = await mount(tester,
        offset: 15000, transport: LyricsTransportStyle.none);
    final visualizer = find.byType(MusicVisualizer);
    expect(visualizer, findsOneWidget);
    expect(find.byType(PlayerProgressBar), findsNothing);
    await tester.tap(find.text('Line 1'));
    await tester.pumpAndSettle();
    expect(player.lastSeek, Duration.zero);

    Future<void> timing() async {
      await tester.tap(find.byTooltip('More Options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Adjust Sync (Delay/Offset)'));
      await tester.pumpAndSettle();
      expect(visualizer, findsNothing);
      expect(find.byType(PlayerProgressBar), findsNothing);
    }

    await timing();
    await tester.tap(find.text('Earlier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(lyrics.state.lyrics.offset, 15000);
    expect(find.text('Save timing'), findsNothing);
    expect(visualizer, findsOneWidget);

    await timing();
    await tester.tap(find.text('Earlier'));
    await tester.pumpAndSettle();
    lyrics.failSave = true;
    await tester.tap(find.text('Save timing'));
    await tester.pumpAndSettle();
    final error = find.text('Could not save lyrics. Try again.');
    final retry = find.text('Save timing').hitTestable();
    expect(error, findsOneWidget);
    expect(retry, findsOneWidget);
    lyrics.failSave = false;
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(lyrics.savedOffset, 15050);
    expect(find.text('Save timing'), findsNothing);
    expect(error, findsNothing);
    expect(visualizer, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'a downward swipe on the lyrics queue title closes just the queue',
      (tester) async {
    await mount(tester,
        size: const Size(375, 800), transport: LyricsTransportStyle.none);
    await tester.tap(find.byTooltip('Up Next'));
    await tester.pumpAndSettle();
    final header = find
        .descendant(
          of: find.byType(UpNextPanel),
          matching: find.text('Up Next'),
        )
        .hitTestable();
    expect(header, findsOneWidget);
    await tester.drag(header, const Offset(0, 96));
    await tester.pumpAndSettle();
    expect(header, findsNothing);
    expect(find.byType(FullscreenLyricsView), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a new track clears stale highlight and manual following state',
      (tester) async {
    final (_, lyrics) = await mount(tester, position: 25);
    await tester.drag(
        find.byType(ScrollablePositionedList), const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Follow playback'), findsOneWidget);
    const track = Track(
        id: 'next',
        title: 'Next track',
        artists: [],
        thumbnail: Artwork(url: '', layout: ImageLayout.square),
        isExplicit: false);
    lyrics.replace(LyricsLoaded(
        _document().copyWith(
            mediaID: 'next', id: 'new', lyricsSynced: '[01:00.00]New verse'),
        track));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Follow playback'), findsNothing);
    expect(selectedLines(), findsNothing);
    expect(find.text('New verse'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('local mode does not ask users to configure lyrics plugins',
      (tester) async {
    final (player, lyrics) = await mount(tester);
    lyrics.replace(LyricsNoPlugin(player.currentTrackInfo));
    await tester.pumpAndSettle();
    expect(find.text('No Lyrics Found'), findsOneWidget);
    expect(find.text('Search Custom Lyrics'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a timed line copies the lyrics, while a tap still seeks',
      (tester) async {
    final copies = recordClipboardWrites(tester);
    final (player, lyrics) = await mount(tester, position: 12);
    await tester.longPress(find.text('Line 1').hitTestable());
    await tester.pumpAndSettle();
    expect(copies, ['First line\nSecond line\nThird line']);
    expect(find.text('Copied to clipboard').hitTestable(), findsOneWidget);
    expect(player.lastSeek, isNull);

    lyrics.replace(LyricsLoaded(
      _document().copyWith(
        lyricsPlain: '',
        lyricsSynced: '[ar: Artist]\n[offset:20]\n'
            '[00:10.00][00:30.00]Repeated chorus\n[00:20.00]Next verse',
      ),
      player.currentTrackInfo,
    ));
    await tester.pumpAndSettle();
    final line = find.text('Repeated chorus').hitTestable().first;
    await tester.longPress(line);
    await tester.pumpAndSettle();
    expect(copies, [
      'First line\nSecond line\nThird line',
      'Repeated chorus\nNext verse\nRepeated chorus',
    ]);
    expect(player.lastSeek, isNull);
    await tester.tap(find.text('Next verse').hitTestable());
    await tester.pumpAndSettle();
    expect(player.lastSeek, const Duration(seconds: 20));
    expect(copies, hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'a long press copies plain lyrics in fullscreen without a selection menu',
    (tester) async {
      final copies = recordClipboardWrites(tester);
      await mount(tester, plain: true, size: const Size(375, 800));
      await tester.tap(find.byTooltip('Fullscreen lyrics'));
      await tester.pumpAndSettle();
      const text = 'First line\nSecond line\nThird line';
      await tester.longPress(find.text(text).hitTestable());
      await tester.pumpAndSettle();
      expect(copies, [text]);
      expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
      expect(find.text('Copied to clipboard').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Exit fullscreen'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant(
      {TargetPlatform.android, TargetPlatform.iOS},
    ),
  );

  testWidgets(
      'empty timed data falls back to selectable plain lyrics on narrow windows',
      (tester) async {
    await mount(tester, plain: true);
    expect(find.byType(SelectionArea), findsOneWidget);
    expect(find.byType(FullscreenSyncedLyrics), findsNothing);
    for (final size in [
      const Size(900, 600),
      const Size(600, 800),
      const Size(360, 640)
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$size');
    }
    await tester.pumpWidget(const SizedBox());
  });
}
