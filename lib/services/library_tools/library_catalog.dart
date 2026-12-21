import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'library_query.dart';

abstract final class LibraryCatalog {
  static List<String> values(LibrarySong song, LibraryFacet facet) => switch (facet) {
    LibraryFacet.artist => song.track.artists.isEmpty
        ? const [''] : [for (final artist in song.track.artists) artist.name],
    LibraryFacet.album => [song.track.album?.title ?? ''],
    LibraryFacet.year => [song.year == 0 ? '' : '${song.year}'],
    LibraryFacet.genre => [song.genre],
    LibraryFacet.folder => [song.path.isEmpty ? '' : p.dirname(song.path)],
  };

  static List<LibraryChoice> choices(List<LibrarySong> songs, LibraryFacet facet) {
    final counts = <String, int>{};
    final parents = <String, String>{};
    for (final song in songs) {
      for (final value in values(song, facet).toSet()) {
        counts.update(value, (n) => n + 1, ifAbsent: () => 1);
        if (facet != LibraryFacet.folder || value.isEmpty) continue;
        for (var child = value; ;) {
          final parent = p.dirname(child);
          if (parent == child) break;
          parents[child] = parent;
          counts.update(parent, (n) => n + 1, ifAbsent: () => 1);
          child = parent;
        }
      }
    }
    final branches = parents.values.toSet();
    return [for (final option in counts.entries)
      LibraryChoice(option.key, option.value, parent: parents[option.key],
        hasChildren: branches.contains(option.key),
        basename: facet == LibraryFacet.folder ? p.basename(option.key) : null)]
      ..sort((a, b) => a.value.toLowerCase().compareTo(b.value.toLowerCase()));
  }

  static Future<LibraryMatches> match(List<LibrarySong> songs, LibraryQuery query) =>
      Isolate.run(() => _match(songs, query));

  static LibraryMatches _match(List<LibrarySong> songs, LibraryQuery query) {
    final needle = query.text.trim().toLowerCase();
    final matches = <int>[];
    final artist = <String>{};
    final album = <String>{};
    final folder = <String>{};
    var time = 0;
    var unknown = 0;
    for (var i = 0; i < songs.length; i++) {
      final song = songs[i];
      final track = song.track;
      if (needle.isNotEmpty && ![track.title, song.path, song.genre,
          ...values(song, LibraryFacet.artist), ...values(song, LibraryFacet.album)]
          .any((value) => value.toLowerCase().contains(needle))) continue;
      if (!query.filters.entries.every((entry) => values(song, entry.key).any((value) =>
          value == entry.value || (entry.key == LibraryFacet.folder &&
            value.isNotEmpty && entry.value.isNotEmpty && p.isWithin(entry.value, value))))) continue;
      matches.add(i);
      artist.addAll(values(song, LibraryFacet.artist).where((name) => name.isNotEmpty));
      album.addAll(values(song, LibraryFacet.album).where((name) => name.isNotEmpty));
      folder.addAll(values(song, LibraryFacet.folder).where((name) => name.isNotEmpty));
      if (track.durationMs case final duration?) {
        time += duration.toInt();
      } else {
        unknown++;
      }
    }
    String key(LibrarySong song) => switch (query.order) {
      LibraryOrder.title => song.track.title,
      LibraryOrder.artist => values(song, LibraryFacet.artist).first,
      LibraryOrder.album => values(song, LibraryFacet.album).first,
      LibraryOrder.year => '${song.year}'.padLeft(4, '0'),
      LibraryOrder.genre => song.genre,
      LibraryOrder.path => song.path,
      LibraryOrder.duration => '${song.track.durationMs ?? BigInt.zero}'.padLeft(20, '0'),
    };
    final keys = {for (final i in matches) i: key(songs[i]).toLowerCase()};
    matches.sort((a, b) {
      final ordered = keys[a]!.compareTo(keys[b]!);
      return ordered == 0 ? a.compareTo(b) : query.descending ? -ordered : ordered;
    });
    return LibraryMatches(Uint32List.fromList(matches), artists: artist.length,
        albums: album.length, folders: folder.length, durationMs: time, missingDurations: unknown);
  }

  /// Size first; content is read as a stream only for plausible duplicates.
  static Future<List<List<LibrarySong>>> duplicates(List<LibrarySong> songs,
      {required bool Function() cancelled}) async {
    final sizes = <int, List<LibrarySong>>{};
    final paths = <String>{};
    for (final song in songs) {
      if (cancelled()) return [];
      if (song.path.isEmpty || !paths.add(song.path.toLowerCase())) continue;
      try {
        final stat = await File(song.path).stat();
        if (stat.type == FileSystemEntityType.file && stat.size > 0) {
          (sizes[stat.size] ??= []).add(song);
        }
      } on FileSystemException { /* The file may no longer be present. */ }
    }
    final groups = <List<LibrarySong>>[];
    for (final candidates in sizes.values.where((group) => group.length > 1)) {
      final hashes = <Digest, List<LibrarySong>>{};
      for (final song in candidates) {
        if (cancelled()) return [];
        try {
          final file = File(song.path);
          final before = await file.stat();
          final digest = await sha256.bind(file.openRead().takeWhile((_) => !cancelled())).first;
          if (cancelled()) return [];
          final after = await file.stat();
          if (before.size == after.size && before.modified == after.modified) {
            (hashes[digest] ??= []).add(song);
          }
        } on FileSystemException { /* Ignore an inaccessible file. */ }
      }
      groups.addAll(hashes.values.where((group) => group.length > 1));
    }
    return groups;
  }
}

final class SmartLists {
  const SmartLists(this._settings);
  factory SmartLists.local() => SmartLists(SettingsDAO(DBProvider.db));
  static const _key = 'desktopSmartLists';
  final SettingsDAO _settings;

  Future<Map<String, LibraryQuery>> read() async {
    final raw = await _settings.getSettingStr(_key);
    if (raw == null) return {};
    try {
      final data = jsonDecode(raw);
      if (data is Map<String, dynamic>) {
        return {for (final entry in data.entries)
          if (entry.value is Map<String, dynamic>) entry.key:
              LibraryQuery.fromJson(entry.value as Map<String, dynamic>)};
      }
    } catch (_) { /* Ignore obsolete rule formats. */ }
    return {};
  }

  Future<void> write(Map<String, LibraryQuery> lists) =>
      _settings.putSettingStr(_key, jsonEncode(lists.map((name, query) => MapEntry(name, query.toJson()))));
}
