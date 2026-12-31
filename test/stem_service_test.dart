import 'dart:async';
import 'dart:io';

import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/stem_expert_setting.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/global_db.dart';
import 'package:Bloomee/services/ios_music_library.dart';
import 'package:Bloomee/services/stems/local_stem_source.dart';
import 'package:Bloomee/services/stems/stem_inference.dart';
import 'package:Bloomee/services/stems/stem_model.dart';
import 'package:Bloomee/services/stems/stem_models.dart';
import 'package:Bloomee/services/stems/stem_platform_policy.dart';
import 'package:Bloomee/services/stems/stem_service.dart';
import 'package:Bloomee/services/stems/stem_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';

import 'support/isar_test_support.dart';

const _jobA = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _jobB = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const _digest =
    '0000000000000000000000000000000000000000000000000000000000000000';
const _linked =
    IosMusicReference(IosMusicKind.folder, ['bookmark', 'Album', 'song.wav']);
const _unsupported = Track(
    id: 'remote::current',
    title: 'Unsupported current track',
    artists: [],
    thumbnail: Artwork(url: '', layout: ImageLayout.square),
    isExplicit: false);

Track _track(String id) => Track(
    id: 'local::$id',
    title: id,
    artists: const [],
    thumbnail: const Artwork(url: '', layout: ImageLayout.square),
    isExplicit: false);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Windows loads the bundled stem model into a verified cache file',
      () async {
    if (!Platform.isWindows) return;

    final root = await Directory.systemTemp.createTemp('bloomee_stem_model_');
    addTearDown(() => root.delete(recursive: true));
    final store = StemStore(root.path);
    addTearDown(store.dispose);

    final firstJob = 'c' * 32;
    final firstWork = await store.createWork(firstJob);
    final first = await EmbeddedStemModel(store.root)
        .prepare(firstWork, firstJob, StemCancellation());
    expect(await first.length(), EmbeddedStemModel.bytes);
    expect(await stemFileSha256(first.path), stemModelSha256);
    await store.discardWork(firstWork);

    final secondJob = 'd' * 32;
    final secondWork = await store.createWork(secondJob);
    final second = await EmbeddedStemModel(store.root)
        .prepare(secondWork, secondJob, StemCancellation());
    expect(second.path, first.path);
    await store.discardWork(secondWork);
  });

  test('Android prefers QNN HTP and retries inference with four-thread XNNPACK',
      () async {
    final f = await _TestService.create(ios: false, qnn: {
      StemInferenceMode.qnnGpu,
      StemInferenceMode.qnnHtp,
    });
    addTearDown(f.dispose);
    expect(
        await f.service.inferenceModes(), contains(StemInferenceMode.qnnGpu));
    final track = _track('htp-fallback');
    final started = f.runner.starts.stream.first;
    await f.service.request(track, StemPriority.manual);
    final primary = await started;
    expect(primary.mode, StemInferenceMode.qnnHtp);

    final retry = f.runner.starts.stream.first;
    primary.fail(StemIssue.inference);
    final backup = await retry;
    expect(backup.mode, StemInferenceMode.xnnpack4);
    expect(backup.id, primary.id);
    expect(backup.work.listSync(), isEmpty);

    final done = _watch(f.service, track, StemPhase.succeeded);
    backup.release.complete();
    await done;
  });

  test('Android without QNN HTP starts directly on four-thread XNNPACK',
      () async {
    final f =
        await _TestService.create(ios: false, qnn: {StemInferenceMode.qnnGpu});
    addTearDown(f.dispose);
    expect(await f.service.inferenceSettings(), (
      primary: StemInferenceMode.xnnpack4,
      fallback: StemInferenceMode.cpu4
    ));
    final track = _track('no-htp');
    final started = f.runner.starts.stream.first;
    await f.service.request(track, StemPriority.manual);
    final primary = await started;
    expect(primary.mode, StemInferenceMode.xnnpack4);
    final done = _watch(f.service, track, StemPhase.succeeded);
    primary.release.complete();
    await done;
    expect(f.runner.count, 1);
  });

  test('iOS uses Core ML GPU and retries failed inference on four CPU threads',
      () async {
    final f = await _TestService.create(ios: true);
    addTearDown(f.dispose);
    final track = _track('gpu-fallback');
    final firstStart = f.runner.starts.stream.first;
    await f.service.request(track, StemPriority.manual);
    final first = await firstStart;
    expect(first.mode, StemInferenceMode.coreMlGpu);

    final secondStart = f.runner.starts.stream.first;
    first.fail(StemIssue.inference);
    final second = await secondStart;
    expect(second.mode, StemInferenceMode.cpu4);
    expect(second.id, first.id);
    expect(second.work.listSync(), isEmpty);
    expect(second.input.path, first.input.path);

    final done = _watch(f.service, track, StemPhase.succeeded);
    second.release.complete();
    await done;
    expect((await f.service.availability(track)).bundle, isNotNull);
    expect(await f.input.readAsBytes(), [1, 2, 3]);
  });

  test('iOS does not retry a decoder error on the backup engine', () async {
    final f = await _TestService.create(ios: true);
    addTearDown(f.dispose);
    final track = _track('invalid-audio');
    final started = f.runner.starts.stream.first;
    await f.service.request(track, StemPriority.manual);
    final first = await started;
    final failed = _watch(f.service, track, StemPhase.failed);
    first.fail(StemIssue.decode);
    expect((await failed).issue, StemIssue.decode);
    expect(f.runner.count, 1);
  });

  for (final mode in [StemInferenceMode.coreMlGpu, StemInferenceMode.cpu4]) {
    test('iOS pauses ${mode.name} in background and keeps its place in line',
        () async {
      final platform = _StemDevice();
      final f =
          await _TestService.create(ios: true, policy: StemPlatformPolicy());
      addTearDown(f.dispose);
      await f.service.setInferenceSettings(
          (primary: mode, fallback: StemInferenceMode.cpu2));
      final track = _track('paused-${mode.name}');
      final waiting = _track('waiting');
      final started = f.runner.starts.stream.first;
      await f.service.request(track, StemPriority.manual,
          notice: const StemNotice(title: 'Separation', cancel: 'Cancel'));
      final first = await started;
      expect(first.mode, mode);
      expect(platform.beginCalls, 0);
      expect(platform.screenAwake, isTrue);
      await f.service.request(waiting, StemPriority.manual);

      f.service.didChangeAppLifecycleState(AppLifecycleState.inactive);
      expect(platform.screenAwake, isTrue);
      final stopping = f.runner.cancels.stream.first;
      f.service.didChangeAppLifecycleState(AppLifecycleState.hidden);
      expect(await stopping, first.id);
      expect(platform.screenAwake, isFalse);
      final queued = _watch(f.service, track, StemPhase.queued);
      first.release.complete();
      final pending = await queued;
      expect(pending.id, isNot(first.id));
      expect(pending.progress, 0);
      expect(f.runner.count, 1);
      expect(f.service.queueState.value.active, isNull);
      expect(f.service.queueState.value.retryable, isEmpty);
      expect(f.service.queueState.value.waiting.map((item) => item.track.id),
          [track.id, waiting.id]);

      final secondStart = f.runner.starts.stream.first;
      f.service.didChangeAppLifecycleState(AppLifecycleState.resumed);
      final second = await secondStart;
      expect(second.id, pending.id);
      expect(second.mode, mode);
      expect(platform.screenAwake, isTrue);

      await f.service.cancel(waiting.id);
      final done = _watch(f.service, track, StemPhase.succeeded);
      second.release.complete();
      await done;
      expect(platform.screenAwake, isFalse);
    });
  }

  test('iOS waits for true worker exit on a quick return to the foreground',
      () async {
    final f = await _TestService.create(ios: true);
    addTearDown(f.dispose);
    final track = _track('gpu-foreground-return');
    final started = f.runner.starts.stream.first;
    await f.service.request(track, StemPriority.manual);
    final first = await started;
    f.service.didChangeAppLifecycleState(AppLifecycleState.hidden);
    f.service.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(f.runner.count, 1);
    final secondStart = f.runner.starts.stream.first;
    first.fail(StemIssue.background);
    final second = await secondStart;
    expect(second.id, isNot(first.id));
    expect(second.mode, StemInferenceMode.coreMlGpu);

    final done = _watch(f.service, track, StemPhase.succeeded);
    second.release.complete();
    await done;
  });

  for (final issue in [StemIssue.background, StemIssue.cancelled]) {
    test('iOS waits for foreground when native stops first: ${issue.name}',
        () async {
      final f = await _TestService.create(ios: true);
      addTearDown(f.dispose);
      final track = _track('native-background-${issue.name}');
      final started = f.runner.starts.stream.first;
      await f.service.request(track, StemPriority.manual);
      final first = await started;
      final queued = _watch(f.service, track, StemPhase.queued);
      first.fail(issue);
      final pending = await queued;
      expect(f.runner.count, 1);
      expect(f.service.queueState.value.active, isNull);

      final resumed = f.runner.starts.stream.first;
      f.service.didChangeAppLifecycleState(AppLifecycleState.hidden);
      f.service.didChangeAppLifecycleState(AppLifecycleState.resumed);
      final second = await resumed;
      expect(second.id, pending.id);
      expect(second.mode, StemInferenceMode.coreMlGpu);
      final done = _watch(f.service, track, StemPhase.succeeded);
      second.release.complete();
      await done;
    });
  }

  test('an explicit cancel during an iOS pause does not requeue the job',
      () async {
    final f = await _TestService.create(ios: true);
    addTearDown(f.dispose);
    final track = _track('cancel-paused');
    final started = f.runner.starts.stream.first;
    await f.service.request(track, StemPriority.manual);
    final first = await started;
    f.service.didChangeAppLifecycleState(AppLifecycleState.hidden);
    final cancelled = f.service.cancel(track.id);
    first.release.complete();
    await cancelled;
    f.service.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(f.service.jobFor(track.id)?.phase, StemPhase.cancelled);
    expect(f.service.queueState.value.waiting, isEmpty);
    expect(f.runner.count, 1);
  });

  group('expert preferences', () {
    setUpAll(initializeTestIsar);

    test('automatic separation is opt-in and both choices persist independently',
        () async {
      final dir = await Directory.systemTemp.createTemp('bloomee_stem_auto_');
      addTearDown(() => dir.delete(recursive: true));
      final db = await Isar.open([AppSettingsStrDBSchema, AppSettingsBoolDBSchema],
          directory: dir.path, name: 'stem_auto_test', inspector: false);
      addTearDown(db.close);
      final dao = SettingsDAO(Future.value(db));
      await dao.putSettingBool(SettingKeys.stemAutoLookahead, true);
      final f = await _TestService.create(settings: dao);
      addTearDown(f.dispose);
      expect(f.service.automation.value, (enabled: false, next: true));
      await f.service.setAutoSeparateEnabled(true);
      await f.service.setLookaheadEnabled(false);
      final restarted = await _TestService.create(settings: dao);
      addTearDown(restarted.dispose);
      expect(restarted.service.automation.value, (enabled: true, next: false));
      await restarted.service.setAutoSeparateEnabled(false);
      expect(restarted.service.automation.value, (enabled: false, next: false));
    });

    test(
        'both modes survive restarting the service and become the next job policy',
        () async {
      final dir =
          await Directory.systemTemp.createTemp('bloomee_inference_settings_');
      addTearDown(() => dir.delete(recursive: true));
      final db = await Isar.open(
          [AppSettingsStrDBSchema, AppSettingsBoolDBSchema],
          directory: dir.path, name: 'stem_inference_test', inspector: false);
      addTearDown(db.close);
      final dao = SettingsDAO(Future.value(db));
      final first = await _TestService.create(ios: true, settings: dao);
      addTearDown(first.dispose);
      const chosen =
          (primary: StemInferenceMode.cpu6, fallback: StemInferenceMode.cpu1);
      await first.service.setInferenceSettings(chosen);

      final f = await _TestService.create(ios: true, settings: dao);
      addTearDown(f.dispose);
      expect(await f.service.inferenceSettings(), chosen);
      final track = _track('custom-engines');
      final started = f.runner.starts.stream.first;
      await f.service.request(track, StemPriority.manual);
      final primary = await started;
      expect(primary.mode, StemInferenceMode.cpu6);
      final secondStart = f.runner.starts.stream.first;
      primary.fail(StemIssue.inference);
      final fallback = await secondStart;
      expect(fallback.mode, StemInferenceMode.cpu1);
      final done = _watch(f.service, track, StemPhase.succeeded);
      fallback.release.complete();
      await done;

      await dao.putSettingStr(
          SettingKeys.stemInference, '{"primary":"qnnGpu","fallback":"cpu1"}');
      final ios = await _TestService.create(ios: true, settings: dao);
      addTearDown(ios.dispose);
      expect(await ios.service.inferenceSettings(), (
        primary: StemInferenceMode.coreMlGpu,
        fallback: StemInferenceMode.cpu1
      ));

      final android = await _TestService.create(
          ios: false,
          settings: dao,
          qnn: {StemInferenceMode.qnnGpu, StemInferenceMode.qnnHtp});
      addTearDown(android.dispose);
      expect(await android.service.inferenceSettings(), (
        primary: StemInferenceMode.qnnGpu,
        fallback: StemInferenceMode.cpu1
      ));
    });
  });

  for (final size in [
    const Size(375, 812),
    const Size(740, 400),
    const Size(1280, 800)
  ]) {
    testWidgets('expert engine settings use the shared controls at $size',
        (tester) async {
      final f = (await tester.runAsync(() => _TestService.create(ios: true)))!;
      addTearDown(f.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      Future<void> expectValue(Finder row, String label) async {
        final value = find.descendant(of: row, matching: find.text(label));
        for (var i = 0; i < 30 && value.evaluate().isEmpty; i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(value, findsOneWidget);
      }

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme().defaultThemeData,
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(2),
                disableAnimations: true),
            child: child!),
        home: StemExpertSettings(service: f.service, isPlaying: () => false),
      ));
      final primary = find.byKey(const ValueKey('stem-inference-primary'));
      final backup = find.byKey(const ValueKey('stem-inference-fallback'));
      await expectValue(primary, 'Core ML (CPU + GPU)');
      await expectValue(backup, 'CPU（4 线程）');
      await tester.pumpAndSettle();
      expect(find.text('专家设置'), findsOneWidget);
      final header = find.widgetWithText(SettingSectionHeader, '人声分离处理引擎');
      expect(header, findsOneWidget);
      final group = find.byType(SettingCard);
      expect(group, findsOneWidget);
      expect(tester.getBottomLeft(header).dy,
          lessThanOrEqualTo(tester.getTopLeft(group).dy));
      expect(find.descendant(of: group, matching: primary), findsOneWidget);
      expect(find.descendant(of: group, matching: backup), findsOneWidget);

      await tester.ensureVisible(backup);
      await tester.pumpAndSettle();
      await tester.tap(backup);
      await tester.pumpAndSettle();
      final pick = find.text('CPU（1 线程）').hitTestable();
      expect(pick, findsOneWidget);
      await tester.tap(pick);
      await tester.pumpAndSettle();
      await expectValue(backup, 'CPU（1 线程）');
      await expectValue(primary, 'Core ML (CPU + GPU)');
      await tester.ensureVisible(primary);
      await tester.pumpAndSettle();
      await tester.tap(primary);
      await tester.pumpAndSettle();
      final cpu = find.text('CPU（2 线程）').hitTestable();
      expect(cpu, findsOneWidget);
      await tester.tap(cpu);
      await tester.pumpAndSettle();
      await expectValue(primary, 'CPU（2 线程）');
      await expectValue(backup, 'CPU（1 线程）');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  test(
      'source policy allows linked iOS folders but not system music or streams',
      () {
    final managed =
        IosMusicReference(IosMusicKind.managed, ['a' * 64, 'song.flac']);
    const system = IosMusicReference(IosMusicKind.system, ['112']);
    const linked =
        IosMusicReference(IosMusicKind.folder, ['bookmark', 'song.flac']);
    expect(LocalStemSource.eligibleMediaId(managed.mediaId, ios: true), isTrue);
    expect(LocalStemSource.eligibleMediaId(system.mediaId, ios: true), isFalse);
    expect(LocalStemSource.eligibleMediaId(linked.mediaId, ios: true), isTrue);
    expect(LocalStemSource.eligibleMediaId(linked.mediaId, android: true),
        isFalse);
    expect(
        LocalStemSource.eligibleMediaId('remote::abc', android: true), isFalse);
    expect(LocalStemSource.eligibleMediaId('remote::abc', ios: true), isFalse);
    expect(LocalStemSource.eligibleMediaId(managed.mediaId, android: true),
        isFalse);
    expect(
        LocalStemSource.eligibleMediaId(buildMobileLocalMediaId('12'),
            android: true),
        isTrue);
  });

  test('publication is paired, versioned and protected by actual leases',
      () async {
    final dir = await Directory.systemTemp.createTemp('bloomee_stem_store_');
    addTearDown(() => dir.delete(recursive: true));
    final store = StemStore(dir.path);
    addTearDown(store.dispose);
    final source =
        StemSource('local::source', dir.uri.resolve('source.wav'), 'one', 200);
    final work = await store.createWork(_jobA);
    final output = await _outputs(work);
    expect(await store.lookup(source), isNull);
    final bundle = await store.commit(
        jobId: _jobA,
        source: source,
        sourceSha256: _digest,
        work: work,
        output: output,
        cancellation: StemCancellation());
    final lease = await store.acquire(bundle);
    final standby = await store.acquire(bundle);
    expect((await store.stats()).tracks, 1);
    expect((await store.stats()).bytes, greaterThan(200));
    final moved = StemSource(source.trackId, source.uri, 'two', source.bytes);
    expect(await store.lookup(moved), isNull);
    final rebinding = store.changes.first.timeout(const Duration(seconds: 5));
    expect(
        (await store.reuse(moved, _digest, StemCancellation()))?.id, bundle.id);
    await rebinding;
    expect(await store.lookup(source), isNull);
    expect((await store.lookup(moved))?.id, bundle.id);
    expect(await store.clear(trackId: source.trackId), 1);
    expect(await store.lookup(moved), isNull);
    expect(await bundle.file(StemMode.vocals).exists(), isTrue);
    await lease!.release();
    expect(await bundle.file(StemMode.instrumental).exists(), isTrue);
    await standby!.release();
    expect(await bundle.directory.exists(), isFalse);
    expect((await store.stats()).bytes, 0);
  });

  test('a linked iOS song separates in place after playback releases access',
      () async {
    final f = await _TestService.create(sources: LocalStemSource.ios());
    final folder = _LinkedFolderAccess(f.input);
    addTearDown(f.dispose);
    final track = _track(localIdOf(_linked.mediaId)!);
    expect((await f.service.availability(track)).eligible, isTrue);
    expect(folder.openTokens, isEmpty);

    final playing = await IosMusicLibrary.acquireForPlayback(_linked.uri);
    final started = f.service.updates
        .firstWhere((job) =>
            job.trackId == track.id &&
            (job.phase == StemPhase.separating || job.phase.terminal))
        .timeout(const Duration(seconds: 10));
    await f.service.request(track, StemPriority.manual);
    expect((await started).phase, StemPhase.separating);
    final run = f.runner.active!;
    expect(run.input.path, f.input.path);
    expect(File.fromUri(run.work.uri.resolve('source.audio')).existsSync(),
        isFalse);

    await playing.release();
    final token = folder.openTokens.single;
    expect(await run.input.readAsBytes(), [1, 2, 3]);
    final released = folder.released(token);
    final succeeded = _watch(f.service, track, StemPhase.succeeded);
    run.release.complete();
    await succeeded;
    await released;
    expect(folder.openTokens, isEmpty);
    expect((await f.service.availability(track)).bundle, isNotNull);
    expect(await f.input.readAsBytes(), [1, 2, 3]);
  });

  test('cancelling separation retains the source until the worker has stopped',
      () async {
    final f = await _TestService.create(sources: LocalStemSource.ios());
    final folder = _LinkedFolderAccess(f.input);
    addTearDown(f.dispose);
    final track = _track(localIdOf(_linked.mediaId)!);
    final started = _watch(f.service, track, StemPhase.separating);
    await f.service.request(track, StemPriority.manual);
    await started;
    final run = f.runner.active!;
    final token = folder.openTokens.single;
    final notified = f.runner.cancels.stream.first;
    final cancellation = f.service.cancel(track.id);
    expect(await notified, run.id);
    expect(folder.openTokens, {token});
    expect(f.service.jobFor(track.id)?.phase, StemPhase.cancelling);
    run.release.complete();
    await cancellation;
    expect(folder.openTokens, isEmpty);
    expect(f.service.jobFor(track.id)?.phase, StemPhase.cancelled);
    expect((await f.service.availability(track)).bundle, isNull);
  });

  test('a cloud-only linked song fails with a download-first reason', () async {
    final f = await _TestService.create(sources: LocalStemSource.ios());
    final folder = _LinkedFolderAccess(f.input, downloaded: false);
    addTearDown(f.dispose);
    final track = _track(localIdOf(_linked.mediaId)!);
    final availability = await f.service.availability(track);
    expect(availability.eligible, isFalse);
    expect(availability.issue, StemIssue.sourceNotDownloaded);
    final failed = _watch(f.service, track, StemPhase.failed);
    await f.service.request(track, StemPriority.manual);
    expect((await failed).issue, StemIssue.sourceNotDownloaded);
    expect(folder.openTokens, isEmpty);
    expect(f.runner.count, 0);
  });

  test('a linked file changed during separation is not published', () async {
    final f = await _TestService.create(sources: LocalStemSource.ios());
    final folder = _LinkedFolderAccess(f.input);
    addTearDown(f.dispose);
    final track = _track(localIdOf(_linked.mediaId)!);
    final started = _watch(f.service, track, StemPhase.separating);
    final result = f.service.updates
        .firstWhere((job) => job.trackId == track.id && job.phase.terminal)
        .timeout(const Duration(seconds: 10));
    await f.service.request(track, StemPriority.manual);
    await started;
    final released = folder.released(folder.openTokens.single);
    await f.input.writeAsBytes([1, 2, 3, 4]);
    f.runner.active!.release.complete();

    expect((await result).issue, StemIssue.sourceChanged);
    await released;
    expect(folder.openTokens, isEmpty);
    expect((await f.service.availability(track)).bundle, isNull);
  });

  test('failed or cancelled staging never replaces the current pair', () async {
    final dir = await Directory.systemTemp.createTemp('bloomee_stem_atomic_');
    addTearDown(() => dir.delete(recursive: true));
    final store = StemStore(dir.path);
    addTearDown(store.dispose);
    final source = StemSource('local::source', dir.uri, 'r1', 402);
    final a = await store.createWork(_jobA);
    final original = await store.commit(
        jobId: _jobA,
        source: source,
        sourceSha256: _digest,
        work: a,
        output: await _outputs(a),
        cancellation: StemCancellation());
    final b = await store.createWork(_jobB);
    final wrong = await _outputs(b);
    await File.fromUri(b.uri.resolve('vocals.flac'))
        .writeAsBytes(List.filled(102, 9));
    await expectLater(
        store.commit(
            jobId: _jobB,
            source: source,
            sourceSha256: _digest,
            work: b,
            output: wrong,
            cancellation: StemCancellation()),
        throwsA(isA<StemException>()));
    expect((await store.lookup(source))?.id, original.id);

    await store.discardWork(b);
    final stopped = await store.createWork(_jobB,
        job: const StemJob(
            id: _jobB, trackId: 'local::other', priority: StemPriority.manual));
    await _outputs(stopped);
    final interrupted = await store.recover();
    expect(interrupted.single.trackId, 'local::other');
    expect(interrupted.single.phase, StemPhase.interrupted);
    expect(await stopped.exists(), isFalse);
    expect((await store.lookup(source))?.id, original.id);
  });

  test('same-length corruption is invalidated and can be regenerated',
      () async {
    final dir = await Directory.systemTemp.createTemp('bloomee_stem_corrupt_');
    addTearDown(() => dir.delete(recursive: true));
    final firstStore = StemStore(dir.path);
    addTearDown(firstStore.dispose);
    final source = StemSource('local::source', dir.uri, 'r1', 402);
    final work = await firstStore.createWork(_jobA);
    final output = await _outputs(work);
    final bundle = await firstStore.commit(
        jobId: _jobA,
        source: source,
        sourceSha256: _digest,
        work: work,
        output: output,
        cancellation: StemCancellation());
    await bundle.file(StemMode.vocals).writeAsBytes(List.filled(102, 9));
    final reopened = StemStore(dir.path);
    addTearDown(reopened.dispose);
    expect(await reopened.acquire(bundle), isNull);
    expect(await reopened.lookup(source), isNull);
    final retry = await reopened.createWork(_jobB);
    await reopened.commit(
        jobId: _jobB,
        source: source,
        sourceSha256: _digest,
        work: retry,
        output: await _outputs(retry),
        cancellation: StemCancellation());
    expect((await reopened.lookup(source))?.id, _jobB);
  });

  test('the master gates both jobs and the child only controls the next song',
      () async {
    final f = await _TestService.create();
    addTearDown(f.dispose);
    final current = _track('playing');
    final next = _track('upcoming');
    final manual = _track('manual');
    f.service.setCurrentTrack(current.id);
    f.service.setAutomaticTracks(current, next: next);
    expect(f.service.automation.value, (enabled: false, next: true));
    await f.service.request(next, StemPriority.lookahead);
    expect(f.service.queueState.value.waiting, isEmpty);
    expect(f.runner.count, 0);

    final first = f.runner.starts.stream.first;
    await f.service.setAutoSeparateEnabled(true);
    final playing = await first;
    expect(f.service.queueState.value.active?.track.id, current.id);
    expect(f.service.queueState.value.waiting.single.track.id, next.id);

    await f.service.setLookaheadEnabled(false);
    expect(f.service.queueState.value.waiting, isEmpty);
    expect(f.service.jobFor(current.id)?.phase, StemPhase.separating);
    final queued = _watch(f.service, next, StemPhase.queued);
    await f.service.setLookaheadEnabled(true);
    await queued;
    final second = f.runner.starts.stream.first;
    playing.release.complete();
    final upcoming = await second;
    expect(f.service.queueState.value.active?.track.id, next.id);

    final cancelled = f.runner.cancels.stream.first;
    await f.service.setAutoSeparateEnabled(false);
    expect(await cancelled, upcoming.id);
    expect(f.service.automation.value, (enabled: false, next: true));
    final manualStart = f.runner.starts.stream.first;
    await f.service.request(manual, StemPriority.manual);
    upcoming.release.complete();
    await manualStart;
    expect(f.service.queueState.value.active?.track.id, manual.id);
  });

  test('a manual task preempts lookahead and waits for true worker exit',
      () async {
    final f = await _TestService.create();
    addTearDown(f.dispose);
    final upcoming = _track('ahead');
    final manual = _track('manual');
    await f.service.setAutoSeparateEnabled(true);
    final started = f.runner.starts.stream.first;
    f.service.setAutomaticTracks(_unsupported, next: upcoming);
    final background = await started;
    final sent = f.runner.cancels.stream.first;
    await f.service.request(manual, StemPriority.manual);
    expect(await sent, background.id);
    expect(f.service.jobFor(upcoming.id)?.phase, StemPhase.cancelling);
    expect(f.service.jobFor(manual.id)?.phase, StemPhase.queued);
    expect(f.runner.active, same(background));

    final next = f.runner.starts.stream.first;
    background.release.complete();
    final foreground = await next;
    expect(f.service.jobFor(upcoming.id)?.phase, StemPhase.interrupted);
    expect(f.service.jobFor(manual.id)?.progress, closeTo(0.475, 0.00001));
    final succeeded = _watch(f.service, manual, StemPhase.succeeded);
    foreground.release.complete();
    await succeeded;
    expect((await f.service.availability(manual)).bundle, isNotNull);
    expect((await f.service.availability(upcoming)).bundle, isNull);
    expect(f.runner.count, 2);
  });

  test('batch requests prioritize the current song and preserve manual order',
      () async {
    final f = await _TestService.create();
    addTearDown(f.dispose);
    final a = _track('lake');
    final b = _track('mountain');
    final c = _track('valley');
    final current = _track('current');
    f.service.setCurrentTrack(current.id);
    final started = f.runner.starts.stream.first;
    expect(await f.service.requestBatch([a, b, c, current, a]), 4);
    final first = await started;
    expect(f.service.queueState.value.active?.track.id, current.id);

    Iterable<String> waiting() =>
        f.service.queueState.value.waiting.map((item) => item.track.id);
    expect(waiting(), [a.id, b.id, c.id]);
    f.service.movePending(c.id, beforeTrackId: a.id);
    expect(waiting(), [c.id, a.id, b.id]);
    f.service.setCurrentTrack(b.id);
    f.service.movePending(b.id);
    expect(waiting(), [b.id, c.id, a.id]);
    expect(f.runner.active, same(first));
    expect(f.service.queueState.value.active?.track.id, current.id);
    await f.service.cancel(a.id);
    expect(waiting(), [b.id, c.id]);

    final next = f.runner.starts.stream.first;
    first.release.complete();
    await next;
    expect(f.service.queueState.value.active?.track.id, b.id);
    final bundles = await f.service.cachedBundles();
    expect(bundles.single.trackId, current.id);
    expect(bundles.single.trackTitle, current.title);
  });

  test('deleting published results preserves active and waiting jobs', () async {
    final f = await _TestService.create();
    addTearDown(f.dispose);
    final completed = _track('completed');
    final active = _track('active');
    final pending = _track('pending');
    final firstStarted = f.runner.starts.stream.first;
    await f.service.requestBatch([completed, active, pending]);
    final first = await firstStarted;
    final secondStarted = f.runner.starts.stream.first;
    first.release.complete();
    final run = await secondStarted;
    final bundle = (await f.service.cachedBundles()).single;
    expect(bundle.trackId, completed.id);
    final lease = (await f.service.acquire(bundle))!;

    try {
      expect(
          await f.service
              .clear(cancelJobs: false)
              .timeout(const Duration(seconds: 5)),
          1);
      expect(await f.service.cachedBundles(), isEmpty);
      expect(bundle.file(StemMode.vocals).existsSync(), isTrue);
      expect(f.runner.active, same(run));
      expect(f.service.queueState.value.active?.track.id, active.id);
      expect(f.service.queueState.value.waiting.single.track.id, pending.id);
    } finally {
      await lease.release();
    }
    expect(bundle.file(StemMode.vocals).existsSync(), isFalse);

    final finished = _watch(f.service, active, StemPhase.succeeded);
    run.release.complete();
    await finished;
    expect((await f.service.cachedBundles()).single.trackId, active.id);
  });

  test('the playing song keeps queued lookahead ahead of other waiting work',
      () async {
    final f = await _TestService.create();
    addTearDown(f.dispose);
    final active = _track('already-running');
    final previousNext = _track('now-playing');
    final newNext = _track('new-next');
    final manual = _track('manual-waiting');
    final first = f.runner.starts.stream.first;
    await f.service.request(active, StemPriority.manual);
    final running = await first;
    await f.service.requestBatch([manual]);

    final waiting = _watch(f.service, previousNext, StemPhase.queued);
    await f.service.setAutoSeparateEnabled(true);
    f.service.setAutomaticTracks(_unsupported, next: previousNext);
    await waiting;
    f.service.setCurrentTrack(previousNext.id);
    final nextQueued = _watch(f.service, newNext, StemPhase.queued);
    f.service.setAutomaticTracks(previousNext, next: newNext);
    await nextQueued;
    expect(f.service.queueState.value.waiting.map((item) => item.track.id),
        [previousNext.id, manual.id, newNext.id]);

    final next = f.runner.starts.stream.first;
    running.release.complete();
    await next;
    expect(f.service.queueState.value.active?.track.id, previousNext.id);
    expect(f.service.queueState.value.active?.job.priority,
        StemPriority.lookahead);
  });

  test(
      'promotion deduplicates and cancellation does not restart the same lookahead',
      () async {
    final f = await _TestService.create();
    addTearDown(f.dispose);
    final track = _track('dedup');
    await f.service.setAutoSeparateEnabled(true);
    final start = f.runner.starts.stream.first;
    f.service.setAutomaticTracks(_unsupported, next: track);
    final job = await start;
    await f.service.request(track, StemPriority.manual);
    await f.service.request(track, StemPriority.manual);
    expect(f.service.jobFor(track.id)?.id, job.id);
    expect(f.service.jobFor(track.id)?.priority, StemPriority.manual);
    final pendingCancellation = f.service.cancel(track.id);
    job.release.complete();
    await pendingCancellation;
    expect(f.service.jobFor(track.id)?.phase, StemPhase.cancelled);
    f.service.setAutomaticTracks(null);
    f.service.setAutomaticTracks(_unsupported, next: track);
    await f.service.request(track, StemPriority.lookahead);
    expect(f.runner.count, 1);
    expect((await f.service.availability(track)).bundle, isNull);
  });

  test('foreground separation keeps the screen awake until the job completes',
      () async {
    final platform = _StemDevice();
    final f = await _TestService.create(policy: StemPlatformPolicy());
    addTearDown(f.dispose);
    f.service.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(platform.screenAwake, isFalse);

    final track = _track('keep-awake');
    final started = f.runner.starts.stream.first;
    await f.service.request(track, StemPriority.manual);
    final run = await started;
    expect(platform.screenAwake, isTrue);

    final succeeded = _watch(f.service, track, StemPhase.succeeded);
    run.release.complete();
    await succeeded;
    expect(platform.screenAwake, isFalse);
  });

  test('the screen stays awake between jobs until the queue is cancelled',
      () async {
    final platform = _StemDevice();
    final f = await _TestService.create(policy: StemPlatformPolicy());
    addTearDown(f.dispose);
    final first = _track('wake-current');
    final second = _track('wake-next');
    final third = _track('wake-later');
    final started = f.runner.starts.stream.first;
    await f.service.requestBatch([first, second, third]);
    final job = await started;
    expect(platform.screenAwake, isTrue);

    final next = f.runner.starts.stream.first;
    job.release.complete();
    final nextJob = await next;
    expect(platform.screenAwakeChanges, [true]);

    await f.service.cancel(third.id);
    expect(platform.screenAwake, isTrue);
    final cancelling = f.service.cancel(second.id);
    nextJob.release.complete();
    await cancelling;
    expect(platform.screenAwake, isFalse);
  });

  test('background processing never holds the screen awake', () async {
    final platform = _StemDevice();
    final f = await _TestService.create(policy: StemPlatformPolicy());
    addTearDown(f.dispose);
    final track = _track('wake-background');
    final started = f.runner.starts.stream.first;
    await f.service.request(track, StemPriority.manual,
        notice: const StemNotice(title: 'Separation', cancel: 'Cancel'));
    final run = await started;

    f.service.didChangeAppLifecycleState(AppLifecycleState.inactive);
    expect(platform.screenAwake, isTrue);
    f.service.didChangeAppLifecycleState(AppLifecycleState.hidden);
    f.service.didChangeAppLifecycleState(AppLifecycleState.paused);
    expect(platform.screenAwake, isFalse);
    expect(f.service.jobFor(track.id)?.phase, StemPhase.separating);

    f.service.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(platform.screenAwake, isTrue);
    final succeeded = _watch(f.service, track, StemPhase.succeeded);
    run.release.complete();
    await succeeded;
    expect(platform.screenAwake, isFalse);
  });

  test('a failed job waiting for manual retry does not hold the screen awake',
      () async {
    final platform = _StemDevice(denied: StemIssue.thermal);
    final f = await _TestService.create(policy: StemPlatformPolicy());
    addTearDown(f.dispose);
    final track = _track('wake-retry-only');
    final failed = _watch(f.service, track, StemPhase.failed);
    await f.service.request(track, StemPriority.manual);
    await failed;

    expect(f.service.queueState.value.retryable.single.track.id, track.id);
    expect(platform.screenAwake, isFalse);
    f.service.didChangeAppLifecycleState(AppLifecycleState.hidden);
    f.service.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(platform.screenAwake, isFalse);
  });

  test('disposing the separation queue restores the screen timeout', () async {
    final platform = _StemDevice();
    final f = await _TestService.create(policy: StemPlatformPolicy());
    addTearDown(f.dispose);
    final track = _track('wake-dispose');
    final started = f.runner.starts.stream.first;
    await f.service.request(track, StemPriority.manual);
    final run = await started;
    expect(platform.screenAwake, isTrue);

    final stopped = f.service.dispose();
    run.release.complete();
    await stopped;
    expect(platform.screenAwake, isFalse);
  });

  test(
      'foreground-only work is interrupted in background and manually retryable',
      () async {
    final f = await _TestService.create();
    addTearDown(f.dispose);
    final track = _track('lifecycle');
    var started = f.runner.starts.stream.first;
    await f.service.request(track, StemPriority.manual);
    final first = await started;
    final cancelling = f.runner.cancels.stream.first;
    f.service.didChangeAppLifecycleState(AppLifecycleState.hidden);
    expect(await cancelling, first.id);
    final interrupted = _watch(f.service, track, StemPhase.interrupted);
    first.release.complete();
    expect((await interrupted).issue, StemIssue.background);
    expect(f.service.queueState.value.retryable.single.track.id, track.id);
    f.service.didChangeAppLifecycleState(AppLifecycleState.resumed);
    started = f.runner.starts.stream.first;
    await f.service.request(track, StemPriority.manual);
    final retry = await started;
    expect(f.service.queueState.value.retryable, isEmpty);
    expect(retry.id, isNot(first.id));
    final succeeded = _watch(f.service, track, StemPhase.succeeded);
    retry.release.complete();
    await succeeded;
    expect((await f.service.stats()).tracks, 1);
  });
}

