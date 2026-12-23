import 'package:flutter/material.dart';

/// A flight identifies a list entry, never a commonly reused artwork URL.
class ArtworkFlight extends StatelessWidget {
  const ArtworkFlight(
      {super.key,
      required this.tag,
      required this.imageUrl,
      required this.child});
  final Object? tag;
  final String imageUrl;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (tag == null ||
        imageUrl.trim().isEmpty ||
        MediaQuery.disableAnimationsOf(context)) return child;
    return Hero(
      tag: tag!,
      transitionOnUserGestures: true,
      createRectTween: (begin, end) => RectTween(begin: begin, end: end),
      child: child,
    );
  }
}

typedef PlaylistArtworkEntry = ({
  String storageKey,
  String artwork,
  Object tag
});

PlaylistArtworkEntry? playlistArtworkEntryFrom(Object? extra) =>
    switch (extra) {
      {'playlistKey': final String key, 'artwork': final String url} => (
          storageKey: key,
          artwork: url,
          tag: ('library-playlist', key)
        ),
      _ => null,
    };
