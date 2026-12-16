import 'dart:async';

import 'package:Bloomee/blocs/local_music/cubit/local_music_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/routes/app_router.dart';
import 'package:Bloomee/screens/screen/home_views/setting_view.dart';
import 'package:Bloomee/screens/screen/local_music_screen.dart';
import 'package:Bloomee/screens/widgets/global_footer.dart';
import 'package:Bloomee/services/ios_music_library.dart';
import 'package:Bloomee/services/local_music_scan_scope.dart';
import 'package:Bloomee/services/local_music_service.dart';
import 'package:Bloomee/src/rust/api/plugin/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _HiddenMiniPlayer extends Cubit<MiniPlayerState>
    implements MiniPlayerCubit {
  _HiddenMiniPlayer() : super(const MiniPlayerState.hidden());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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

  testWidgets('iOS offers direct song import alongside folder and scan actions',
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
    expect(
        tester.getTopLeft(addSongs).dy, lessThan(tester.getTopLeft(empty).dy));
    expect(
        tester.getTopLeft(addFolder).dy, lessThan(tester.getTopLeft(empty).dy));
    expect(tester.getTopLeft(scan).dy, lessThan(tester.getTopLeft(empty).dy));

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
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    final importInbox = find.text('Import from Inbox');
    expect(importInbox, findsOneWidget);
    await tester.tap(importInbox);
    await tester.pumpAndSettle();
    expect(pickerCalls, ['importFiles', 'importInbox']);
    expect(service.scans, 3);
    expect(tester.takeException(), isNull);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets('the last bottom tab opens the full settings page',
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
        BlocProvider.value(value: local),
        BlocProvider<MiniPlayerCubit>.value(value: mini),
        BlocProvider.value(value: overlay),
      ],
      child: MaterialApp.router(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: AppRouter.globalRouter,
      ),
    ));
    await tester.pumpAndSettle();
    final nav = find.byType(HorizontalNavBar);
    expect(find.byType(LocalMusicScreen), findsOneWidget);
    expect(find.byTooltip('Settings'), findsOneWidget,
        reason: 'only the tab should offer settings');
    expect(find.byTooltip('Offline'), findsNothing);

    await tester
        .tap(find.descendant(of: nav, matching: find.byTooltip('Settings')));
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
  _LocalMusicIndex({required this.autoScan});

  final bool autoScan;
  int scans = 0;
  Completer<List<Track>>? nextScan;

  @override
  Future<bool> getAutoScan() async => autoScan;

  @override
  Future<bool> hasScanPermission() async => true;

  @override
  Future<bool> ensureScanPermission() async => true;

  @override
  Future<List<Track>> getLocalTracks() async => [];

  @override
  Future<List<String>> getFolders() async => [];

  @override
  Future<List<Track>> scanAndPersist() async {
    scans++;
    final pending = nextScan;
    nextScan = null;
    if (pending != null) return pending.future;
    return [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
