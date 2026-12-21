import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/db/mappers/media_item_mapper.dart';

typedef StemBenchmarkPlaylist = ({String title, Future<List<Track>> Function() load});

abstract final class StemLibrary {
  static TrackDAO get _tracks => TrackDAO(DBProvider.db);
  static PlaylistDAO get _playlists => PlaylistDAO(DBProvider.db, _tracks);

  static Future<Map<String, Track>> findTracks(Iterable<String> ids) => _tracks.getTracksByMediaIds(ids);

  static Future<List<Track>> localTracks() async =>
      (await _playlists.loadPlaylist(SettingKeys.localMusicPlaylist)).tracks;

  static Future<List<StemBenchmarkPlaylist>> playlists(String localTitle) async {
    final dao = _playlists;
    return [
      (title: localTitle, load: localTracks),
      for (final playlist in await dao.getAllPlaylists())
        if (!playlist.name.startsWith('_') && playlist.name != SettingKeys.recentlyPlayedPlaylist)
          (title: playlist.name, load: () async => (await dao.getPlaylistTracks(playlist.id))
              .map(trackDBToTrack).toList()),
    ];
  }
}