Future<StemJob> _watch(StemService service, Track track, StemPhase phase) =>
    service.updates
        .firstWhere((job) => job.trackId == track.id && job.phase == phase)
        .timeout(const Duration(seconds: 10));

Future<StemOutput> _outputs(Directory work) async {
  final vocals = File.fromUri(work.uri.resolve('vocals.flac'));
  final instrumental = File.fromUri(work.uri.resolve('instrumental.flac'));
  await vocals.writeAsBytes(List.filled(102, 4));
  await instrumental.writeAsBytes(List.filled(102, 3));
  return StemOutput(200, await stemFileSha256(vocals.path),
      await stemFileSha256(instrumental.path));
}

class _TestService {
  final StemService service;
  final Directory dir;
  final _ControlledRunner runner;
  _TestService(this.service, this.dir, this.runner);

  File get input => File.fromUri(dir.uri.resolve('input.wav'));

  static Future<_TestService> create(
      {StemSourceAccess? sources,
      StemPlatformPolicy? policy,
      bool? ios,
      Set<StemInferenceMode>? qnn,
      SettingsDAO? settings}) async {
    final dir = await Directory.systemTemp.createTemp('bloomee_stem_queue_');
    final file = await File.fromUri(dir.uri.resolve('input.wav'))
        .writeAsBytes([1, 2, 3]);
    final runner = _ControlledRunner();
    final service = StemService(
        sources: sources ?? _Source(file),
        model: _Model(file),
        runner: runner,
        store: StemStore(dir.path),
        ios: ios,
        probeQnn: qnn == null ? StemInferenceMode.qnnModes : () async => qnn,
        settings: settings,
        policy: policy);
    await service.initialize();
    return _TestService(service, dir, runner);
  }

