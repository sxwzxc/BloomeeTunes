import 'dart:convert';
import 'dart:io';

import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/db/dao/download_dao.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/ios_music_library.dart';
import 'package:Bloomee/services/local_music_service.dart';
import 'package:Bloomee/src/rust/api/local_music.dart';
import 'package:Bloomee/src/rust/api/plugin/models.dart';
import 'package:Bloomee/src/rust/frb_generated.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:path/path.dart' as p;

import 'support/isar_test_support.dart';

class _TagsWithoutCover implements RustLibApi {
  @override
  Future<LocalTrackMeta> crateApiLocalMusicReadAudioMetadata({
    required String filePath,
    required String coverCacheDir,
  }) async =>
      LocalTrackMeta(
        filePath: filePath,
        title: 'Tagged song',
        artists: [],
        fileSize: BigInt.from(100),
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeTestIsar);

  test('iOS upgrades a cached folder track in place and repairs evicted art',
      () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final root = await Directory.systemTemp.createTemp('ios-artwork-');
    final isar = await Isar.open(DBProvider.schemas,
        directory: root.path, name: 'ios_artwork', inspector: false);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(paths, null);
      messenger.setMockMethodCallHandler(IosMusicLibrary.channel, null);
      RustLib.dispose();
      await isar.close();
      await root.delete(recursive: true);
    });
    RustLib.initMock(api: _TagsWithoutCover());
    final db = Future.value(isar);
    final tracks = TrackDAO(db);
    final playlists = PlaylistDAO(db, tracks);
    final settings = SettingsDAO(db);
    final service = LocalMusicService(
        downloadDao: DownloadDAO(db, tracks, playlists),
        playlistDao: playlists,
        settingsDao: settings);
    const ref = IosMusicReference(IosMusicKind.folder, [
      '6A71E19B-F339-4A08-B46C-3F6776EA4BC0',
      'Album',
      'File.m4a',
    ]);
    final playlist =
        await playlists.ensurePlaylist(SettingKeys.localMusicPlaylist);
    final old = Track(
      id: ref.mediaId,
      title: 'Old track',
      artists: const [],
      thumbnail: const Artwork(url: '', layout: ImageLayout.square),
      isExplicit: false,
    );
    await playlists.addTrackToPlaylist(playlist, old);
    await playlists.setTrackLiked(old, true);
    final oldDbId = (await tracks.getTrackDBByMediaId(old.id))!.id;
    await settings.putSettingStr(
        'iosMusicContentVersions', jsonEncode({old.id: '100:1'}));
    messenger.setMockMethodCallHandler(paths, (_) async => root.path);
    var artworkReads = 0;
    var offline = false;
    messenger.setMockMethodCallHandler(IosMusicLibrary.channel, (call) async {
      switch (call.method) {
        case 'scan':
          return {
            'complete': [ref.source],
            'unavailable': [],
            'system': 'off',
            'cloud': 0,
            'protected': 0,
            'unreadable': 0,
            'entries': [
              {
                'kind': 'folder',
                'source': ref.source,
                'path': ref.path.skip(1).toList(),
                'size': 100,
                'mtime': 1,
                'directoryMtime': 1,
                'title': 'File',
                'offline': offline,
              }
            ],
          };
        case 'acquireMetadata':
          return {'path': p.join(root.path, 'File.m4a'), 'token': 'test-lease'};
        case 'readArtwork':
          expect(call.arguments, {'token': 'test-lease'});
          artworkReads++;
          return Uint8List.fromList([1, 2, 3]);
        case 'releaseAccess':
          return null;
        default:
          throw UnsupportedError(call.method);
      }
    });

    await service.scanIos();
    final updated = (await service.getLocalTracks()).single;
    expect(updated.id, old.id);
    expect(updated.title, 'Tagged song');
    final art = File(updated.thumbnail.url);
    expect(await art.readAsBytes(), [1, 2, 3]);
    expect((await tracks.getTrackDBByMediaId(old.id))!.id, oldDbId);
    expect(
        (await playlists.loadPlaylist(PlaylistDAO.likedPlaylist))
            .tracks
            .single
            .thumbnail
            .url,
        art.path);

    await service.scanIos();
    expect(artworkReads, 1);
    await art.delete();
    offline = true;
    await service.scanIos();
    expect(artworkReads, 1);
    offline = false;
    await service.scanIos();
    expect(artworkReads, 2);
    expect(await art.exists(), isTrue);
  });
}
