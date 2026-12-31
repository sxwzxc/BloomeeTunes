import 'dart:async';

import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/lyrics/lyrics_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/player_screen.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/audio_effects_setting.dart';
import 'package:Bloomee/screens/widgets/up_next_panel.dart';
import 'package:Bloomee/screens/widgets/player_flow.dart';
import 'package:Bloomee/screens/widgets/player_progress_bar.dart';
import 'package:Bloomee/screens/widgets/visualizer/music_visualizer.dart';
import 'package:Bloomee/screens/screen/player_views/fullscreen_lyrics_view.dart';
import 'package:Bloomee/screens/screen/player_views/synced_lyric_text.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:responsive_framework/responsive_framework.dart';

import 'support/player_test_fixture.dart';

class _Lyrics extends Cubit<LyricsState> implements LyricsCubit {
  _Lyrics(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SlowVolumeEngine extends TestPlayerEngine {
  final writes = <double>[];
  Completer<void>? gate;

  @override
  Future<void> setVolume(double value) async {
    writes.add(value);
    await gate?.future;
    await super.setVolume(value);
  }
}

void main() {
  testWidgets(
      'Windows stage keeps the transport fixed across lyrics and queue modes',
      (tester) async {
    final engine = _SlowVolumeEngine();
    final player = TestMusicPlayer()..engine = engine;
    final cubit = BloomeePlayerCubit(player);
    final mini = MiniPlayerCubit(playerCubit: cubit);
    final overlay = PlayerOverlayCubit()..showPlayer();
    final lyrics = _Lyrics(LyricsLoaded(
      Lyrics(
        artist: 'Artist',
        title: 'Title',
        id: 'doc',
        provider: LyricsProvider.local,
        lyricsPlain: 'Intro\nChorus\nVerse',
        lyricsSynced: '[00:02]Intro\n[00:25]Chorus\n[00:48]Verse',
      ),
      player.currentTrackInfo,
    ));
    final profiles = VisualizerCubit(null);
    const surface = VisualSurface.player;
    profiles.update(
        surface, const VisualizerProfile(VisualStyle.retro, blendCover: true));
    final accessibility = ValueNotifier((reduced: false, large: false));
    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      accessibility.dispose();
      await profiles.close();
      await lyrics.close();
      await mini.close();
      await cubit.close();
      await overlay.close();
      await player.closeStreams();
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 840);
    await tester.pumpWidget(MultiBlocProvider(
      providers: [
        BlocProvider.value(value: profiles),
        BlocProvider<LyricsCubit>.value(value: lyrics),
        BlocProvider<LibraryItemsCubit>(create: (_) => TestLibraryCubit()),
        BlocProvider<SettingsCubit>(create: (_) => TestSettingsCubit()),
        BlocProvider.value(value: cubit),
        BlocProvider.value(value: mini),
        BlocProvider.value(value: overlay),
      ],
      child: MaterialApp(
        theme: AppTheme().defaultThemeData,
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => ValueListenableBuilder(
          valueListenable: accessibility,
          child: child,
          builder: (context, preferences, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: preferences.reduced,
              highContrast: preferences.large,
              textScaler: TextScaler.linear(preferences.large ? 2 : 1),
            ),
            child: child!,
          ),
        ),
        home: const AudioPlayerView(),
      ),
    ));
    await tester.pumpAndSettle();
    final labels = await AppLocalizations.delegate.load(const Locale('en'));
    final cover = find.byType(PlayerCover);
    final graph = find.byType(MusicVisualizer);
    final inline = find.byType(FullscreenSyncedLyrics);
    final progress = find.byType(PlayerProgressBar);
    final previous = find.byTooltip(labels.trayPrevious);
    final queueButton = find.byTooltip(labels.playerPlaybackQueue);
    final queue = find.byType(UpNextPanel);
    final closedArt = tester.getRect(cover);
    final fixedProgress = tester.getRect(progress);
    final fixedPrevious = tester.getRect(previous);
    final lyricState = tester.state(inline);
    final lyricRows =
        find.descendant(of: inline, matching: find.byType(SyncedLyricLine));
    expect(tester.widgetList<SyncedLyricLine>(lyricRows), isNotEmpty);
    expect(
        tester
            .widgetList<SyncedLyricLine>(lyricRows)
            .every((row) => row.depthEffects && row.inactiveScale == .93),
        isTrue);
    expect(queue, findsNothing);
    expect(closedArt.right, lessThan(tester.getRect(inline).left));
    expect(tester.getRect(graph).top, greaterThan(closedArt.bottom));
    expect(tester.getRect(graph).height, inInclusiveRange(192, 256));

    final bothCoverTop = closedArt.top;
    profiles.update(surface,
        profiles.state[surface].copyWith(playerMode: PlayerVisualMode.cover));
    await tester.pumpAndSettle();
    expect(tester.getRect(cover).top, greaterThan(bothCoverTop));
    profiles.update(surface,
        profiles.state[surface].copyWith(playerMode: PlayerVisualMode.both));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip(labels.visualizerHideLyrics));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getRect(cover).left, greaterThan(closedArt.left));
    expect(tester.getRect(previous), fixedPrevious);
    await tester.pumpAndSettle();
    expect(inline, findsNothing);
    expect(tester.getCenter(cover).dx, closeTo(720, .1));
    expect(tester.getSize(cover).width, greaterThan(closedArt.width));
    await tester.tap(find.byTooltip(labels.visualizerShowLyrics));
    await tester.pumpAndSettle();
    expect(tester.state(inline), same(lyricState));

