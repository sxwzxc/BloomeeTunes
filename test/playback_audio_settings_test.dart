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
      stereoWidth: 65,
      crossfeed: CrossfeedPreset.bs2bStrong,
      differentialSurround: true,
      differentialStrength: 80,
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
       "stereoWidth":-1,"crossfeed":"unsupported",
       "differentialSurround":"true","differentialStrength":101}
    ''');
    expect(decoded.speed, 2);
    expect(decoded.reverb, ReverbPreset.off);
    expect(decoded.reverbMix, 0);
    expect(decoded.roomSize, 100);
    expect(decoded.stereoWidth, PlaybackAudioSettings.minWidth);
    expect(defaults.copyWith(stereoWidth: 100).stereoWidth,
        PlaybackAudioSettings.maxWidth);
    expect(decoded.crossfeed, CrossfeedPreset.off);
    expect(decoded.differentialSurround, isFalse);
    expect(decoded.differentialStrength, 100);
    expect(decoded.dynamicBass, isFalse);
    expect(decoded.compressor, isFalse);
  });

  test('migrates legacy surround without enabling zero-strength settings', () {
    final widened = PlaybackAudioSettings.fromJson(
        '{"surround":"wide","surroundStrength":80}');
    expect(widened, defaults.copyWith(stereoWidth: 70));
    final weaker = PlaybackAudioSettings.fromJson('{"surround":"headphones"}');
    expect(weaker, defaults.copyWith(crossfeed: CrossfeedPreset.bs2bWeak));
    final stronger = PlaybackAudioSettings.fromJson(
        '{"surround":"headphones","surroundStrength":80}');
    expect(stronger, defaults.copyWith(crossfeed: CrossfeedPreset.bs2bStrong));
    for (final legacy in ['wide', 'headphones']) {
      expect(
          PlaybackAudioSettings.fromJson(
              '{"surround":"$legacy","surroundStrength":0}'),
          defaults);
    }
    expect(
        PlaybackAudioSettings.fromJson(
            '{"surround":"headphones","crossfeed":"off"}'),
        defaults);
  });

  test('bypasses disabled effects without dropping EQ', () {
    const eq = 'equalizer=f=125:t=o:w=1.25:g=2.00';
    expect(buildPlaybackAudioFilter(defaults), isEmpty);
    expect(buildPlaybackAudioFilter(defaults.copyWith(speed: 1.5)), isEmpty);
    final zeroIntensity = defaults.copyWith(
      reverb: ReverbPreset.custom,
      reverbMix: 0,
      differentialSurround: true,
      differentialStrength: 0,
    );
    expect(buildPlaybackAudioFilter(zeroIntensity, equalizer: [eq]),
        'lavfi=graph=%${eq.length}%$eq');
    expect(
        buildPlaybackAudioFilter(defaults.copyWith(reverb: ReverbPreset.hall),
            dspAvailable: false, equalizer: [eq]),
        'lavfi=graph=%${eq.length}%$eq');
  });

  test('composes reverb and the three spatial controls with EQ', () {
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
      custom.copyWith(
        stereoWidth: 65,
        crossfeed: CrossfeedPreset.bs2bStrong,
        differentialSurround: true,
      ),
      equalizer: ['equalizer=f=125:t=o:w=1.25:g=2.00'],
    );
    expect(
        combined,
        allOf(contains('equalizer='), contains('scaletempo2,bloomee-dsp='),
            contains('width=65:crossfeed=2:differential=50')));
  });

  test('each spatial effect inserts the filter on its own', () {
    const prefix = 'scaletempo2,bloomee-dsp=';
    final width = buildPlaybackAudioFilter(defaults.copyWith(stereoWidth: 45));
    final crossfeed = buildPlaybackAudioFilter(
        defaults.copyWith(crossfeed: CrossfeedPreset.bs2bWeak));
    final differential = buildPlaybackAudioFilter(defaults.copyWith(
        differentialSurround: true, differentialStrength: 70));
    expect(
        width,
        allOf(startsWith(prefix),
            contains('width=45:crossfeed=0:differential=0')));
    expect(
        crossfeed,
        allOf(startsWith(prefix),
            contains('width=50:crossfeed=1:differential=0')));
    expect(
        differential,
        allOf(startsWith(prefix),
            contains('width=50:crossfeed=0:differential=70')));
  });

  test('requires the owned playback runtime ABI', () {
    expect(hasBloomeeDsp('mpv v0.42.0-bloomee-dsp3'), isTrue);
    expect(hasBloomeeDsp('mpv v0.42.0-bloomee-dsp2'), isFalse);
    expect(hasBloomeeDsp('mpv v0.42.0'), isFalse);
    expect(hasBloomeeDsp('mpv v0.42.0-bloomee-dsp30'), isFalse);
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
