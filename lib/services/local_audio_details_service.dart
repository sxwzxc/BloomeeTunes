import 'dart:io';

import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/db/dao/download_dao.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/db/global_db.dart';
import 'package:Bloomee/services/download/download_storage.dart';
import 'package:Bloomee/services/ios_music_library.dart';
import 'package:Bloomee/src/rust/api/audio_properties.dart';
import 'package:path/path.dart' as p;

class LocalAudioDetails {
  final String? fileName;
  final String? location;
  final int? sizeBytes;
  final AudioFileProperties? audio;

  const LocalAudioDetails({
    this.fileName,
    this.location,
    this.sizeBytes,
    this.audio,
  });
}

typedef LocalAudioDetailsLoader = Future<LocalAudioDetails?> Function(
    String mediaId);

class LocalAudioDetailsService {
  const LocalAudioDetailsService({
    this.findRecord = _findLocalRecord,
    this.readProperties = readAudioFileProperties,
  });

  final Future<DownloadDB?> Function(String mediaId) findRecord;
  final Future<AudioFileProperties> Function({required String filePath})
      readProperties;

  Future<LocalAudioDetails?> load(String mediaId) async {
    final reference = IosMusicReference.fromMediaId(mediaId);
    if (reference != null) return _loadIos(reference);

    final record = await findRecord(mediaId);
    if (record == null) return null;
    if (DownloadStorage.isDocument(record.filePath)) {
      return LocalAudioDetails(
        fileName: record.fileName.isEmpty ? null : record.fileName,
        location: record.filePath,
      );
    }
    return _readFile(p.join(record.filePath, record.fileName), record.fileName);
  }

  Future<LocalAudioDetails?> _loadIos(IosMusicReference reference) async {
    if (reference.kind == IosMusicKind.system) {
      final values =
          await IosMusicLibrary.channel.invokeMapMethod<String, Object?>(
        'systemTrackDetails',
        {'uri': reference.uri.toString()},
      );
      if (values == null) return null;
      return LocalAudioDetails(
        fileName: values['fileName'] as String?,
        location: values['location'] as String?,
        sizeBytes: values['sizeBytes'] as int?,
        audio: AudioFileProperties(
          codec: values['codec'] as String?,
          audioBitrateKbps: values['audioBitrateKbps'] as int?,
          sampleRateHz: values['sampleRateHz'] as int?,
          bitDepth: values['bitDepth'] as int?,
          channels: values['channels'] as int?,
        ),
      );
    }

    final fileName = reference.path.last;
    try {
      return await IosMusicLibrary.withMetadataPath(
        reference,
        (path) => _readFile(path, fileName),
      );
    } on Exception {
      // The original name is still known when the provider can't read it.
      return LocalAudioDetails(fileName: fileName);
    }
  }

  Future<LocalAudioDetails> _readFile(String path, String name) async {
    final stat = await File(path).stat();
    AudioFileProperties? audio;
    if (stat.type == FileSystemEntityType.file) {
      try {
        audio = await readProperties(filePath: path);
      } on Exception {
        // A parser failure must not hide the file's name, address or size.
      }
    }
    return LocalAudioDetails(
      fileName: name,
      location: path,
      sizeBytes: stat.size >= 0 ? stat.size : null,
      audio: audio,
    );
  }

  static Future<DownloadDB?> _findLocalRecord(String mediaId) {
    final db = DBProvider.db;
    final tracks = TrackDAO(db);
    final playlists = PlaylistDAO(db, tracks);
    return DownloadDAO(db, tracks, playlists).getDownloadRecord(mediaId);
  }
}
