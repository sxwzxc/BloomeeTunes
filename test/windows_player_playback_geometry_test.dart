import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/lyrics/lyrics_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/widgets/player_progress_bar.dart';
import 'package:Bloomee/screens/widgets/windows_player_stage.dart';
import 'package:Bloomee/screens/screen/player_views/fullscreen_lyrics_view.dart';
import 'package:Bloomee/screens/screen/player_views/synced_lyric_text.dart';
import 'package:Bloomee/screens/screen/player_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/player_test_fixture.dart';

class _Lyrics extends Cubit<LyricsState> implements LyricsCubit {
  _Lyrics(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
      'Windows playback ticks keep geometry fixed and advance word timing',
      (tester) async {
    final player = TestMusicPlayer();
    final engine = player.engine as TestPlayerEngine;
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
        lyricsSynced: '[00:02]<00:02>Intro<00:04>\n'
            '[00:25]<00:25>Chorus<00:27>\n'
            '[00:48]<00:48>Verse<00:50>',
      ),
      player.currentTrackInfo,
    ));
    final profiles = VisualizerCubit(null);
    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await profiles.close();
      await lyrics.close();
      await mini.close();
      await cubit.close();
      await overlay.close();
      await player.closeStreams();
    });

    tester.view.devicePixelRatio = 1.5;
    tester.view.physicalSize = const Size(2160, 1260);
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
        home: const AudioPlayerView(),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 250));

    final progress = find.byType(PlayerProgressBar);
    final labels = await AppLocalizations.delegate.load(const Locale('en'));
    final previous = find.byTooltip(labels.trayPrevious);
    final stage = find.byType(WindowsPlayerStage);
    final inlineLyrics = find.byType(FullscreenSyncedLyrics);
    expect(progress, findsOneWidget);
    expect(previous, findsOneWidget);
    expect(stage, findsOneWidget);
    expect(inlineLyrics, findsOneWidget);
    expect(tester.widget<FullscreenSyncedLyrics>(inlineLyrics).windowsStyle,
        isTrue);

    final chorus = find.byWidgetPredicate(
        (widget) => widget is SyncedLyricLine && widget.line.text == 'Chorus');
    expect(chorus, findsOneWidget);
    final chorusWidget = tester.widget<SyncedLyricLine>(chorus);
    expect(chorusWidget.wordByWord, isTrue,
        reason: 'Windows should honor the word-by-word lyrics setting');
    final clockBefore = chorusWidget.clock.value;
    engine.positions.add(const Duration(seconds: 31, milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 100));
    expect(chorusWidget.clock.value, greaterThan(clockBefore),
        reason: 'the inline lyric clock must advance on Windows');

    final initial = <String, Rect>{
      'progress': tester.getRect(progress),
      'previous': tester.getRect(previous),
      'stage': tester.getRect(stage),
      'lyrics': tester.getRect(inlineLyrics),
    };
    // Cross a real lyric boundary as well as ordinary playback samples. The
    // inline Windows lyrics viewport must remain a fixed slot while its
    // internal row changes.
    engine.positions.add(const Duration(seconds: 47));
    await tester.pump();
    engine.positions.add(const Duration(seconds: 48));
    await tester.pump();
    for (var i = 0; i < 80; i++) {
      engine.positions.add(
          const Duration(seconds: 31) + Duration(milliseconds: (i + 1) * 50));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getRect(progress), initial['progress'],
          reason: 'progress tick $i');
      expect(tester.getRect(previous), initial['previous'],
          reason: 'transport tick $i');
      expect(tester.getRect(stage), initial['stage'], reason: 'stage tick $i');
      expect(tester.getRect(inlineLyrics), initial['lyrics'],
          reason: 'lyrics slot tick $i');
    }

    // A minimized Windows window reports hidden/paused and then resumes while
    // audio keeps playing.  The inline lyric viewport must remain stable
    // across that lifecycle round-trip as well.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 32));
    for (var i = 0; i < 40; i++) {
      engine.positions.add(
          const Duration(seconds: 48) + Duration(milliseconds: (i + 1) * 50));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getRect(progress), initial['progress'],
          reason: 'progress lifecycle tick $i');
      expect(tester.getRect(previous), initial['previous'],
          reason: 'transport lifecycle tick $i');
      expect(tester.getRect(stage), initial['stage'],
          reason: 'stage lifecycle tick $i');
      expect(tester.getRect(inlineLyrics), initial['lyrics'],
          reason: 'lyrics lifecycle tick $i');
    }
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));
}
