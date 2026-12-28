import 'dart:async';
import 'dart:io';

import 'package:Bloomee/blocs/add_to_playlist/cubit/add_to_playlist_cubit.dart';
import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/lyrics/lyrics_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/screens/widgets/obsidian_glass.dart';
import 'package:Bloomee/screens/widgets/player_flow.dart';
import 'package:Bloomee/screens/widgets/visualizer/music_visualizer.dart';
import 'package:Bloomee/screens/screen/player_views/visualizer_stage.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/blocs/timer/timer_bloc.dart';
import 'package:Bloomee/core/constants/route_paths.dart';
import 'package:Bloomee/core/constants/sentinel_values.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/screens/screen/common_views/add_to_playlist_screen.dart';
import 'package:Bloomee/screens/screen/common_views/song_info_screen.dart';
import 'package:Bloomee/screens/screen/home_views/setting_view.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/audio_effects_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/player_setting.dart';
import 'package:Bloomee/screens/screen/home_views/timer_view.dart';
import 'package:Bloomee/screens/screen/player_screen.dart';
import 'package:Bloomee/screens/screen/player_views/fullscreen_lyrics_view.dart';
import 'package:Bloomee/screens/screen/player_views/haptic_monitor_view.dart';
import 'package:Bloomee/screens/screen/player_views/music_haptics_view.dart';
import 'package:Bloomee/screens/screen/player_views/stem_queue_view.dart';
import 'package:Bloomee/screens/widgets/desktop_player_layout.dart';
import 'package:Bloomee/screens/widgets/liquid_glass.dart';
import 'package:Bloomee/screens/widgets/liquid_tab_bar.dart';
import 'package:Bloomee/screens/widgets/more_bottom_sheet.dart';
import 'package:Bloomee/screens/widgets/gradient_progress_bar.dart';
import 'package:Bloomee/screens/widgets/mini_player_widget.dart';
import 'package:Bloomee/screens/widgets/media_metadata_links.dart';
import 'package:Bloomee/screens/widgets/player_overlay_wrapper.dart';
import 'package:Bloomee/screens/widgets/scrub_preview.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/screens/widgets/up_next_panel.dart';
import 'package:Bloomee/screens/widgets/volume_slider.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/services/player/system_media_volume.dart';
import 'package:Bloomee/services/stems/local_stem_source.dart';
import 'package:Bloomee/services/stems/stem_exporter.dart';
import 'package:Bloomee/services/stems/stem_inference.dart';
import 'package:Bloomee/services/stems/stem_model.dart';
import 'package:Bloomee/services/stems/stem_models.dart';
import 'package:Bloomee/services/stems/stem_service.dart';
import 'package:Bloomee/services/stems/stem_store.dart';
import 'package:Bloomee/utils/ticker.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:numberpicker/numberpicker.dart';
import 'package:responsive_framework/responsive_framework.dart';

import 'support/clipboard_test_fixture.dart';
import 'support/player_test_fixture.dart';
import 'support/stem_cache_fixture.dart';

