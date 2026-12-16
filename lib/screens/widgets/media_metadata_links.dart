import 'package:Bloomee/core/models/exported.dart';
import 'package:flutter/material.dart';

class TrackMetadataLinks extends StatelessWidget {
  final Track track;
  final TextStyle? style;
  final int maxLines;
  final TextOverflow overflow;
  final TextAlign textAlign;
  final bool showAlbum;
  final String emptyText;

  const TrackMetadataLinks({
    super.key,
    required this.track,
    this.style,
    this.maxLines = 1,
    this.overflow = TextOverflow.ellipsis,
    this.textAlign = TextAlign.start,
    this.showAlbum = false,
    this.emptyText = 'Unknown',
  });

  @override
  Widget build(BuildContext context) {
    final album = track.album?.title.trim();
    final parts = [
      _artistNames(track.artists),
      if (showAlbum && album != null) album,
    ].where((part) => part.isNotEmpty).join(' • ');
    return Text(parts.isEmpty ? emptyText : parts,
        style: style,
        maxLines: maxLines,
        overflow: overflow,
        textAlign: textAlign);
  }
}

String _artistNames(List<ArtistSummary> artists) => artists
    .map((artist) => artist.name.trim())
    .where((name) => name.isNotEmpty)
    .join(', ');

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
    final names = _artistNames(artists);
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