  Future<void> dispose() async {
    final active = runner.active;
    if (active != null && !active.release.isCompleted) {
      active.release.complete();
    }
    await service.dispose();
    await runner.starts.close();
    await runner.cancels.close();
    await dir.delete(recursive: true);
  }
}

class _StemDevice {
  final screenAwakeChanges = <bool>[];
  int beginCalls = 0;
  bool get screenAwake => screenAwakeChanges.lastOrNull ?? false;

  _StemDevice({StemIssue? denied}) {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const policy = MethodChannel('ls.bloomee/stem_policy');
    const display = MethodChannel('ls.bloomee/stem_display');
    messenger.setMockMethodCallHandler(policy, (call) async {
      if (call.method == 'begin') {
        beginCalls++;
        return true;
      }
      return switch (call.method) {
        'check' => denied?.name,
        'progress' || 'end' => null,
        _ => throw MissingPluginException(call.method),
      };
    });
    messenger.setMockMethodCallHandler(display, (call) async {
      if (call.method != 'setAwake') throw MissingPluginException(call.method);
      final awake = call.arguments as bool;
      if (awake != screenAwake) screenAwakeChanges.add(awake);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(policy, null);
      messenger.setMockMethodCallHandler(display, null);
    });
  }
}

class _LinkedFolderAccess {
  final File input;
  final bool downloaded;
  final openTokens = <String>{};
  final _releases = <String, Completer<void>>{};
  int _nextToken = 0;

