// The old-schema fixture deliberately reuses generated schema callbacks.
// ignore_for_file: invalid_use_of_protected_member

import 'dart:async';
import 'dart:io';

import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/services/db/dao/download_dao.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/db/global_db.dart';
import 'package:Bloomee/src/rust/api/plugin/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:path/path.dart' as p;

import 'support/isar_test_support.dart';

Track _song(String id, {String? title}) => Track(
      id: id,
      title: title ?? id,
      artists: const [],
      thumbnail: const Artwork(url: '', layout: ImageLayout.square),
      isExplicit: false,
    );

CollectionSchema<TrackDB> _schemaBeforeBacklink() {
  const schema = TrackDBSchema;
  // Simulate the existing DB schema with the same stored fields/forward links.
  return CollectionSchema<TrackDB>(
    id: schema.id,
    name: schema.name,
    properties: schema.properties,
    estimateSize: schema.estimateSize,
    serialize: schema.serialize,
    deserialize: schema.deserialize,
    deserializeProp: schema.deserializeProp,
    idName: schema.idName,
    indexes: schema.indexes,
    links: const {},
    embeddedSchemas: schema.embeddedSchemas,
    getId: schema.getId,
    getLinks: (_) => const [],
    attach: (_, id, track) => track.id = id,
    version: schema.version,
  );
}

void main() {
  setUpAll(initializeTestIsar);
  late Directory root;
  late Isar db;

  Future<Isar> open({bool oldSchema = false}) => Isar.open(
        [
          for (final schema in DBProvider.schemas)
            if (oldSchema && schema.id == TrackDBSchema.id)
              _schemaBeforeBacklink()
            else
              schema,
        ],
        name: 'catalog',
        directory: root.path,
        inspector: false,
      );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('bloomee_catalog_test_');
    db = await open();
  });

  tearDown(() async {
    if (db.isOpen) await db.close();
    await root.delete(recursive: true);
  });

  test(
      'batch append finds existing links in an older library and preserves order',
      () async {
    await db.close();
    db = await open(oldSchema: true);
    final oldDao = PlaylistDAO(Future.value(db), TrackDAO(Future.value(db)));
    final localId = await oldDao.ensurePlaylist(SettingKeys.localMusicPlaylist);
    final mixId = await oldDao.ensurePlaylist('Mix');
    await oldDao.addTracksToPlaylist(localId, [_song('local::a')]);
    await oldDao.addTracksToPlaylist(mixId, [_song('local::b')]);
    db.writeTxnSync(() {
      final first = db.playlistEntryDBs
          .where()
          .playlistIdEqualToAnyPosition(localId)
          .findFirstSync()!;
      db.playlistEntryDBs.putSync(first..position = 17);
    });
    await db.close();
    db = await open();

    final tracks = TrackDAO(Future.value(db));
    final playlists = PlaylistDAO(Future.value(db), tracks);
    final downloads = DownloadDAO(Future.value(db), tracks, playlists);
    LocalRecording row(String id, {String? title}) => (
          track: _song('local::$id', title: title),
          path: p.join(root.path, '$id.mp3'),
          modified: DateTime(2026, 1, 1),
        );
    await downloads.putLocalRecordings(localId, [
      row('a', title: 'Updated A'),
      row('b'),
      row('b'),
    ]);
    await downloads.putLocalRecordings(localId, [row('b'), row('c')]);
    final local = await playlists.getPlaylistEntries(localId);
    expect(local.map((entry) => entry.position), [17, 18, 19]);
    expect(local.map((entry) => entry.track.value?.mediaId),
        ['local::a', 'local::b', 'local::c']);
    expect(local.first.track.value?.title, 'Updated A');
    expect(
        (await playlists.getPlaylistTracks(mixId)).single.mediaId, 'local::b');
    expect(await playlists.getPlaylistTrackCount(localId), 3);
  });

  test('library playlist watcher ignores local writes and sees visible changes',
      () async {
    final dao = PlaylistDAO(Future.value(db), TrackDAO(Future.value(db)));
    final local = await dao.ensurePlaylist(SettingKeys.localMusicPlaylist);
    final visible = await dao.ensurePlaylist('Mix');
    final observations = <List<String>>[];
    final initial = Completer<void>();
    final changed = Completer<void>();
    final subscription = (await dao.watchLibraryPlaylists()).listen((rows) {
      final names = rows.map((row) => row.name).toList();
      observations.add(names);
      if (!initial.isCompleted) initial.complete();
      if (names.contains('Renamed') && !changed.isCompleted) changed.complete();
    });
    addTearDown(subscription.cancel);
    await initial.future.timeout(const Duration(seconds: 5));
    await dao.addTracksToPlaylist(local, [_song('local::a')]);
    await dao.updatePlaylistMeta(visible, name: 'Renamed');
    await changed.future.timeout(const Duration(seconds: 5));
    expect(observations, [
      ['Mix'],
      ['Renamed']
    ]);
  });

  test('registered mapping lookup preserves missing-file rows across batches',
      () async {
    final tracks = TrackDAO(Future.value(db));
    final dao = DownloadDAO(
        Future.value(db), tracks, PlaylistDAO(Future.value(db), tracks));
    db.writeTxnSync(() => db.downloadDBs.putAllSync([
          for (var i = 0; i < 270; i++)
            DownloadDB(
                mediaId: 'song-$i',
                fileName: '$i.mp3',
                filePath: root.path,
                lastDownloaded: null),
        ]));
    final ids = {for (var i = 0; i < 260; i++) 'song-$i', 'not-registered'};
    final result = await dao.registeredMappings(ids);
    expect(result, hasLength(260));
    expect(result.map((row) => row.mediaId).toSet(),
        ids.difference({'not-registered'}));
    expect(await dao.registeredMappings({}), isEmpty);
  });
}