class _Lyrics extends Cubit<LyricsState> implements LyricsCubit {
  _Lyrics(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Library extends Cubit<LibraryItemsState> implements LibraryItemsCubit {
  _Library()
      : super(const LibraryItemsLoaded(playlists: [
          PlaylistItemProperties(
              playlistName: 'Road Trip', storageKey: 'Road Trip'),
        ]));

  (Track, String)? added;

  @override
  Future<bool> isTrackLiked(Track track) async => false;

  @override
  Future<Set<String>> getPlaylistsContainingTrack(String mediaId) async => {};

  @override
  Future<void> addToPlaylist(Track track, String playlistName,
      {bool showSnackbar = true}) async {
    added = (track, playlistName);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _IosStemSource implements StemSourceAccess {
  @override
  bool supports(Track track) =>
      LocalStemSource.eligibleMediaId(track.id, ios: true);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnusedStemRunner implements StemRunner {
  @override
  Future<void> releaseIdleSession() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _InlineTestModel implements StemModel {
  @override
  Future<File> prepare(Directory work, String jobId, StemCancellation token) async =>
      File.fromUri(work.uri.resolve('fixture.onnx'));
}

class _InlineTestRunner extends _UnusedStemRunner {
  final _release = Completer<void>();
  int runs = 0;

  @override
  void begin(String jobId) {}

  @override
  bool wasCancelled(String jobId) => false;

  @override
  Future<String> fingerprint(String jobId, File input,
          StemCancellation cancellation, StemProgress progress) =>
      stemFileSha256(input.path);

  @override
  Future<StemOutput> run({
    required String jobId,
    required StemInferenceMode mode,
    required File model,
    required File input,
    required Directory work,
    required StemCancellation cancellation,
    required StemProgress progress,
  }) async {
    runs++;
    // The service maps the native processing stage to 5%..90% of the job.
    progress(StemPhase.separating, 3, 17);
    await _release.future;
    cancellation.check();
    final vocals = await File.fromUri(work.uri.resolve('vocals.flac'))
        .writeAsBytes(TestStemCache.vocalBytes);
    final instrumental = await File.fromUri(work.uri.resolve('instrumental.flac'))
        .writeAsBytes(TestStemCache.instrumentalBytes);
    return StemOutput(1, await stemFileSha256(vocals.path),
        await stemFileSha256(instrumental.path));
  }

  void complete() {
    if (!_release.isCompleted) _release.complete();
  }

  @override
  Future<void> cancel(String jobId) async => complete();

  @override
  Future<void> finish(String jobId) async {}
}

Future<void> _pumpWhileFilesSettle(
    WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 100; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (ready()) return;
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  }
  fail('The file-backed player action did not finish');
}

class _DelayedSeekPlayer extends TestMusicPlayer {
  final seeks = <Completer<void>>[];

  @override
  Future<void> seek(Duration position) {
    lastSeek = position;
    final completion = Completer<void>();
    seeks.add(completion);
    return completion.future;
  }
}

void main() {
  Future<TestMusicPlayer> mount(
    WidgetTester tester,
    Size size, {
    Locale locale = const Locale('en'),
    double textScale = 1,
    bool reduceMotion = false,
    TargetPlatform platform = TargetPlatform.android,
    bool supportsAppVolume = true,
    bool initiallyExpanded = true,
    bool showMini = false,
    bool showTabs = false,
    Track? initialTrack,
    ThemeMode themeMode = ThemeMode.dark,
    StemService? stemService,
    TestMusicPlayer? musicPlayer,
  }) async {
    final player = musicPlayer ?? TestMusicPlayer(stemService: stemService);
    if (initialTrack != null) player.setCurrentTrack(initialTrack);
    (player.engine as TestPlayerEngine).supportsAppVolume = supportsAppVolume;
    final cubit = BloomeePlayerCubit(player);
    final timer = TimerBloc(ticker: const Ticker(), bloomeePlayer: cubit);
    final mini = MiniPlayerCubit(playerCubit: cubit);
    final overlay = PlayerOverlayCubit();
    if (initiallyExpanded) overlay.showPlayer();
    final lyrics = _Lyrics(LyricsNoPlugin(player.currentTrackInfo));
    final addToPlaylist = AddToPlaylistCubit();
    final library = _Library();
    final settings = TestSettingsCubit();
    final router = GoRouter(routes: [
      GoRoute(
        path: '/',
        builder: (_, __) => PlayerOverlayWrapper(
          child: Scaffold(
            body: const Center(child: Text('Previous page')),
            bottomNavigationBar: showTabs
                ? Builder(builder: (context) {
                    final lift = PlayerLift.of(context)!;
                    return Column(mainAxisSize: MainAxisSize.min, children: [
                      if (showMini) const MiniPlayerWidget(),
                      LiquidTabBar(
                        destinations: const [
                          (title: 'Library', icon: Icons.book_outlined,
                              selectedIcon: Icons.book),
                        ],
                        selectedIndex: 0,
                        enabled: !lift.openingPreview,
                        blur: lift.sourceVisible,
                        onSelected: (_) {},
                      ),
                    ]);
                  })
                : showMini ? const MiniPlayerWidget() : null,
          ),
        ),
      ),
      GoRoute(
        path: '/AddToPlaylist',
        name: RoutePaths.addToPlaylistScreen,
        builder: (_, __) => const AddToPlaylistScreen(),
      ),
    ]);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await lyrics.close();
      await overlay.close();
      await mini.close();
      await timer.close();
      await cubit.close();
      await player.closeStreams();
      await addToPlaylist.close();
      await library.close();
      await settings.close();
      router.dispose();
    });

    await tester.pumpWidget(MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => VisualizerCubit(null)),
        BlocProvider.value(value: cubit),
        BlocProvider.value(value: mini),
        BlocProvider.value(value: overlay),
        BlocProvider.value(value: timer),
        BlocProvider<LyricsCubit>.value(value: lyrics),
        BlocProvider.value(value: addToPlaylist),
        BlocProvider<LibraryItemsCubit>.value(value: library),
        BlocProvider<SettingsCubit>.value(value: settings),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        theme: AppTheme().lightThemeData.copyWith(platform: platform),
        darkTheme: AppTheme().defaultThemeData.copyWith(platform: platform),
        themeMode: themeMode,
        themeAnimationDuration: Duration.zero,
        locale: locale,
        scaffoldMessengerKey: SnackbarService.messengerKey,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => ResponsiveBreakpoints.builder(
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
              disableAnimations: reduceMotion,
            ),
            child: child!,
          ),
          breakpoints: const [
            Breakpoint(start: 0, end: 800, name: TABLET),
            Breakpoint(start: 801, end: double.infinity, name: DESKTOP),
          ],
        ),
      ),
    ));
    if (showMini && !reduceMotion) {
      for (var frame = 0; frame < 28; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    } else {
      await tester.pumpAndSettle();
    }
    return player;
  }

  final artwork = find.descendant(
    of: find.byType(PlayerArtwork),
    matching: find.byType(AspectRatio),
  );
  final volumeSlider = find.descendant(
    of: find.byType(PlayerVolumeEdge),
    matching: find.byType(Slider),
  );
  final lyricsPage = find.byType(FullscreenLyricsView);
  final playerScreen = find.byType(AudioPlayerView);
  final meter = find.byKey(const Key('system-volume-meter'));
  final meterTrack = find.descendant(
    of: meter,
    matching: find.byType(RotatedBox),
  );

  testWidgets('the player layer follows and only commits a completed settle',
      (tester) async {
    await mount(tester, const Size(375, 800));
    final overlay = tester.element(playerScreen).read<PlayerOverlayCubit>();
    var changes = 0;
    final listener = overlay.stream.listen((_) => changes++);
    addTearDown(listener.cancel);
    final initial = tester.getCenter(artwork);

    final first = await tester.startGesture(initial);
    await first.moveBy(const Offset(0, 64));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.getTopLeft(playerScreen).dy, 64);
    expect(overlay.state, isTrue);
    await first.up();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(playerScreen).dy, 0);
    expect(changes, 0);

    final second = await tester.startGesture(initial);
    await second.moveBy(const Offset(0, 180));
    await second.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(changes, 0);
    final displaced = tester.getTopLeft(playerScreen).dy;
    final takeover = await tester.startGesture(initial);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.getTopLeft(playerScreen).dy, displaced);
    await takeover.moveBy(Offset(0, -displaced));
    await takeover.up();
    await tester.pumpAndSettle();
    expect(changes, 0);

    final third = await tester.startGesture(initial);
    await third.moveBy(const Offset(0, 100));
    await third.up();
    await tester.pumpAndSettle();
    expect(changes, 1);
    expect(overlay.state, isFalse);
    expect(find.text('Previous page').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'mini gestures lift the player or preview a single transport command',
      (tester) async {
    final player = await mount(tester, const Size(375, 800),
        initiallyExpanded: false, showMini: true, reduceMotion: true);
    final title = find.text(player.currentTrackInfo.title);
    final origin = tester.getCenter(title);
    final overlay = tester.element(title).read<PlayerOverlayCubit>();
    final vertical = await tester.startGesture(origin);
    await vertical.moveBy(const Offset(0, -120));
    await tester.pump();
    expect(tester.getTopLeft(playerScreen).dy, 680);
    expect(overlay.state, isFalse);
    await vertical.cancel();
    await tester.pumpAndSettle();
    expect(playerScreen, findsNothing);

    final horizontal = await tester.startGesture(tester.getCenter(title));
    final miniSurface = find.byKey(const ValueKey('mini-player-glass'));
    final playKey = find.descendant(
        of: miniSurface, matching: find.byTooltip('Pause'));
    final cardOrigin = tester.getTopLeft(miniSurface);
    final keyOrigin = tester.getCenter(playKey);
    await horizontal.moveBy(const Offset(-92, 0));
    await tester.pump();
    expect(tester.getTopLeft(miniSurface), cardOrigin - const Offset(92, 0));
    expect(tester.getCenter(playKey), keyOrigin - const Offset(92, 0));
    expect(player.nextCommands, 0);
    expect(find.text('Queue track 1'), findsOneWidget);
    await horizontal.up();
    await tester.pumpAndSettle();
    expect(player.nextCommands, 1);
    expect(overlay.state, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('footer stays frosted during a cancelled player lift',
      (tester) async {
    final player = await mount(tester, const Size(375, 800),
        initiallyExpanded: false, showMini: true, showTabs: true,
        reduceMotion: true);
    final tabs = find.byType(LiquidTabBar);
    final frost = find.descendant(of: tabs, matching: find.byType(BackdropFilter));
    expect(frost, findsOneWidget);
    final title = find.text(player.currentTrackInfo.title);
    final drag = await tester.startGesture(tester.getCenter(title));
    await drag.moveBy(const Offset(0, -58));
    await tester.pump();
    expect(tester.widget<LiquidTabBar>(tabs).enabled, isFalse);
    expect(frost, findsOneWidget);
    await drag.cancel();
    await tester.pumpAndSettle();
    expect(tester.widget<LiquidTabBar>(tabs).enabled, isTrue);
    expect(frost, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('mini play key ignores brief resolving pulses', (tester) async {
    final player = await mount(tester, const Size(375, 800),
        initiallyExpanded: false, showMini: true, reduceMotion: true);
    final card = find.byKey(const ValueKey('mini-player-glass'));
    Finder inCard(IconData icon) =>
        find.descendant(of: card, matching: find.byIcon(icon));
    final pause = inCard(FontAwesome.pause_solid);
    final pending = inCard(Icons.hourglass_top_rounded);
    expect(pause, findsOneWidget);
    player.isResolving.add(true);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(pause, findsOneWidget);
    expect(pending, findsNothing);
    player.isResolving.add(false);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(pause, findsOneWidget);
    player.isResolving.add(true);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    expect(pending, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a vertical drag inside the cover does not read system volume',
      (tester) async {
    var calls = 0;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemMediaVolume.channel, (call) async {
      calls++;
      return 0.5;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemMediaVolume.channel, null));
    await mount(tester, const Size(375, 812), supportsAppVolume: false);
    final rect = tester.getRect(artwork);
    await tester.dragFrom(
        Offset(rect.right - 12, rect.center.dy), const Offset(0, -112));
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(find.text('Up Next').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('one lifted cover retraces its actual endpoint geometry',
      (tester) async {
    final artworkUrl =
        File('assets/icons/astertune.png').absolute.uri.toString();
    const title = 'A measured sleeve';
    await mount(tester, const Size(375, 820),
        initiallyExpanded: false,
        showMini: true,
        initialTrack: Track(
            id: 'morph-test',
            title: title,
            artists: const [],
            thumbnail: Artwork(url: artworkUrl, layout: ImageLayout.square),
            isExplicit: false));
    final label = find.text(title);
    final visualizer = tester.element(label).read<VisualizerCubit>();
    visualizer.update(
        VisualSurface.player,
        visualizer.state[VisualSurface.player]
            .copyWith(playerMode: PlayerVisualMode.cover));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    final origin = tester.getCenter(label);
    final flyer = find.byKey(const ValueKey('player-lift-shared-artwork'));
    final drag = await tester.startGesture(origin);
    await drag.moveBy(const Offset(0, -70));
    await tester.pump();
    expect(flyer, findsOneWidget);
    final atSeventy = tester.getRect(flyer);
    await drag.moveBy(const Offset(0, -85));
    await tester.pump();
    expect(tester.getSize(flyer).width, greaterThan(atSeventy.width));
    await drag.moveBy(const Offset(0, 85));
    await tester.pump();
    expect(tester.getRect(flyer), atSeventy);
    await drag.cancel();
    for (var frame = 0; frame < 25; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(flyer, findsNothing);
    expect(label.hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('queue removal waits for half a row and honors a reversal',
      (tester) async {
    final player =
        await mount(tester, const Size(375, 800), reduceMotion: true);
    await tester.tap(find.byTooltip('Playback queue'));
    await tester.pumpAndSettle();
    final song = find.text('Queue track 1');
    final origin = tester.getTopLeft(song) + const Offset(16, 10);
    final count = player.queue.value.length;

    final short = await tester.startGesture(origin);
    await short.moveBy(const Offset(135, 0));
    await short.up();
    await tester.pumpAndSettle();
    expect(player.queue.value, hasLength(count));

    final reversed = await tester.startGesture(origin);
    await reversed.moveBy(const Offset(230, 0));
    await tester.pump();
    expect(player.queue.value, hasLength(count));
    await reversed.moveBy(const Offset(-75, 0));
    await reversed.up();
    await tester.pumpAndSettle();
    expect(player.queue.value, hasLength(count));

    final completed = await tester.startGesture(origin);
    await completed.moveBy(const Offset(230, 0));
    await completed.up();
    await tester.pumpAndSettle();
    expect(player.queue.value, hasLength(count - 1));
    expect(player.queue.value.any((item) => item.id == 'song_0'), isFalse);
    expect(player.mediaItem.valueOrNull?.id, 'current');
    await tester.pumpWidget(const SizedBox());
  });

  for (final (platform, size, trackHeight) in [
    (TargetPlatform.iOS, const Size(375, 667), inInclusiveRange(88, 144)),
    (TargetPlatform.iOS, const Size(390, 844), equals(144)),
    (TargetPlatform.android, const Size(900, 450), equals(144)),
  ]) {
    testWidgets(
        '$platform drags the blank right gutter to change system volume at $size',
        (tester) async {
      var systemVolume = 0.35;
      var reads = 0;
      final writes = <double>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemMediaVolume.channel,
          (call) async {
        if (call.method == 'get') {
          reads++;
          return systemVolume;
        }
        expect(call.method, 'set');
        final level = call.arguments as double;
        writes.add(level);
        systemVolume = platform == TargetPlatform.android
            ? (level * 15).round() / 15
            : level;
        return systemVolume;
      });
      addTearDown(() =>
          messenger.setMockMethodCallHandler(SystemMediaVolume.channel, null));
      final player = await mount(tester, size,
          platform: platform,
          supportsAppVolume: false,
          themeMode: platform == TargetPlatform.android
              ? ThemeMode.light
              : ThemeMode.dark,
          textScale: 1.4,
          reduceMotion: true);
      final appVolume = player.engine.volume;
      Offset artworkPoint(double x) {
        final rect = tester.getRect(artwork);
        return Offset(rect.left + x * rect.width, rect.center.dy);
      }

      // On the phone, start immediately outside the actual cover (not in
      // the old, fixed 20px strip). Wide layouts keep their controls clear.
      final gutter = size.width <= 800
          ? artworkPoint(1) + const Offset(2, 0)
          : Offset(size.width - 6, size.height / 2);

      expect(find.byType(PlayerVolumeEdge), findsNothing);
      expect(meter, findsNothing);
      await tester.dragFrom(gutter, const Offset(0, -44));
      await tester.pumpAndSettle();
      expect(reads, 1);
      expect(writes.last, greaterThan(0.35));
      expect(find.descendant(of: meter, matching: find.byType(Text)),
          findsOneWidget);
      final track = tester.getSize(meterTrack);
      expect(track.width, 8);
      expect(track.height, trackHeight);
      final progress = find.descendant(
          of: meter, matching: find.byType(LinearProgressIndicator));
      expect(
          tester.widget<LinearProgressIndicator>(progress).value, systemVolume);

      // A physical volume key can change the level between two drags.
      systemVolume = 0.8;
      await tester.dragFrom(gutter, const Offset(0, 44));
      await tester.pumpAndSettle();
      expect(reads, 2);
      expect(writes.last, inExclusiveRange(0.45, 0.8));
      expect(player.engine.volume, appVolume);
      expect(playerScreen, findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(meter, findsNothing);

      final writeCount = writes.length;
      await tester.tapAt(artworkPoint(0.65));
      await tester.pumpAndSettle();
      expect(lyricsPage, findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      final horizontal = await tester.startGesture(artworkPoint(0.7));
      await horizontal.moveBy(const Offset(-90, 30));
      await horizontal.up();
      await tester.pumpAndSettle();
      expect(lyricsPage, findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(reads, 2);
      expect(writes, hasLength(writeCount));

      await tester.dragFrom(artworkPoint(0.35), const Offset(0, 110));
      await tester.pumpAndSettle();
      expect(writes, hasLength(writeCount));
      if (size.width > 800) {
        // Wide mobile layouts still close from the unobstructed cover.
        expect(playerScreen, findsNothing);
      }
      expect(playerScreen, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('the system volume meter shortens its track in short landscape',
      (tester) async {
    const viewport = Size(640, 300);
    const inset = 28.0;
    tester.view.padding = const FakeViewPadding(right: inset);
    tester.view.viewPadding = const FakeViewPadding(right: inset);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemMediaVolume.channel, (call) async {
      return call.method == 'get' ? 0.5 : call.arguments;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemMediaVolume.channel, null));
    await mount(tester, viewport,
        supportsAppVolume: false,
        textScale: 2,
        themeMode: ThemeMode.light,
        reduceMotion: true);

    await tester.dragFrom(
        Offset(viewport.width - inset - 6, 150), const Offset(0, -40));
    await tester.pumpAndSettle();

    final track = tester.getSize(meterTrack);
    final bounds = tester.getRect(meter);
    expect(track.width, 8);
    expect(track.height, inExclusiveRange(48, 144));
    expect(bounds.width, 64, reason: 'the panel was not scaled down');
    expect(bounds.right, lessThanOrEqualTo(viewport.width - inset));
    expect(meter.hitTestable(), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('only the newest system volume is written after a slow response',
      (tester) async {
    final firstWrite = Completer<void>();
    final writes = <double>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemMediaVolume.channel, (call) async {
      if (call.method == 'get') return 0.4;
      expect(call.method, 'set');
      writes.add(call.arguments as double);
      if (writes.length == 1) await firstWrite.future;
      return call.arguments;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemMediaVolume.channel, null));

    final player =
        await mount(tester, const Size(375, 800), supportsAppVolume: false);
    final rect = tester.getRect(artwork);
    final gesture =
        await tester.startGesture(Offset(rect.right + 2, rect.center.dy));
    await gesture.moveBy(const Offset(0, -35));
    await tester.pump();
    expect(writes, hasLength(1));
    await gesture.moveBy(const Offset(0, -12));
    await gesture.moveBy(const Offset(0, -18));
    await gesture.up();
    await tester.pump();
    expect(writes, hasLength(1));
    firstWrite.complete();
    await tester.pumpAndSettle();
    expect(writes, hasLength(2));
    expect(
        writes.last, closeTo(0.4 + 65 / rect.height.clamp(180.0, 360.0), 1e-5));
    expect(player.engine.volume, 0.7);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an unavailable system output never falls back to player gain',
      (tester) async {
    var writes = 0;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemMediaVolume.channel, (call) async {
      if (call.method == 'get') return 0.4;
      expect(call.method, 'set');
      writes++;
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemMediaVolume.channel, null));
    final player =
        await mount(tester, const Size(375, 800), supportsAppVolume: false);
    final rect = tester.getRect(artwork);
    await tester.dragFrom(
        Offset(rect.right + 2, rect.center.dy), const Offset(0, -45));
    await tester.pumpAndSettle();
    expect(writes, 1);
    expect(player.engine.volume, 0.7);
    expect(meter, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('player toolbar keeps controls without a playback-source title',
      (tester) async {
    final player = await mount(tester, const Size(375, 812),
        locale: const Locale('zh'), reduceMotion: true);
    player.queueTitle.add('歌曲');
    await tester.pumpAndSettle();
    final toolbar =
        find.descendant(of: playerScreen, matching: find.byType(AppBar));
    final appBar = tester.widget<AppBar>(toolbar);
    expect(appBar.title, isNull);
    expect(appBar.leading, isA<IconButton>());
    expect(appBar.actions, isNotEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in [
    const Size(375, 812),
    const Size(700, 340),
    const Size(1440, 860)
  ]) {
    testWidgets('flow modes preserve cover and transport interactions at $size',
        (tester) async {
      await mount(tester, size,
          reduceMotion: true, textScale: size.width == 700 ? 2 : 1);
      final context = tester.element(playerScreen);
      final settings = context.read<SettingsCubit>();
      final visualizer = context.read<VisualizerCubit>();
      final theme = settings.state.playerTheme;
      await settings
          .setPlayerTheme(theme.copyWith(flowMode: PlayerFlowMode.bloom));
      for (final mode in PlayerVisualMode.values) {
        visualizer.update(VisualSurface.player,
            visualizer.state[VisualSurface.player].copyWith(playerMode: mode));
        await tester.pumpAndSettle();
        expect(find.byType(PlayerBloom), findsOneWidget);
        if (mode != PlayerVisualMode.visualizer) {
          final cover = find.byType(PlayerCover);
          expect(
              tester.getRect(find.byType(PlayerBloom)), tester.getRect(cover));
          final frame =
              find.ancestor(of: cover, matching: find.byType(PlayerCoverFrame));
          final clip = tester.widget<ClipRRect>(
              find.descendant(of: frame, matching: find.byType(ClipRRect)));
          expect(clip.borderRadius, BorderRadius.circular(18));
          expect(find.ancestor(of: cover, matching: find.byType(ShaderMask)),
              findsNothing);
        }
        expect(tester.takeException(), isNull);
      }
      for (final flow in [PlayerFlowMode.classic, PlayerFlowMode.aurora]) {
        await settings.setPlayerTheme(theme.copyWith(flowMode: flow));
        for (final mode in PlayerVisualMode.values) {
          visualizer.update(
              VisualSurface.player,
              visualizer.state[VisualSurface.player]
                  .copyWith(playerMode: mode));
          await tester.pumpAndSettle();
          final shadows = find.descendant(
            of: find.byType(PlayerCoverShadow),
            matching: find.byWidgetPredicate((widget) {
              if (widget is! DecoratedBox) return false;
              final decoration = widget.decoration;
              return decoration is BoxDecoration &&
                  (decoration.boxShadow?.any((s) => s.offset.dy > 0) ?? false);
            }),
          );
          expect(
              shadows,
              mode == PlayerVisualMode.visualizer
                  ? findsNothing
                  : findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      }
      await settings
          .setPlayerTheme(theme.copyWith(flowMode: PlayerFlowMode.obsidian));
      await tester.pumpAndSettle();
      expect(find.byType(PlayerBloom), findsNothing);
      final glass = find.byType(ObsidianGlass);
      final rail = find.byType(GradientProgressBar);
      expect(find.ancestor(of: rail, matching: glass), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(artwork);
      await tester.pumpAndSettle();
      expect(lyricsPage, findsOneWidget);
      expect(find.ancestor(of: rail, matching: glass), findsOneWidget);
      expect(tester.widget<PlayerFlow>(find.byType(PlayerFlow)).theme.flowMode,
          PlayerFlowMode.obsidian);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
      'glass shares the spectrum with the visualizer and disconnects when covered',
      (tester) async {
    final player = await mount(tester, const Size(390, 844));
    final context = tester.element(playerScreen);
    final settings = context.read<SettingsCubit>();
    final visualizer = context.read<VisualizerCubit>();
    final engine = player.engine as TestPlayerEngine;
    await settings.setPlayerTheme(
        PlayerTheme.defaults.copyWith(flowMode: PlayerFlowMode.obsidian));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byType(MusicVisualizer), findsOneWidget);
    expect(engine.signals.hasListener, isTrue);
    visualizer.update(VisualSurface.player,
        visualizer.state[VisualSurface.player].copyWith(enabled: false));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byType(MusicVisualizer), findsNothing);
    expect(engine.signals.hasListener, isTrue);
    final navigator = Navigator.of(context);
    unawaited(navigator
        .push(MaterialPageRoute<void>(builder: (_) => const Scaffold())));
    await tester.pumpAndSettle();
    expect(engine.signals.hasListener, isFalse);
    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(engine.signals.hasListener, isTrue);
    await settings
        .setPlayerTheme(settings.state.playerTheme.copyWith(animated: false));
    await tester.pumpAndSettle();
    expect(engine.signals.hasListener, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the player and lyrics share custom colors and follow brightness',
      (tester) async {
    await mount(tester, const Size(390, 844), themeMode: ThemeMode.system);
    final settings = tester.element(playerScreen).read<SettingsCubit>();
    final theme = PlayerTheme.defaults.copyWith(
        animated: false,
        tone: PlayerTone.system,
        source: PlayerBackgroundSource.custom,
        colors: [0xffbc0a, 0x1188cc, 0x375522]);
    await settings.setPlayerTheme(theme);
    final platform = tester.binding.platformDispatcher;
    addTearDown(platform.clearPlatformBrightnessTestValue);
    platform.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    final flow = find.byType(PlayerFlow);
    expect(tester.widget<PlayerFlow>(flow).theme, theme);
    expect(PlayerColors.of(tester.element(flow)).light, isTrue);
    await tester.tap(artwork);
    await tester.pumpAndSettle();
    expect(lyricsPage, findsOneWidget);
    expect(tester.widget<PlayerFlow>(flow).theme, theme);
    expect(PlayerColors.of(tester.element(flow)).light, isTrue);
    platform.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(PlayerColors.of(tester.element(flow)).light, isFalse);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(PlayerColors.of(tester.element(flow)).light, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('portrait visualizer bleeds past the cover and side safe areas',
      (tester) async {
    const size = Size(375, 812);
    const insets = FakeViewPadding(left: 24, right: 12);
    tester.view.padding = insets;
    tester.view.viewPadding = insets;
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    await mount(tester, size,
        locale: const Locale('zh'),
        textScale: 2,
        reduceMotion: true,
        themeMode: ThemeMode.light);
    final controls = find.byType(PlayerCtrlWidgets);
    final visualizer = find.byType(MusicVisualizer);
    final prefs = tester.element(playerScreen).read<VisualizerCubit>();
    prefs.update(
        VisualSurface.player, const VisualizerProfile(VisualStyle.scope));
    await tester.pumpAndSettle();

    final plot = tester.getRect(visualizer);
    final cover = tester.getRect(artwork);
    final transport = tester.getRect(controls);
    expect(plot.left, 0);
    expect(plot.right, size.width);
    expect(plot.bottom, lessThan(transport.top));
    expect(transport.left, greaterThanOrEqualTo(insets.left));
    expect(transport.right, lessThanOrEqualTo(size.width - insets.right));
    expect(tester.getSize(artwork).aspectRatio, 1);
    await tester.tapAt(Offset(8, plot.center.dy));
    await tester.pumpAndSettle();
    expect(lyricsPage, findsNothing);

    prefs.update(VisualSurface.player,
        prefs.state[VisualSurface.player].copyWith(enabled: false));
    await tester.pumpAndSettle();
    expect(visualizer, findsNothing);
    expect(tester.getRect(artwork), cover);
    expect(tester.getRect(controls), transport);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (size, textScale) in [
    (const Size(390, 844), 1.0),
    (const Size(375, 667), 2.0),
  ]) {
    testWidgets('portrait keeps the cover close to the toolbar at $size',
        (tester) async {
      const insets = FakeViewPadding(top: 47, bottom: 34);
      tester.view.padding = insets;
      tester.view.viewPadding = insets;
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      await mount(tester, size, textScale: textScale, reduceMotion: true);
      final prefs = tester.element(playerScreen).read<VisualizerCubit>();
      prefs.update(VisualSurface.player,
          const VisualizerProfile(VisualStyle.retro, enabled: false));
      await tester.pumpAndSettle();

      final cover = tester.getRect(artwork);
      final toolbar = tester.getRect(find.byType(AppBar));
      final controls = tester.getRect(find.byType(PlayerCtrlWidgets));
      final toolbarGap = cover.top - toolbar.bottom;
      expect(toolbarGap, inInclusiveRange(8, 52));
      expect(cover.width, cover.height);
      expect(cover.width, greaterThan(140));
      if (textScale == 1) {
        expect(controls.top - cover.bottom, inInclusiveRange(12, 76));
        expect(cover.left, controls.left);
      }
      expect(controls.bottom, size.height - insets.bottom - 16);
      final queue = find.byTooltip('Playback queue');
      expect(queue.hitTestable(), findsOneWidget);
      expect(tester.getSize(queue), const Size.square(48));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
      'combined cover leaves gesture targets, transport and volume edges in place',
      (tester) async {
    final player = await mount(tester, const Size(375, 812));
    final prefs = tester.element(playerScreen).read<VisualizerCubit>();
    final hit = tester.getRect(artwork);
    final transport = tester.getRect(find.byType(PlayerCtrlWidgets));
    const surface = VisualSurface.player;
    prefs.update(
        surface,
        prefs.state[surface].copyWith(
            playerMode: PlayerVisualMode.both, style: VisualStyle.blackHole));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerCover), findsOneWidget);
    expect(find.byType(MusicVisualizer), findsOneWidget);
    expect(tester.getRect(artwork), hit);
    expect(tester.getRect(find.byType(PlayerCtrlWidgets)), transport);
    expect((player.engine as TestPlayerEngine).signals.hasListener, isTrue);
    await tester.dragFrom(
        Offset(hit.right + 2, hit.center.dy), const Offset(0, -40));
    await tester.pumpAndSettle();
    expect(player.engine.volume, closeTo(.9, .001));
    await tester.drag(artwork, const Offset(-80, 0));
    await tester.pumpAndSettle();
    expect(lyricsPage, findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    prefs.update(surface,
        prefs.state[surface].copyWith(playerMode: PlayerVisualMode.cover));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerCover), findsOneWidget);
    expect(find.byType(MusicVisualizer), findsNothing);
    expect((player.engine as TestPlayerEngine).signals.hasListener, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('stacked desktop visualizer fills the player column, not queue',
      (tester) async {
    await mount(tester, const Size(920, 800));
    final plot = tester.getRect(find.byType(MusicVisualizer));
    final column = tester.getRect(find.byType(DesktopPlayerLayout));
    expect(plot.left, column.left);
    expect(plot.right, column.right);
    expect(plot.width, greaterThan(tester.getSize(artwork).width));
    expect(plot.bottom,
        lessThan(tester.getTopLeft(find.byType(PlayerCtrlWidgets)).dy));
    expect(
        plot.right, lessThan(tester.getTopLeft(find.byType(UpNextPanel)).dx));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('embedded visualizers paint without a background on both pages',
      (tester) async {
    await mount(tester, const Size(375, 812), reduceMotion: true);
    final prefs = tester.element(playerScreen).read<VisualizerCubit>();
    const scope = VisualizerProfile(VisualStyle.scope);
    prefs.update(VisualSurface.player, scope);
    prefs.update(VisualSurface.lyrics, scope);
    await tester.pumpAndSettle();

    Future<void> expectTransparent(VisualSurface surface) async {
      final visualizer = find.byWidgetPredicate(
          (widget) => widget is MusicVisualizer && widget.surface == surface);
      final boundary = tester.renderObject<RenderRepaintBoundary>(find
          .descendant(of: visualizer, matching: find.byType(RepaintBoundary))
          .first);
      final (clear, painted) = (await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final rgba = (await image.toByteData())!.buffer.asUint8List();
          var clear = 0;
          var painted = 0;
          for (var i = 3; i < rgba.length; i += 4) {
            if (rgba[i] == 0) {
              clear++;
            } else {
              painted++;
            }
          }
          return (clear, painted);
        } finally {
          image.dispose();
        }
      }))!;
      expect(painted, greaterThan(0), reason: surface.name);
      expect(clear, greaterThan(painted), reason: surface.name);
    }

    await expectTransparent(VisualSurface.player);
    await tester.tap(artwork);
    await tester.pumpAndSettle();
    await expectTransparent(VisualSurface.lyrics);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the player, lyrics strip and stage keep independent styles',
      (tester) async {
    final player = await mount(tester, const Size(390, 844));
    final prefs = tester.element(playerScreen).read<VisualizerCubit>();
    final engine = player.engine as TestPlayerEngine;
    expect(engine.signals.hasListener, isTrue);
    expect(find.byType(MusicVisualizer), findsOneWidget);
    await tester.tap(find.byTooltip('Music visualizer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Oscilloscope'));
    await tester.pumpAndSettle();
    expect(prefs.state[VisualSurface.player].style, VisualStyle.scope);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    await tester.tap(artwork);
    await tester.pumpAndSettle();
    expect(tester.widget<MusicVisualizer>(find.byType(MusicVisualizer)).surface,
        VisualSurface.lyrics);
    await tester.tap(find.byType(MusicVisualizer));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retro spectrum'));
    await tester.pumpAndSettle();
    expect(prefs.state[VisualSurface.lyrics].style, VisualStyle.retro);
    await tester.tap(find.byTooltip('Open visualizer stage'));
    await tester.pumpAndSettle();
    expect(find.byType(VisualizerStage), findsOneWidget);
    expect(prefs.state[VisualSurface.stage].style, VisualStyle.halo);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(lyricsPage, findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(prefs.state[VisualSurface.player].style, VisualStyle.scope);
    prefs.update(VisualSurface.player,
        prefs.state[VisualSurface.player].copyWith(enabled: false));
    await tester.pumpAndSettle();
    expect(find.byType(MusicVisualizer), findsNothing);
    expect(engine.signals.hasListener, isFalse);
    await tester.tap(artwork);
    await tester.pumpAndSettle();
    expect(lyricsPage, findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('settings opens one stage above the tab with the player hidden',
      (tester) async {
    final player = await mount(tester, const Size(375, 812));
    final context = tester.element(playerScreen);
    final overlay = context.read<PlayerOverlayCubit>();
    final root = Navigator.of(context, rootNavigator: true);
    final signals = (player.engine as TestPlayerEngine).signals;
    overlay.hidePlayer();
    await tester.pumpAndSettle();
    expect(signals.hasListener, isFalse);
    unawaited(root.push(MaterialPageRoute<void>(
      builder: (_) => Navigator(
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (_) => const SettingsView(),
        ),
      ),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Music visualizer'));
    await tester.pumpAndSettle();
    expect(signals.hasListener, isTrue);
    await tester.tap(find.byTooltip('Open visualizer stage'));
    await tester.pumpAndSettle();
    final stage = find.byType(VisualizerStage);
    expect(Navigator.of(tester.element(stage)), same(root));
    expect(overlay.state, isFalse);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Open visualizer stage'), findsNothing);
    await tester.tap(find.text('Star tunnel'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(
        tester
            .element(stage)
            .read<VisualizerCubit>()
            .state[VisualSurface.stage]
            .style,
        VisualStyle.stars);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(SettingsView), findsOneWidget);
    expect(stage, findsNothing);
    expect(signals.hasListener, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  final previousPage = find.text('Previous page').hitTestable();

  for (final size in [const Size(360, 800), const Size(740, 400)]) {
    testWidgets('artwork tap and either swipe open lyrics at $size',
        (tester) async {
      final engine = (await mount(tester, size)).engine;
      for (final swipe in [0.0, -90.0, 90.0]) {
        if (swipe == 0) {
          await tester.tap(artwork);
        } else {
          await tester.drag(artwork, Offset(swipe, 0));
        }
        await tester.pumpAndSettle();
        expect(lyricsPage, findsOneWidget);
        expect(engine.volume, 0.7);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(lyricsPage, findsNothing);
        expect(artwork.hitTestable(), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a downward swipe returns to the previous page at $size',
        (tester) async {
      await mount(tester, size, reduceMotion: size.width > size.height);
      final start = tester.getCenter(artwork);
      expect(previousPage, findsNothing);
      await tester.dragFrom(start, const Offset(0, 40));
      await tester.pumpAndSettle();
      expect(playerScreen, findsOneWidget);

      final cancelled = await tester.startGesture(start);
      await cancelled.moveBy(const Offset(0, 112));
      await cancelled.cancel();
      await tester.pumpAndSettle();
      expect(playerScreen, findsOneWidget);

      final swipe = await tester.startGesture(start);
      await swipe.moveBy(const Offset(0, 112));
      expect(playerScreen, findsOneWidget);
      await swipe.up();
      await tester.pumpAndSettle();
      expect(playerScreen, findsNothing);
      expect(previousPage, findsOneWidget);
      expect(lyricsPage, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
        'app volume requires a vertical drag in the right gutter at $size',
        (tester) async {
      final engine = (await mount(tester, size)).engine;
      final portrait = size.height > size.width;
      final cover = tester.getRect(artwork);
      final edge = portrait
          ? Offset(cover.right + 2, cover.center.dy)
          : Offset(size.width - 6, size.height / 2);
      expect(volumeSlider.hitTestable(), findsNothing);
      await tester.tapAt(edge);
      await tester.dragFrom(edge, const Offset(-90, 0));
      await tester.drag(artwork, const Offset(0, -45));
      await tester.drag(artwork, const Offset(27, 0));
      await tester.sendEventToBinding(PointerScrollEvent(
        position: tester.getCenter(artwork),
        scrollDelta: const Offset(0, -100),
      ));
      if (portrait) {
        await tester.dragFrom(
            Offset(cover.right - 3, cover.center.dy), const Offset(10, -50));
      }
      await tester.pumpAndSettle();
      expect(lyricsPage, findsNothing);
      expect(volumeSlider.hitTestable(), findsNothing);
      expect(engine.volume, 0.7);

      final gesture = await tester.startGesture(edge);
      await gesture.moveBy(const Offset(0, -40));
      await tester.pumpAndSettle();
      expect(
          volumeSlider.hitTestable(), portrait ? findsNothing : findsOneWidget);
      expect(engine.volume, closeTo(0.9, 0.001));
      await tester.pump(const Duration(seconds: 4));
      expect(
          volumeSlider.hitTestable(), portrait ? findsNothing : findsOneWidget);
      await gesture.up();

      await tester.dragFrom(edge, const Offset(0, 90));
      await tester.pumpAndSettle();
      expect(playerScreen, findsOneWidget);
      expect(engine.volume, closeTo(0.45, 0.001));
      if (!portrait) {
        await tester.tapAt(tester.getCenter(volumeSlider));
        await tester.pumpAndSettle();
        expect(engine.volume, closeTo(0.5, 0.05));
      }
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(volumeSlider.hitTestable(), findsNothing);
      expect(lyricsPage, findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('info button opens the current local song at $size',
        (tester) async {
      const locale = Locale('zh');
      final player = await mount(tester, size,
          locale: locale, textScale: 1.8, reduceMotion: true);
      final l10n = await AppLocalizations.delegate.load(locale);
      final info = find.byTooltip(l10n.tooltipSongInfo);
      final page = find.byType(SongInfoScreen);
      expect(find.byIcon(Icons.offline_pin_rounded), findsNothing);
      expect(find.byIcon(MingCute.information_line).hitTestable(), findsOne);
      expect(tester.getSize(info).shortestSide, greaterThanOrEqualTo(48));

      // Files saved by older versions can have a plugin-shaped ID.
      final track = Track(
        id: 'archive::new-song',
        title: 'New recording',
        artists: const [ArtistSummary(id: '', name: 'Test artist')],
        album: const AlbumSummary(id: '', title: 'Test album', artists: []),
        durationMs: BigInt.from(245000),
        thumbnail: const Artwork(url: '', layout: ImageLayout.square),
        isExplicit: false,
      );
      player.setCurrentTrack(track);
      await tester.pumpAndSettle();

      await tester.longPress(info);
      await tester.pumpAndSettle();
      expect(find.text(l10n.tooltipSongInfo), findsOneWidget);
      expect(find.text(l10n.tooltipAvailableOffline), findsNothing);
      expect(page, findsNothing);

      await tester.tap(info);
      await tester.pumpAndSettle();
      expect(tester.widget<SongInfoScreen>(page).song, same(track));
      expect(find.text(l10n.tooltipSongInfo), findsOneWidget);
      await tester.ensureVisible(find.text(l10n.localMusicTitle));
      await tester.pumpAndSettle();
      expect(find.text(l10n.localMusicTitle).hitTestable(), findsOneWidget);
      expect(find.text('Test artist'), findsOneWidget);
      expect(find.text('Test album'), findsOneWidget);
      expect(find.text('4:05'), findsOneWidget);
      expect(find.text(l10n.songInfoLabelPluginId), findsNothing);
      expect(tester.takeException(), isNull);

      final backLabel =
          MaterialLocalizations.of(tester.element(page)).backButtonTooltip;
      await tester.tap(find.byTooltip(backLabel));
      await tester.pumpAndSettle();
      expect(page, findsNothing);
      expect(info.hitTestable(), findsOneWidget);
      player.setCurrentTrack(trackNull);
      await tester.pumpAndSettle();
      expect(info, findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('long-pressing the title copies just the full song name',
      (tester) async {
    final copies = recordClipboardWrites(tester);
    final player = await mount(tester, const Size(375, 800));
    const track = Track(
      id: 'local::long-title',
      title: 'A track with a title long enough to be elided on small screens',
      artists: [ArtistSummary(id: '', name: 'Not part of the copied text')],
      thumbnail: Artwork(url: '', layout: ImageLayout.square),
      isExplicit: false,
    );
    player.setCurrentTrack(track);
    await tester.pumpAndSettle();
    final title = find.text(track.title).hitTestable();
    await tester.tap(title);
    expect(copies, isEmpty);
    await tester.longPress(title);
    await tester.pumpAndSettle();
    expect(copies, [track.title]);
    expect(find.text('Copied to clipboard').hitTestable(), findsOneWidget);
    expect(player.lastSeek, isNull);
    expect(playerScreen, findsOneWidget);
    expect(lyricsPage, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('long-pressing each artist or album copies that text only',
      (tester) async {
    final copies = recordClipboardWrites(tester);
    final player = await mount(tester, const Size(375, 812));
    const track = Track(
      id: 'local::metadata',
      title: 'Test Song',
      artists: [
        ArtistSummary(id: 'a', name: 'Ada'),
        ArtistSummary(id: 'b', name: 'Bea'),
      ],
      album: AlbumSummary(id: 'album', title: 'Live', artists: []),
      thumbnail: Artwork(url: '', layout: ImageLayout.square),
      isExplicit: false,
    );
    player.setCurrentTrack(track);
    await tester.pumpAndSettle();
    final line = find.descendant(
      of: find.byType(TrackMetadataLinks),
      matching: find.byType(RichText),
    );
    for (final label in ['Bea', 'Live', 'Ada']) {
      final paragraph = tester.renderObject<RenderParagraph>(line);
      final start = paragraph.text.toPlainText().indexOf(label);
      final rect = paragraph
          .getBoxesForSelection(TextSelection(
            baseOffset: start,
            extentOffset: start + label.length,
          ))
          .single
          .toRect();
      await tester.longPressAt(paragraph.localToGlobal(rect.center));
      await tester.pumpAndSettle();
    }
    expect(copies, ['Bea', 'Live', 'Ada']);
    expect(lyricsPage, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('local playback shows time and seeking without a buffered layer',
      (tester) async {
    final player = await mount(tester, const Size(375, 812));
    final progress =
        tester.widget<GradientProgressBar>(find.byType(GradientProgressBar));
    expect(
        await player.engine.bufferedStream.first, const Duration(minutes: 1));
    expect(progress.progress, const Duration(seconds: 31));
    expect(progress.total, const Duration(minutes: 3));
    expect(progress.buffered, Duration.zero);
    progress.onSeek!(const Duration(seconds: 25));
    expect(player.lastSeek, const Duration(seconds: 25));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('released scrubber holds its target until playback catches up',
      (tester) async {
    final player = _DelayedSeekPlayer();
    await mount(tester, const Size(375, 812), musicPlayer: player);
    final positions = (player.engine as TestPlayerEngine).positions;
    final badge = find.descendant(
        of: find.byType(GradientProgressBar),
        matching: find.byType(ScrubPreviewBadge));
    String displayedTime() => tester.widget<ScrubPreviewBadge>(badge).time;
    expect(displayedTime(), '0:31');

    final drag = await tester.startGesture(tester.getCenter(badge));
    await drag.moveBy(const Offset(70, 0));
    await tester.pump();
    final targetTime = displayedTime();
    expect(targetTime, isNot('0:31'));
    expect(player.seeks, isEmpty);

    await drag.up();
    await tester.pump();
    expect(player.seeks, hasLength(1));
    expect(tester.widget<ScrubPreviewBadge>(badge).position, isNull);
    expect(displayedTime(), targetTime);

    player.seeks.single.complete();
    positions.add(const Duration(seconds: 32));
    await tester.pump();
    expect(displayedTime(), targetTime);

    final target = player.lastSeek!;
    positions.add(target);
    await tester.pump();
    expect(displayedTime(), targetTime);
    positions.add(target + const Duration(seconds: 2));
    await tester.pump();
    final liveTime = displayedTime();
    expect(liveTime, isNot(targetTime));

    // A failed backward seek must not leave the thumb at its target.
    final back = await tester.startGesture(tester.getCenter(badge));
    await back.moveBy(const Offset(-70, 0));
    await tester.pump();
    final backTime = displayedTime();
    expect(backTime, isNot(liveTime));
    await back.up();
    await tester.pump();
    expect(player.seeks, hasLength(2));
    expect(displayedTime(), backTime);
    player.seeks.last.completeError(StateError('Seek failed'));
    // The rejection is delivered as a microtask; one extra pump renders the
    // restored live position after the pending seek clears.
    await tester.pump();
    await tester.pump();
    expect(displayedTime(), liveTime);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the top loop control cycles directly and lyrics has a glyph',
      (tester) async {
    final player = await mount(tester, const Size(375, 800), textScale: 1.6);
    final repeat = find.byTooltip('Repeat off');
    final stem = find.byTooltip('AI vocal separation');
    expect(tester.getCenter(repeat).dx, closeTo(tester.getCenter(stem).dx, 1));
    expect(tester.getCenter(repeat).dy, lessThan(tester.getCenter(stem).dy));
    expect(find.byIcon(MingCute.repeat_fill), findsOneWidget);
    expect(find.byTooltip('Audio Effects'), findsNothing);

    var button = repeat;
    for (final (mode, label, icon) in [
      (LoopMode.all, 'Loop All', MingCute.repeat_fill),
      (LoopMode.one, 'Loop One', MingCute.repeat_one_fill),
      (LoopMode.off, 'Repeat off', MingCute.repeat_fill),
    ]) {
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(player.loopMode.value, mode);
      expect(find.byType(PopupMenuItem), findsNothing);
      expect(find.byIcon(icon), findsOneWidget);
      button = find.byTooltip(label);
      expect(button.hitTestable(), findsOneWidget);
    }

    final lyricsButton = find.byTooltip('Lyrics');
    final glyph =
        find.descendant(of: lyricsButton, matching: find.text('\u8bcd'));
    expect(glyph, findsOneWidget);
    expect(tester.getSize(glyph).longestSide, lessThan(24));
    final target = tester.getRect(lyricsButton);
    expect(target.width, closeTo(48, 0.01));
    expect(target.height, closeTo(48, 0.01));
    await tester.tapAt(Offset(target.center.dx, target.bottom - 6));
    await tester.pumpAndSettle();
    expect(lyricsPage, findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('inline segments select cached sources directly without a sheet',
      (tester) async {
    final cache = (await tester.runAsync(TestStemCache.create))!;
    addTearDown(cache.close);
    final platform = defaultTargetPlatform;
    final windows = platform == TargetPlatform.windows;
    final player = await mount(
      tester,
      windows ? const Size(1280, 800) : const Size(740, 400),
      platform: platform,
      themeMode: windows ? ThemeMode.light : ThemeMode.dark,
      reduceMotion: true,
      textScale: 2,
      initialTrack: testStemSong,
      stemService: cache.service,
    );
    final selector = find.byKey(const ValueKey('player-inline-stem-mode'));
    final settings = tester.element(selector).read<SettingsCubit>();
    await settings.setPlayerTheme(settings.state.playerTheme.copyWith(
        tone: windows ? PlayerTone.light : PlayerTone.dark));
    await tester.pumpAndSettle();

    ShapeDecoration frame() =>
        tester.widget<DecoratedBox>(selector).decoration as ShapeDecoration;
    ButtonStyle styleOf(StemMode mode) => tester.widget<TextButton>(
        find.descendant(of: find.byKey(ValueKey(mode)),
            matching: find.byType(TextButton))).style!;
    final edge = (frame().shape as StadiumBorder).side.color;
    final idle = styleOf(StemMode.vocals).foregroundColor!.resolve({})!;
    final blue = styleOf(StemMode.original).foregroundColor!.resolve({})!;
    expect(edge.r, edge.g);
    expect(edge.g, edge.b);
    expect(idle.r, idle.g);
    expect(idle.g, idle.b);
    expect(edge.computeLuminance(), greaterThan(idle.computeLuminance()));
    expect(blue.b, greaterThan(blue.g));
    expect(blue.g, greaterThan(blue.r));

    expect(tester.getSize(selector).height, inInclusiveRange(30, 40));
    expect(tester.getCenter(selector).dy,
        lessThan(tester.getCenter(find.byType(GradientProgressBar)).dy));
    for (final mode in [StemMode.vocals, StemMode.instrumental, StemMode.original]) {
      final button = find.byKey(ValueKey(mode));
      expect(tester.getSize(button).height, tester.getSize(selector).height);
      await tester.tap(button);
      await _pumpWhileFilesSettle(tester, () => player.stemMode == mode);
      await tester.pump();
      expect(tester.getSemantics(button).flagsCollection.isSelected.toBoolOrNull(), isTrue);
      expect(styleOf(mode).foregroundColor!.resolve({}), blue);
      expect(styleOf(mode).backgroundColor!.resolve({}), Colors.transparent);
      expect((frame().shape as StadiumBorder).side.color, edge);
      expect(frame().color, isNull);
      expect(find.byType(BottomSheet), findsNothing);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.windows}));

  testWidgets('uncached stem selection merges the right two segments into progress',
      (tester) async {
    final runner = _InlineTestRunner();
    final cache = (await tester.runAsync(() => TestStemCache.create(
        ready: false, runner: runner, model: _InlineTestModel())))!;
    addTearDown(cache.close);
    final player = await mount(tester, const Size(375, 812),
        locale: const Locale('zh'), reduceMotion: true,
        initialTrack: testStemSong, stemService: cache.service);
    final selector = find.byKey(const ValueKey('player-inline-stem-mode'));
    final original = find.byKey(const ValueKey(StemMode.original));
    final instrumental = find.byKey(const ValueKey(StemMode.instrumental));
    final vocals = find.byKey(const ValueKey(StemMode.vocals));
    final before = tester.getRect(selector);
    expect(before.height, 20);
    expect(before.width, lessThan(140));
    expect((tester.widget<DecoratedBox>(selector).decoration as ShapeDecoration).color,
        isNull);
    final selectedButton = tester.widget<TextButton>(
        find.descendant(of: original, matching: find.byType(TextButton)));
    expect(selectedButton.style!.backgroundColor!.resolve({}), Colors.transparent);
    final elapsed = find.descendant(
        of: find.byType(GradientProgressBar), matching: find.text('0:31'));
    expect(tester.getCenter(elapsed).dy, closeTo(before.center.dy, 1));
    expect(before.center.dx, closeTo(375 / 2, 1));
    expect(tester.getCenter(original).dx, lessThan(tester.getCenter(instrumental).dx));
    expect(tester.getCenter(instrumental).dx, lessThan(tester.getCenter(vocals).dx));
    await tester.tap(vocals);
    final progress = find.text('\u5904\u7406\u4e2d20%');
    await _pumpWhileFilesSettle(tester, () => progress.evaluate().isNotEmpty);
    expect(tester.getRect(selector), before);
    expect(original.hitTestable(), findsOneWidget);
    expect(instrumental, findsNothing);
    expect(vocals, findsNothing);
    expect(player.stemMode, StemMode.original);
    expect(runner.runs, 1);

    await tester.runAsync(() async => runner.complete());
    await _pumpWhileFilesSettle(tester, () => vocals.evaluate().isNotEmpty);
    expect(tester.getRect(selector), before);
    expect(progress, findsNothing);
    await tester.tap(vocals);
    await _pumpWhileFilesSettle(tester, () => player.stemMode == StemMode.vocals);
    expect(runner.runs, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(cache.service.dispose);
  });

  testWidgets('iOS shows the vocal separation entry for system music',
      (tester) async {
    final temp = Directory.systemTemp.createTempSync('bloomee_stem_button_');
    final store = StemStore(temp.path);
    final service = StemService(
      sources: _IosStemSource(),
      runner: _UnusedStemRunner(),
      model: EmbeddedStemModel(store.root),
      store: store,
    );
    addTearDown(() async {
      await service.dispose();
      temp.deleteSync();
    });
    const insets = FakeViewPadding(top: 44, bottom: 34);
    tester.view.padding = insets;
    tester.view.viewPadding = insets;
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);

    final player = await mount(tester, const Size(375, 812),
        locale: const Locale('zh'),
        textScale: 2,
        reduceMotion: true,
        platform: TargetPlatform.iOS,
        stemService: service);
    const reference = IosMusicReference(IosMusicKind.system, ['112']);
    player.setCurrentTrack(Track(
      id: reference.mediaId,
      title: 'System music',
      artists: const [],
      thumbnail: const Artwork(url: '', layout: ImageLayout.square),
      isExplicit: false,
    ));
    await tester.pumpAndSettle();

    final l10n = AppLocalizations.of(tester.element(playerScreen))!;
    final stem = find.byTooltip(l10n.stemSeparate);
    expect(stem.hitTestable(), findsOneWidget);
    expect(tester.getSize(stem), const Size.square(48));
    expect(find.byIcon(MingCute.mic_line).hitTestable(), findsOneWidget);
    expect(find.byIcon(MingCute.alarm_1_line), findsNothing);

    await tester.tap(stem);
    await tester.pumpAndSettle();
    final reason = find.text(l10n.stemUnsupportedSource);
    expect(reason.hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(reason).dy, lessThan(812 - insets.bottom));
    expect(find.text(l10n.stemStart), findsNothing);
    final close =
        MaterialLocalizations.of(tester.element(reason)).closeButtonTooltip;
    await tester.tap(find.byTooltip(close));
    await tester.pumpAndSettle();
    expect(stem.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('iOS landscape keeps the vocal button when service is missing',
      (tester) async {
    await mount(tester, const Size(740, 400),
        platform: TargetPlatform.iOS, textScale: 2.2, reduceMotion: true);
    final l10n = AppLocalizations.of(tester.element(playerScreen))!;
    await tester.tap(find.byTooltip(l10n.stemSeparate));
    await tester.pumpAndSettle();
    expect(find.text(l10n.stemUnavailableDevice).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in [
    const Size(375, 667),
    const Size(740, 400),
    const Size(1280, 800),
  ]) {
    testWidgets('player settings shortcuts and menu are distinct at $size',
        (tester) async {
      final light = size.width != 740;
      final insets = size.width == 740
          ? const FakeViewPadding(left: 44, right: 44, bottom: 21)
          : size.width < 800
              ? const FakeViewPadding(bottom: 34)
              : const FakeViewPadding();
      tester.view.padding = insets;
      tester.view.viewPadding = insets;
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      final platform = tester.binding.platformDispatcher;
      platform.platformBrightnessTestValue =
          light ? Brightness.dark : Brightness.light;
      addTearDown(platform.clearPlatformBrightnessTestValue);
      final player = await mount(tester, size,
          locale: const Locale('zh'),
          textScale: size.width > 800 ? 1.6 : 1.8,
          themeMode: light ? ThemeMode.light : ThemeMode.dark,
          reduceMotion: true);
      final playerContext = tester.element(playerScreen);
      final scheme = Theme.of(playerContext).colorScheme;
      final settingsScheme =
          (light ? AppTheme().lightThemeData : AppTheme().defaultThemeData)
              .colorScheme;
      expect(PlayerColors.of(tester.element(find.byType(PlayerFlow))).light,
          isFalse);
      final queueSurface = tester.widget(
          find.byKey(const ValueKey('up-next-surface'), skipOffstage: false));
      if (queueSurface is ColoredBox) {
        expect(queueSurface.color, scheme.surfaceContainerLow);
      } else {
        final gradient =
            ((queueSurface as Container).decoration as BoxDecoration).gradient
                as LinearGradient;
        expect(gradient.colors, [scheme.surfaceContainerHigh, scheme.surface]);
      }
      expect(
          tester
              .widget<Text>(find.text(
                  AppLocalizations.of(playerContext)!.upNextTitle,
                  skipOffstage: false))
              .style
              ?.color,
          scheme.onSurface);
      final l10n = AppLocalizations.of(playerContext)!;
      final material = MaterialLocalizations.of(playerContext);
      Future<void> backFrom(Finder page) async {
        await tester.tap(find.descendant(
          of: page,
          matching: find.byTooltip(material.backButtonTooltip),
        ));
        await tester.pumpAndSettle();
      }

      final more = find.descendant(
        of: find.byType(AppBar),
        matching: find.byTooltip(material.moreButtonTooltip),
      );
      final audioShortcut = find.byTooltip(l10n.audioSettingsTitle);
      expect(
          tester.getSize(audioShortcut).shortestSide, greaterThanOrEqualTo(48));
      await tester.tap(audioShortcut);
      await tester.pumpAndSettle();
      expect(find.byType(AudioEffectsSettings), findsOneWidget);
      expect(find.byType(PlayerSettings), findsNothing);
      expect(find.text(l10n.audioGeneralSettings), findsOneWidget);
      await backFrom(find.byType(AudioEffectsSettings));

      final sheet = find.byType(BottomSheet);
      Finder action(String label) =>
          find.descendant(of: sheet, matching: find.text(label));
      await tester.tap(more);
      await tester.pumpAndSettle();
      final surface = find.byKey(const ValueKey('track-menu-surface'));
      final glass =
          find.ancestor(of: surface, matching: find.byType(LiquidGlassSurface));
      expect(glass, findsOneWidget);
      final bounds = tester.getRect(glass);
      expect(bounds.left, 0);
      expect(bounds.right, size.width);
      expect(bounds.bottom, size.height);
      final tint = tester.widget<LiquidGlassSurface>(glass).tintColor!;
      expect(tint.withValues(alpha: 1), scheme.surface);
      final close = find.descendant(
          of: sheet, matching: find.byTooltip(material.closeButtonTooltip));
      expect(tester.getSize(close).shortestSide, greaterThanOrEqualTo(48));
      expect(tester.getRect(close).right,
          lessThanOrEqualTo(size.width - insets.right));
      expect(action(l10n.playerPlayNext), findsNothing);
      expect(action(l10n.playerAddToQueue), findsNothing);
      expect(action(l10n.playerAddToFavorites), findsNothing);
      expect(action(l10n.timerTitle), findsOneWidget);
      expect(action(l10n.menuAddToPlaylist), findsOneWidget);
      final lastOption = action(l10n.menuAddToPlaylist);
      await tester.ensureVisible(lastOption);
      expect(tester.getRect(lastOption).bottom,
          lessThanOrEqualTo(size.height - insets.bottom));
      final playerSettings = action(l10n.playerSettingTitle);
      await tester.ensureVisible(playerSettings);
      await tester.tap(playerSettings);
      await tester.pumpAndSettle();
      expect(find.byType(PlayerSettings), findsOneWidget);
      final playerSettingsScaffold = find.descendant(
          of: find.byType(PlayerSettings), matching: find.byType(Scaffold));
      expect(tester.widget<Scaffold>(playerSettingsScaffold).backgroundColor,
          settingsScheme.surface);
      expect(find.text(l10n.playerSettingNoOptions), findsNothing);
      await tester.tap(find.text('主题设置'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.playerThemeTone), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      await backFrom(find.byType(PlayerSettings));
      expect(playerScreen.hitTestable(), findsOneWidget);
      expect(sheet, findsNothing);

      unawaited(showMoreBottomSheet(playerContext, player.currentTrackInfo));
      await tester.pumpAndSettle();
      expect(glass, findsNothing);
      expect(
          tester.widget<Material>(surface).color, scheme.surfaceContainerLow);
      expect(tester.getRect(surface).bottom, lessThan(size.height));
      expect(action(l10n.playerPlayNext), findsOneWidget);
      expect(action(l10n.playerAddToQueue), findsOneWidget);
      expect(action(l10n.playerAddToFavorites), findsOneWidget);
      expect(action(l10n.playerSettingTitle), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('player overflow opens and controls the sleep timer',
      (tester) async {
    await mount(tester, const Size(375, 800), platform: TargetPlatform.iOS);
    final playerContext = tester.element(playerScreen);
    final timer = playerContext.read<TimerBloc>();
    final l10n = AppLocalizations.of(playerContext)!;
    final more = find
        .byTooltip(MaterialLocalizations.of(playerContext).moreButtonTooltip);
    final timerPage = find.byType(TimerView);
    final start = find.text(l10n.timerStart);
    final stop = find.text(l10n.timerStop);

    Future<void> openTimer() async {
      expect(find.text(l10n.timerTitle), findsNothing);
      await tester.tap(more);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.timerTitle).hitTestable());
      await tester.pumpAndSettle();
      expect(timerPage, findsOneWidget);
    }

    await openTimer();
    tester.widget<NumberPicker>(find.byType(NumberPicker).at(1)).onChanged(5);
    await tester.pump();
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(timer.state, isA<TimerRunInProgress>());
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(timerPage, findsNothing);

    await openTimer();
    await tester.pump(const Duration(seconds: 1));
    expect(timer.state.duration, lessThan(300));
    await tester.tap(stop);
    await tester.pumpAndSettle();
    expect(timer.state, isA<TimerRunStopped>());
    expect(start, findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in [const Size(375, 812), const Size(740, 400)]) {
    testWidgets(
        'player overflow exports and removes only the selected stems at $size',
        (tester) async {
      final cache =
          (await tester.runAsync(() => TestStemCache.create(ready: false)))!;
      addTearDown(cache.close);
      final saves = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(StemExporter.channel, (call) async {
        saves.add(call);
        return true;
      });
      addTearDown(
          () => messenger.setMockMethodCallHandler(StemExporter.channel, null));
      final player = await mount(tester, size,
          locale: const Locale('zh'),
          textScale: 1.8,
          reduceMotion: true,
          platform: TargetPlatform.iOS,
          stemService: cache.service);
      final context = tester.element(playerScreen);
      final l10n = AppLocalizations.of(context)!;
      final material = MaterialLocalizations.of(context);
      final more = find.byTooltip(material.moreButtonTooltip);
      final vocals = find.text(l10n.stemExportVocals);
      final instrumental = find.text(l10n.stemExportInstrumental);
      final remove = find.text(l10n.stemClearTrack);
      final other = player.currentTrackInfo;
      player.setCurrentTrack(testStemSong);
      await tester.pumpAndSettle();

      Future<void> openMenu() async {
        await tester.tap(more);
        await tester.pumpAndSettle();
      }

      await openMenu();
      expect(vocals, findsNothing);
      expect(instrumental, findsNothing);
      expect(remove, findsNothing);
      final queue = find.text(l10n.stemQueueTitle);
      await tester.ensureVisible(queue);
      await tester.tap(queue);
      await tester.pumpAndSettle();
      final queuePage = find.byType(StemQueueView);
      expect(queuePage, findsOneWidget);
      await tester.tap(find.descendant(
        of: queuePage,
        matching: find.byTooltip(material.backButtonTooltip),
      ));
      await tester.pumpAndSettle();

      final bundle = (await tester.runAsync(cache.publish))!;
      await openMenu();
      await _pumpWhileFilesSettle(tester, () => vocals.evaluate().isNotEmpty);
      expect(instrumental, findsOneWidget);
      expect(remove, findsOneWidget);
      player.setCurrentTrack(other);
      await tester.pumpAndSettle();
      final portrait = size.width < size.height;
      final saveAs = portrait ? vocals : instrumental;
      await tester.ensureVisible(saveAs);
      await tester.tap(saveAs);
      await _pumpWhileFilesSettle(tester, () => saves.isNotEmpty);
      final mode = portrait ? StemMode.vocals : StemMode.instrumental;
      expect(saves.single.arguments['path'], bundle.file(mode).path);
      await _pumpWhileFilesSettle(
          tester, () => find.text(l10n.stemExportSaved).evaluate().isNotEmpty);

      Future<void> askToDelete() async {
        player.setCurrentTrack(testStemSong);
        await tester.pumpAndSettle();
        await openMenu();
        await _pumpWhileFilesSettle(tester, () => remove.evaluate().isNotEmpty);
        await tester.ensureVisible(remove);
        await tester.tap(remove);
        await tester.pumpAndSettle();
        expect(find.text(l10n.stemClearTrackConfirm), findsOneWidget);
      }

      await askToDelete();
      await tester.tap(find.text(l10n.buttonCancel));
      await tester.pumpAndSettle();
      expect(bundle.file(StemMode.vocals).existsSync(), isTrue);

      await askToDelete();
      player.setCurrentTrack(other);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.buttonDelete));
      await _pumpWhileFilesSettle(
          tester, () => find.text(l10n.stemCacheCleared).evaluate().isNotEmpty);
      expect(bundle.file(StemMode.vocals).existsSync(), isFalse);
      expect(bundle.file(StemMode.instrumental).existsSync(), isFalse);
      expect(cache.original.readAsBytesSync(), TestStemCache.originalBytes);
      expect(player.currentTrackInfo, same(other));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('the plus opens the playlist picker for the displayed song',
      (tester) async {
    final player = await mount(tester, const Size(375, 800));
    final song = player.currentTrackInfo;
    final plus = find.byTooltip('Add to Playlist');
    final library =
        tester.element(playerScreen).read<LibraryItemsCubit>() as _Library;
    expect(find.byIcon(MingCute.add_line), findsOneWidget);
    await tester.tap(plus);
    await tester.pumpAndSettle();
    expect(find.byType(AddToPlaylistScreen), findsOneWidget);
    expect(find.text(song.title), findsOneWidget);

    // The next track may start while the picker is open.
    player.setCurrentTrack(trackNull);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Road Trip'));
    await tester.pumpAndSettle();
    expect(library.added, (song, 'Road Trip'));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'compact bottom spacing keeps both transport and queue gestures usable',
      (tester) async {
    const size = Size(360, 700);
    const inset = 24.0;
    const insets = FakeViewPadding(top: 47, bottom: inset);
    tester.view.viewPadding = insets;
    tester.view.padding = insets;
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    await mount(tester, size);
    final header = find.text('Up Next');
    final queue = find.byType(UpNextPanel);
    final panel = tester.widget<UpNextPanel>(queue).controller!;
    final button = find.byTooltip('Playback queue');
    final visualizer = find.byTooltip('Music visualizer');
    final safeBottom = size.height - inset;
    final bottom = Offset(size.width / 2, safeBottom - 8);
    expect(panel.isExpanded, isFalse);
    expect(header.hitTestable(), findsNothing);
    expect(tester.getBottomLeft(find.byType(PlayerCtrlWidgets)).dy,
        safeBottom - 16);
    expect(tester.getSize(button), const Size.square(48));

    // Even in the overlap with the edge shortcut, a transport tap wins.
    final lyricsButton = tester.getRect(find.byTooltip('Lyrics'));
    await tester.tapAt(Offset(lyricsButton.center.dx, lyricsButton.bottom - 4));
    await tester.pumpAndSettle();
    expect(lyricsPage, findsOneWidget);
    expect(panel.isExpanded, isFalse);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(panel.isExpanded, isTrue);
    final surface = find.byKey(const ValueKey('up-next-surface'));
    final clip = tester.widget<ClipRRect>(
        find.ancestor(of: surface, matching: find.byType(ClipRRect)).first);
    expect(clip.borderRadius,
        const BorderRadius.vertical(top: Radius.circular(32)));
    expect(clip.clipBehavior, isNot(Clip.none));
    final decoration =
        tester.widget<Container>(surface).decoration! as BoxDecoration;
    expect(decoration.borderRadius, clip.borderRadius);
    expect(tester.getRect(surface).top, insets.top);
    expect(tester.getRect(surface).bottom, size.height);
    expect(visualizer.hitTestable(), findsNothing);

    final list = find.descendant(
      of: queue,
      matching: find.byType(CustomScrollView),
    );
    final scroll = tester.widget<CustomScrollView>(list).controller!;
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    final previousOffset = scroll.offset;
    await tester.drag(list, const Offset(0, 96));
    await tester.pumpAndSettle();
    expect(scroll.offset, lessThan(previousOffset));
    expect(panel.isExpanded, isTrue);
    expect(playerScreen, findsOneWidget);

    await tester.drag(header, const Offset(0, 112));
    await tester.pumpAndSettle();
    expect(panel.isExpanded, isFalse);
    expect(header.hitTestable(), findsNothing);
    expect(visualizer.hitTestable(), findsOneWidget);
    expect(playerScreen, findsOneWidget);
    expect(previousPage, findsNothing);

    await tester.tapAt(bottom);
    await tester.pumpAndSettle();
    expect(panel.isExpanded, isTrue);
    await tester.tap(header);
    await tester.pumpAndSettle();
    expect(panel.isExpanded, isFalse);

    await tester.dragFrom(bottom, const Offset(0, -112));
    await tester.pumpAndSettle();
    expect(panel.isExpanded, isTrue);
    await tester.tap(header);
    await tester.pumpAndSettle();
    expect(panel.isExpanded, isFalse);

    await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
    await tester.pumpAndSettle();
    expect(playerScreen, findsNothing);
    expect(previousPage, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in [const Size(390, 844), const Size(1280, 800)]) {
    testWidgets('queue drag handle and play-next actions work at $size',
        (tester) async {
      final player = await mount(tester, size, reduceMotion: true);
      final entries = player.queue.value;
      final playing = entries[2];
      player.mediaItem.add(playing);
      await tester.pumpAndSettle();
      if (size.width < 800) {
        await tester.tap(find.byTooltip('Playback queue'));
        await tester.pumpAndSettle();
      }

      Finder action(int entry, Finder control) => find.descendant(
            of: find.byKey(ValueKey('${entries[entry].id}#0')),
            matching: control,
          );
      Finder pin(int entry) => action(
            entry,
            find.byWidgetPredicate((widget) =>
                widget is IconButton && widget.tooltip == 'Play Next'),
          );
      Finder handle(int entry) =>
          action(entry, find.byType(ReorderableDragStartListener));
      int indexOf(int entry) =>
          player.queue.value.indexWhere((item) => item.id == entries[entry].id);
      void expectNext(int entry) {
        expect(indexOf(entry), indexOf(2) + 1);
        expect(player.mediaItem.valueOrNull?.id, playing.id);
      }

      expect(tester.widget<IconButton>(pin(2)).onPressed, isNull);
      expect(tester.widget<IconButton>(pin(3)).onPressed, isNull);
      expect(tester.getSize(handle(4)), const Size.square(48));
      expect(tester.getCenter(pin(4)).dx,
          lessThan(tester.getCenter(handle(4)).dx));
      await tester.tap(pin(4));
      await tester.pumpAndSettle();
      expectNext(4);
      // Previously played entries are still reachable above the opening anchor.
      final desktop = size.width >= 800;
      final scroll = desktop
          ? tester
              .widget<ReorderableListView>(find.byType(ReorderableListView))
              .scrollController!
          : tester
              .widget<CustomScrollView>(find.descendant(
                  of: find.byType(UpNextPanel),
                  matching: find.byType(CustomScrollView)))
              .controller!;
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.tap(pin(1));
      await tester.pumpAndSettle();
      expectNext(1);

      final oldIndex = indexOf(3);
      final drag = await tester.startGesture(tester.getCenter(handle(3)));
      await tester.pump(const Duration(milliseconds: 650));
      await drag.moveBy(const Offset(0, -24));
      await tester.pump(const Duration(milliseconds: 200));
      await drag.moveBy(const Offset(0, -100));
      await tester.pump(const Duration(milliseconds: 250));
      await drag.up();
      await tester.pumpAndSettle();
      expect(indexOf(3), lessThan(oldIndex));
      expect(player.mediaItem.valueOrNull?.id, playing.id);

      final beforeMenu = indexOf(3);
      await tester.tap(handle(3));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move down'));
      await tester.pumpAndSettle();
      expect(indexOf(3), beforeMenu + 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a cover swipe opens the queue in short landscape',
      (tester) async {
    const size = Size(568, 320);
    const inset = FakeViewPadding(bottom: 20);
    tester.view.viewPadding = inset;
    tester.view.padding = inset;
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    await mount(tester, size, textScale: 1.4, reduceMotion: true);
    expect(tester.getBottomLeft(find.byType(DesktopPlayerLayout)).dy,
        size.height - inset.bottom - 16);
    await tester.ensureVisible(artwork);
    await tester.pumpAndSettle();
    final header = find.text('Up Next');
    expect(header.hitTestable(), findsNothing);
    await tester.drag(artwork, const Offset(0, -96));
    await tester.pumpAndSettle();
    expect(header.hitTestable(), findsOneWidget);
    expect(lyricsPage, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('short landscape fits artwork, song title and main controls',
      (tester) async {
    const inset = FakeViewPadding(bottom: 20);
    tester.view.viewPadding = inset;
    tester.view.padding = inset;
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    final player =
        await mount(tester, const Size(568, 320), reduceMotion: true);
    final title = find.text(player.currentTrackInfo.title);
    final toolbar = tester.getRect(find.byType(AppBar));
    final progress = find.byType(GradientProgressBar);
    expect(tester.getTopLeft(title).dy, greaterThanOrEqualTo(toolbar.bottom));
    expect(tester.getTopLeft(title).dx,
        greaterThan(tester.getRect(artwork).right));
    expect(tester.widget<GradientProgressBar>(progress).timeLabelLocation,
        TimeLabelLocation.sides);
    expect(find.byTooltip('Playback queue').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the haptic monitor opens from Music Haptics settings',
      (tester) async {
    const locale = Locale('zh');
    await mount(tester, const Size(375, 812),
        locale: locale, reduceMotion: true);
    final strings = await AppLocalizations.delegate.load(locale);
    expect(find.byTooltip(strings.hapticsMonitorTitle), findsNothing);
    expect(find.byTooltip(strings.playerPlaybackQueue).hitTestable(),
        findsOneWidget);
    final navigator = Navigator.of(tester.element(playerScreen));
    unawaited(navigator.push(MaterialPageRoute<void>(
      builder: (_) => const MusicHapticsView(),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text(strings.hapticsMonitorTitle));
    await tester.pumpAndSettle();
    expect(find.byType(HapticMonitorView), findsOneWidget);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.byType(MusicHapticsView), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