    await tester.tap(queueButton);
    await tester.pumpAndSettle();
    final queueState = tester.state(queue);
    final list =
        tester.widget<ReorderableListView>(find.byType(ReorderableListView));
    list.scrollController!.jumpTo(96);
    await tester.pumpAndSettle();
    expect(tester.getSize(cover).width, lessThan(closedArt.width));
    expect(tester.getRect(inline).right, lessThan(tester.getRect(queue).left));
    expect(tester.getRect(queue).bottom, lessThan(fixedProgress.top));
    expect(tester.getRect(progress), fixedProgress);
    expect(tester.getRect(previous), fixedPrevious);
    expect(overlay.collapseUpNextPanel(), isTrue);
    expect(overlay.state, isTrue);
    await tester.pumpAndSettle();
    await tester.tap(queueButton);
    await tester.pumpAndSettle();
    expect(tester.state(queue), same(queueState));
    expect(list.scrollController!.offset, 96);

    for (final size in [
      const Size(1100, 560),
      const Size(1000, 700),
      const Size(820, 560),
      const Size(819, 560),
      const Size(380, 560)
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'open queue at $size');
      expect(tester.state(queue), same(queueState));
      if (size.width < 1100) {
        final overlayArt = tester.getRect(cover);
        await tester.tapAt(Offset(12, tester.getTopLeft(queue).dy + 24));
        await tester.pumpAndSettle();
        expect(queue, findsNothing);
        expect(tester.getRect(cover), overlayArt);
        await tester.tap(queueButton);
        await tester.pumpAndSettle();
      }
    }

    accessibility.value = (reduced: true, large: true);
    await tester.pump();
    expect(
        tester
            .widget<ReorderableListView>(find.byType(ReorderableListView))
            .itemExtent,
        greaterThan(70));
    expect(tester.takeException(), isNull,
        reason: 'large text in the narrow queue');
    await tester.tap(queueButton);
    await tester.pump();
    expect(queue, findsNothing);
    expect(tester.getRect(cover).bottom, lessThan(tester.getRect(inline).top));
    expect(tester.state(inline), same(lyricState));
    final narrowTransport = tester.getRect(previous);
    await tester.tap(find.byTooltip(labels.visualizerHideLyrics));
    await tester.pump();
    expect(inline, findsNothing);
    expect(tester.getRect(previous), narrowTransport);
    await tester.tap(previous);
    expect(player.previousCommands, 1);
    await tester.tap(find.widgetWithIcon(IconButton, Icons.volume_up_rounded));
    await tester.pumpAndSettle();
    final slider = find.byType(Slider).hitTestable();
    expect(slider, findsOneWidget);
    await tester.tapAt(tester.getRect(slider).centerLeft + const Offset(40, 0));
    await tester.pumpAndSettle();
    expect(cubit.volume, lessThan(.7));
    final writesBeforeDrag = engine.writes.length;
    final gate = engine.gate = Completer<void>();
    final change = tester.widget<Slider>(slider).onChanged!;
    change(.3);
    change(.4);
    change(.8);
    await tester.pump();
    expect(engine.writes.skip(writesBeforeDrag), [.3]);
    expect(tester.widget<Slider>(slider).value, .8);
    gate.complete();
    await tester.pumpAndSettle();
    expect(engine.writes.skip(writesBeforeDrag), [.3, .8]);
    expect(cubit.volume, .8);
    await tester.tapAt(const Offset(12, 120));
    await tester.pumpAndSettle();

