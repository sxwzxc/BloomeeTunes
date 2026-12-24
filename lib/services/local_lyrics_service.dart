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
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

class LocalLyricsService {
  static const _maxSidecarBytes = 1024 * 1024;
  static const _sidecarFormats = ['ttml', 'lrc'];
  static const _sidecarExtensions = [
    '.ttml',
    '.TTML',
    '.Ttml',
    '.lrc',
    '.LRC',
    '.Lrc',
    '.lRc',
    '.lrC',
    '.LRc',
    '.lRC',
    '.LrC',
  ];
  final DownloadDAO _downloads;

  const LocalLyricsService(this._downloads);

  Future<Lyrics?> load(Track track) async {
    final ios = IosMusicReference.fromMediaId(track.id);
    if (ios != null && ios.kind != IosMusicKind.system) {
      return IosMusicLibrary.withMetadataAccess(ios, (access) async {
        final sidecar =
            await _readPlatformSidecar(track, access.readSidecarLyrics);
        return sidecar ?? await _read(track, access.uri.toFilePath());
      });
    }

    final assetId = isLocalMediaId(track.id) ? localIdOf(track.id) : null;
    if (assetId != null && int.tryParse(assetId) != null) {
      final sidecar = await _readPlatformSidecar(
          track,
          (format) => const MethodChannel('ls.bloomee/local_music')
              .invokeMethod<Uint8List>(
                  'readSidecarLyrics', {'id': assetId, 'format': format}));
      if (sidecar != null) return sidecar;
    }

    final record = await _downloads.getDownloadRecord(track.id);
    if (record == null || DownloadStorage.isDocument(record.filePath)) {
      return null;
    }
    return _read(track, p.join(record.filePath, record.fileName));
  }

  static Future<Lyrics?> _read(Track track, String audioPath) async {
    for (final extension in _sidecarExtensions) {
      final file = File(p.setExtension(audioPath, extension));
      try {
        if (await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file) {
          continue;
        }
        final handle = await file.open();
        List<int> bytes;
        try {
          bytes = await handle.read(_maxSidecarBytes + 1);
        } finally {
          await handle.close();
        }
        final lyrics = _sidecarDocument(track, bytes,
            expectTtml: extension.toLowerCase() == '.ttml');
        if (lyrics != null) return lyrics;
      } on FileSystemException catch (error) {
        log('Could not read lyric file: $error', name: 'LocalLyricsService');
      }
    }

    final embedded = await readEmbeddedLyrics(filePath: audioPath);
    return embedded == null ? null : _document(track, embedded);
  }

  static Future<Lyrics?> _readPlatformSidecar(
      Track track, Future<List<int>?> Function(String format) read) async {
    for (final format in _sidecarFormats) {
      try {
        final bytes = await read(format);
        if (bytes == null) continue;
        final lyrics =
            _sidecarDocument(track, bytes, expectTtml: format == 'ttml');
        if (lyrics != null) return lyrics;
      } on MissingPluginException {
        return null;
      } on PlatformException catch (error) {
        log('Could not read $format platform lyric file',
            name: 'LocalLyricsService', error: error);
      }
    }
    return null;
  }

  static Lyrics? _sidecarDocument(Track track, List<int> bytes,
      {required bool expectTtml}) {
    if (bytes.isEmpty || bytes.length > _maxSidecarBytes) return null;
    final littleEndian =
        bytes.length >= 2 && bytes[0] == 0xff && bytes[1] == 0xfe;
    final bigEndian = bytes.length >= 2 && bytes[0] == 0xfe && bytes[1] == 0xff;
    try {
      if (littleEndian || bigEndian) {
        if (bytes.length.isOdd) return null;
        return _document(
            track,
            String.fromCharCodes([
              for (var i = 2; i < bytes.length; i += 2)
                if (littleEndian)
                  bytes[i] | (bytes[i + 1] << 8)
                else
                  (bytes[i] << 8) | bytes[i + 1],
            ]),
            expectTtml: expectTtml);
      }
      return _document(track, utf8.decode(bytes), expectTtml: expectTtml);
    } on FormatException {
      return null;
    }
  }

  static Lyrics? _document(Track track, String input,
      {bool expectTtml = false}) {
    final text = input.trim();
    if (text.isEmpty) return null;
    final timed = ParsedLyrics(syncedLyrics: text, duration: '');
    final hasCues = timed.lyrics.any((line) => line.text.isNotEmpty);
    final isTtml = ParsedLyrics.looksLikeTtml(text);
    if ((expectTtml && !isTtml) || (isTtml && !hasCues)) return null;
    if (!hasCues &&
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
      lyricsPlain: hasCues
          ? timed.lyrics
              .map((line) => line.textWithSupplements)
              .join('\n')
              .trim()
          : text,
      lyricsSynced: hasCues ? text : null,
      parsedLyrics: hasCues ? timed : null,
    );
  }
}
