import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Bloomee/blocs/lyrics/lyrics_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/db/dao/download_dao.dart';
import 'package:Bloomee/services/db/dao/lyrics_dao.dart';
import 'package:Bloomee/services/db/global_db.dart';
import 'package:Bloomee/services/local_lyrics_service.dart';
import 'package:Bloomee/services/ios_music_library.dart';
import 'package:Bloomee/src/rust/frb_generated.dart';
import 'package:Bloomee/src/rust/api/plugin/models.dart'
    show Track, Artwork, ImageLayout;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:isar_community/isar.dart';
import 'package:path/path.dart' as p;

import 'support/player_test_fixture.dart';
import 'support/lyrics_test_documents.dart';

class _Cache extends LyricsDAO {
  _Cache() : super(Completer<Isar>().future);
  @override
  Future<Lyrics?> getLyrics(String mediaID) async => null;
}

class _Downloads implements DownloadDAO {
  _Downloads(this.record);

  final DownloadDB? record;

  @override
  Future<DownloadDB?> getDownloadRecord(String mediaId) async =>
      record?.mediaId == mediaId ? record : null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _EmbeddedTags implements RustLibApi {
  final paths = <String>[];
  @override
  Future<String?> crateApiLocalMusicReadEmbeddedLyrics(
      {required String filePath}) async {
    paths.add(filePath);
    return 'Embedded lyrics';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const track = Track(
      id: 'current',
      title: 'Diagnostic song',
      artists: [],
      thumbnail: Artwork(url: '', layout: ImageLayout.square),
      isExplicit: false);
  Track trackWithId(String id) => Track(
        id: id,
        title: track.title,
        artists: track.artists,
        thumbnail: track.thumbnail,
        isExplicit: track.isExplicit,
      );

  LyricsCubit setup({DownloadDB? file}) {
    final player = TestMusicPlayer();
    final playerCubit = BloomeePlayerCubit(player);
    final cubit = LyricsCubit(playerCubit,
        lyricsDao: _Cache(),
        loadLocalLyrics: LocalLyricsService(_Downloads(file)).load);
    addTearDown(() async {
      await cubit.close();
      await playerCubit.close();
      await player.closeStreams();
    });
    return cubit;
  }

  test('local playback without cached lyrics finishes the lookup', () async {
    final cubit = setup();
    await cubit.getLyrics(track);
    expect(cubit.state,
        isA<LyricsError>().having((s) => s.track.id, 'id', track.id));
    expect(cubit.state, isNot(isA<LyricsNoPlugin>()));
  });

  for (final (extension, text, start, words) in [
    ('.lrc', '\uFEFF[ar:Example]\r\n[00:03.25]First line\r\n', 3250, 0),
    ('.lrc', '[00:03.25]<00:03.25>First <00:03.8>line<00:04.2>', 3250, 2),
    ('.LRC', 'First line', null, 0),
  ]) {
    test('offline lyrics loads $extension with $words timed words', () async {
      final folder = await Directory.systemTemp.createTemp('local-lyrics-');
      final sidecar = File(p.join(folder.path, 'Demo track$extension'));
      addTearDown(() async {
        if (await sidecar.exists()) await sidecar.delete();
        await folder.delete();
      });
      await sidecar.writeAsString(text);
      final cubit = setup(
          file: DownloadDB(
              mediaId: track.id,
              fileName: 'Demo track.mp3',
              filePath: folder.path,
              lastDownloaded: null));

      await cubit.getLyrics(track);
      expect(cubit.state, isA<LyricsLoaded>());
      expect(cubit.state.lyrics.mediaID, track.id);
      expect(cubit.state.lyrics.provider, LyricsProvider.local);
      expect(cubit.state.lyrics.lyricsPlain, 'First line');
      expect(
          cubit.state.lyrics.parsedLyrics?.lyrics.single.start.inMilliseconds,
          start);
      expect(cubit.state.lyrics.parsedLyrics?.lyrics.single.words.length ?? 0,
          words);
    });
  }

  test('reads a UTF-16 LRC beside the exact audio basename', () async {
    final folder = await Directory.systemTemp.createTemp('local-lyrics-');
    addTearDown(() => folder.delete(recursive: true));
    await File(p.join(folder.path, 'Demo track.LrC')).writeAsBytes([
      0xff,
      0xfe,
      for (final unit in '[00:03.25]First line'.codeUnits) ...[
        unit & 0xff,
        unit >> 8,
      ],
    ]);
    final cubit = setup(
        file: DownloadDB(
      mediaId: track.id,
      fileName: 'Demo track.mp3',
      filePath: folder.path,
      lastDownloaded: null,
    ));
    await cubit.getLyrics(track);
    expect(cubit.state, isA<LyricsLoaded>());
    expect(cubit.state.lyrics.lyricsPlain, 'First line');
    expect(cubit.state.lyrics.parsedLyrics?.lyrics.single.start.inMilliseconds,
        3250);
  });

  test('iOS reads the companion while scoped and falls back to embedded text',
      () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final root = await Directory.systemTemp.createTemp('local-lyrics-');
    final audioPath = p.join(root.path, 'File.mp3');
    final tags = _EmbeddedTags();
    RustLib.initMock(api: tags);
    addTearDown(RustLib.dispose);
    addTearDown(() => root.delete(recursive: true));
    addTearDown(() =>
        messenger.setMockMethodCallHandler(IosMusicLibrary.channel, null));
    const ref = IosMusicReference(IosMusicKind.folder, [
      '6A71E19B-F339-4A08-B46C-3F6776EA4BC0',
      'Album',
      'File.mp3',
    ]);
    var sidecar = '[00:02.30]Folder lyrics';
    final calls = <String>[];
    messenger.setMockMethodCallHandler(IosMusicLibrary.channel, (call) async {
      final format = call.method == 'readSidecarLyrics'
          ? (call.arguments as Map)['format']
          : null;
      calls.add(format == null ? call.method : format as String);
      return switch (call.method) {
        'acquireMetadata' => {'path': audioPath, 'token': 'lease'},
        'readSidecarLyrics' => format == 'lrc'
            ? Uint8List.fromList(utf8.encode(sidecar))
            : Uint8List.fromList(utf8.encode('<tt><body>')),
        'releaseAccess' => null,
        _ => throw UnsupportedError(call.method),
      };
    });
    final service = LocalLyricsService(_Downloads(null));
    final linked = trackWithId(ref.mediaId);
    expect((await service.load(linked))?.lyricsPlain, 'Folder lyrics');
    expect(tags.paths, isEmpty);
    expect(calls, ['acquireMetadata', 'ttml', 'lrc', 'releaseAccess']);

    sidecar = '[ar:Metadata only]';
    expect((await service.load(linked))?.lyricsPlain, 'Embedded lyrics');
    expect(tags.paths, [audioPath]);
    expect(calls.last, 'releaseAccess');
  });

