import 'dart:async';

import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/local_music/cubit/local_music_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/core/constants/sentinel_values.dart';
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/routes/app_router.dart';
import 'package:Bloomee/screens/screen/home_views/setting_view.dart';
import 'package:Bloomee/screens/screen/local_music_screen.dart';
import 'package:Bloomee/screens/screen/player_screen.dart';
import 'package:Bloomee/screens/widgets/global_footer.dart';
import 'package:Bloomee/screens/widgets/mini_player_widget.dart';
import 'package:Bloomee/screens/widgets/song_tile.dart';
import 'package:Bloomee/services/ios_music_library.dart';
import 'package:Bloomee/services/local_music_scan_scope.dart';
import 'package:Bloomee/services/local_music_service.dart';
import 'package:Bloomee/src/rust/api/plugin/models.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:path/path.dart' as p;
import 'package:responsive_framework/responsive_framework.dart';

import 'support/player_test_fixture.dart';

class _HiddenMiniPlayer extends Cubit<MiniPlayerState>
    implements MiniPlayerCubit {
  _HiddenMiniPlayer() : super(const MiniPlayerState.hidden());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SelectableLocalPlayer extends TestMusicPlayer {
  _SelectableLocalPlayer() {
    setCurrentTrack(trackNull);
  }

  final selectedIds = <String>[];
  int pauseCalls = 0;

  @override
  Future<void> pause() async {
    pauseCalls++;
  }

  @override
  Future<void> loadPlaylist(Playlist playlist,
      {int idx = 0, bool doPlay = false, bool shuffling = false}) async {
    final track = playlist.tracks[idx];
    selectedIds.add(track.id);
    isResolving.add(true);
    setCurrentTrack(track);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('an empty saved library does not trigger an unrequested startup scan',
      () async {
    final service = _LocalMusicIndex(autoScan: false);
    final cubit = LocalMusicCubit(service: service);
    addTearDown(cubit.close);

    await cubit.load(atStartup: true);
    expect(cubit.state, isA<LocalMusicLoaded>());
    expect(service.scans, 0);

    await cubit.scan();
    expect(service.scans, 1);
  });

  test('explicit startup opt-in scans once', () async {
    final service = _LocalMusicIndex(autoScan: true);
    final cubit = LocalMusicCubit(service: service);
    addTearDown(cubit.close);

    await cubit.load(atStartup: true);
    expect(cubit.state, isA<LocalMusicLoaded>());
    expect(service.scans, 1);
  });

  test('a folder picker request waits for a running background scan', () async {
    final gate = Completer<List<Track>>();
    final service = _LocalMusicIndex(autoScan: true)..nextScan = gate;
    final cubit = LocalMusicCubit(service: service);
    addTearDown(cubit.close);
    final states = <LocalMusicState>[];
    final subscription = cubit.stream.listen(states.add);
    addTearDown(subscription.cancel);
    final pickerCalls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(IosMusicLibrary.channel, (call) async {
      pickerCalls.add(call);
      return {'id': 'FOLDER-ID'};
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(IosMusicLibrary.channel, null));

    final background = cubit.scan(quiet: true);
    final relink = cubit.relinkIosFolder('bloomee-ios://folder-id/Music');
    expect(pickerCalls, isEmpty);
    gate.complete([]);
    await Future.wait([background, relink]);

    expect(pickerCalls.single.method, 'linkFolder');
    expect(pickerCalls.single.arguments, {'id': 'FOLDER-ID'});
    expect(service.scans, 2);
    expect(states.whereType<LocalMusicScanning>(), hasLength(1));
    expect(cubit.state, isA<LocalMusicLoaded>());
  });

  test('Scan Now shows and joins a running background scan', () async {
    final gate = Completer<List<Track>>();
    final service = _LocalMusicIndex(autoScan: true)..nextScan = gate;
    final cubit = LocalMusicCubit(service: service);
    addTearDown(cubit.close);
    await cubit.load();

    final background = cubit.scan(quiet: true);
    final manual = cubit.scan();
    expect(cubit.state, isA<LocalMusicScanning>());
    gate.complete([]);
    await Future.wait([background, manual]);

    expect(service.scans, 1);
    expect(cubit.state, isA<LocalMusicLoaded>());
  });

  test('rejected iOS copies report failure without rescanning the library',
      () async {
    final service = _LocalMusicIndex(autoScan: false);
    final cubit = LocalMusicCubit(service: service);
    addTearDown(cubit.close);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(IosMusicLibrary.channel, (_) async {
      return {'imported': 0, 'duplicate': 0, 'failed': 1};
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(IosMusicLibrary.channel, null));

    await cubit.load();
    final result = await cubit.importIos(folder: false);
    expect(result?['failed'], 1);
    expect(service.scans, 0);
    expect(cubit.state, isA<LocalMusicLoaded>());
  });

  testWidgets('an empty iOS library offers direct import, folders and scan',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = _LocalMusicIndex(autoScan: false);
    final cubit = _FolderActionCubit(service);
    addTearDown(cubit.close);
    final pickerCalls = <String>[];
    final files = Completer<Map<String, int>>();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(IosMusicLibrary.channel, (call) async {
      pickerCalls.add(call.method);
      if (call.method == 'importFiles') return files.future;
      return {'imported': 2, 'duplicate': 0, 'failed': 0};
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(IosMusicLibrary.channel, null));
    await cubit.load();

    await tester.pumpWidget(BlocProvider<LocalMusicCubit>.value(
      value: cubit,
      child: const MaterialApp(
        locale: Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: LocalMusicScreen(),
      ),
    ));
    await tester.pumpAndSettle();

    final addSongs = find.text('Add Songs');
    final addFolder = find.text('Add Music Folder');
    final scan = find.text('Scan Now');
    final empty = find.text('No local music found');
    expect(tester.getTopLeft(addSongs).dy,
        greaterThan(tester.getTopLeft(empty).dy));
    expect(tester.getTopLeft(addFolder).dy,
        greaterThan(tester.getTopLeft(empty).dy));
    expect(
        tester.getTopLeft(scan).dy, greaterThan(tester.getTopLeft(empty).dy));

    await tester.tap(addSongs);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    files.complete({'imported': 2, 'duplicate': 0, 'failed': 0});
    await tester.pumpAndSettle();
    expect(pickerCalls, ['importFiles']);
    expect(service.scans, 1);

    await tester.tap(addFolder);
    expect(cubit.picks, 1);
    await tester.tap(scan);
    await tester.pumpAndSettle();
    expect(service.scans, 2);

    // The fallback starts a local import without presenting a file picker.
    await tester.tap(find.byTooltip('More Options'));
    await tester.pumpAndSettle();
    final importInbox = find.text('Import from Inbox');
    expect(importInbox, findsOneWidget);
    await tester.tap(importInbox);
    await tester.pumpAndSettle();
    expect(pickerCalls, ['importFiles', 'importInbox']);
    expect(service.scans, 3);
    expect(tester.takeException(), isNull);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets('a populated library keeps source actions in the overflow menu',
      (tester) async {
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = defaultTargetPlatform == TargetPlatform.windows
        ? const Size(900, 375)
        : const Size(375, 700);
    addTearDown(tester.view.reset);
    const track = Track(
      id: 'library-song',
      title: 'Evening Song',
      artists: [],
      thumbnail: Artwork(url: '', layout: ImageLayout.square),
      isExplicit: false,
    );
    const folderName = 'Example Music';
    final folder = ios
        ? 'bloomee-ios://folder-id/Example%20Music'
        : p.join('music', folderName);
    final service = _LocalMusicIndex(
      autoScan: false,
      tracks: [track],
      folders: [folder],
    );
    final cubit = _FolderActionCubit(service);
    final player = TestMusicPlayer();
    final playerCubit = BloomeePlayerCubit(player);
    addTearDown(cubit.close);
    addTearDown(() async {
      await playerCubit.close();
      await player.closeStreams();
    });
    await cubit.load();

    await tester.pumpWidget(MultiBlocProvider(
      providers: [
        BlocProvider<LocalMusicCubit>.value(value: cubit),
        BlocProvider.value(value: playerCubit),
      ],
      child: MaterialApp(
        locale: const Locale('en'),
        theme: ThemeData.dark(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(2),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: const LocalMusicScreen(),
      ),
    ));
    await tester.pumpAndSettle();

    final more = find.descendant(
      of: find.byType(SliverAppBar),
      matching: find.byTooltip('More Options'),
    );
    const actions = [
      'Add Songs',
      'Add Music Folder',
      'Scan Now',
      'Music Folders'
    ];
    void expectNoSourceActions() {
      for (final label in [...actions, folderName]) {
        expect(find.text(label), findsNothing);
        expect(find.byTooltip(label), findsNothing);
      }
    }

    Future<void> choose(String label) async {
      await tester.tap(more);
      await tester.pumpAndSettle();
      final item = find.text(label);
      await tester.ensureVisible(item);
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    expect(find.text('Songs'), findsOneWidget);
    expect(find.text(track.title), findsOneWidget);
    expectNoSourceActions();
    expect(tester.getCenter(more).dx,
        greaterThan(tester.getCenter(find.byTooltip('Search')).dx));

    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'not in the song list');
    await tester.pumpAndSettle();
    expect(find.text('No tracks found matching your search.'), findsOneWidget);
    expectNoSourceActions();
    await tester.tap(find.byTooltip('Close search'));
    await tester.pumpAndSettle();

    if (ios) {
      final calls = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(IosMusicLibrary.channel, (call) async {
        calls.add(call.method);
        return {'imported': 0, 'duplicate': 0, 'failed': 0};
      });
      addTearDown(() =>
          messenger.setMockMethodCallHandler(IosMusicLibrary.channel, null));
      await choose('Add Songs');
      expect(calls, ['importFiles']);
    }
    await choose('Add Music Folder');
    expect(cubit.picks, 1);
    await choose('Scan Now');
    expect(service.scans, 1);
    await choose('Music Folders');
    expect(find.text(folderName), findsOneWidget);
    await tester.tap(find.byTooltip('Remove folder'));
    await tester.pumpAndSettle();
    expect(service.folders, isEmpty);
    expect(find.text(folderName), findsNothing);
    expect(find.text('Music Folders'), findsOneWidget);
    Navigator.of(tester.element(find.text('Music Folders'))).pop();
    await tester.pumpAndSettle();
    expectNoSourceActions();

    service.tracks = [];
    await cubit.load();
    await tester.pumpAndSettle();
    expect(find.text('Add Music Folder'), findsOneWidget);
    expect(find.text('Scan Now'), findsOneWidget);
    expect(find.text('Add Songs'), ios ? findsOneWidget : findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
        TargetPlatform.windows,
      }));

  final reduceMotion = ValueVariant<bool>({false, true});
  testWidgets('a quick mini player tap opens playback without changing songs',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 812);
    tester.view.padding = const FakeViewPadding(top: 47);
    tester.view.viewPadding = tester.view.padding;
    addTearDown(tester.view.reset);
    final tracks = List.generate(
      20,
      (index) => Track(
        id: 'song-$index',
        title: 'Song ${index.toString().padLeft(2, '0')}',
        artists: [],
        thumbnail: const Artwork(url: '', layout: ImageLayout.square),
        isExplicit: false,
      ),
    );
    final local = LocalMusicCubit(
        service: _LocalMusicIndex(autoScan: false, tracks: tracks));
    final player = _SelectableLocalPlayer();
    final cubit = BloomeePlayerCubit(player);
    final mini = MiniPlayerCubit(playerCubit: cubit);
    final overlay = PlayerOverlayCubit();
    addTearDown(() async {
      await local.close();
      await mini.close();
      await overlay.close();
      await cubit.close();
      await player.closeStreams();
    });
    await local.load();
    final router = AppRouter.globalRouter..go('/LocalMusic');
    await tester.pumpWidget(MultiBlocProvider(
      providers: [
        BlocProvider.value(value: local),
        BlocProvider.value(value: cubit),
        BlocProvider.value(value: mini),
        BlocProvider.value(value: overlay),
        BlocProvider<LibraryItemsCubit>(create: (_) => TestLibraryCubit()),
        BlocProvider<SettingsCubit>(create: (_) => TestSettingsCubit()),
        BlocProvider(create: (_) => VisualizerCubit(null)),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => ResponsiveBreakpoints.builder(
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: reduceMotion.currentValue!,
            ),
            child: child!,
          ),
          breakpoints: const [
            Breakpoint(start: 0, end: 800, name: MOBILE),
            Breakpoint(start: 801, end: double.infinity, name: DESKTOP),
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final rows = find.byType(SongCardWidget);
    final songs = find.byType(LocalMusicScreen);
    final toolbar = tester.widget<SliverAppBar>(find.descendant(
      of: songs, matching: find.byType(SliverAppBar),
    ));
    expect(toolbar.backgroundColor, Colors.transparent);
    expect(toolbar.forceMaterialTransparency, isTrue);
    expect(toolbar.scrolledUnderElevation, 0);
    final scrollable =
        find.descendant(of: songs, matching: find.byType(Scrollable));
    final scroll = tester.state<ScrollableState>(scrollable).position;
    expect(tester.getTopLeft(scrollable).dy, 0);
    expect(tester.getTopLeft(find.byTooltip('Search')).dy,
        greaterThanOrEqualTo(47));
    final firstRow = tester.getTopLeft(rows.first).dy;
    scroll.jumpTo(firstRow - 12);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(rows.first).dy, closeTo(12, 1));
    scroll.jumpTo(0);
    await tester.pumpAndSettle();

    final first = rows.hitTestable().first;
    final selected = tester.widget<SongCardWidget>(first).song.id;
    await tester.tap(first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(player.selectedIds, [selected]);
    expect(find.byType(MiniPlayerCard), findsOneWidget);
    expect(mini.state.isResolving, isTrue);

    final footer = tester.getRect(find.byType(MiniPlayerWidget));
    final behind = Iterable<int>.generate(rows.evaluate().length)
        .map(rows.at)
        .firstWhere((row) => footer.contains(tester.getCenter(row)));
    expect(tester.widget<SongCardWidget>(behind).song.id, isNot(selected));
    await tester.tapAt(tester.getCenter(behind));
    expect(player.selectedIds, [selected],
        reason: 'a tap in the incoming mini player must never hit a song row');
    expect(overlay.state, isTrue);
    player.isResolving.add(false);
    await tester.pumpAndSettle();
    expect(find.byType(AudioPlayerView).hitTestable(), findsOneWidget);
    expect(player.currentTrackInfo.id, selected);

    overlay.hidePlayer();
    // Once visible again, the mini player's playing wave ticks indefinitely.
    for (var frame = 0; frame < 26; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.byType(AudioPlayerView), findsNothing);
    await tester.tap(find.descendant(
      of: find.byType(MiniPlayerCard),
      matching: find.byIcon(FontAwesome.pause_solid),
    ));
    expect(player.pauseCalls, 1);
    expect(overlay.state, isFalse,
        reason: 'nested playback controls still win');
    await tester.pumpWidget(const SizedBox());
  }, variant: reduceMotion);

  testWidgets('the Songs tab comes first and Settings remains a tab',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final local = LocalMusicCubit(service: _LocalMusicIndex(autoScan: false));
    final mini = _HiddenMiniPlayer();
    final overlay = PlayerOverlayCubit();
    addTearDown(local.close);
    addTearDown(mini.close);
    addTearDown(overlay.close);
    await local.load();

    await tester.pumpWidget(MultiBlocProvider(
      providers: [
        BlocProvider<SettingsCubit>(create: (_) => TestSettingsCubit()),
        BlocProvider.value(value: local),
        BlocProvider<MiniPlayerCubit>.value(value: mini),
        BlocProvider.value(value: overlay),
      ],
      child: MaterialApp.router(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: AppRouter.globalRouter,
      ),
    ));
    await tester.pumpAndSettle();
    final nav = find.byType(HorizontalNavBar);
    final labels = await AppLocalizations.delegate.load(const Locale('zh'));
    expect(find.byType(LocalMusicScreen), findsOneWidget);
    expect(find.descendant(of: nav, matching: find.byTooltip('\u6b4c\u66f2')),
        findsOneWidget);
    expect(find.text('\u6b4c\u66f2'), findsNWidgets(2));
    expect(find.byTooltip('\u672c\u5730'), findsNothing);
    expect(find.byTooltip(labels.settingsTitle), findsOneWidget,
        reason: 'only the tab should offer settings');
    expect(find.byTooltip('Offline'), findsNothing);

    await tester.tap(find.descendant(
        of: nav, matching: find.byTooltip(labels.settingsTitle)));
    await tester.pumpAndSettle();

    expect(find.byType(SettingsView), findsOneWidget);
    expect(nav, findsOneWidget,
        reason: 'settings is a tab, not a pushed route');
    expect(find.byType(BackButton), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  test('scan exclusions cover descendants without excluding siblings', () {
    final scope = LocalMusicScanScope(
      included: ['/music', '/music/voice/explicitly-included'],
      excluded: ['/music/voice'],
      paths: p.posix,
    );
    expect(scope.includesFile('/music/voice/explicitly-included/test.mp3'),
        isFalse);
    expect(scope.includesFile('/music/voiceover/test.mp3'), isTrue);
    expect(scope.includesFile('/music-backup/test.mp3'), isFalse);
  });

  test('without include rules, only excluded folders are skipped', () {
    final scope = LocalMusicScanScope(
      included: [],
      excluded: [r'C:\Audio\Recordings'],
      paths: p.windows,
    );
    expect(scope.includesFile(r'c:\audio\RECORDINGS\test.wav'), isFalse);
    expect(scope.includesFile(r'C:\Audio\Recordings 2020\test.wav'), isTrue);
    expect(scope.includesFile(r'D:\Other\test.wav'), isTrue);
  });
}

class _FolderActionCubit extends LocalMusicCubit {
  _FolderActionCubit(LocalMusicService service) : super(service: service);

  int picks = 0;

  @override
  Future<void> addFolderViaPicker({bool excluded = false}) async {
    picks++;
  }
}

class _LocalMusicIndex implements LocalMusicService {
  _LocalMusicIndex(
      {required this.autoScan,
      this.tracks = const [],
      this.folders = const []});

  final bool autoScan;
  List<Track> tracks;
  List<String> folders;
  int scans = 0;
  Completer<List<Track>>? nextScan;

  @override
  Future<bool> getAutoScan() async => autoScan;

  @override
  Future<bool> hasScanPermission() async => true;

  @override
  Future<bool> ensureScanPermission() async => true;

  @override
  Future<List<Track>> getLocalTracks() async => tracks;

  @override
  Future<List<String>> getFolders() async => folders;

  @override
  Future<void> removeFolder(String path, {bool excluded = false}) async {
    folders = folders.where((folder) => folder != path).toList();
  }

  @override
  Future<List<Track>> scanAndPersist() async {
    scans++;
    final pending = nextScan;
    nextScan = null;
    if (pending != null) return pending.future;
    return tracks;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
