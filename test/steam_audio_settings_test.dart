import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/core/models/steam_audio_settings.dart';
import 'package:Bloomee/services/player/playback_audio_filters.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const defaults = SteamAudioSettings.defaults;
  const playback = PlaybackAudioSettings.defaults;

  test('persists fixed position and ordered custom points with the switch off',
      () {
    final points = [SteamAudioPoint(24, 70), SteamAudioPoint(-165, -9)];
    final steam = defaults.copyWith(
      mode: SteamAudioMode.custom,
      customPoints: points,
      fixedPoint: SteamAudioPoint.above,
      periodSeconds: 13,
    );
    points.clear();
    final settings = playback.copyWith(steamAudio: steam);
    final restored = PlaybackAudioSettings.fromJson(settings.toJson());
    expect(restored, settings);
    expect(restored.steamAudio.activePoints,
        [SteamAudioPoint(24, 70), SteamAudioPoint(-165, -9)]);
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
      'fixedPoint': [900, -200],
      'customPoints': [
        'invalid',
        [5, 11]
      ],
    });
    expect(restored.enabled, isFalse);
    expect(restored.periodSeconds, SteamAudioSettings.maxPeriod);
    expect(restored.fixedPoint, SteamAudioPoint(180, -90));
    expect(restored.customPoints, defaults.customPoints);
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
}
