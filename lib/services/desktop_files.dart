import 'dart:convert';
import 'dart:io';

import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:Bloomee/services/local_music_service.dart';
import 'package:Bloomee/services/player/playback_slice.dart';
import 'package:path/path.dart' as p;

abstract final class DesktopFiles {
  static const playlistExtensions = ['m3u', 'm3u8'];
  static const backupExtensions = ['json', 'isar', 'db'];
  static const _maxBytes = 1024 * 1024;
  static const _maxEntries = 4096;

  static String extension(String path) => p.extension(path).toLowerCase().replaceFirst('.', '');

  static String? pathOf(String value, {String? relativeTo}) {
    if (value.isEmpty || value.startsWith('--') || value.contains('\u0000')) return null;
    try {
      if (value.toLowerCase().startsWith('file:')) {
        final uri = Uri.parse(value);
        if (uri.host.isNotEmpty && uri.host != 'localhost') return null;
        value = uri.toFilePath();
      } else if (!p.isAbsolute(value) &&
          RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:').hasMatch(value)) {
        return null;
      }
      if (Platform.isWindows && (value.startsWith(r'\\') || value.startsWith('//'))) return null;
      return p.normalize(p.isAbsolute(value) ? value : p.absolute(relativeTo ?? '.', value));
    } on FormatException {
      return null;
    } on UnsupportedError {
      return null;
    }
  }

  static Future<String> _text(String path, {required bool legacy}) async {
    final file = await File(path).open();
    try {
      final bytes = await file.read(_maxBytes + 1);
      if (bytes.length > _maxBytes) throw const FormatException('Playlist is too large');
      try {
        return utf8.decode(bytes).replaceFirst(RegExp(r'^\uFEFF'), '');
      } on FormatException {
        if (!legacy) rethrow;
        return latin1.decode(bytes);
      }
    } finally {
      await file.close();
    }
  }

  static Future<List<String>> readPlaylist(String path) async {
    final content = await _text(path, legacy: extension(path) == 'm3u');
    final result = <String>[];
    for (final line in const LineSplitter().convert(content)) {
      final value = line.trim();
      if (value.isEmpty || value.startsWith('#')) continue;
      final entry = pathOf(value, relativeTo: p.dirname(path));
      if (entry == null || !LocalMusicService.desktopAudioExtensions.contains(extension(entry)) ||
          await FileSystemEntity.type(entry, followLinks: false) != FileSystemEntityType.file) continue;
      result.add(entry);
      if (result.length > _maxEntries) throw const FormatException('Too many playlist entries');
    }
    return result;
  }

  static Future<void> writePlaylist(String destination, List<String> paths) async {
    final base = p.dirname(destination);
    final entries = paths.where((path) => !path.contains(RegExp(r'[\r\n\x00]'))).map((path) {
      final relative = p.relative(path, from: base);
      // A leading '#' would be read as a comment.
      return relative.startsWith('#') ? '.${p.separator}$relative' : relative;
    });
    await File(destination).writeAsString('#EXTM3U\n${entries.join('\n')}\n', flush: true);
  }

  static Future<List<Track>> readCue(String path,
      Future<List<Track>> Function(List<String>) register) async {
    final raw = await _text(path, legacy: true);
    final entries = <_CueTrack>[];
    String? recording;
    _CueTrack? current;
    for (final line in const LineSplitter().convert(raw)) {
      final token = RegExp(r'^([A-Za-z]+)\s+(.+)$').firstMatch(line.trim());
      if (token == null) continue;
      final value = token[2]!;
      switch (token[1]!.toUpperCase()) {
        case 'FILE':
          final file = RegExp(r'^(?:"([^"]+)"|(.+?))\s+\w+$').firstMatch(value);
          final name = file?[1] ?? file?[2];
          recording = name == null ? null : pathOf(name, relativeTo: p.dirname(path));
          current = null;
        case 'TRACK':
          final track = RegExp(r'^(\d{1,2})\s+(\w+)$', caseSensitive: false).firstMatch(value);
          final audio = recording;
          current = track != null && audio != null
              ? _CueTrack(audio, track[1]!, track[2]!.toUpperCase() == 'AUDIO') : null;
          if (current != null) entries.add(current);
          if (entries.length > 1000) throw const FormatException('Too many CUE tracks');
        case 'TITLE':
          current?.title = value.replaceAll(RegExp(r'^"|"$'), '');
        case 'INDEX':
          final index = RegExp(r'^01\s+(\d{1,5}):([0-5]\d):([0-7]\d)$').firstMatch(value);
          if (index == null || current == null) continue;
          final frames = int.parse(index[3]!);
          if (frames >= 75) continue;
          current.start = ((int.parse(index[1]!) * 60 + int.parse(index[2]!)) * 75 + frames) * 1000 ~/ 75;
      }
    }

    final result = <Track>[];
    final paths = entries.where((entry) => entry.audio && entry.start != null)
        .map((entry) => entry.path).toSet();
    for (final path in paths) {
      if (!LocalMusicService.desktopAudioExtensions.contains(extension(path)) ||
          await FileSystemEntity.type(path, followLinks: false) != FileSystemEntityType.file) continue;
      final tracks = await register([path]);
      if (tracks.length != 1) continue;
      final track = tracks.single;
      final duration = track.durationMs?.toInt() ?? 0;
      final group = entries.where((entry) => entry.path == path && entry.start != null).toList();
      for (var i = 0; i < group.length; i++) {
        final entry = group[i];
        final start = entry.start!;
        final end = i + 1 < group.length ? group[i + 1].start! : duration;
        if (!entry.audio || end <= start || (duration > 0 && end > duration)) continue;
        final slice = PlaybackSlice(track.id,
            Duration(milliseconds: start), Duration(milliseconds: end));
        result.add(Track(id: slice.id,
            title: entry.title?.isNotEmpty == true ? entry.title! : '${track.title} (${entry.number})',
            artists: track.artists, album: track.album, thumbnail: track.thumbnail,
            durationMs: BigInt.from(end - start), isExplicit: track.isExplicit));
      }
    }
    return result;
  }
}

final class _CueTrack {
  _CueTrack(this.path, this.number, this.audio);
  final String path;
  final String number;
  final bool audio;
  int? start;
  String? title;
}
