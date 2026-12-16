import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/db/dao/download_dao.dart';
import 'package:Bloomee/services/download/download_storage.dart';
import 'package:Bloomee/services/ios_music_library.dart';
import 'package:Bloomee/src/rust/api/local_music.dart';
import 'package:Bloomee/src/rust/api/plugin/models.dart' show Track;
import 'package:path/path.dart' as p;

class LocalLyricsService {
  final DownloadDAO _downloads;

  const LocalLyricsService(this._downloads);

  Future<Lyrics?> load(Track track) async {
    final ios = IosMusicReference.fromMediaId(track.id);
    if (ios != null && Platform.isIOS) {
      return IosMusicLibrary.withMetadataPath(
          ios, (path) => _read(track, path));
    }

    final record = await _downloads.getDownloadRecord(track.id);
    if (record == null || DownloadStorage.isDocument(record.filePath)) {
      return null;
    }
    return _read(track, p.join(record.filePath, record.fileName));
  }

  static Future<Lyrics?> _read(Track track, String audioPath) async {
    for (final extension in ['.lrc', '.LRC']) {
      final file = File(p.setExtension(audioPath, extension));
      try {
        final stat = await file.stat();
        if (stat.type != FileSystemEntityType.file || stat.size > 1024 * 1024) {
          continue;
        }
        final lyrics = _document(track, utf8.decode(await file.readAsBytes()));
        if (lyrics != null) return lyrics;
      } on FileSystemException catch (error) {
        log('Could not read lyric file: $error', name: 'LocalLyricsService');
      } on FormatException {
        log('Lyric file is not valid UTF-8', name: 'LocalLyricsService');
      }
    }

    final embedded = await readEmbeddedLyrics(filePath: audioPath);
    return embedded == null ? null : _document(track, embedded);
  }

  static Lyrics? _document(Track track, String input) {
    final text = input.trim();
    if (text.isEmpty) return null;
    final timed = ParsedLyrics(syncedLyrics: text, duration: '');
    final hasTiming = timed.lyrics.any((line) => line.text.isNotEmpty);
    if (!hasTiming &&
        const LineSplitter().convert(text).every((line) =>
            line.trim().isEmpty ||
            RegExp(r'^(?:\[[^\]]*\]\s*)+$').hasMatch(line.trim()))) {
      return null;
    }

    return Lyrics(
      id: 'local',
      mediaID: track.id,
      title: track.title,
      artist: track.artists.map((artist) => artist.name).join(', '),
      album: track.album?.title,
      provider: LyricsProvider.local,
      lyricsPlain: hasTiming
          ? timed.lyrics.map((line) => line.text).join('\n').trim()
          : text,
      lyricsSynced: hasTiming ? text : null,
    );
  }
}
