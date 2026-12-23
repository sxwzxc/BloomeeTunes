import 'dart:convert';

import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/core/models/steam_audio_settings.dart';
import 'package:Bloomee/services/player/playback_audio_filters.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const defaults = SteamAudioSettings.defaults;
  const playback = PlaybackAudioSettings.defaults;

  test('new defaults render dual sources at 30 degrees and +3 dB', () {
    expect(defaults.enabled, isFalse);
    expect(SteamAudioRendering.fromJson({}), SteamAudioRendering.defaults);
    final saved = SteamAudioRendering.fromJson({
      'stereoSources': false,
      'stereoAngle': 65,
      'wetGainDb': 0,
    });
    expect((saved.stereoSources, saved.stereoAngle, saved.wetGainDb),
        (false, 65, 0));
    expect(
        buildPlaybackAudioFilter(
          playback.copyWith(steamAudio: defaults.copyWith(enabled: true)),
          steamAudioAvailable: true,
          steamAudioAdvancedAvailable: true,
          steamAudioSourceControlsAvailable: true,
        ),
        endsWith(':gain-db=3:stereo-angle=30'));
  });

  test('persists fixed position and ordered custom points with the switch off',
      () {
    final points = [
      SteamAudioPoint(24, 70, distanceCm: 550),
      SteamAudioPoint(-165, -9),
    ];
    final steam = defaults.copyWith(
      mode: SteamAudioMode.custom,
      customPoints: points,
      fixedPoint: SteamAudioPoint.above,
      periodSeconds: 13,
      rendering: SteamAudioRendering.defaults.copyWith(
        distanceCm: 325,
        distanceAttenuation: true,
        referenceDistanceCm: 125,
        airAbsorption: 75,
        spreadDegrees: 20,
        spatialMix: 85,
        wetGainDb: -2,
        ambisonicOrder: 2,
      ),
    );
    points.clear();
    final settings = playback.copyWith(steamAudio: steam);
    final restored = PlaybackAudioSettings.fromJson(settings.toJson());
    expect(restored, settings);
    expect(restored.steamAudio.activePoints,
        [SteamAudioPoint(24, 70, distanceCm: 550), SteamAudioPoint(-165, -9)]);
    expect(restored.steamAudio.enabled, isFalse);
    expect(
        buildPlaybackAudioFilter(restored, steamAudioAvailable: true), isEmpty);
  });

  test('safely handles old or malformed route settings', () {
    expect(PlaybackAudioSettings.fromJson('{}').steamAudio, defaults);
    final restored = SteamAudioSettings.fromJson({
      'enabled': 'true',
      'mode': 'custom',
      'periodSeconds': 200,
      'fixedPoint': [900, -200, 5000],
      'customPoints': [
        'invalid',
        [5, 11]
      ],
      'rendering': {
        'distanceCm': -50,
        'referenceDistanceCm': 1.25,
        'distanceAttenuation': 'true',
        'airAbsorption': 120,
        'spreadDegrees': 360,
        'spatialMix': -5,
        'wetGainDb': 30,
        'ambisonicOrder': 0,
      },
    });
    expect(restored.enabled, isFalse);
    expect(restored.periodSeconds, SteamAudioSettings.maxPeriod);
    expect(
        restored.fixedPoint,
        SteamAudioPoint(180, -90,
            distanceCm: SteamAudioRendering.maxDistanceCm));
    expect(restored.customPoints, defaults.customPoints);
    expect(
        restored.rendering,
        SteamAudioRendering.defaults.copyWith(
          distanceCm: 25,
          airAbsorption: 100,
          spreadDegrees: 180,
          spatialMix: 0,
          wetGainDb: 12,
          ambisonicOrder: 1,
        ));
    expect(
        SteamAudioSettings.fromJson({
          'fixedPoint': [90, 0]
        }).fixedPoint,
        SteamAudioPoint.right);
  });

  test('capability suffix does not interfere with existing DSP detection', () {
    const steamVersion = 'mpv 0.42.0-bloomee-dsp4-viper3-steam-audio1';
    expect(detectPlaybackDspSupport(steamVersion),
        PlaybackDspSupport.oversampling);
    expect(detectPlaybackDspSupport('mpv 0.42.0-bloomee-dsp4-viper3'),
        PlaybackDspSupport.oversampling);
    expect(detectPlaybackDspSupport('$steamVersion-invalid'),
        PlaybackDspSupport.none);
  });

  test('installs the custom route last only when enabled and supported', () {
    final enabled = playback.copyWith(
      reverb: ReverbPreset.hall,
      steamAudio: defaults.copyWith(
        enabled: true,
        mode: SteamAudioMode.custom,
        periodSeconds: 7,
        customPoints: [SteamAudioPoint(24, 70), SteamAudioPoint(-165, -9)],
      ),
    );
    const native = 'bloomee-steam-audio=period=7:points=%13%24/70;-165/-9';
    final chain = buildPlaybackAudioFilter(enabled, steamAudioAvailable: true);
    expect(chain, startsWith('scaletempo2,bloomee-dsp='));
    expect(chain, endsWith(',$native'));
    expect(buildPlaybackAudioFilter(enabled), isNot(contains('steam-audio')));
    expect(
        buildPlaybackAudioFilter(enabled,
            dspAvailable: false, steamAudioAvailable: true),
        'scaletempo2,$native');
  });

  test('auditions only the requested point without enabling the saved route',
      () {
    const point = SteamAudioPoint.above;
    expect(
      buildPlaybackAudioFilter(playback,
          steamAudioAvailable: true,
          steamAudioPreview: point,
          liveSteamAudioPreview: true),
      'scaletempo2,@bloomee-steam-preview:bloomee-steam-audio=period=8:'
      'points=%4%0/75:preview=yes',
    );
    expect(
      buildPlaybackAudioFilter(playback,
          steamAudioAvailable: true, steamAudioPreview: point),
      'scaletempo2,bloomee-steam-audio=period=8:points=%4%0/75',
    );
    expect(
        buildPlaybackAudioFilter(playback, steamAudioPreview: point), isEmpty);
    expect(playback.steamAudio, defaults);
  });

  test('advanced controls reach the route and preview but not legacy mpv', () {
    final point = SteamAudioPoint(90, 5, distanceCm: 700);
    final options = SteamAudioRendering.defaults.copyWith(
      distanceCm: 400,
      distanceAttenuation: true,
      referenceDistanceCm: 150,
      airAbsorption: 70,
      spreadDegrees: 60,
      spatialMix: 80,
      wetGainDb: 4,
      ambisonicOrder: 2,
    );
    final saved = defaults.copyWith(
      enabled: true,
      mode: SteamAudioMode.custom,
      customPoints: [point, SteamAudioPoint.left],
      rendering: options,
    );
    final settings = playback.copyWith(steamAudio: saved);
    const expected = ':source-distance-cm=400:distance-attenuation=yes:'
        'reference-cm=150:air-absorption=70:spread=60:mix=80:gain-db=4:order=2';
    String filter(SteamAudioSettings steam,
            {SteamAudioPoint? preview, bool advanced = true}) =>
        buildPlaybackAudioFilter(settings.copyWith(steamAudio: steam),
            steamAudioAvailable: true,
            steamAudioAdvancedAvailable: advanced,
            liveSteamAudioPreview: preview != null,
            steamAudioPreview: preview);
    expect(filter(saved),
        'scaletempo2,bloomee-steam-audio=period=8:points=%14%90/5/700;-90/0$expected');
    expect(
        filter(saved.copyWith(enabled: false), preview: point),
        'scaletempo2,@bloomee-steam-preview:bloomee-steam-audio=period=8:'
        'points=%8%90/5/700:preview=yes$expected');
    expect(filter(saved, advanced: false),
        'scaletempo2,bloomee-steam-audio=period=8:points=%10%90/5;-90/0');
    expect(filter(saved.copyWith(rendering: options.copyWith(spatialMix: 0))),
        isEmpty);
    expect(
        filter(saved.copyWith(rendering: options.copyWith(spatialMix: 0)),
            preview: point),
        isEmpty);
  });

  test('retains stereo controls and only resolves SOFA through a local profile',
      () {
    final saved = defaults.copyWith(
      mode: SteamAudioMode.fixed,
      enabled: true,
      rendering: SteamAudioRendering.defaults.copyWith(
        stereoSources: true,
        stereoAngle: 120,
        hrtfProfileId: 'a' * 64,
        ambisonicOrder: 2,
      ),
    );
    final persisted = PlaybackAudioSettings.fromJson(
        playback.copyWith(steamAudio: saved).toJson());
    expect(persisted.steamAudio, saved);
    expect(saved.usesAmbisonics(), isTrue);
    expect(saved.usesAmbisonics(stereoSourcesAvailable: false), isFalse);
    expect(
        SteamAudioRendering.fromJson({
          'stereoSources': true,
          'stereoAngle': 900,
          'hrtfProfileId': '../../other.sofa',
        }),
        SteamAudioRendering.defaults
            .copyWith(stereoSources: true, stereoAngle: 180));

    const path = 'C:/test/\u8033\u673a, % SOFA/file.sofa';
    final option = 'sofa-file=%${utf8.encode(path).length}%$path';
    final graph = buildPlaybackAudioFilter(persisted,
        steamAudioAvailable: true,
        steamAudioAdvancedAvailable: true,
        steamAudioSourceControlsAvailable: true,
        steamAudioSofaPath: path);
    expect(graph, endsWith(':order=2:stereo-angle=120:$option'));
    expect(
        buildPlaybackAudioFilter(persisted,
            steamAudioAvailable: true,
            steamAudioAdvancedAvailable: true,
            steamAudioSofaPath: path),
        isNot(contains('stereo-angle')));
    expect(
        buildPlaybackAudioFilter(persisted,
            steamAudioAvailable: true,
            steamAudioAdvancedAvailable: true,
            steamAudioSourceControlsAvailable: true),
        isNot(contains('sofa-file')));
    expect(
        buildPlaybackAudioFilter(
            persisted.copyWith(steamAudio: saved.copyWith(enabled: false)),
            steamAudioAvailable: true,
            steamAudioAdvancedAvailable: true,
            steamAudioSourceControlsAvailable: true,
            steamAudioSofaPath: path,
            steamAudioPreview: SteamAudioPoint.above,
            liveSteamAudioPreview: true),
        contains(
            'points=%4%0/75:preview=yes:gain-db=3:order=2:stereo-angle=120:$option'));
  });
}
