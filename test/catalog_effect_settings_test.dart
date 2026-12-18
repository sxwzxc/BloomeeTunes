import 'package:Bloomee/core/models/catalog_effect_settings.dart';
import 'package:Bloomee/core/models/effect_catalog.dart';
import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/services/player/playback_audio_filters.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the exported catalog covers both libraries and bilingual search',
      () async {
    final effects = await CatalogEffect.load();
    expect(effects.where((e) => e.library == EffectLibrary.airwindows).length,
        567);
    expect(effects.where((e) => e.library == EffectLibrary.daisysp).length, 24);
    expect(effects.map((e) => e.id).toSet(), hasLength(effects.length));
    expect(effects.where((e) => e.matches('DaisySP 自动哇音')).single.id,
        'daisysp.autowah');
    expect(effects.where((e) => e.matches('purest console 4 mono')).single.id,
        'airwindows.purestconsole4mono');
    expect(effects.where((e) => e.matches('混响')), isNotEmpty);
  });

  test(
      'rack preserves active order and saved knobs, emits only on new runtimes',
      () {
    final rack = CatalogEffectRack.empty
        .update('daisysp.autowah', enabled: true, values: const [.4, .8, 1])
        .update('airwindows.purestconsole4mono', enabled: true)
        .move('daisysp.autowah', 1);
    final settings = PlaybackAudioSettings.defaults.copyWith(catalog: rack);
    final saved = PlaybackAudioSettings.fromJson(settings.toJson());
    expect(saved, settings);
    expect(saved.catalog.active.map((e) => e.id),
        ['airwindows.purestconsole4mono', 'daisysp.autowah']);
    expect(buildPlaybackAudioFilter(saved), isEmpty);
    expect(buildPlaybackAudioFilter(saved, catalogAvailable: true),
        contains(':catalog=%${rack.toNative().length}%${rack.toNative()}'));
    final disabled = saved.catalog.update('daisysp.autowah', enabled: false);
    expect(disabled['daisysp.autowah'].values, [.4, .8, 1]);
    expect(disabled.toNative(), 'airwindows.purestconsole4mono=');
    expect(
        detectPlaybackDspSupport(
            'mpv 0.36.0-bloomee-dsp4-viper3-catalog1-steam-audio1'),
        PlaybackDspSupport.catalog);
    expect(
        detectPlaybackDspSupport('mpv 0.36.0-bloomee-dsp4-viper3-steam-audio1'),
        PlaybackDspSupport.oversampling);
  });

  test('rack rejects invalid parameters and bounds the active workload', () {
    var rack = CatalogEffectRack.empty;
    for (var i = 0; i < 20; ++i) {
      rack = rack.update('airwindows.fx$i', enabled: true);
    }
    expect(rack.active.length, CatalogEffectRack.maxEnabled);
    expect(rack.update('airwindows.fx1', values: [double.nan]), rack);
    expect(rack.update('airwindows.invalid;filter=foo', enabled: true), rack);
  });
}
