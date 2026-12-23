import 'dart:async';

import 'package:Bloomee/blocs/lyrics/lyrics_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/core/models/exported.dart'
    show ArtistSummary, Artwork, ImageLayout, Track;
import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/routes/app_router.dart';
import 'package:Bloomee/screens/screen/player_views/synced_lyric_text.dart';
import 'package:Bloomee/screens/screen/player_views/synced_lyrics_view.dart';
import 'package:Bloomee/screens/screen/player_views/visualizer_stage.dart';
import 'package:Bloomee/screens/widgets/artwork_ambient_background.dart';
import 'package:Bloomee/screens/widgets/player_progress_bar.dart';
import 'package:Bloomee/screens/widgets/visualizer/music_visualizer.dart';
import 'package:Bloomee/services/desktop_window.dart';
import 'package:Bloomee/services/keyboard_shortcuts_service.dart';
import 'package:Bloomee/services/shortcut_indicator_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/player_test_fixture.dart';

const _first = Track(
  id: 'one',
  title: 'The first song with a long title in two languages / 第一首歌',
  artists: [ArtistSummary(id: 'v', name: 'A very long artist name')],
  thumbnail: Artwork(url: '', layout: ImageLayout.square),
  isExplicit: false,
);
const _second = Track(
  id: 'two',
  title: 'Next song',
  artists: [],
  thumbnail: Artwork(url: '', layout: ImageLayout.square),
  isExplicit: false,
);

