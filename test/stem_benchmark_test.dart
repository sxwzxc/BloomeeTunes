import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/di/service_locator.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/custom_switch.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/player_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/stem_expert_setting.dart';
import 'package:Bloomee/screens/screen/player_views/stem_benchmark_view.dart';
import 'package:Bloomee/services/stems/stem_benchmark.dart';
import 'package:Bloomee/services/stems/stem_model.dart';
import 'package:Bloomee/services/stems/stem_models.dart';
import 'package:Bloomee/services/stems/stem_service.dart';
import 'package:Bloomee/services/stems/stem_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/player_test_fixture.dart';

final _track = Track(
    id: 'local::bench',
    title: 'Private test song',
    artists: [],
    thumbnail: const Artwork(url: '', layout: ImageLayout.square),
    isExplicit: false,
    durationMs: BigInt.from(1000));
const _foreign = Track(
    id: 'remote::unsupported',
    title: 'Network track',
    artists: [],
    thumbnail: Artwork(url: '', layout: ImageLayout.square),
    isExplicit: false);
const _bridge = MethodChannel('ls.bloomee/stem_benchmark');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Windows benchmark does not require the mobile foreground bridge',
      () async {
    if (!Platform.isWindows) return;
    final fixture = await _Fixture.create(windows: true, registerBridge: false);
    addTearDown(fixture.close);
    final report = await fixture.testModes({StemBenchmarkMode.cpu2});
    expect(report.status, 'completed');
    expect(report.results.single.status, 'ok');
    expect((jsonDecode(report.toJson()) as Map)['foregroundOnly'], isFalse);
  });

  test('reports a failed accelerator alongside completed CPU passes', () async {
    final fixture = await _Fixture.create();
    addTearDown(fixture.close);
    final report = await fixture.testModes({
      StemBenchmarkMode.cpu2,
      StemBenchmarkMode.webGpu,
      StemBenchmarkMode.cpu4
    }, passes: 2);
    expect(report.status, 'partial');
    expect(report.results.map((r) => r.status), ['ok', 'backend', 'ok']);
    expect(
        report.results.first.samples.map((s) => s['realTimeFactor']), [2, 1]);
    final json = report.toJson();
    final decoded = jsonDecode(json) as Map<String, dynamic>;
    expect(decoded['device']['model'], 'Test Phone');
    expect(decoded['device']['vulkanAdapters'][0]['name'], 'Test GPU');
    expect(decoded['results'][0]['timingSummary']['reusedSessionMedianUs'],
        1000000);
    expect(decoded['results'][0]['conditionsBefore']['playerPlaying'], isTrue);
    expect(json, isNot(contains(_track.title)));
    expect(json, isNot(contains(fixture.original.path)));
    expect(fixture.workDirectories.every((work) => !work.existsSync()), isTrue);
    expect(fixture.released, 1);
    expect((await fixture.service.stats()).tracks, 0);
    expect(await fixture.original.readAsBytes(), [1, 2, 3]);
    expect(fixture.service.lastBenchmarkReport, same(report));
  });

  test('backgrounding stops the active mode and preserves a partial report',
      () async {
    final fixture = await _Fixture.create(blockedMode: StemBenchmarkMode.cpu4);
    addTearDown(fixture.close);
    final run = fixture.testModes({
      StemBenchmarkMode.cpu2,
      StemBenchmarkMode.cpu4,
      StemBenchmarkMode.cpu6
    });
    await fixture.waiting.future;
    await expectLater(
        fixture.testModes({StemBenchmarkMode.cpu2}),
        throwsA(isA<StemBenchmarkFailure>()
            .having((error) => error.code, 'code', 'busy')));
    fixture.service.didChangeAppLifecycleState(AppLifecycleState.hidden);
    await fixture.cancelling.future;
    expect(fixture.released, 0);
    expect(fixture.workDirectories.last.existsSync(), isTrue);
    fixture.exited.complete();

    final report = await run;
    expect(report.status, 'background');
    expect(report.results.map((result) => result.mode),
        [StemBenchmarkMode.cpu2, StemBenchmarkMode.cpu4]);
    expect(report.results.first.samples.length, 1);
    expect(report.results.last.status, 'cancelled');
    expect(fixture.released, 1);
    expect(fixture.workDirectories.last.existsSync(), isFalse);
    expect((await fixture.service.stats()).tracks, 0);
  });

  test(
      'QNN candidates are platform-gated and a denied backend does not block CPU',
      () async {
    const qnn = {StemBenchmarkMode.qnnGpu, StemBenchmarkMode.qnnHtp};
    expect(
        StemBenchmarkMode.forPlatform(ios: true, qnn: qnn)
            .where((mode) => mode.isQnn),
        isEmpty);
    expect(
        StemBenchmarkMode.forPlatform(ios: false).where((mode) => mode.isQnn),
        isEmpty);
    expect(
        StemBenchmarkMode.forPlatform(ios: false, qnn: qnn)
            .where((mode) => mode.isQnn),
        qnn.toList());
    final fixture = await _Fixture.create();
    addTearDown(fixture.close);
    final report = await fixture.testModes({
      StemBenchmarkMode.qnnGpu,
      StemBenchmarkMode.qnnHtp,
      StemBenchmarkMode.cpu1
    });
    expect(fixture.qnnRequests, ['qnnGpu', 'qnnHtp']);
    expect(
        fixture.workDirectories.map(
            (directory) => directory.uri.pathSegments.reversed.skip(1).first),
        ['qnnGpu', 'cpu1']);
    expect(
        report.results.map((result) => result.status), ['ok', 'backend', 'ok']);
    final json = jsonDecode(report.toJson()) as Map<String, dynamic>;
    expect(json['results'][0]['backendOptions']['qnnBackend'], 'gpu');
    expect(json['results'][1]['backendOptions']['qnnBackend'], 'htp');
    expect(json['results'][2]['requestedThreads'], 1);
  });

  for (final size in [const Size(375, 812), const Size(740, 400)]) {
    testWidgets('automatic controls and expert benchmark navigation at $size',
        (tester) async {
      final fixture = (await tester.runAsync(_Fixture.create))!;
      addTearDown(fixture.close);
      final previous = ServiceLocator.stemService;
      ServiceLocator.stemService = fixture.service;
      addTearDown(() => ServiceLocator.stemService = previous);
      final player = TestMusicPlayer(stemService: fixture.service);
      addTearDown(player.closeStreams);
      final cubit = BloomeePlayerCubit(player);
      addTearDown(cubit.close);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final light = size.width < 500;
      tester.platformDispatcher.platformBrightnessTestValue =
          light ? Brightness.dark : Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

      await tester.pumpWidget(BlocProvider.value(
        value: cubit,
        child: MaterialApp(
          theme: AppTheme().lightThemeData,
          darkTheme: AppTheme().defaultThemeData,
          themeMode: light ? ThemeMode.light : ThemeMode.dark,
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(1.5),
                  disableAnimations: true),
              child: child!),
          home: const PlayerSettings(),
        ),
      ));
      Future<void> finishFrame() async {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 350));
      }

      await finishFrame();
      final strings =
          AppLocalizations.of(tester.element(find.byType(PlayerSettings)))!;
      final master =
          find.widgetWithText(SettingToggleTile, strings.stemAutoSeparate);
      final child =
          find.widgetWithText(SettingToggleTile, strings.stemAutoLookahead);
      final benchmark = find.text(strings.stemBenchmarkTitle);
      await tester.scrollUntilVisible(find.text(strings.stemSeparate), 140);
      await finishFrame();
      await tester.scrollUntilVisible(master, 140);

      Future<void> toggle(Finder row) async {
        final control =
            find.descendant(of: row, matching: find.byType(BloomeeSwitch));
        await tester.ensureVisible(control);
        await tester.pumpAndSettle();
        await tester.tap(control);
        await finishFrame();
      }

      expect(tester.widget<SettingToggleTile>(master).value, isFalse);
      expect(tester.widget<SettingToggleTile>(master).subtitle,
          strings.stemAutoSeparateDescription);
      expect(child, findsNothing);
      expect(benchmark, findsNothing);
      await toggle(master);
      expect(fixture.service.automation.value.enabled, isTrue);
      expect(child, findsOneWidget);
      expect(tester.widget<SettingToggleTile>(child).value, isTrue);
      expect(tester.widget<SettingToggleTile>(child).subtitle,
          strings.stemAutoLookaheadDescription);
      await toggle(child);
      await toggle(master);
      expect(child, findsNothing);
      await toggle(master);
      expect(tester.widget<SettingToggleTile>(child).value, isFalse);

      Future<void> open(Finder row) async {
        await tester.scrollUntilVisible(row, 140);
        await tester.pumpAndSettle();
        await tester.tap(row.hitTestable());
        await tester.pump();
        await finishFrame();
        await finishFrame();
      }

      await open(find.widgetWithText(SettingNavTile, strings.stemExpertSettings));
      expect(find.byType(StemExpertSettings), findsOneWidget);
      await open(find.widgetWithText(SettingNavTile, strings.stemBenchmarkTitle));
      expect(find.byType(StemBenchmarkView), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('chooses a playlist song and copies a report at $size',
        (tester) async {
      final fixture = (await tester.runAsync(_Fixture.create))!;
      addTearDown(fixture.close);
      String? copied;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = call.arguments['text'] as String;
        }
        return null;
      });
      addTearDown(() =>
          messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(
            brightness:
                size.width < size.height ? Brightness.dark : Brightness.light),
        locale: const Locale('zh'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(2),
                disableAnimations: true),
            child: child!),
        home: StemBenchmarkView(
            service: fixture.service,
            isPlaying: () => false,
            loadPlaylists: () async => [
                  (title: 'Test playlist', load: () async => [_track, _foreign])
                ]),
      ));
      await tester.pumpAndSettle();
      final l10n =
          AppLocalizations.of(tester.element(find.byType(StemBenchmarkView)))!;
      await tester.tap(find.byKey(const ValueKey('stem-benchmark-track')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test playlist'));
      await tester.pumpAndSettle();
      expect(find.text(_foreign.title), findsNothing);
      await tester.tap(find.text(_track.title));
      await tester.pumpAndSettle();
      final start = find.byKey(const ValueKey('stem-benchmark-start'));
      await tester.scrollUntilVisible(start, 180);
      await tester.runAsync(() => tester.tap(start));
      final copy = find.widgetWithText(OutlinedButton, l10n.stemBenchmarkCopy);
      for (var i = 0;
          i < 80 && fixture.service.lastBenchmarkReport == null;
          i++) {
        await tester.pump(const Duration(milliseconds: 16));
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)));
      }
      expect(fixture.service.lastBenchmarkReport?.status, 'completed');
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(copy, 180);
      await tester.ensureVisible(copy);
      await tester.pumpAndSettle();
      expect(copy.hitTestable(), findsOneWidget);
      await tester.tap(copy);
      await tester.pumpAndSettle();
      expect((jsonDecode(copied!) as Map)['requestedModesInOrder'],
          ['cpu2', 'cpu4']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}

