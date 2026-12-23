import 'dart:io';
import 'dart:typed_data';

import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/routes/app_router.dart';
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:Bloomee/services/db/dao/download_dao.dart';
import 'package:Bloomee/services/db/dao/playback_stats_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/db/global_db.dart';
import 'package:Bloomee/services/player/local_playback_uri.dart';
import 'package:Bloomee/services/player/media_resolver_service.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/services/player/player_error_handler.dart';
import 'package:Bloomee/services/stems/stem_models.dart';
import 'package:Bloomee/src/rust/api/plugin/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:isar_community/isar.dart';
import 'package:media_kit/media_kit.dart' show MediaKit;
import 'package:path/path.dart' as p;

import 'support/isar_test_support.dart';
import 'support/stem_cache_fixture.dart';

class _Downloads implements DownloadDAO {
  _Downloads([this.record]);
  final DownloadDB? record;

  @override
  Future<DownloadDB?> getDownloadRecord(String mediaId) async =>
      record?.mediaId == mediaId ? record : null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LocalResolver extends MediaResolverService {
  _LocalResolver(this.uri) : super(downloadDao: _Downloads());

  final Uri uri;

  @override
  Future<ResolvedMediaSource> resolve(Track track) async =>
      ResolvedMediaSource(uri);
}

Track _song(String id) => Track(
    id: id,
    title: id,
    url: 'https://example.org/song',
    artists: const [],
    thumbnail: const Artwork(url: '', layout: ImageLayout.square),
    isExplicit: false);

Future<File> _wav(Directory directory) async {
  const dataLength = 48000 * 2 * 2;
  final bytes = ByteData(44 + dataLength)
    ..setUint32(0, 0x52494646)
    ..setUint32(4, dataLength + 36, Endian.little)
    ..setUint32(8, 0x57415645)
    ..setUint32(12, 0x666d7420)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, 48000, Endian.little)
    ..setUint32(28, 96000, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(36, 0x64617461)
    ..setUint32(40, dataLength, Endian.little);
  return File(p.join(directory.path, 'local.wav'))
      .writeAsBytes(bytes.buffer.asUint8List());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final library = Platform.environment['MPV_TEST_LIBRARY'] ??
      (Platform.isWindows
          ? p.absolute('build/windows/x64/runner/Debug/libmpv-2.dll')
          : null);
  final canRun = library != null && File(library).existsSync();

  test('app navigation exposes only local music, library, and settings', () {
    final routes = AppRouter.globalRouter.configuration.routes;
    final shell = routes.whereType<StatefulShellRoute>().single;
    expect(
        shell.branches.map((branch) => (branch.routes.single as GoRoute).path),
        ['/LocalMusic', '/Library', '/Settings']);
  });

  test('playback accepts local files but not URLs or remote file shares', () {
    expect(isLocalPlaybackUri(Uri.file(p.absolute('music.wav'))), isTrue);
    for (final url in [
      'https://example.org/music.wav',
      'http://127.0.0.1/music.wav',
      'file://remote-host/music.wav',
      'file:///tmp/remote-playlist.m3u',
      'rtsp://example.org/music',
    ]) {
      expect(isLocalPlaybackUri(Uri.parse(url)), isFalse, reason: url);
    }
  });

  test('a previously downloaded online track resolves to its saved file',
      () async {
    final directory = await Directory.systemTemp.createTemp('local_resolver_');
    addTearDown(() => directory.delete(recursive: true));
    final file = await _wav(directory);
    final track = _song('old-provider::song');
    final resolver = MediaResolverService(
        downloadDao: _Downloads(DownloadDB(
            mediaId: track.id,
            fileName: p.basename(file.path),
            filePath: directory.path,
            lastDownloaded: null)));

    expect((await resolver.resolve(track)).uri, file.uri);
  });

  test('a track with no saved audio cannot fall back to its online URL',
      () async {
    final resolver = MediaResolverService(downloadDao: _Downloads());
    await expectLater(resolver.resolve(_song('old-provider::song')),
        throwsA(isA<FileSystemException>()));
  });

  testWidgets('a missing local file skips without scheduling a retry',
      (tester) async {
    final errors = PlayerErrorHandler();
    addTearDown(errors.dispose);
    final song = _song('missing');
    var skips = 0;
    var retries = 0;
    errors.onSkipToNext = () => skips++;
    errors.onRetryCurrentTrack = () => retries++;
    errors.registerAttempt(song.id);
    const error = FileSystemException('No local audio file');
    errors.handleError(
        errors.categorizeError(error), error.message, song, error);
    await tester.pump(const Duration(seconds: 15));
    expect(skips, 1);
    expect(retries, 0);
  });

  testWidgets(
      'retry attempts are handled once each and switching tracks cancels old retries',
      (tester) async {
    final errors = PlayerErrorHandler();
    addTearDown(errors.dispose);
    final song = _song('first');
    var retries = 0;
    errors.onRetryCurrentTrack = () {
      retries++;
      errors.registerAttempt(song.id);
    };
    errors.registerAttempt(song.id);
    errors.handleError(PlayerErrorType.playbackError, 'first failure', song);
    errors.handleError(
        PlayerErrorType.playbackError, 'duplicate failure', song);
    await tester.pump(const Duration(seconds: 1));
    expect(retries, 1);
    errors.handleError(PlayerErrorType.playbackError, 'retry failure', song);
    expect(errors.lastError.value!.message, 'retry failure');
    errors.registerAttempt('next');
    await tester.pump(const Duration(seconds: 3));
    expect(retries, 1);
    errors.handleError(
        PlayerErrorType.playbackError, 'next track failure', _song('next'));
    expect(errors.lastError.value!.failedTrack!.id, 'next');
    errors.resetCircuitBreaker();
    await tester.pump(const Duration(seconds: 2));
    expect(retries, 1, reason: 'Stopping must cancel the pending retry.');
  });

  testWidgets('playback progress cannot replenish the automatic retry budget',
      (tester) async {
    final errors = PlayerErrorHandler();
    addTearDown(errors.dispose);
    final song = _song('intermittent');
    var retries = 0;
    var skips = 0;
    errors.onRetryCurrentTrack = () {
      retries++;
      errors.registerAttempt(song.id);
    };
    errors.onSkipToNext = () => skips++;
    errors.registerAttempt(song.id);
    for (var i = 0; i < 4; i++) {
      errors.markTrackSuccess(song.id);
      errors.handleError(PlayerErrorType.playbackError, 'reset', song);
      await tester.pump(const Duration(seconds: 10));
    }
    expect(retries, 3);
    expect(skips, 1);
  });

  testWidgets('pause cancels a scheduled recovery', (tester) async {
    final errors = PlayerErrorHandler();
    addTearDown(errors.dispose);
    var retries = 0;
    errors.onRetryCurrentTrack = () => retries++;
    errors.registerAttempt('paused');
    errors.handleError(PlayerErrorType.playbackError, 'reset', _song('paused'));
    errors.cancelPendingRetry();
    await tester.pump(const Duration(seconds: 10));
    expect(retries, 0);
  });

  test('native player opens cached stems directly without their original file',
      () async {
    MediaKit.ensureInitialized(libmpv: library);
    await initializeTestIsar();
    final cache = await TestStemCache.create(ready: false);
    addTearDown(cache.close);
    final audio = await _wav(cache.dir);
    final bundle = await cache.publish(playableAudio: await audio.readAsBytes());
    final db = await Isar.open(DBProvider.schemas,
        directory: cache.dir.path, name: 'stem_result_playback', inspector: false);
    DBProvider.db = Future.value(db);
    addTearDown(db.close);
    final player = BloomeeMusicPlayer(
      stemService: cache.service,
      resolver: MediaResolverService(downloadDao: _Downloads(DownloadDB(
          mediaId: testStemSong.id,
          fileName: p.basename(audio.path),
          filePath: audio.parent.path,
          lastDownloaded: null))),
      recordPlay: (_) async {},
    );
    addTearDown(() async {
      await player.stop();
      await player.onTaskRemoved();
    });
    await player.sessionReady;
    await player.engine.setVolume(0);

    Future<EngineResult> play(StemMode mode) => player.playStemResult(
        testStemSong, bundle, mode, queueTitle: 'Separated');
    expect(await play(StemMode.original), isA<EngineSuccess>());
    expect(player.stemMode, StemMode.original);
    await audio.delete();
    await cache.original.delete();

    for (final mode in [StemMode.vocals, StemMode.instrumental]) {
      expect(await play(mode), isA<EngineSuccess>());
      expect(player.stemMode, mode);
      expect(player.currentTrackInfo.id, testStemSong.id);
      expect(player.queueTracks.single.id, testStemSong.id);
    }
    expect(await play(StemMode.original), isA<EngineFailure>());
    expect(player.stemMode, StemMode.original);
  }, skip: !canRun);

  test('a temporary song finishes into the original queue and keeps its slot',
      () async {
    MediaKit.ensureInitialized(libmpv: library);
    await initializeTestIsar();
    final directory = await Directory.systemTemp.createTemp('one_off_playback_');
    addTearDown(() => directory.delete(recursive: true));
    final audio = await _wav(directory);
    final db = await Isar.open(DBProvider.schemas,
        directory: directory.path, name: 'one_off_playback', inspector: false);
    DBProvider.db = Future.value(db);
    addTearDown(db.close);
    final player = BloomeeMusicPlayer(
      resolver: _LocalResolver(audio.uri),
      recordPlay: (_) async {},
    );
    addTearDown(() async {
      await player.stop();
      await player.onTaskRemoved();
    });
    await player.sessionReady;
    await player.engine.setVolume(0);
    player.setCrossfadeDuration(Duration.zero);

    final tracks = ['first', 'next', 'last'].map(_song).toList();
    await player.loadPlaylist(Playlist(tracks: tracks, title: 'Mix'));
    await player.playTrackWithoutReplacingQueue(tracks.last);
    expect(player.currentTrackInfo.id, 'last');
    expect(player.engine.playing, isTrue);
    expect(player.queueTitle.value, 'Mix');
    expect(player.queueTracks, orderedEquals(tracks));

    await player.mediaItem
        .firstWhere((item) => item?.id == 'next')
        .timeout(const Duration(seconds: 10));
    expect(player.currentQueueIndex, 1);
    await player.mediaItem
        .firstWhere((item) => item?.id == 'last')
        .timeout(const Duration(seconds: 10));
    expect(player.currentQueueIndex, 2);
    expect(player.temporaryQueueAnchorIndex, isNull);

    await player.flushSession();
    final stats = await PlaybackStatsDAO(Future.value(db)).watch().first;
    final recorded = stats.map((row) => (
        row.song.title, row.plays, row.selected, row.completed, row.listenedMs));
    final selected = stats.singleWhere((row) => row.song.title == 'last');
    expect(selected.selected, 1);
    expect(selected.completed, greaterThanOrEqualTo(1), reason: '$recorded');
    expect(selected.listenedMs, greaterThanOrEqualTo(1900), reason: '$recorded');
    final automatic = stats.singleWhere((row) => row.song.title == 'next');
    expect(automatic.selected, 0);
    expect(automatic.completed, 1, reason: '$recorded');
  }, skip: canRun ? false : 'Native libmpv unavailable.');

  test('native player rejects remote sources and still plays local WAVs',
      () async {
    MediaKit.ensureInitialized(libmpv: library);
    final directory = await Directory.systemTemp.createTemp('local_engine_');
    addTearDown(() => directory.delete(recursive: true));
    final file = await _wav(directory);
    final engine = PlayerEngine();
    addTearDown(engine.dispose);
    await engine.setVolume(0);

    final remote = Uri.parse('https://example.org/music.wav');
    expect(await engine.openDirect(remote), isA<EngineFailure>());
    expect(await engine.preloadNext(remote), isFalse);
    expect(await engine.preloadNext(file.uri), isTrue);
    expect(
        await engine.activatePreloaded(autoPlay: false), isA<EngineSuccess>());
    expect(engine.playing, isFalse);

    await engine.stop();
    expect(await engine.openDirect(file.uri, autoPlay: false),
        isA<EngineSuccess>());
    await engine.play();
    await engine.positionStream
        .firstWhere((position) => position > Duration.zero)
        .timeout(const Duration(seconds: 10));
  }, skip: canRun ? false : 'Native libmpv unavailable.');
}
