import 'dart:io';

import 'package:Bloomee/core/models/exported.dart'
    show Artwork, ImageLayout, Track;
import 'package:Bloomee/services/player/media_resolver_service.dart';
import 'package:Bloomee/services/stems/stem_models.dart';
import 'package:Bloomee/services/stems/stem_playback_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/stem_cache_fixture.dart';

void main() {
  test(
      'a missing pair falls back without discarding vocals or accompaniment for later songs',
      () async {
    const gap = Track(
        id: 'local::gap',
        title: 'Gap',
        artists: [],
        thumbnail: Artwork(url: '', layout: ImageLayout.square),
        isExplicit: false);
    final cache = await TestStemCache.create(otherTracks: [gap]);
    addTearDown(cache.close);
    final resolver =
        StemPlaybackResolver(_Original(cache.original), cache.service);
    for (final mode in [StemMode.vocals, StemMode.instrumental]) {
      final first = await resolver.forPlayback(testStemSong, mode);
      expect(first.selected.mode, mode);
      expect(first.selected.uri.path, endsWith('${mode.name}.flac'));
      final fallback = await resolver.forPlayback(gap, mode);
      expect(fallback.selected.mode, StemMode.original);
      expect(fallback.selected.uri, cache.original.uri);
      final ready = await resolver.forPlayback(testStemSong, mode);
      expect(ready.selected.mode, mode);
      expect(ready.selected.key, first.selected.key);
    }
    final original =
        await resolver.forPlayback(testStemSong, StemMode.original);
    expect(original.selected.uri, cache.original.uri);
  });
}

class _Original implements MediaResolverService {
  final File file;
  _Original(this.file);

  @override
  Future<ResolvedMediaSource> resolve(Track track) async =>
      ResolvedMediaSource(file.uri);
}