  _LinkedFolderAccess(this.input, {this.downloaded = true}) {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(IosMusicLibrary.channel, _handle);
    addTearDown(() =>
        messenger.setMockMethodCallHandler(IosMusicLibrary.channel, null));
  }

  Future<void> released(String token) =>
      _releases[token]!.future.timeout(const Duration(seconds: 10));

  Future<Object?> _handle(MethodCall call) async {
    switch (call.method) {
      case 'acquirePlayback':
      case 'acquireStemSource':
        expect(call.arguments['uri'], _linked.uri.toString());
        if (!downloaded) {
          throw PlatformException(code: 'stem_source_not_downloaded');
        }
        final token = '${++_nextToken}';
        openTokens.add(token);
        _releases[token] = Completer<void>();
        return {'token': token, 'path': input.path};
      case 'releaseAccess':
        final token = call.arguments['token'] as String;
        expect(openTokens.remove(token), isTrue);
        _releases[token]!.complete();
        return null;
      default:
        throw MissingPluginException(call.method);
    }
  }
}

class _Source implements StemSourceAccess {
  final File file;
  _Source(this.file);
  @override
  bool supports(Track track) => isLocalMediaId(track.id);
  @override
  Future<StemSource> lookup(Track track) async =>
      StemSource(track.id, file.uri, 'r1', 3);
  @override
  Future<PreparedStemInput> prepare(
          StemSource source,
          Directory work,
          String jobId,
          StemCancellation cancellation,
          StemProgress progress) async =>
      PreparedStemInput(file);
  @override
  Future<void> cancel(String jobId) async {}
}

