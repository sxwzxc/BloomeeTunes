import 'package:Bloomee/core/models/playback_audio_settings.dart';

bool hasBloomeeDsp(String version) =>
    RegExp(r'-bloomee-dsp1(?:$|\s)').hasMatch(version);

/// Only the Bloomee build gets the native PCM filter. Keep EQ independent.
String buildPlaybackAudioFilter(
  PlaybackAudioSettings settings, {
  bool dspAvailable = true,
  Iterable<String> equalizer = const [],
}) {
  final eq = equalizer.join(',');
  final filters = <String>[];
  if (eq.isNotEmpty) filters.add('lavfi=graph=%${eq.length}%$eq');
  if (!dspAvailable) return filters.join(',');

  final (mix, room) = switch (settings.reverb) {
    ReverbPreset.off => (0, 0),
    ReverbPreset.custom => (settings.reverbMix, settings.roomSize),
    ReverbPreset.studio => (15, 22),
    ReverbPreset.hall => (30, 55),
    ReverbPreset.cathedral => (45, 90),
  };
  final mode = settings.surroundStrength == 0
      ? 0
      : switch (settings.surround) {
          SurroundMode.off => 0,
          SurroundMode.wide => 1,
          SurroundMode.headphones => 2,
        };
  if (mix != 0 || mode != 0) {
    // mpv gives tempo control to an explicit user filter before falling back
    // to its automatic post-filter. Place the DSP after tempo conversion.
    filters.add('scaletempo2');
    filters.add('bloomee-dsp=mix=$mix:room=${mix == 0 ? 0 : room}:'
        'surround=$mode:strength=${mode == 0 ? 0 : settings.surroundStrength}');
  }
  return filters.join(',');
}
