import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/blocs/lyrics/lyrics_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/screens/widgets/visualizer/music_visualizer.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/src/rust/api/plugin/models.dart'
    show Track, Artwork, ImageLayout;
import 'package:Bloomee/screens/screen/player_views/fullscreen_lyrics_view.dart';
import 'package:Bloomee/screens/screen/player_views/synced_lyric_text.dart';
import 'package:Bloomee/screens/widgets/player_flow.dart';
import 'package:Bloomee/screens/widgets/gradient_progress_bar.dart';
import 'package:Bloomee/screens/widgets/liquid_glass.dart';
import 'package:Bloomee/screens/widgets/play_pause_widget.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/screens/widgets/scroll_edge.dart';
import 'package:Bloomee/screens/widgets/up_next_panel.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:Bloomee/screens/widgets/player_progress_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import 'support/clipboard_test_fixture.dart';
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
      double textScale = 1}) async {
    final player = TestMusicPlayer();
    (player.engine as TestPlayerEngine)
        .positions
        .add(Duration(seconds: position));
    final cubit = BloomeePlayerCubit(player);
    final mini = MiniPlayerCubit(playerCubit: cubit);
    final lyrics = _Lyrics(LyricsLoaded(
        _document(offset: offset, plain: plain, synced: synced),
        player.currentTrackInfo));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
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
        home: const FullscreenLyricsView(),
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

  testWidgets('synced lines have a tighter gap and a full-size touch target',
      (tester) async {
    await mount(tester,
        position: 25, size: const Size(375, 800), reducedMotion: true);
    final current = tester.getRect(find.text('Line 2'));
    final next = tester.getRect(find.text('Line 3'));
    expect(next.top - current.bottom, closeTo(24, .01));
    final touchTarget =
        find.descendant(of: lyricRow('Line 2'), matching: find.byType(InkWell));
    expect(tester.getSize(touchTarget).height, greaterThanOrEqualTo(48));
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

  testWidgets('following advances the active line ahead of upcoming rows',
      (tester) async {
    final (player, _) = await mount(tester, position: 19);
    final positions = (player.engine as TestPlayerEngine).positions;
    positions.add(const Duration(milliseconds: 19950));
    await tester.pumpAndSettle();
    final active = lyricRow('Line 2');
    final upcoming = lyricRow('Line 4');
    final activeY = tester.getTopLeft(active).dy;
    final upcomingY = tester.getTopLeft(upcoming).dy;

    positions.add(const Duration(seconds: 20));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 135));
    final activeTravel = activeY - tester.getTopLeft(active).dy;
    final upcomingTravel = upcomingY - tester.getTopLeft(upcoming).dy;
    expect(activeTravel, greaterThan(20));
    expect(activeTravel - upcomingTravel, greaterThan(10));
    await tester.pumpAndSettle();
    expect(upcomingY - tester.getTopLeft(upcoming).dy,
        closeTo(activeY - tester.getTopLeft(active).dy, 1));
    expect(find.descendant(of: selectedLines(), matching: find.text('Line 2')),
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
    expect(tester.getTopLeft(current).dy,
        closeTo(toolbarBottom + (viewport.bottom - toolbarBottom) * 0.32, 2));
    final filters =
        find.descendant(of: current, matching: find.byType(ImageFiltered));
    expect(tester.widget<ImageFiltered>(filters).enabled, isFalse);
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
    final (player, lyrics) = await mount(tester, offset: 15000);
    await tester.tap(find.text('Line 1'));
    await tester.pumpAndSettle();
    expect(player.lastSeek, Duration.zero);

    Future<void> timing() async {
      await tester.tap(find.byTooltip('More Options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Adjust Sync (Delay/Offset)'));
      await tester.pumpAndSettle();
    }

    await timing();
    await tester.tap(find.text('Earlier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(lyrics.state.lyrics.offset, 15000);
    expect(find.text('Save timing'), findsNothing);

    await timing();
    await tester.tap(find.text('Earlier'));
    await tester.pumpAndSettle();
    lyrics.failSave = true;
    await tester.tap(find.text('Save timing'));
    await tester.pumpAndSettle();
    expect(find.text('Could not save lyrics. Try again.'), findsOneWidget);
    expect(find.text('Save timing'), findsOneWidget);
    lyrics.failSave = false;
    await tester.tap(find.text('Save timing'));
    await tester.pumpAndSettle();
    expect(lyrics.savedOffset, 15050);
    expect(find.text('Save timing'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'a downward swipe on the lyrics queue title closes just the queue',
      (tester) async {
    await mount(tester, size: const Size(375, 800));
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