class _Model implements StemModel {
  final File file;
  _Model(this.file);
  @override
  Future<File> prepare(
          Directory work, String jobId, StemCancellation token) async =>
      file;
}

class _ControlledRun {
  final String id;
  final File input;
  final Directory work;
  final StemInferenceMode mode;
  final release = Completer<void>();
  StemIssue? issue;
  _ControlledRun(this.id, this.input, this.work, this.mode);

  void fail(StemIssue reason) {
    issue = reason;
    release.complete();
  }
}

class _ControlledRunner implements StemRunner {
  final starts = StreamController<_ControlledRun>.broadcast();
  final cancels = StreamController<String>.broadcast();
  _ControlledRun? active;
  String? _job;
  var count = 0;

  @override
  void begin(String jobId) {
    expect(_job, isNull);
    _job = jobId;
  }

  @override
  bool wasCancelled(String jobId) => false;
  @override
  Future<String> fingerprint(String jobId, File input,
          StemCancellation cancellation, StemProgress progress) async =>
      _digest;
  @override
  Future<StemOutput> run(
      {required String jobId,
      required StemInferenceMode mode,
      required File model,
      required File input,
      required Directory work,
      required StemCancellation cancellation,
      required StemProgress progress}) async {
    expect(active, isNull);
    expect(jobId, _job);
    count++;
    final run = active = _ControlledRun(jobId, input, work, mode);
    progress(StemPhase.separating, 1, 2);
    starts.add(run);
    try {
      await run.release.future;
      cancellation.check();
      if (run.issue case final issue?) {
        await File.fromUri(work.uri.resolve('partial.flac')).writeAsBytes([1]);
        throw StemException(issue);
      }
      return await _outputs(work);
    } finally {
      active = null;
    }
  }

  @override
  Future<void> cancel(String jobId) async => cancels.add(jobId);
  @override
  Future<void> finish(String jobId) async {
    expect(_job, jobId);
    expect(active, isNull);
    _job = null;
  }

  @override
  Future<void> releaseIdleSession() async {}
}
