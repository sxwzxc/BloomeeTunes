import 'package:Bloomee/core/models/viper_audio_settings.dart';
import 'package:Bloomee/core/models/viper_correction.dart';
import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('DDC import keeps the two banks in playback order and round-trips', () {
    final ddc = ViperDdcProfile.parse('Example.vdc', '''
SR_48000: 0.3, 0, 0, 0.6, 0
SR_44100: 0.25, 0, 0, 0.5, 0
''');
    expect(
        ddc.toNative(), '33/25000000/0/0/50000000/0/30000000/0/0/60000000/0');
    final settings = PlaybackAudioSettings.defaults.copyWith(
      viper: ViperAudioSettings.defaults.withDdc(ddc),
    );
    expect(PlaybackAudioSettings.fromJson(settings.toJson()), settings);
    expect(settings.viper.toNative(expanded: false), isEmpty);
    final disabled = settings.viper.withDdc(ddc, enabled: false);
    expect(disabled.toNative(), isEmpty);
    expect(ViperAudioSettings.fromJson(disabled.toJson()).ddc, ddc);
  });

  test('DDC rejects unstable, truncated, oversize and nonfinite files', () {
    const examples = [
      'SR_44100:1,0,0,2,0\nSR_48000:1,0,0,0,0',
      'SR_44100:1,0,0,0\nSR_48000:1,0,0,0,0',
      'SR_44100:NaN,0,0,0,0\nSR_48000:1,0,0,0,0',
      'SR_44100:1,0,0,0,0',
    ];
    for (final text in [...examples, 'x' * (maxViperProfileBytes + 1)]) {
      expect(
          () => ViperDdcProfile.parse('bad.vdc', text), throwsFormatException);
    }
  });

  test('loads RootlessViPER4Android PEQ and the supported AutoEQ/APO syntax',
      () {
    final viper =
        ViperParametricEq.parse('PEQ: 1000 -12.0 1.5 0 1; 14000 0 0.71 3;');
    expect(viper.toNative(), '32/0/0/1000/-120/150/1/3/14000/0/71/0');
    final eq = ViperParametricEq.parse('''
# User preset
Preamp: -5.5 dB
Channel: L
Filter 1: ON PK Fc 1000 Hz Gain -12 dB Q 1.5
Filter 2: OFF PK Fc 3000 Hz Gain 5 dB Q 1
Channel: ALL
Filter 3: ON LPQ Fc 14000 Hz Q 0.71
''');
    expect(eq.toNative(), '32/-55/0/1000/-120/150/1/3/14000/0/71/0');
    expect(ViperParametricEq.fromJson(eq.toJson()), eq);
    expect(eq.copyWith(enabled: false).toNative(), isNull);
    expect(() => ViperParametricEq.parse('Include: other.txt'),
        throwsFormatException);
  });
}