class _Lyrics extends Cubit<LyricsState> implements LyricsCubit {
  _Lyrics(super.initialState);
  void replace(LyricsState state) => emit(state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Engine extends TestPlayerEngine {
  @override
  bool get playing => true;
}

class _Player extends TestMusicPlayer {
  _Player() {
    engine = _Engine();
  }

  final calls = <String>[];

  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> skipToNext() async => calls.add('next');
  @override
  Future<void> skipToPrevious() async => calls.add('previous');
}

class _Window {
  bool fullscreen = false;
  bool reject = false;
  Completer<void>? wait;
  final changes = <bool>[];

  void attach(WidgetTester tester) {
    const channel = MethodChannel('window_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'isFullScreen') return fullscreen;
      if (call.method != 'setFullScreen') return null;
      final requested = call.arguments['isFullScreen'] as bool;
      changes.add(requested);
      await wait?.future;
      if (reject) throw PlatformException(code: 'unsupported');
      fullscreen = requested;
      final event = fullscreen ? 'enter-full-screen' : 'leave-full-screen';
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec()
            .encodeMethodCall(MethodCall('onEvent', {'eventName': event})),
        (_) {},
      );
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }
}

Future<(_Player, _Lyrics, VisualizerCubit)> _mount(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
  Locale locale = const Locale('en'),
  double scale = 1,
  bool showLyrics = false,
  bool reducedMotion = false,
  bool fromPlayer = false,
  bool? androidDisplay,
  VoidCallback? onSettings,
  _Window? window,
}) async {
  if (androidDisplay != true && DesktopWindow.isSupported) {
    (window ?? _Window()).attach(tester);
  }
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  final player = _Player()..setCurrentTrack(_first);
  final playerCubit = BloomeePlayerCubit(player);
  final mini = MiniPlayerCubit(playerCubit: playerCubit);
  final lyrics = _Lyrics(LyricsLoaded(
    Lyrics(
      artist: _first.artists.first.name,
      title: _first.title,
      id: 'doc',
      mediaID: _first.id,
      provider: LyricsProvider.local,
      lyricsPlain: 'Intro\nChorus\nVerse',
      lyricsSynced: '[00:02]Intro\n[00:32]Chorus\n[00:48]Verse',
      offset: 2000,
    ),
    _first,
  ));
  final profiles = VisualizerCubit(null);
  if (showLyrics) {
    profiles.update(VisualSurface.stage,
        profiles.state[VisualSurface.stage].copyWith(showLyrics: true));
  }
  addTearDown(() async {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    await profiles.close();
    await lyrics.close();
    await mini.close();
    await playerCubit.close();
    await player.closeStreams();
  });
  final nav = AppRouter.globalRouterKey;
  final overlay = PlayerOverlayCubit();
  if (fromPlayer) overlay.showPlayer();
  addTearDown(overlay.close);
  await tester.pumpWidget(MultiBlocProvider(
    providers: [
      BlocProvider.value(value: overlay),
      BlocProvider(create: (_) => ShortcutIndicatorCubit()),
      BlocProvider.value(value: playerCubit),
      BlocProvider.value(value: mini),
      BlocProvider<LyricsCubit>.value(value: lyrics),
      BlocProvider.value(value: profiles),
    ],
    child: KeyboardShortcutsHandler(
      child: MaterialApp(
        navigatorKey: nav,
        locale: locale,
        theme: AppTheme().defaultThemeData,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reducedMotion,
            textScaler: TextScaler.linear(scale),
            padding: const EdgeInsets.only(top: 24, bottom: 16),
          ),
          child: child!,
        ),
        home: const SizedBox(),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  unawaited(nav.currentState!.push(MaterialPageRoute<void>(
    builder: (_) => VisualizerStage(
      onSettings: onSettings ?? () {},
      androidDisplay: androidDisplay,
    ),
  )));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  return (player, lyrics, profiles);
}

void main() {
  final visual = find.byType(MusicVisualizer);
  final timed = find.byType(FullscreenSyncedLyrics);
  Finder currentLine(String line) => find.byWidgetPredicate(
      (w) => w is SyncedLyricLine && w.active && w.line.text == line);

  testWidgets('Space activates only the focused stage button above the player',
      (tester) async {
    final (player, _, _) = await _mount(tester, fromPlayer: true);
    final overlay = tester.element(visual).read<PlayerOverlayCubit>();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(timed, findsOneWidget);
    expect(player.calls, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();
    expect(visual, findsNothing);
    expect(overlay.state, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(player.calls, ['pause']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'stage playback shortcuts work without a player overlay until exit',
      (tester) async {
    final (player, _, _) = await _mount(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(player.calls, ['pause', 'next', 'previous']);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump(const Duration(milliseconds: 160));
    expect(player.engine.volume, closeTo(.75, .001));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(player.calls, ['pause', 'next', 'previous', 'pause']);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(visual, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(player.calls, hasLength(4));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('holding a volume key stops adjusting when leaving the stage',
      (tester) async {
    final (player, _, _) = await _mount(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 90));
    final adjusted = player.engine.volume;
    expect(adjusted, closeTo(.60, .001));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    expect(visual, findsNothing);
    expect(player.engine.volume, adjusted);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the stage slider owns arrows and Space above the player',
      (tester) async {
    final (player, _, _) = await _mount(tester, fromPlayer: true);
    final slider = tester.widget<FocusableActionDetector>(find.descendant(
        of: find.byType(Slider),
        matching: find.byType(FocusableActionDetector)));
    slider.focusNode!.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(player.lastSeek, greaterThan(const Duration(seconds: 31)));
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(player.calls, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a popup that leaves focus in the stage blocks its bindings',
      (tester) async {
    final window = _Window();
    final (player, _, _) =
        await _mount(tester, fromPlayer: true, window: window);
    unawaited(showDialog<void>(
      context: tester.element(visual),
      requestFocus: false,
      builder: (_) => const AlertDialog(content: Text('Popup')),
    ));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(window.changes, isEmpty);
    expect(player.calls, isEmpty);
    Navigator.of(tester.element(find.byType(AlertDialog))).pop();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Hide controls'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a modal or an editable field owns ordinary playback keys',
      (tester) async {
    final (player, _, _) = await _mount(tester, fromPlayer: true);
    final context = tester.element(visual);
    final nav = Navigator.of(context);
    for (final modal in [true, false]) {
      if (modal) {
        unawaited(showDialog<void>(
            context: context,
            builder: (_) => const AlertDialog(content: Text('Popup'))));
      } else {
        unawaited(nav.push(MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: TextField(autofocus: true)))));
      }
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
      await tester.pumpAndSettle();
      expect(player.calls, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaTrackNext);
      expect(player.calls, ['next']);
      player.calls.clear();
      if (modal) {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      } else {
        nav.pop();
      }
      await tester.pumpAndSettle();
      expect(find.byTooltip('Close'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(player.calls, ['pause']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'short landscape keeps a wrapped lyric readable and seekable at 2x',
      (tester) async {
    final (player, lyrics, _) = await _mount(tester,
        size: const Size(568, 280), scale: 2, showLyrics: true);
    const verse = 'Follow the beat';
    lyrics.replace(LyricsLoaded(
        lyrics.state.lyrics.copyWith(
            lyricsSynced: '[00:02]Intro\n[00:32]$verse\n[00:48]Verse'),
        _first));
    await tester.pumpAndSettle();
    final pane = tester.getRect(timed);
    final current =
        find.descendant(of: currentLine(verse), matching: find.text(verse));
    final row = tester.getRect(currentLine(verse));
    final text = tester.getRect(current);
    expect(text.intersect(pane), text);
    expect(row.intersect(pane), row);
    await tester.tap(current);
    await tester.pumpAndSettle();
    expect(player.lastSeek, const Duration(seconds: 30));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('lyrics share the stage on desktop, short and narrow screens',
      (tester) async {
    const locale = Locale('de');
    final l = await AppLocalizations.delegate.load(locale);
    await _mount(tester,
        scale: 2, locale: locale, showLyrics: true, reducedMotion: true);
    expect(find.byType(ArtworkAmbientBackground), findsOneWidget);
    expect(tester.widget<MusicVisualizer>(visual).surface, VisualSurface.stage);
    for (final size in [
      const Size(1280, 800),
      const Size(740, 320),
      const Size(568, 280),
      const Size(480, 320),
      const Size(320, 568),
      const Size(375, 812),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$size');
      final art = tester.getRect(visual);
      final lyrics = tester.getRect(timed);
      final row = tester.getRect(currentLine('Chorus'));
      final text = tester.getRect(find.text('Chorus'));
      expect(row.intersect(lyrics), row, reason: '$size: $lyrics');
      expect(text.intersect(lyrics), text, reason: '$size: $lyrics');
      expect(art.shortestSide, greaterThan(100));
      expect(lyrics.shortestSide, greaterThan(100));
      if (size.width > size.height) {
        expect(art.right, closeTo(lyrics.left, 1));
      } else {
        expect(art.bottom, closeTo(lyrics.top, 1));
      }
      expect(find.text(_first.title), findsOneWidget);
      expect(find.text(_first.artists.first.name), findsOneWidget);
      for (final label in [
        l.visualizerHideControls,
        l.visualizerHideLyrics,
        l.settingsTitle,
        l.trayPause,
        l.trayNext,
        l.trayPrevious,
      ]) {
        final button = find.byTooltip(label).hitTestable();
        expect(button, findsOneWidget, reason: '$size: $label');
        expect(tester.getSize(button).shortestSide, greaterThanOrEqualTo(48));
      }
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('transport, settings and focus work after hiding controls',
      (tester) async {
    var opened = false;
    final (player, _, _) =
        await _mount(tester, showLyrics: true, onSettings: () => opened = true);
    final initial = tester.state(timed);
    final size = tester.getSize(visual);
    await tester.tap(find.byTooltip('Settings'));
    expect(opened, isTrue);
    await tester.tap(find.byTooltip('Hide controls'));
    await tester.pumpAndSettle();
    expect(find.byType(IconButton), findsNothing);
    expect(find.text(_first.title), findsNothing);
    expect(tester.getSize(visual).height, greaterThan(size.height));
    expect(tester.state(timed), same(initial));
    await tester.tap(visual);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Pause'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
    await tester.pumpAndSettle();
    expect(find.byType(IconButton), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    for (final label in ['Pause', 'Next', 'Previous']) {
      await tester.tap(find.byTooltip(label));
      await tester.pump();
    }
    expect(player.calls, ['pause', 'next', 'previous']);
    expect(find.byType(PlayerProgressBar), findsOneWidget);
    player.mediaItem.add(null);
    await tester.pumpAndSettle();
    expect(timed, findsNothing);
    expect(find.byType(PlayerProgressBar), findsNothing);
    expect(find.text('Nothing playing'), findsOneWidget);
    await tester.tap(find.byTooltip('Next'));
    expect(player.calls, hasLength(3));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'only the stage toggles lyrics; saved timing drives focus and seek',
      (tester) async {
    final (player, lyrics, profiles) = await _mount(tester);
    expect(timed, findsNothing);
    await tester.tap(find.byTooltip('Show lyrics'));
    await tester.pumpAndSettle();
    expect(profiles.state[VisualSurface.stage].showLyrics, isTrue);
    expect(profiles.state[VisualSurface.player].showLyrics, isFalse);
    expect(profiles.state[VisualSurface.lyrics].showLyrics, isFalse);
    expect(currentLine('Chorus'), findsOneWidget);
    await tester.tap(find.text('Chorus').hitTestable());
    await tester.pumpAndSettle();
    expect(player.lastSeek, const Duration(seconds: 30));
    lyrics
        .replace(LyricsLoaded(lyrics.state.lyrics.copyWith(offset: 0), _first));
    await tester.pumpAndSettle();
    expect(currentLine('Intro'), findsOneWidget);
    (player.engine as TestPlayerEngine)
        .positions
        .add(const Duration(seconds: 49));
    await tester.pumpAndSettle();
    expect(currentLine('Verse'), findsOneWidget);
    await tester.tap(find.byTooltip('Hide lyrics'));
    await tester.pumpAndSettle();
    expect(timed, findsNothing);
    expect(profiles.state[VisualSurface.stage].showLyrics, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('plain scrolling, loading, absent and stale track states',
      (tester) async {
    final (player, lyrics, _) = await _mount(tester,
        size: const Size(320, 568), showLyrics: true, scale: 2);
    final doc = lyrics.state.lyrics;
    final plain = List.generate(40, (i) => 'Line $i').join('\n');
    lyrics.replace(LyricsLoaded(
        doc.copyWith(lyricsSynced: '', lyricsPlain: plain), _first));
    await tester.pumpAndSettle();
    expect(timed, findsNothing);
    final text = find.text(plain);
    final before = tester.getTopLeft(text);
    await tester.dragFrom(before + const Offset(24, 80), const Offset(0, -72));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(text).dy, lessThan(before.dy));
    player.setCurrentTrack(_second);
    await tester.pumpAndSettle();
    expect(find.text(_second.title), findsOneWidget);
    expect(text, findsNothing);
    lyrics.replace(LyricsLoaded(doc, _second)); // Wrong document for this id.
    await tester.pumpAndSettle();
    expect(timed, findsNothing);
    lyrics.replace(LyricsLoading(_second));
    await tester.pumpAndSettle();
    expect(find.text('Searching…'), findsOneWidget);
    lyrics.replace(LyricsNoPlugin(_second));
    await tester.pumpAndSettle();
    expect(find.text('No Lyrics Found'), findsOneWidget);
    final available = tester.getSize(visual);
    lyrics.replace(LyricsLoaded(
        doc.copyWith(mediaID: _second.id, lyricsSynced: '[00:00]New line'),
        _second));
    await tester.pumpAndSettle();
    expect(currentLine('New line'), findsOneWidget);
    expect(tester.getSize(visual).height, lessThan(available.height));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('stage effects let the artwork background show through',
      (tester) async {
    final (_, _, profiles) = await _mount(tester, size: const Size(375, 812));
    const surface = VisualSurface.stage;
    profiles.update(
        surface, profiles.state[surface].copyWith(style: VisualStyle.warp));
    await tester.pumpAndSettle();

    Future<void> checkCanvasAlpha() async {
      final canvas = find
          .descendant(of: visual, matching: find.byType(RepaintBoundary))
          .first;
      final boundary = tester.renderObject<RenderRepaintBoundary>(canvas);
      final alpha = await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final pixels = (await image.toByteData())!;
          return pixels.getUint8((4 * image.width + 4) * 4 + 3);
        } finally {
          image.dispose();
        }
      });
      expect(alpha, lessThan(64),
          reason: 'the canvas must not cover its backdrop');
    }

    await checkCanvasAlpha();
    await tester.tap(find.byTooltip('Hide controls'));
    await tester.pumpAndSettle();
    await checkCanvasAlpha();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the bare canvas fills the window; Enter restores the controls',
      (tester) async {
    const size = Size(375, 812);
    await _mount(tester, size: size);
    await tester.tap(find.byTooltip('Hide controls'));
    await tester.pumpAndSettle();
    expect(tester.getRect(visual), Offset.zero & size);
    expect(find.bySemanticsLabel(RegExp('Show controls')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'Android restores fullscreen on resume only while the stage owns it',
      (tester) async {
    const channel = MethodChannel('ls.bloomee/visualizer');
    final messenger = tester.binding.defaultBinaryMessenger;
    final changes = <bool>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'fullscreen') return null;
      changes.add(call.arguments as bool);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    void resume() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }

    await _mount(tester, androidDisplay: true);
    resume();
    await tester.pumpAndSettle();
    expect(changes, isEmpty);
    await tester.tap(find.byTooltip('Enter fullscreen'));
    await tester.pumpAndSettle();
    expect(changes, [true]);
    resume();
    await tester.pumpAndSettle();
    expect(changes, [true, true]);
    // The engine can resume just as the route is popped, before disposal.
    resume();
    Navigator.of(tester.element(visual)).pop();
    await tester.pumpAndSettle();
    resume();
    await tester.pumpAndSettle();
    expect(changes, [true, true, false]);
    expect(visual, findsNothing);
  });

  if (DesktopWindow.isSupported) {
    testWidgets('F11, hide, Escape and back unwind one layer at a time',
        (tester) async {
      final window = _Window();
      await _mount(tester, window: window);
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Exit fullscreen'), findsOneWidget);
      await tester.tap(visual);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Exit fullscreen'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Enter fullscreen'), findsOneWidget);
      expect(window.changes, [true, false]);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(visual, findsNothing);
    });

    testWidgets('repeated Escape during delayed entry only exits fullscreen',
        (tester) async {
      final window = _Window()..wait = Completer<void>();
      await _mount(tester, window: window, fromPlayer: true);
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(window.changes, [true]);
      window.wait!.complete();
      await tester.pumpAndSettle();
      expect(window.changes, [true, false]);
      expect(window.fullscreen, isFalse);
      expect(find.byTooltip('Enter fullscreen'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(visual, findsNothing);
    });

    testWidgets('restoration waits for an in-flight native fullscreen request',
        (tester) async {
      final window = _Window()..wait = Completer<void>();
      await _mount(tester, window: window);
      await tester.tap(find.byTooltip('Enter fullscreen'));
      await tester.pump();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(visual, findsNothing);
      expect(window.changes, [true]);
      window.wait!.complete();
      await tester.pumpAndSettle();
      expect(window.changes, [true, false]);
      expect(window.fullscreen, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('restores an initially fullscreen desktop on disposal',
        (tester) async {
      final window = _Window()..fullscreen = true;
      await _mount(tester, window: window);
      await tester.tap(find.byTooltip('Exit fullscreen'));
      await tester.pumpAndSettle();
      expect(window.fullscreen, isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(window.changes, [false, true]);
      expect(window.fullscreen, isTrue);
    });

    testWidgets('a rejected fullscreen request leaves a usable full window',
        (tester) async {
      final window = _Window()..reject = true;
      await _mount(tester, window: window);
      await tester.tap(find.byTooltip('Enter fullscreen'));
      await tester.pumpAndSettle();
      expect(visual, findsOneWidget);
      expect(find.byTooltip('Exit fullscreen'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(visual, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