class _Fixture implements StemRunner, StemBenchmarkRunner, StemModel {
  final Directory dir;
  final File original;
  final StemBenchmarkMode? blockedMode;
  final waiting = Completer<void>();
  final cancelling = Completer<void>();
  final exited = Completer<void>();
  final workDirectories = <Directory>[];
  final qnnRequests = <String>[];
  late final StemService service;
  String? _id;
  bool _cancelled = false;
  int released = 0;

  _Fixture(this.dir, this.original, this.blockedMode);

  static Future<_Fixture> create({
    StemBenchmarkMode? blockedMode,
    bool windows = false,
    bool registerBridge = true,
  }) async {
    final dir = await Directory.systemTemp.createTemp('bloomee_benchmark_');
    final file = await File.fromUri(dir.uri.resolve('private.flac'))
        .writeAsBytes([1, 2, 3]);
    final fixture = _Fixture(dir, file, blockedMode);
    fixture.service = StemService(
        sources: _TestSource(fixture),
        runner: fixture,
        model: fixture,
        store: StemStore(dir.path),
        windows: windows);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    if (registerBridge) {
      messenger.setMockMethodCallHandler(
          _bridge,
          (call) async => switch (call.method) {
                'begin' => true,
                'end' => null,
                'prepareQnn' => fixture._prepareQnn(call.arguments as String),
                'device' => {
                    'model': 'Test Phone',
                    'vulkanAdaptersJson': '[{"name":"Test GPU"}]'
                  },
                'conditions' => {'thermalStatus': 0},
                _ => throw MissingPluginException(call.method),
              });
      addTearDown(() => messenger.setMockMethodCallHandler(_bridge, null));
    }
    await fixture.service.initialize();
    return fixture;
  }

