import 'dart:developer';
import 'dart:io';

import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:Bloomee/services/player/media_resolver_service.dart';

import 'stem_models.dart';
import 'stem_service.dart';

typedef StemPlaybackPlans = ({PlaybackPlan original, PlaybackPlan selected});

final class StemPlaybackResolver {
  final MediaResolverService _original;
  final StemService? _stems;

  const StemPlaybackResolver(this._original, this._stems);

  Future<StemPlaybackPlans> forPlayback(Track track, StemMode preferred) async {
    final fallback = await original(track);
    if (preferred != StemMode.original && _stems?.supports(track) == true) {
      try {
        final selected = await separated(track, preferred, fallback);
        if (selected != null) return (original: fallback, selected: selected);
      } catch (error) {
        log('Stem cache lookup failed',
            name: 'StemPlaybackResolver', error: error);
      }
    }
    return (original: fallback, selected: fallback);
  }

  Future<PlaybackPlan> original(Track track) async {
    final resolved = await _original.resolve(track);
    var revision = resolved.sourceRevision;
    if (resolved.uri.isScheme('file')) {
      final stat = await File.fromUri(resolved.uri).stat();
      if (stat.type != FileSystemEntityType.file) {
        throw const FileSystemException('Original audio is no longer readable');
      }
      revision =
          '${stat.size}:${stat.modified.microsecondsSinceEpoch}:${stat.changed.microsecondsSinceEpoch}';
    }
    return PlaybackPlan((
      trackId: track.id,
      mode: StemMode.original,
      sourceRevision: revision,
      uri: resolved.uri,
      bundleId: null
    ), analysisUri: resolved.analysisUri);
  }

  Future<PlaybackPlan?> separated(
      Track track, StemMode mode, PlaybackPlan original) async {
    final bundle = (await _stems?.availability(track))?.bundle;
    if (bundle == null || mode == StemMode.original) return null;
    return cached(bundle, mode, analysisUri: original.analysisUri ?? original.uri);
  }

  /// An explicit selection can use the verified cache without the source file.
  static PlaybackPlan cached(StemBundle bundle, StemMode mode, {Uri? analysisUri}) {
    return PlaybackPlan((
      trackId: bundle.trackId,
      mode: mode,
      sourceRevision: bundle.sourceRevision,
      uri: bundle.file(mode).uri,
      bundleId: bundle.id
    ), analysisUri: analysisUri, bundle: bundle);
  }
}
