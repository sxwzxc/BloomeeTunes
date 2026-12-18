import 'dart:io';

import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/core/models/viper_audio_settings.dart';
import 'package:Bloomee/services/player/playback_audio_filters.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const defaults = PlaybackAudioSettings.defaults;

  test('persists custom tuning independently of the selected preset', () {
    final settings = defaults.copyWith(
      speed: 1.35,
      preGainDb: -9,
      floatProcessing: true,
      oversampling: AudioOversampling.x4,
      reverb: ReverbPreset.hall,
      reverbMix: 70,
      roomSize: 65,
      stereoWidthEnabled: true,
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
    expect(PlaybackAudioSettings.fromJson('{}').preGainDb, 0);
    expect(PlaybackAudioSettings.fromJson('{}').floatProcessing, isFalse);
    expect(PlaybackAudioSettings.fromJson('{"oversampling":"8x"}').oversampling,
        AudioOversampling.off);
    expect(defaults.copyWith(preGainDb: 15).preGainDb, 0);
    expect(PlaybackAudioSettings.fromJson('{"preGainDb":-500}').preGainDb, -30);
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
    expect(
        widened, defaults.copyWith(stereoWidthEnabled: true, stereoWidth: 70));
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

  test('migrates saved widths and remembers the value while bypassed', () {
    final wide = PlaybackAudioSettings.fromJson('{"stereoWidth":68}');
    expect(wide.stereoWidthEnabled, isTrue);
    expect(wide.effectiveStereoWidth, 68);
    expect(PlaybackAudioSettings.fromJson('{"stereoWidth":50}'), defaults);

    final disabled = wide.copyWith(stereoWidthEnabled: false);
    final restored = PlaybackAudioSettings.fromJson(disabled.toJson());
    expect(restored.stereoWidthEnabled, isFalse);
    expect(restored.stereoWidth, 68);
    expect(restored.effectiveStereoWidth, PlaybackAudioSettings.neutralWidth);
    expect(buildPlaybackAudioFilter(restored), isEmpty);
    expect(restored.copyWith(stereoWidthEnabled: true), wide);

    final others = restored.copyWith(
      crossfeed: CrossfeedPreset.bs2bStrong,
      differentialSurround: true,
    );
    expect(buildPlaybackAudioFilter(others),
        contains('width=50:crossfeed=2:differential=50'));
    expect(buildPlaybackAudioFilter(others.copyWith(stereoWidthEnabled: true)),
        contains('width=68:crossfeed=2:differential=50'));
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

  test('applies global preamp before EQ, tempo and Rust effects', () {
    final settings =
        PlaybackAudioSettings.fromJson('{"preGainDb":-6,"reverb":"hall"}');
    const eq = 'equalizer=f=125:t=o:w=1.25:g=2.00';
    const gain = 'volume=volume=-6dB:precision=float';
    const graph = '$gain,$eq';
    const front = 'lavfi=graph=%${graph.length}%$graph';
    expect(buildPlaybackAudioFilter(settings, equalizer: [eq]),
        startsWith('$front,scaletempo2,bloomee-dsp='));
    expect(
        buildPlaybackAudioFilter(settings,
            dspAvailable: false, equalizer: [eq]),
        front);
    expect(
        buildPlaybackAudioFilter(settings,
            equalizer: [eq], dspAvailable: false, preGainAvailable: false),
        'lavfi=graph=%${eq.length}%$eq');
    expect(buildPlaybackAudioFilter(defaults.copyWith(preGainDb: -6)),
        'lavfi=graph=%${gain.length}%$gain');
  });

  test('converts to Float32 before any audio processing when enabled', () {
    const format = 'format=format=floatp';
    final settings = defaults.copyWith(floatProcessing: true);
    expect(buildPlaybackAudioFilter(settings), format);
    final combined =
        settings.copyWith(preGainDb: -6, reverb: ReverbPreset.hall);
    const graph = 'volume=volume=-6dB:precision=float,equalizer=f=1000:g=6.00';
    const front = '$format,lavfi=graph=%${graph.length}%$graph';
    expect(
        buildPlaybackAudioFilter(combined,
            equalizer: ['equalizer=f=1000:g=6.00']),
        startsWith('$front,scaletempo2,bloomee-dsp='));
    expect(buildPlaybackAudioFilter(settings, dspAvailable: false), format);
    expect(buildPlaybackAudioFilter(settings.copyWith(floatProcessing: false)),
        isEmpty);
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
        stereoWidthEnabled: true,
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
    final width = buildPlaybackAudioFilter(
        defaults.copyWith(stereoWidthEnabled: true, stereoWidth: 45));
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
    expect(detectPlaybackDspSupport('mpv v0.42.0-bloomee-dsp4'),
        PlaybackDspSupport.original);
    expect(detectPlaybackDspSupport('mpv 0.35.1-bloomee-dsp4-viper2'),
        PlaybackDspSupport.expanded);
    expect(detectPlaybackDspSupport('mpv 0.36.0-bloomee-dsp4-viper3'),
        PlaybackDspSupport.oversampling);
    for (final version in [
      '0.42.0-bloomee-dsp3',
      '0.42.0',
      '0.42.0-bloomee-dsp40',
      '0.42.0-bloomee-dsp4-viper20',
      '0.42.0-bloomee-dsp4-viper30',
    ]) {
      expect(detectPlaybackDspSupport('mpv $version'), PlaybackDspSupport.none);
    }
  });

  test('sends 2x or 4x only to a capable DSP with effects active', () {
    final explicit = defaults.copyWith(oversampling: AudioOversampling.x4);
    expect(buildPlaybackAudioFilter(explicit), isEmpty);
    final tube = explicit.copyWith(
        viper: ViperAudioSettings.defaults.withEnabled(ViperEffect.tube, true));
    expect(buildPlaybackAudioFilter(tube), endsWith('viper=%10%10/20;34/4'));
    expect(
        buildPlaybackAudioFilter(
            tube.copyWith(oversampling: AudioOversampling.x2)),
        endsWith('viper=%10%10/20;34/2'));
    expect(buildPlaybackAudioFilter(tube, oversamplingAvailable: false),
        endsWith('viper=%5%10/20'));
    expect(buildPlaybackAudioFilter(tube, dspAvailable: false), isEmpty);
    expect(
        buildPlaybackAudioFilter(
            tube.copyWith(oversampling: AudioOversampling.off)),
        endsWith('viper=%5%10/20'));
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

  test('persists ViPER stages and sends only enabled stages to mpv', () {
    final viper = ViperAudioSettings.defaults
        .withEnabled(ViperEffect.differential, true)
        .withValue(ViperEffect.differential, ViperControl.rightDelay, 45)
        .withValue(ViperEffect.bass, ViperControl.bassGain, 9)
        .withEnabled(ViperEffect.tube, true)
        .withValue(ViperEffect.tube, ViperControl.tubeDrive, -999);
    const wire = '7/0/45;10/-30';
    expect(viper.toNative(), wire);
    final settings = defaults.copyWith(viper: viper);
    final restored = PlaybackAudioSettings.fromJson(settings.toJson());
    expect(restored, settings);
    expect(restored.viper.value(ViperEffect.bass, ViperControl.bassGain), 9);
    expect(restored.viper.enabled(ViperEffect.bass), isFalse);
    expect(buildPlaybackAudioFilter(settings),
        contains('viper=%${wire.length}%$wire'));
    expect(buildPlaybackAudioFilter(settings, dspAvailable: false), isEmpty);
  });

  test('provides default rows that match the native Rust settings contract',
      () {
    var viper = ViperAudioSettings.defaults;
    for (final effect in ViperEffect.values) {
      viper = viper.withEnabled(effect, true);
    }
    final rows = viper.toNative().split(';');
    expect(rows, hasLength(32));
    expect(viper.toNative(),
        File('test/fixtures/viper_default.wire').readAsStringSync().trim());
    expect(rows[0], '0/0/50/50/100/20/45/70/30/50/50/65/100');
    expect(rows[3], '3/10/33/1000/6200/50/90/30/10');
    expect(rows[7], '7/0/100');
  });

  test('legacy runtimes keep original effects without receiving unknown rows',
      () {
    final viper = ViperAudioSettings.defaults
        .withEnabled(ViperEffect.reverb, true)
        .withEnabled(ViperEffect.limiter, true)
        .withValue(ViperEffect.limiter, ViperControl.limiterMode, 3)
        .withValue(ViperEffect.limiter, ViperControl.limiterCeiling, -60)
        .withEnabled(ViperEffect.spectralShaper, true);
    final settings = defaults.copyWith(viper: viper);
    expect(PlaybackAudioSettings.fromJson(settings.toJson()), settings);
    expect(viper.toNative(), contains(';12/3/-60/600/0;'));
    expect(viper.toNative(expanded: false), startsWith('0/'));
    expect(viper.toNative(expanded: false).split(';'), hasLength(1));
    final oldFilter = buildPlaybackAudioFilter(settings, expandedViper: false);
    expect(oldFilter, contains(':viper='));
    expect(oldFilter, isNot(contains(';12/')));
    expect(
        buildPlaybackAudioFilter(
            defaults.copyWith(
                viper: viper.withEnabled(ViperEffect.reverb, false)),
            expandedViper: false),
        isEmpty);
  });
}