  test('Android reads the original-directory companion before its cached copy',
      () async {
    const channel = MethodChannel('ls.bloomee/local_music');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'readSidecarLyrics');
      expect(call.arguments, {'id': '3001', 'format': 'ttml'});
      return Uint8List.fromList(utf8.encode(annotatedTtml));
    });
    final service = LocalLyricsService(_Downloads(null));
    final android = trackWithId(buildMobileLocalMediaId('3001'));
    final document = await service.load(android);
    expect(document?.hasSyncedContent, isTrue);
    expect(document?.lyricsPlain, contains('The sky & stars'));
    expect(document?.parsedLyrics?.lyrics.last.supplements, hasLength(1));
    expect(document?.parsedLyrics?.lyrics.last.ruby, hasLength(1));
  });

  test('prefers the matching TTML sidecar and falls back to LRC if invalid',
      () async {
    final folder = await Directory.systemTemp.createTemp('local-lyrics-');
    final rich = File(p.join(folder.path, 'Demo track.TTML'));
    final lrc = File(p.join(folder.path, 'Demo track.lrc'));
    addTearDown(() async {
      await rich.delete();
      await lrc.delete();
      await folder.delete();
    });
    await rich.writeAsString(annotatedTtml);
    await lrc.writeAsString('[00:03]LRC fallback');
    final service = LocalLyricsService(_Downloads(DownloadDB(
      mediaId: track.id,
      fileName: 'Demo track.mp3',
      filePath: folder.path,
      lastDownloaded: null,
    )));

    final document = await service.load(track);
    expect(document?.lyricsPlain, contains('sora to hoshi'));
    expect(document?.lyricsSynced, annotatedTtml.trim());
    await rich.writeAsString('<tt><body>');
    expect((await service.load(track))?.lyricsPlain, 'LRC fallback');
  });
}