  Future<StemBenchmarkReport> testModes(Set<StemBenchmarkMode> modes,
          {int passes = 1}) =>
      service.runBenchmark(_track,
          modes: modes,
          passes: passes,
          progress: (_) {},
          isPlaying: () => true);

  bool _prepareQnn(String backend) {
    qnnRequests.add(backend);
    return backend == 'qnnGpu';
  }

  Future<void> close() async {
    if (!exited.isCompleted) exited.complete();
    await service.dispose();
    await dir.delete(recursive: true);
  }

  @override
  void begin(String jobId) {
    expect(_id, isNull);
    _id = jobId;
    _cancelled = false;
  }

  @override
  Future<void> finish(String jobId) async {
    expect(jobId, _id);
    _id = null;
  }

  @override
  bool wasCancelled(String jobId) => _cancelled;

  @override
  Future<void> cancel(String jobId) async {
    _cancelled = true;
    if (!cancelling.isCompleted) cancelling.complete();
  }

  @override
  Future<void> releaseIdleSession() async {}

  @override
  Future<String> fingerprint(String jobId, File input,
          StemCancellation cancellation, StemProgress progress) async =>
      '0' * 64;

  @override
  Future<File> prepare(
          Directory work, String jobId, StemCancellation token) async =>
      original;

  @override
  Future<void> benchmark(
      {required String jobId,
      required File input,
      required File model,
      required Directory work,
      required StemBenchmarkMode mode,
      required int passes,
      required StemProgress progress,
      required void Function(Map<String, Object?>) sample}) async {
    expect(input.path, original.path);
    expect(jobId, _id);
    workDirectories.add(work);
    if (mode == StemBenchmarkMode.webGpu) {
      throw const StemBenchmarkFailure('backend');
    }
    if (mode == blockedMode) {
      waiting.complete();
      await exited.future;
      if (_cancelled) throw const StemBenchmarkFailure('cancelled');
    }
    await File.fromUri(work.uri.resolve('temporary.flac')).writeAsBytes([1]);
    for (var pass = 1; pass <= passes; pass++) {
      progress(StemPhase.separating, 1, 2);
      sample({
        'pass': pass,
        'reusedSession': pass > 1,
        'frames': 44100,
        'outputRate': 44100,
        'nativeElapsedUs': pass == 1 ? 2000000 : 1000000
      });
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestSource implements StemSourceAccess {
  final _Fixture owner;
  _TestSource(this.owner);

  @override
  bool supports(Track track) => track.id == _track.id;

  @override
  Future<StemSource?> lookup(Track track) async => supports(track)
      ? StemSource(track.id, owner.original.uri, 'version-a', 3)
      : null;

  @override
  Future<PreparedStemInput> prepare(
          StemSource source,
          Directory work,
          String jobId,
          StemCancellation cancellation,
          StemProgress progress) async =>
      PreparedStemInput(owner.original, release: () async {
        owner.released++;
      });

  @override
  Future<void> cancel(String jobId) async {}
}
