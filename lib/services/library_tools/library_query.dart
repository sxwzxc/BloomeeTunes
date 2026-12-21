import 'dart:typed_data';

import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:equatable/equatable.dart';

enum LibraryFacet { artist, album, year, genre, folder }

enum LibraryOrder { title, artist, album, year, genre, duration, path }

/// Stores rules, never track IDs or localized display strings. An absent key
/// means 'all'; the empty string is the selectable 'unknown' bucket.
class LibraryQuery extends Equatable {
  final String text;
  final Map<LibraryFacet, String> filters;
  final LibraryOrder order;
  final bool descending;

  const LibraryQuery({
    this.text = '',
    this.filters = const {},
    this.order = LibraryOrder.title,
    this.descending = false,
  });

  bool get filtered => filters.isNotEmpty || text.trim().isNotEmpty;

  LibraryQuery search(String value) => LibraryQuery(
        text: value,
        filters: filters,
        order: order,
        descending: descending,
      );

  LibraryQuery choose(LibraryFacet facet, String? value) {
    final next = {...filters};
    if (value == null) {
      next.remove(facet);
    } else {
      next[facet] = value;
    }
    return LibraryQuery(
      text: text,
      filters: Map.unmodifiable(next),
      order: order,
      descending: descending,
    );
  }

  LibraryQuery sort(LibraryOrder by, {bool descending = false}) => LibraryQuery(
        text: text,
        filters: filters,
        order: by,
        descending: descending,
      );

  LibraryQuery clearFilters() =>
      LibraryQuery(order: order, descending: descending);

  Map<String, Object> toJson() => {
        'text': text,
        'filters': {for (final e in filters.entries) e.key.name: e.value},
        'order': order.name,
        'descending': descending,
      };

  factory LibraryQuery.fromJson(Map<String, dynamic> json) {
    final filters = Map<String, String>.from(json['filters'] as Map);
    return LibraryQuery(
      text: json['text'] as String,
      filters: Map.unmodifiable({
        for (final e in filters.entries)
          LibraryFacet.values.byName(e.key): e.value,
      }),
      order: LibraryOrder.values.byName(json['order'] as String),
      descending: json['descending'] as bool,
    );
  }

  @override
  List<Object> get props => [text, filters, order, descending];
}

/// A sidecar over the already-loaded domain track. Keep the player model and
/// its stable media ID intact even when the file is currently unavailable.
class LibrarySong {
  final Track track;
  final String path;
  final int year;
  final String genre;
  final bool inspected;

  LibrarySong(this.track, this.path, {int? year, this.genre = '', this.inspected = false})
      : year = _validYear(year) ?? _validYear(track.album?.year) ?? 0;

  static int? _validYear(int? value) =>
      value != null && value > 0 && value <= 9999 ? value : null;
}

/// The worker returns positions into one immutable library snapshot. No copy
/// of the tracks or their artwork crosses isolates on each keystroke.
class LibraryMatches {
  final Uint32List positions;
  final int artists;
  final int albums;
  final int folders;
  final int durationMs;
  final int missingDurations;

  const LibraryMatches(this.positions,
      {required this.artists,
      required this.albums,
      required this.folders,
      required this.durationMs,
      required this.missingDurations});
}

class LibraryChoice {
  final String value;
  final int count;
  final String? parent;
  final bool hasChildren;
  final String? basename;

  const LibraryChoice(this.value, this.count,
      {this.parent, this.hasChildren = false, this.basename});
}

typedef TagProgress = ({int processed, int total});
