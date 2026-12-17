import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/services/player/playback_audio_filters.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const defaults = PlaybackAudioSettings.defaults;

  test('persists custom tuning independently of the selected preset', () {
    final settings = defaults.copyWith(
      speed: 1.35,
      reverb: ReverbPreset.hall,
      reverbMix: 70,
      roomSize: 65,
      surround: SurroundMode.headphones,
      surroundStrength: 80,
      dynamicBass: true,
      bassGainDb: 12,
      compressor: true,
      compressionAmount: 65,
      compressionTimeMs: 160,
    );
    expect(PlaybackAudioSettings.fromJson(settings.toJson()), settings);
    final custom = settings.copyWith(reverb: ReverbPreset.custom);
    expect(custom.reverbMix, 70);
    expect(custom.roomSize, 65);
  });

  test('invalid settings fall back or are clamped to safe values', () {
    expect(PlaybackAudioSettings.fromJson('{'), defaults);
    expect(PlaybackAudioSettings.fromJson('[]'), defaults);
    expect(defaults.copyWith(speed: double.nan).speed, 1);
    final decoded = PlaybackAudioSettings.fromJson('''
      {"speed":9,"reverb":[],"reverbMix":-1,"roomSize":1000,
       "surround":"unsupported","surroundStrength":"50"}
    ''');
    expect(decoded.speed, 2);
    expect(decoded.reverb, ReverbPreset.off);
    expect(decoded.reverbMix, 0);
    expect(decoded.roomSize, 100);
    expect(decoded.surround, SurroundMode.off);
    expect(decoded.surroundStrength, defaults.surroundStrength);
    expect(decoded.dynamicBass, isFalse);
    expect(decoded.compressor, isFalse);
  });

  test('bypasses disabled effects without dropping EQ', () {
    const eq = 'equalizer=f=125:t=o:w=1.25:g=2.00';
    expect(buildPlaybackAudioFilter(defaults), isEmpty);
    expect(buildPlaybackAudioFilter(defaults.copyWith(speed: 1.5)), isEmpty);
    final zeroIntensity = defaults.copyWith(
      reverb: ReverbPreset.custom,
      reverbMix: 0,
      surround: SurroundMode.wide,
      surroundStrength: 0,
    );
    expect(buildPlaybackAudioFilter(zeroIntensity, equalizer: [eq]),
        'lavfi=graph=%${eq.length}%$eq');
    expect(
        buildPlaybackAudioFilter(defaults.copyWith(reverb: ReverbPreset.hall),
            dspAvailable: false, equalizer: [eq]),
        'lavfi=graph=%${eq.length}%$eq');
  });

  test('builds distinct presets and composes both effects with EQ', () {
    final graphs = [
      for (final preset in [
        ReverbPreset.studio,
        ReverbPreset.hall,
        ReverbPreset.cathedral,
      ])
        buildPlaybackAudioFilter(defaults.copyWith(reverb: preset)),
    ];
    expect(graphs.toSet(), hasLength(3));
    expect(graphs, everyElement(startsWith('scaletempo2,bloomee-dsp=')));
    final custom = defaults.copyWith(reverb: ReverbPreset.custom);
    expect(buildPlaybackAudioFilter(custom.copyWith(roomSize: 90)),
        isNot(buildPlaybackAudioFilter(custom)));
    final combined = buildPlaybackAudioFilter(
      custom.copyWith(surround: SurroundMode.headphones),
      equalizer: ['equalizer=f=125:t=o:w=1.25:g=2.00'],
    );
    expect(
        combined,
        allOf(contains('equalizer='), contains('scaletempo2,bloomee-dsp='),
            contains('surround=2')));
    expect(
        buildPlaybackAudioFilter(
            defaults.copyWith(surround: SurroundMode.wide)),
        contains('surround=1'));
  });

  test('requires the owned playback runtime ABI', () {
    expect(hasBloomeeDsp('mpv v0.42.0-bloomee-dsp2'), isTrue);
    expect(hasBloomeeDsp('mpv v0.42.0-bloomee-dsp1'), isFalse);
    expect(hasBloomeeDsp('mpv v0.42.0'), isFalse);
    expect(hasBloomeeDsp('mpv v0.42.0-bloomee-dsp20'), isFalse);
  });

  test('passes JamesDSP preset, bass gain and compander controls to the ABI',
      () {
    final settings = defaults.copyWith(
      reverb: ReverbPreset.plateHigh,
      dynamicBass: true,
      bassGainDb: 7,
      compressor: true,
      compressionAmount: 40,
      compressionTimeMs: 90,
    );
    expect(
        buildPlaybackAudioFilter(settings),
        allOf(contains('preset=15:mix=100'),
            contains('bassdb=7:compress=40:response=90')));
    expect(buildPlaybackAudioFilter(settings, dspAvailable: false), isEmpty);
  });
}
