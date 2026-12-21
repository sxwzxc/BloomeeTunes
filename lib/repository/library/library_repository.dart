import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/core/models/library_search_result.dart';
import 'package:Bloomee/services/db/global_db.dart';
import 'package:Bloomee/services/db/mappers/media_item_mapper.dart';
import 'package:isar_community/isar.dart';

final class LibraryRepository {
  const LibraryRepository(this._database);

  final Future<Isar> _database;

  Future<List<SongSearchResult>> searchSongs(String query) async {
    final term = query.trim();
    if (term.isEmpty) return [];
    final db = await _database;
    return db.txnSync(() {
      final playlists = {for (final list in db.playlistDBs.where().findAllSync())
        if (list.name.isNotEmpty && list.name != SettingKeys.recentlyPlayedPlaylist &&
            list.name != SettingKeys.downloadPlaylist) list.id: list.name};
      final tracks = db.trackDBs.filter().titleContains(term, caseSensitive: false)
          .sortByTitle().limit(500).findAllSync();
      final owner = <int, String>{};
      for (var i = 0; i < tracks.length; i += 128) {
        final ids = tracks.skip(i).take(128).map((track) => track.id);
        final entries = db.playlistEntryDBs.filter()
            .track((q) => q.anyOf(ids, (q, int id) => q.idEqualTo(id)))
            .findAllSync();
        for (final entry in entries) {
          final name = playlists[entry.playlistId];
          if (name == null) continue;
          entry.track.loadSync();
          final id = entry.track.value?.id;
          if (id == null) continue;
          final previous = owner[id];
          if (previous == null ||
              (previous == SettingKeys.localMusicPlaylist && name != previous)) {
            owner[id] = name;
          }
        }
      }
      return [for (final track in tracks)
        if (owner[track.id] case final name?)
          SongSearchResult(song: trackDBToTrack(track), playlistName: name)];
    });
  }
}
