import 'package:Bloomee/core/models/exported.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

class TrackMetadataLinks extends StatefulWidget {
  final Track track;
  final TextStyle? style;
  final int maxLines;
  final TextOverflow overflow;
  final TextAlign textAlign;
  final bool showAlbum;
  final String emptyText;
  final ValueChanged<String>? onCopy;

  const TrackMetadataLinks({
    super.key,
    required this.track,
    this.style,
    this.maxLines = 1,
    this.overflow = TextOverflow.ellipsis,
    this.textAlign = TextAlign.start,
    this.showAlbum = false,
    this.emptyText = 'Unknown',
    this.onCopy,
  });

  List<({String text, String prefix})> get _parts {
    final authors = _nonEmptyArtistNames(track.artists);
    final album = showAlbum ? track.album?.title.trim() : null;
    return [
      for (final (index, name) in authors.indexed)
        (text: name, prefix: index == 0 ? '' : ', '),
      if (album != null && album.isNotEmpty)
        (text: album, prefix: authors.isEmpty ? '' : ' • '),
    ];
  }

  @override
  State<TrackMetadataLinks> createState() => _TrackMetadataLinksState();
}

class _TrackMetadataLinksState extends State<TrackMetadataLinks> {
  final _recognizers = <String, LongPressGestureRecognizer>{};

  @override
  void didUpdateWidget(TrackMetadataLinks oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_recognizers.isEmpty) return;
    final active = widget.onCopy == null
        ? const <String>{}
        : widget._parts.map((part) => part.text).toSet();
    for (final text in _recognizers.keys.toList()) {
      if (!active.contains(text)) _recognizers.remove(text)!.dispose();
    }
  }

  @override
  void dispose() {
    for (final recognizer in _recognizers.values) {
      recognizer.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final parts = widget._parts;
    if (widget.onCopy == null || parts.isEmpty) {
      return Text(
        parts.isEmpty
            ? widget.emptyText
            : parts.map((p) => p.prefix + p.text).join(),
        style: widget.style,
        maxLines: widget.maxLines,
        overflow: widget.overflow,
        textAlign: widget.textAlign,
      );
    }
    return Text.rich(
      TextSpan(children: [
        for (final part in parts) ...[
          if (part.prefix.isNotEmpty) TextSpan(text: part.prefix),
          TextSpan(
            text: part.text,
            recognizer: _recognizers.putIfAbsent(
              part.text,
              () => LongPressGestureRecognizer()
                ..onLongPress = () => widget.onCopy?.call(part.text),
            ),
          ),
        ],
      ]),
      style: widget.style,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
      textAlign: widget.textAlign,
    );
  }
}

List<String> _nonEmptyArtistNames(List<ArtistSummary> artists) => artists
    .map((artist) => artist.name.trim())
    .where((name) => name.isNotEmpty)
    .toList();

class ArtistListLinks extends StatelessWidget {
  final List<ArtistSummary> artists;
  final TextStyle? style;
  final int maxLines;
  final TextOverflow overflow;
  final TextAlign textAlign;
  final String emptyText;

  const ArtistListLinks({
    super.key,
    required this.artists,
    this.style,
    this.maxLines = 1,
    this.overflow = TextOverflow.ellipsis,
    this.textAlign = TextAlign.start,
    this.emptyText = 'Unknown',
  });

  @override
  Widget build(BuildContext context) {
    final names = _nonEmptyArtistNames(artists).join(', ');
    return Text(names.isEmpty ? emptyText : names,
        style: style,
        maxLines: maxLines,
        overflow: overflow,
        textAlign: textAlign);
  }
}

class AlbumLinkText extends StatelessWidget {
  final AlbumSummary album;
  final TextStyle? style;
  final int maxLines;
  final TextOverflow overflow;
  final TextAlign textAlign;

  const AlbumLinkText({
    super.key,
    required this.album,
    this.style,
    this.maxLines = 1,
    this.overflow = TextOverflow.ellipsis,
    this.textAlign = TextAlign.start,
  });

  @override
  Widget build(BuildContext context) => Text(album.title,
      style: style,
      maxLines: maxLines,
      overflow: overflow,
      textAlign: textAlign);
}
