import 'dart:convert';

import 'package:Bloomee/core/models/song_playback_stats.dart';
import 'package:Bloomee/src/rust/api/plugin/models.dart';
import 'package:lpinyin/lpinyin.dart';

enum LocalSongSort {
  modified,
  title,
  fileName,
  artist,
  playCount,
  custom;

  bool get hasAlphabet => this == title || this == fileName;
}

typedef LocalSongFile = ({String? name, DateTime? modified});

class LocalSongOrder {
  const LocalSongOrder({
    this.by = LocalSongSort.modified,
    this.ascending = false,
    this.customIds = const [],
  });

  final LocalSongSort by;
  final bool ascending;
  final List<String> customIds;

  LocalSongOrder copyWith(
          {LocalSongSort? by, bool? ascending, List<String>? customIds}) =>
      LocalSongOrder(
        by: by ?? this.by,
        ascending: ascending ?? this.ascending,
        customIds: customIds ?? this.customIds,
      );

  static LocalSongOrder decode(String? value) {
    if (value == null) return const LocalSongOrder();
    try {
      final data = jsonDecode(value);
      if (data is Map) {
        return LocalSongOrder(
          by: LocalSongSort.values
                  .where((sort) => sort.name == data['by'])
                  .firstOrNull ??
              LocalSongSort.modified,
          ascending: data['ascending'] == true,
          customIds: switch (data['customIds']) {
            final List<dynamic> ids => ids.whereType<String>().toList(),
            _ => const [],
          },
        );
      }
    } on FormatException {
      // Ignore malformed preferences from disk.
    }
    return const LocalSongOrder();
  }

  String encode() => jsonEncode({
        'by': by.name,
        'ascending': ascending,
        'customIds': customIds,
      });

  List<LocalSongRow> sort(
    List<Track> tracks, {
    Map<String, LocalSongFile> files = const {},
    Map<String, int> plays = const {},
  }) {
    final custom = {for (final (index, id) in customIds.indexed) id: index};
    final keyed = [
      for (final (index, track) in tracks.indexed)
        (
          index: index,
          track: track,
          text: switch (by) {
            LocalSongSort.title => alphabetKey(track.title),
            LocalSongSort.fileName =>
              alphabetKey(files[track.id]?.name ?? track.title),
            LocalSongSort.artist => alphabetKey(songIdentity(track).artist),
            _ => '',
          },
          number: switch (by) {
            LocalSongSort.modified =>
              files[track.id]?.modified?.millisecondsSinceEpoch,
            LocalSongSort.playCount => plays.isEmpty
                ? 0
                : plays[songIdentityKey(songIdentity(track))] ?? 0,
            LocalSongSort.custom =>
              custom[track.id] ?? customIds.length + index,
            _ => null,
          },
        ),
    ];
    keyed.sort((a, b) {
      int comparison;
      if (by == LocalSongSort.modified &&
          (a.number == null || b.number == null)) {
        // Catalog entries without a file timestamp stay at the end in both directions.
        if (a.number != b.number) return a.number == null ? 1 : -1;
        comparison = 0;
      } else if (a.number != null && b.number != null) {
        comparison = a.number!.compareTo(b.number!);
      } else {
        if (by.hasAlphabet) {
          final aOther = _section(a.text) == '#';
          final bOther = _section(b.text) == '#';
          if (aOther != bOther) return aOther ? 1 : -1;
        }
        comparison = a.text.compareTo(b.text);
      }
      if (comparison == 0) return a.index.compareTo(b.index);
      return ascending ? comparison : -comparison;
    });
    return [
      for (final row in keyed)
        (track: row.track, section: by.hasAlphabet ? _section(row.text) : null),
    ];
  }
}

typedef LocalSongRow = ({Track track, String? section});

String alphabetKey(String name) {
  final folded = String.fromCharCodes(name
      .trim()
      .runes
      .map((code) => code >= 0xff01 && code <= 0xff5e ? code - 0xfee0 : code));
  try {
    return PinyinHelper.getPinyin(folded,
            separator: '', format: PinyinFormat.WITHOUT_TONE)
        .toLowerCase();
  } on PinyinException {
    return folded.toLowerCase();
  }
}

String _section(String key) {
  if (key.isEmpty) return '#';
  final char = key.codeUnitAt(0);
  return char >= 97 && char <= 122 ? key[0].toUpperCase() : '#';
}