    profiles.update(surface,
        profiles.state[surface].copyWith(playerMode: PlayerVisualMode.cover));
    await tester.pumpAndSettle();
    expect(cover, findsOneWidget);
    expect(graph, findsNothing);
    profiles.update(
        surface,
        profiles.state[surface]
            .copyWith(playerMode: PlayerVisualMode.visualizer));
    await tester.pumpAndSettle();
    expect(cover, findsNothing);
    expect(tester.getSize(graph).aspectRatio, closeTo(1, .01));
    accessibility.value = (reduced: true, large: false);
    await tester.pump();
    await tester.tap(find.byTooltip(labels.lyricsEnterFullscreen));
    await tester.pumpAndSettle();
    expect(find.byType(FullscreenLyricsView), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));

  testWidgets(
      'prototype desktop layout uses real controls and collapsible queue',
      (tester) async {
    final player = TestMusicPlayer();
    final cubit = BloomeePlayerCubit(player);
    final mini = MiniPlayerCubit(playerCubit: cubit);
    final overlay = PlayerOverlayCubit();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1580, 880);
    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await mini.close();
      await cubit.close();
      await overlay.close();
      await player.closeStreams();
    });

    await tester.pumpWidget(MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => VisualizerCubit(null)),
        BlocProvider<LibraryItemsCubit>(create: (_) => TestLibraryCubit()),
        BlocProvider<SettingsCubit>(create: (_) => TestSettingsCubit()),
        BlocProvider.value(value: cubit),
        BlocProvider.value(value: mini),
        BlocProvider.value(value: overlay),
      ],
      child: MaterialApp(
        theme: AppTheme().defaultThemeData,
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => ResponsiveBreakpoints.builder(
          child: child!,
          breakpoints: const [
            Breakpoint(start: 0, end: 800, name: TABLET),
            Breakpoint(start: 801, end: double.infinity, name: DESKTOP),
          ],
        ),
        home: const AudioPlayerView(),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final art = tester.getRect(find.byType(PlayerArtwork));
    final controls = tester.getRect(find.byType(PlayerCtrlWidgets));
    expect(art.width, greaterThan(450));
    expect(controls.left, greaterThan(art.right));
    expect(controls.center.dy, closeTo(art.center.dy, 1));
    expect(find.text('Up Next'), findsOneWidget);
    expect(tester.getSize(find.byType(PlayerFlow)), const Size(1580, 880));
    final labels = await AppLocalizations.delegate.load(const Locale('en'));
    await tester.tap(find.byTooltip(labels.audioSettingsTitle));
    await tester.pumpAndSettle();
    expect(find.byType(AudioEffectsSettings), findsOneWidget);
    final settingsScaffold = find.descendant(
        of: find.byType(AudioEffectsSettings), matching: find.byType(Scaffold));
    expect(tester.widget<Scaffold>(settingsScaffold).backgroundColor,
        AppTheme().defaultThemeData.colorScheme.surface);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(AudioPlayerView), findsOneWidget);
    for (final name in [labels.visualizerTitle, labels.visualizerOpenStage]) {
      expect(tester.getSize(find.byTooltip(name)).shortestSide,
          greaterThanOrEqualTo(48));
    }

    final originalMedia = player.mediaItem.value!;
    final nextArt = Uri.parse('asset:next-artwork');
    player.mediaItem
        .add(MediaItem(id: 'next', title: 'Next track', artUri: nextArt));
    await tester.pumpAndSettle();
    expect(tester.widget<PlayerFlow>(find.byType(PlayerFlow)).imageUrl,
        nextArt.toString());
    player.mediaItem.add(originalMedia);
    await tester.pumpAndSettle();

    final panelState = tester.state(find.byType(UpNextPanel));
    final queueList = find.byType(ReorderableListView);
    final queueController =
        tester.widget<ReorderableListView>(queueList).scrollController!;
    final playing = player.queue.value.last;
    final playingRow = find.byKey(ValueKey('${playing.id}#0'));
    void expectCurrentAtTop() {
      expect(playingRow.hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(playingRow).dy,
          closeTo(tester.getTopLeft(queueList).dy, .5));
    }

    queueController.jumpTo(150);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(PlayerArtwork)).width,
        greaterThan(art.width));
    player.mediaItem.add(playing);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(labels.playerPlaybackQueue));
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(UpNextPanel)), same(panelState));
    expectCurrentAtTop();
    queueController.jumpTo(0);
    await tester.pumpAndSettle();

    await tester.drag(find.text('Up Next'), const Offset(0, 96));
    await tester.pumpAndSettle();
    expect(find.text('Up Next'), findsNothing);
    expect(find.byType(AudioPlayerView), findsOneWidget);
    await tester.tap(find.byTooltip(labels.playerPlaybackQueue));
    await tester.pumpAndSettle();
    expect(queueController.offset, 0,
        reason: 'reopening the same queue preserves the manual browse anchor');

    // Exercise the shared background fallback on desktop and mobile.
    player.mediaItem
        .add(MediaItem(id: 'current', title: player.currentTrackInfo.title));
    await tester.pumpAndSettle();

    for (final width in [1280.0, 1100.0, 1024.0, 900.0, 801.0, 600.0]) {
      tester.view.physicalSize = Size(width, 880);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'window width $width');
      expect(find.byType(PlayerFlow), findsOneWidget);
      expect(tester.getSize(find.byType(PlayerFlow)), Size(width, 880));
    }
    for (final size in [const Size(801, 480), const Size(1580, 400)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'short window $size');
    }
    await tester.pumpWidget(const SizedBox());
  });
}
