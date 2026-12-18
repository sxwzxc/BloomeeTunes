import 'package:Bloomee/core/models/playback_audio_settings.dart';

enum PlaybackDspSupport { none, original, expanded, oversampling }

final _dspMarker =
    RegExp(r'-bloomee-dsp4(?:-viper([23]))?(-steam-audio1)?(?:$|\s)');

bool detectPlaybackSteamAudioSupport(String version) =>
    _dspMarker.firstMatch(version)?.group(2) != null;

PlaybackDspSupport detectPlaybackDspSupport(String version) {
  final marker = _dspMarker.firstMatch(version);
  if (marker == null) return PlaybackDspSupport.none;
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
  bool steamAudioAvailable = false,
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
  final steam = settings.steamAudio;
  final renderSteam = steamAudioAvailable && steam.enabled;

  final mix = switch (settings.reverb) {
    ReverbPreset.off => 0,
    ReverbPreset.custom => settings.reverbMix,
    _ => 100,
  };
  final room =
      mix > 0 && settings.reverb == ReverbPreset.custom ? settings.roomSize : 0;
  final crossfeed = settings.crossfeed.nativeId;
  final differential =
      settings.differentialSurround ? settings.differentialStrength : 0;
  final width = settings.effectiveStereoWidth;
  final spatial = width != PlaybackAudioSettings.neutralWidth ||
      crossfeed != 0 ||
      differential != 0;
  final bass = settings.dynamicBass ? settings.bassGainDb : 0;
  final compression = settings.compressor ? settings.compressionAmount : 0;
  final viper = settings.viper.toNative(expanded: expandedViper);
  final renderDsp = dspAvailable &&
      (mix != 0 ||
          spatial ||
          bass != 0 ||
          compression != 0 ||
          viper.isNotEmpty);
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
        'width=$width:crossfeed=$crossfeed:differential=$differential:'
        'bassdb=$bass:compress=$compression:'
        'response=${compression == 0 ? 220 : settings.compressionTimeMs}'
        '${options.isEmpty ? '' : ':viper=%${options.length}%$options'}');
  }
  if (renderSteam) {
    final points = steam.activePoints
        .map((point) => '${point.azimuth}/${point.elevation}')
        .join(';');
    // Render last so other stereo processing does not change the ear cues.
    filters.add('bloomee-steam-audio=period=${steam.periodSeconds}:'
        'points=%${points.length}%$points');
  }
  return filters.join(',');
}
