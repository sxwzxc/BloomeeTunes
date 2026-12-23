import 'dart:convert';

import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/core/models/steam_audio_settings.dart';

enum PlaybackDspSupport { none, original, expanded, oversampling, catalog }

typedef AudioEffectsRenderProfile = ({String filterGraph, double speed});

final _dspMarker = RegExp(
    r'-bloomee-dsp4(?:-viper([23]))?(-catalog1)?(?:-steam-audio1)?(?:$|\s)');

const steamAudioFilterName = 'bloomee-steam-audio';
const steamAudioPreviewLabel = 'bloomee-steam-preview';

String steamAudioSofaOption(String path) =>
    'sofa-file=%${utf8.encode(path).length}%$path';

String steamAudioPointOption(SteamAudioPoint point,
        {required bool includeDistance}) =>
    '${point.azimuth}/${point.elevation}'
    '${includeDistance && point.distanceCm != null ? '/${point.distanceCm}' : ''}';

PlaybackDspSupport detectPlaybackDspSupport(String version) {
  final marker = _dspMarker.firstMatch(version);
  if (marker == null) return PlaybackDspSupport.none;
  if (marker.group(1) == '3' && marker.group(2) != null) {
    return PlaybackDspSupport.catalog;
  }
  return switch (marker.group(1)) {
    '3' => PlaybackDspSupport.oversampling,
    '2' => PlaybackDspSupport.expanded,
    _ => PlaybackDspSupport.original,
  };
}

/// The input gain and EQ work even without the Bloomee Rust filter.
String buildPlaybackAudioFilter(
  PlaybackAudioSettings settings, {
  bool dspAvailable = true,
  bool expandedViper = true,
  bool preGainAvailable = true,
  bool oversamplingAvailable = true,
  bool catalogAvailable = false,
  bool steamAudioAvailable = false,
  bool steamAudioAdvancedAvailable = false,
  bool steamAudioSourceControlsAvailable = false,
  String? steamAudioSofaPath,
  SteamAudioPoint? steamAudioPreview,
  bool liveSteamAudioPreview = false,
  Iterable<String> equalizer = const [],
}) {
  final gain = settings.preGainDb;
  final input = [
    if (preGainAvailable && gain != 0)
      'volume=volume=${gain}dB:precision=float',
    ...equalizer,
  ].join(',');
  final filters = <String>[
    // Float32 planar is accepted directly by the EQ and the tempo filter.
    if (settings.floatProcessing) 'format=format=floatp',
  ];
  if (input.isNotEmpty) filters.add('lavfi=graph=%${input.length}%$input');
  final steam = steamAudioPreview == null
      ? settings.steamAudio
      : settings.steamAudio.copyWith(
          enabled: true,
          mode: SteamAudioMode.fixed,
          periodSeconds: SteamAudioSettings.defaults.periodSeconds,
          fixedPoint: steamAudioPreview,
        );
  final rendering = steam.rendering;
  final renderSteam =
      steamAudioAvailable && steam.enabled && rendering.spatialMix > 0;

  final mix = switch (settings.reverb) {
    ReverbPreset.off => 0,
    ReverbPreset.custom => settings.reverbMix,
    _ => 100,
  };
  final room =
      mix > 0 && settings.reverb == ReverbPreset.custom ? settings.roomSize : 0;
  final crossfeed = settings.crossfeed.nativeId;
  final width = settings.effectiveStereoWidth;
  final spatial = width != PlaybackAudioSettings.neutralWidth || crossfeed != 0;
  final bass = settings.dynamicBass ? settings.bassGainDb : 0;
  final compression = settings.compressor ? settings.compressionAmount : 0;
  final viper = settings.viper.toNative(expanded: expandedViper);
  final catalog = catalogAvailable ? settings.catalog.toNative() : '';
  final renderDsp = dspAvailable &&
      (mix != 0 ||
          spatial ||
          bass != 0 ||
          compression != 0 ||
          viper.isNotEmpty ||
          catalog.isNotEmpty);
  // mpv gives tempo control to an explicit user filter before falling back
  // to its automatic post-filter. Keep motion at a fixed audible rate.
  if (renderDsp || renderSteam) filters.add('scaletempo2');
  if (renderDsp) {
    final oversampling = settings.oversampling;
    final options = [
      if (viper.isNotEmpty) viper,
      if (expandedViper &&
          oversamplingAvailable &&
          oversampling != AudioOversampling.off)
        '34/${oversampling.factor}',
    ].join(';');
    filters.add('bloomee-dsp=preset=${mix == 0 ? 0 : settings.reverb.nativeId}:'
        'mix=$mix:room=$room:'
        'width=$width:crossfeed=$crossfeed:'
        'bassdb=$bass:compress=$compression:'
        'response=${compression == 0 ? 220 : settings.compressionTimeMs}'
        '${options.isEmpty ? '' : ':viper=%${options.length}%$options'}'
        '${catalog.isEmpty ? '' : ':catalog=%${catalog.length}%$catalog'}');
  }
  if (renderSteam) {
    final distance = steamAudioAdvancedAvailable && rendering.hasDistanceModel;
    final points = steam.activePoints
        .map((point) => steamAudioPointOption(point, includeDistance: distance))
        .join(';');
    final live = steamAudioPreview != null && liveSteamAudioPreview;
    final options = [
      'period=${steam.periodSeconds}',
      'points=%${points.length}%$points',
      if (live) 'preview=yes',
      if (steamAudioAdvancedAvailable) ...[
        if (distance &&
            rendering.distanceCm != SteamAudioRendering.defaults.distanceCm)
          'source-distance-cm=${rendering.distanceCm}',
        if (rendering.distanceAttenuation) ...[
          'distance-attenuation=yes',
          'reference-cm=${rendering.referenceDistanceCm}',
        ],
        if (rendering.airAbsorption > 0)
          'air-absorption=${rendering.airAbsorption}',
        if (rendering.spreadDegrees > 0) 'spread=${rendering.spreadDegrees}',
        if (rendering.spatialMix != 100) 'mix=${rendering.spatialMix}',
        if (rendering.wetGainDb != 0) 'gain-db=${rendering.wetGainDb}',
        if ((live ||
                steam.usesAmbisonics(
                    stereoSourcesAvailable:
                        steamAudioSourceControlsAvailable)) &&
            rendering.ambisonicOrder != SteamAudioRendering.maxAmbisonicOrder)
          'order=${rendering.ambisonicOrder}',
      ],
      if (steamAudioSourceControlsAvailable) ...[
        if (rendering.stereoSources) 'stereo-angle=${rendering.stereoAngle}',
        if (rendering.hrtfProfileId.isNotEmpty && steamAudioSofaPath != null)
          steamAudioSofaOption(steamAudioSofaPath),
      ],
    ].join(':');
    // Render last so other stereo processing does not change the ear cues.
    filters.add('${live ? '@$steamAudioPreviewLabel:' : ''}'
        '$steamAudioFilterName=$options');
  }
  return filters.join(',');
}
