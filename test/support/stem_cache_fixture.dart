import 'dart:io';

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/stems/stem_model.dart';
import 'package:Bloomee/services/stems/stem_models.dart';
import 'package:Bloomee/services/stems/stem_service.dart';
import 'package:Bloomee/services/stems/stem_store.dart';

const testStemSong = Track(
  id: 'local::export-test',
  title: 'Demo: One/Two',
  artists: [],
  thumbnail: Artwork(url: '', layout: ImageLayout.square),
  isExplicit: false,
);

final class TestStemCache {
  static const originalBytes = [1, 2, 3];
  static final vocalBytes = List<int>.filled(128, 4);
  static final instrumentalBytes = List<int>.filled(128, 7);

  final Directory dir;
  final File original;
  final StemStore store;
  final StemService service;
  final StemSource source;

  TestStemCache._(
      this.dir, this.original, this.store, this.service, this.source);

  static Future<TestStemCache> create({
    bool ready = true,
    List<Track> otherTracks = const [],
    StemRunner? runner,
    StemModel? model,
  }) async {
    final dir = await Directory.systemTemp.createTemp('bloomee_export_test_');
    final original = await File.fromUri(dir.uri.resolve('original.flac'))
        .writeAsBytes(originalBytes);
    final source = StemSource(testStemSong.id, original.uri, 'revision', 3);
    final store = StemStore(dir.path);
    final service = StemService(
      sources: _Source({
        source.trackId: source,
        for (final track in otherTracks)
          track.id: StemSource(track.id, original.uri, 'other-revision', 3),
      }),
      runner: runner ?? _NoRunner(),
      model: model ?? EmbeddedStemModel(store.root),
      store: store,
    );
    await service.initialize();
    final fixture = TestStemCache._(dir, original, store, service, source);
    if (ready) await fixture.publish();
    return fixture;
  }

  Future<StemBundle> publish(
      {Track track = testStemSong, List<int>? playableAudio}) async {
    final source = track.id == this.source.trackId
        ? this.source
        : StemSource(track.id, original.uri, 'other-revision', 3);
    final job = 'a' * 32;
    final work = await store.createWork(job);
    final vocals = await File.fromUri(work.uri.resolve('vocals.flac'))
        .writeAsBytes(playableAudio ?? vocalBytes);
    final instrumental =
        await File.fromUri(work.uri.resolve('instrumental.flac'))
            .writeAsBytes(playableAudio ?? instrumentalBytes);
    try {
      return await store.commit(
        jobId: job,
        source: source,
        sourceSha256: await stemFileSha256(original.path),
        work: work,
        output: StemOutput(1, await stemFileSha256(vocals.path),
            await stemFileSha256(instrumental.path)),
        trackTitle: track.title,
        cancellation: StemCancellation(),
      );
    } finally {
      await store.discardWork(work);
    }
  }

  Future<void> close() async {
    await service.dispose();
    await dir.delete(recursive: true);
  }
}

class _Source implements StemSourceAccess {
  final Map<String, StemSource> sources;
  _Source(this.sources);

  @override
  bool supports(Track track) => sources.containsKey(track.id);

  @override
  Future<StemSource?> lookup(Track track) async => sources[track.id];

  @override
  Future<PreparedStemInput> prepare(
          StemSource source,
          Directory work,
          String jobId,
          StemCancellation cancellation,
          StemProgress progress) async =>
      PreparedStemInput(File.fromUri(source.uri));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoRunner implements StemRunner {
  @override
  Future<void> releaseIdleSession() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
