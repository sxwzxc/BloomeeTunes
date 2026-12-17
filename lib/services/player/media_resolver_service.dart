import 'dart:io';

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/db/dao/download_dao.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/download/download_storage.dart';
import 'package:Bloomee/services/ios_music_library.dart';
import 'package:Bloomee/services/player/local_playback_uri.dart';

class ResolvedMediaSource {
  final Uri uri;
  final Uri? analysisUri;
  final String? sourceRevision;

  const ResolvedMediaSource(this.uri, {this.analysisUri, this.sourceRevision});
}

/// Resolves imported tracks and existing downloads without consulting a source
/// plugin or the track's original URL.
class MediaResolverService {
  final DownloadDAO _downloadDao;

  MediaResolverService({required DownloadDAO downloadDao})
      : _downloadDao = downloadDao;

  factory MediaResolverService.create() {
    final trackDao = TrackDAO(DBProvider.db);
    final playlistDao = PlaylistDAO(DBProvider.db, trackDao);
    return MediaResolverService(
      downloadDao: DownloadDAO(DBProvider.db, trackDao, playlistDao),
    );
  }

  Future<ResolvedMediaSource> resolve(Track track) async {
    final ios = IosMusicReference.fromMediaId(track.id);
    if (ios != null && Platform.isIOS) {
      return ResolvedMediaSource(await IosMusicLibrary.playbackUri(ios),
          analysisUri: ios.uri);
    }
    final record = await _downloadDao.getDownloadRecord(track.id);
    if (record != null) {
      final uri = DownloadStorage.mediaUri(record.filePath, record.fileName);
      if (isLocalPlaybackUri(uri)) {
        return ResolvedMediaSource(uri,
            sourceRevision: record.lastDownloaded?.toIso8601String());
      }
    }
    throw FileSystemException('No local audio file for "${track.title}"');
  }
}
