import 'dart:async';
import 'dart:io';

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/stems/local_stem_source.dart';
import 'package:Bloomee/services/stems/stem_model.dart';
import 'package:Bloomee/services/stems/stem_models.dart';
import 'package:Bloomee/services/stems/stem_service.dart';
import 'package:Bloomee/services/stems/stem_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';

const _jobA = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _jobB = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const _digest =
    '0000000000000000000000000000000000000000000000000000000000000000';

Track _track(String id) => Track(
    id: 'local::$id',
    title: id,
    artists: const [],
    thumbnail: const Artwork(url: '', layout: ImageLayout.square),
    isExplicit: false);

void main() {
  test('source policy excludes iOS system music, links, and plugin IDs', () {
    final managed =
        IosMusicReference(IosMusicKind.managed, ['a' * 64, 'song.flac']);
    const system = IosMusicReference(IosMusicKind.system, ['112']);
    const linked =
        IosMusicReference(IosMusicKind.folder, ['bookmark', 'song.flac']);
    expect(LocalStemSource.eligibleMediaId(managed.mediaId, ios: true), isTrue);
    expect(LocalStemSource.eligibleMediaId(system.mediaId, ios: true), isFalse);
    expect(LocalStemSource.eligibleMediaId(linked.mediaId, ios: true), isFalse);
    expect(
        LocalStemSource.eligibleMediaId('remote::abc', android: true), isFalse);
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
    expect(
        (await store.reuse(moved, _digest, StemCancellation()))?.id, bundle.id);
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

  test('a manual task preempts lookahead and waits for true worker exit',
      () async {
    final f = await _TestService.create();
    addTearDown(f.dispose);
    final upcoming = _track('ahead');
    final manual = _track('manual');
    final started = f.runner.starts.stream.first;
    f.service.setLookahead(upcoming);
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

  test(
      'promotion deduplicates and cancellation does not restart the same lookahead',
      () async {
    final f = await _TestService.create();
    addTearDown(f.dispose);
    final track = _track('dedup');
    final start = f.runner.starts.stream.first;
    f.service.setLookahead(track);
    final job = await start;
    await f.service.request(track, StemPriority.manual);
    await f.service.request(track, StemPriority.manual);
    expect(f.service.jobFor(track.id)?.id, job.id);
    expect(f.service.jobFor(track.id)?.priority, StemPriority.manual);
    final pendingCancellation = f.service.cancel(track.id);
    job.release.complete();
    await pendingCancellation;
    expect(f.service.jobFor(track.id)?.phase, StemPhase.cancelled);
    f.service.setLookahead(null);
    f.service.setLookahead(track);
    await f.service.request(track, StemPriority.lookahead);
    expect(f.runner.count, 1);
    expect((await f.service.availability(track)).bundle, isNull);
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
    f.service.didChangeAppLifecycleState(AppLifecycleState.resumed);
    started = f.runner.starts.stream.first;
    await f.service.request(track, StemPriority.manual);
    final retry = await started;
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

  static Future<_TestService> create() async {
    final dir = await Directory.systemTemp.createTemp('bloomee_stem_queue_');
    final file = await File.fromUri(dir.uri.resolve('input.wav'))
        .writeAsBytes([1, 2, 3]);
    final runner = _ControlledRunner();
    final service = StemService(
        sources: _Source(file),
        model: _Model(file),
        runner: runner,
        store: StemStore(dir.path));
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

class _Source implements StemSourceAccess {
  final File file;
  _Source(this.file);
  @override
  bool supports(Track track) => isLocalMediaId(track.id);
  @override
  Future<StemSource> lookup(Track track) async =>
      StemSource(track.id, file.uri, 'r1', 3);
  @override
  Future<File> prepare(StemSource source, Directory work, String jobId,
          StemCancellation cancellation, StemProgress progress) async =>
      file;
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
  final release = Completer<void>();
  _ControlledRun(this.id);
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
      required File model,
      required File input,
      required Directory work,
      required StemCancellation cancellation,
      required StemProgress progress}) async {
    expect(active, isNull);
    expect(jobId, _job);
    count++;
    final run = active = _ControlledRun(jobId);
    progress(StemPhase.separating, 1, 2);
    starts.add(run);
    try {
      await run.release.future;
      cancellation.check();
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
