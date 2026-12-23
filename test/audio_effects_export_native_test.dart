import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:Bloomee/core/models/catalog_effect_settings.dart';
import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/core/models/steam_audio_settings.dart';
import 'package:Bloomee/services/player/mpv_effect_audio_renderer.dart';
import 'package:Bloomee/services/player/playback_audio_filters.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/services/player/steam_audio_hrtf_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

const _rate = 48000;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final library = Platform.environment['BLOOMEE_TEST_LIBMPV'];
  final skip = library == null
      ? 'Set BLOOMEE_TEST_LIBMPV to the catalog playback runtime'
      : false;
  final steamAdvanced =
      Platform.environment['BLOOMEE_TEST_STEAM_AUDIO_ADVANCED'] == '1';
  final sofaFixture = Platform.environment['BLOOMEE_TEST_STEAM_SOFA'];

  test(
      'render writes the current DSP and tempo to WAV outside the playback decks',
      () async {
    MediaKit.ensureInitialized(libmpv: library);
    final work =
        await Directory.systemTemp.createTemp('bloomee_export_native_');
    addTearDown(() => work.delete(recursive: true));
    final source = File.fromUri(work.uri.resolve('track.wav'));
    final output = File.fromUri(work.uri.resolve('effects.wav'));
    final original = _wave(3);
    await source.writeAsBytes(original);

    final a = Player();
    final b = Player();
    final engine = PlayerEngine(playerA: a, playerB: b);
    addTearDown(engine.dispose);
    final native = a.platform as NativePlayer;
    await native.setProperty('ao', 'null');
    await (b.platform as NativePlayer).setProperty('ao', 'null');
    await engine.setEqualizerBandGain(5, -2);
    await engine.setEqualizerEnabled(true);
    await engine
        .setPlaybackAudioSettings(PlaybackAudioSettings.defaults.copyWith(
      speed: 1.5,
      preGainDb: -9,
      floatProcessing: true,
      catalog: CatalogEffectRack.empty.update('airwindows.bitshiftgain',
          enabled: true, values: const [.46875]),
    ));
    expect(await engine.openDirect(source.uri), isA<EngineSuccess>());
    await engine.pause();
    await engine.setVolume(.02);
    final profile = await engine.captureAudioEffects();
    expect(profile, isNotNull);
    expect(profile!.filterGraph, await native.getProperty('af'));
    expect(profile.filterGraph, contains('equalizer='));
    expect(profile.filterGraph, contains('airwindows.bitshiftgain'));

    await MpvEffectAudioRenderer(libraryPath: library)(
        source.uri, output, profile, EffectAudioExportCancellation(), (_) {});
    final wav = await output.readAsBytes();
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(wav.sublist(60, 64)), 'data');
    final header = ByteData.sublistView(wav);
    expect(header.getUint32(24, Endian.little), _rate);
    expect(header.getUint16(34, Endian.little), 16);
    expect(header.getUint32(64, Endian.little), wav.length - 68);
    expect((wav.length - 68) / (4 * _rate), closeTo(2, .15));
    var peak = 0;
    for (var i = 68; i < wav.length; i += 2) {
      peak = math.max(peak, header.getInt16(i, Endian.little).abs());
    }
    expect(peak, inInclusiveRange(1000, 6000));
    expect(await source.readAsBytes(), orderedEquals(original));
    expect(await native.getProperty('pause'), 'yes');
    expect(await native.getProperty('af'), profile.filterGraph);
    expect(await native.getProperty('ao'), 'null');
  }, skip: skip);

  test('exports the committed Steam Audio distance and gain, not live preview',
      () async {
    MediaKit.ensureInitialized(libmpv: library);
    final work = await Directory.systemTemp.createTemp('bloomee_steam_export_');
    addTearDown(() => work.delete(recursive: true));
    final source = await File.fromUri(work.uri.resolve('track.wav'))
        .writeAsBytes(_wave(2));
    final renderer = MpvEffectAudioRenderer(libraryPath: library);
    final a = Player();
    final b = Player();
    final engine = PlayerEngine(playerA: a, playerB: b);
    addTearDown(engine.dispose);
    final native = a.platform as NativePlayer;
    await native.setProperty('ao', 'null');
    await (b.platform as NativePlayer).setProperty('ao', 'null');
    final fixed = SteamAudioSettings.defaults.copyWith(
      enabled: true,
      mode: SteamAudioMode.fixed,
      rendering: SteamAudioRendering.defaults
          .copyWith(stereoSources: false, wetGainDb: 0),
    );
    await engine.setPlaybackAudioSettings(
        PlaybackAudioSettings.defaults.copyWith(steamAudio: fixed));
    expect(await engine.openDirect(source.uri), isA<EngineSuccess>());
    expect(engine.steamAudioAdvancedAvailable, isTrue);
    await engine.pause();

    Future<double> renderPeak(
        String name, AudioEffectsRenderProfile profile) async {
      final target = File.fromUri(work.uri.resolve(name));
      await renderer(
          source.uri, target, profile, EffectAudioExportCancellation(), (_) {});
      final wav = ByteData.sublistView(await target.readAsBytes());
      var peak = 0;
      for (var i = 68 + _rate; i < wav.lengthInBytes; i += 2) {
        peak = math.max(peak, wav.getInt16(i, Endian.little).abs());
      }
      return peak.toDouble();
    }

    final reference =
        await renderPeak('ref.wav', (await engine.captureAudioEffects())!);
    final tuned = fixed.copyWith(
      fixedPoint: SteamAudioPoint(0, 0, distanceCm: 400),
      rendering: SteamAudioRendering.defaults.copyWith(
          stereoSources: false, distanceAttenuation: true, wetGainDb: 6),
    );
    await engine.setPlaybackAudioSettings(
        PlaybackAudioSettings.defaults.copyWith(steamAudio: tuned));
    await engine
        .setSteamAudioPreviewPoint(SteamAudioPoint(90, 0, distanceCm: 200));
    expect(await native.getProperty('af'), contains('90/0/200:preview=yes'));
    final profile = (await engine.captureAudioEffects())!;
    expect(
        profile.filterGraph,
        contains(
            '0/0/400:distance-attenuation=yes:reference-cm=100:gain-db=6'));
    expect(profile.filterGraph, isNot(contains('preview')));
    expect(
        await renderPeak('tuned.wav', profile) / reference, closeTo(.5, .01));
    expect(engine.playbackAudioSettings.steamAudio, tuned);
  }, skip: library == null || !steamAdvanced);

  test('bundled KU100 applies to both decks, point preview and WAV output',
      () async {
    MediaKit.ensureInitialized(libmpv: library);
    final work = await Directory.systemTemp.createTemp('bundled-hrtf-export-');
    addTearDown(() => work.delete(recursive: true));
    final store = SteamAudioHrtfLibrary(directory: work);
    final a = Player();
    final b = Player();
    final engine =
        PlayerEngine(playerA: a, playerB: b, steamAudioHrtfLibrary: store);
    addTearDown(engine.dispose);
    final native = a.platform as NativePlayer;
    final standby = b.platform as NativePlayer;
    await native.setProperty('ao', 'null');
    await standby.setProperty('ao', 'null');
    final source = await File.fromUri(work.uri.resolve('track.wav'))
        .writeAsBytes(_wave(2));
    final steam = SteamAudioSettings.defaults.copyWith(
        enabled: true,
        rendering: SteamAudioRendering.defaults
            .copyWith(hrtfProfileId: SteamAudioBundledHrtf.sadieKu100.id));
    await engine.setPlaybackAudioSettings(
        PlaybackAudioSettings.defaults.copyWith(steamAudio: steam));
    expect(await engine.openDirect(source.uri), isA<EngineSuccess>());
    await engine.pause();

    final profile = (await engine.captureAudioEffects())!;
    final sofa = (await store.resolve(SteamAudioBundledHrtf.sadieKu100.id))!;
    final descriptor =
        ':gain-db=3:stereo-angle=30:${steamAudioSofaOption(sofa.path)}';
    expect(profile.filterGraph, endsWith(descriptor));
    expect(await native.getProperty('af'), profile.filterGraph);
    expect(await standby.getProperty('af'), profile.filterGraph);
    await engine.setSteamAudioPreviewPoint(SteamAudioPoint.above);
    expect(await native.getProperty('af'), contains(':preview=yes$descriptor'));

    final output = File.fromUri(work.uri.resolve('ku100.wav'));
    await MpvEffectAudioRenderer(libraryPath: library)(
        source.uri, output, profile, EffectAudioExportCancellation(), (_) {});
    expect(await output.length(), await source.length() + 24);
  }, skip: library == null || !steamAdvanced);

  test(
      'imported SOFA drives fixed and moving rendering, preview and WAV export',
      () async {
    MediaKit.ensureInitialized(libmpv: library);
    final work = await Directory.systemTemp.createTemp('bloomee_steam_sofa_');
    addTearDown(() => work.delete(recursive: true));
    final root =
        Directory.fromUri(work.uri.resolve('profiles \u8033\u673a, %/'));
    final store = SteamAudioHrtfLibrary(directory: root);
    final profile =
        await store.importSofa('Imported.sofa', File(sofaFixture!).openRead());
    final asset = (await store.resolve(profile.id))!;
    expect(await store.list(), [profile]);
    final invalid = [
      0x89,
      0x48,
      0x44,
      0x46,
      0x0d,
      0x0a,
      0x1a,
      0x0a,
      ...List.filled(64, 0)
    ];
    await expectLater(
        store.importSofa('Broken.sofa', Stream.value(invalid)),
        throwsA(isA<SteamAudioHrtfImportException>().having(
            (error) => error.issue,
            'issue',
            SteamAudioHrtfImportIssue.invalid)));
    expect(await store.list(), [profile]);

    final a = Player();
    final b = Player();
    final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        steamAudioHrtfLibrary: SteamAudioHrtfLibrary(directory: root));
    addTearDown(engine.dispose);
    final native = a.platform as NativePlayer;
    await native.setProperty('ao', 'null');
    await (b.platform as NativePlayer).setProperty('ao', 'null');
    final song = await File.fromUri(work.uri.resolve('track.wav'))
        .writeAsBytes(_wave(2));
    final steam = SteamAudioSettings.defaults.copyWith(
      enabled: true,
      mode: SteamAudioMode.fixed,
      fixedPoint: SteamAudioPoint.right,
      rendering: SteamAudioRendering.defaults
          .copyWith(stereoSources: true, stereoAngle: 100),
    );
    await engine.setPlaybackAudioSettings(
        PlaybackAudioSettings.defaults.copyWith(steamAudio: steam));
    expect(await engine.openDirect(song.uri), isA<EngineSuccess>());
    expect(engine.steamAudioSourceControlsAvailable, isTrue);
    await engine.pause();
    final builtin = (await engine.captureAudioEffects())!;
    expect(builtin.filterGraph, contains('stereo-angle=100'));
    final saved = PlaybackAudioSettings.defaults.copyWith(
        steamAudio: steam.copyWith(
            rendering: steam.rendering.copyWith(hrtfProfileId: profile.id)));
    await engine.setPlaybackAudioSettings(
        PlaybackAudioSettings.fromJson(saved.toJson()));
    final custom = (await engine.captureAudioEffects())!;
    expect(await native.getProperty('af'), custom.filterGraph);
    expect(custom.filterGraph, contains(steamAudioSofaOption(asset.path)));
    await engine.setSteamAudioPreviewPoint(SteamAudioPoint.left);
    expect(await native.getProperty('af'),
        contains('preview=yes:gain-db=3:stereo-angle=100:sofa-file='));
    expect(await engine.captureAudioEffects(), custom);

    final renderer = MpvEffectAudioRenderer(libraryPath: library);
    Future<Uint8List> render(
        String name, AudioEffectsRenderProfile settings) async {
      final output = File.fromUri(work.uri.resolve(name));
      await renderer(
          song.uri, output, settings, EffectAudioExportCancellation(), (_) {});
      return output.readAsBytes();
    }

    final builtInPcm = await render('default.wav', builtin);
    final customPcm = await render('sofa.wav', custom);
    expect(customPcm.length, builtInPcm.length);
    expect(customPcm, isNot(orderedEquals(builtInPcm)));
    await store.remove(profile.id);
    expect(await engine.captureAudioEffects(), isNull);
    await engine.setSteamAudioPreviewPoint(null);
    expect(await native.getProperty('af'), builtin.filterGraph);
    expect(engine.playbackAudioSettings, saved);
  }, skip: library == null || sofaFixture == null);

  test('invalid audio and cancelled native renders cannot return success',
      () async {
    final work =
        await Directory.systemTemp.createTemp('bloomee_export_native_');
    addTearDown(() => work.delete(recursive: true));
    const profile = (filterGraph: '', speed: 1.0);
    final source = await File.fromUri(work.uri.resolve('bad.wav'))
        .writeAsString('invalid');
    final target = File.fromUri(work.uri.resolve('effects.wav'));
    final renderer = MpvEffectAudioRenderer(libraryPath: library);
    await expectLater(
        renderer(source.uri, target, profile, EffectAudioExportCancellation(),
            (_) {}),
        throwsA(isA<EffectAudioExportException>()
            .having((e) => e.issue, 'issue', EffectAudioExportIssue.render)));

    await source.writeAsBytes(_wave(10));
    final cancellation = EffectAudioExportCancellation();
    final export = renderer(source.uri, target, profile, cancellation, (_) {});
    cancellation.cancel();
    await expectLater(
        export,
        throwsA(isA<EffectAudioExportException>().having(
            (e) => e.issue, 'issue', EffectAudioExportIssue.cancelled)));
  }, skip: skip);

  test('an out-of-range DSP rate is not saved as a processed export', () async {
    final work =
        await Directory.systemTemp.createTemp('bloomee_export_native_');
    addTearDown(() => work.delete(recursive: true));
    final input = File.fromUri(work.uri.resolve('hires.wav'));
    await input.writeAsBytes(_wave(1, rate: 384000));
    final renderer = MpvEffectAudioRenderer(libraryPath: library);
    await expectLater(
        renderer(
            input.uri,
            File.fromUri(work.uri.resolve('out.wav')),
            (filterGraph: 'bloomee-dsp=preset=4:mix=50', speed: 1.0),
            EffectAudioExportCancellation(),
            (_) {}),
        throwsA(isA<EffectAudioExportException>()
            .having((error) => error.detail, 'detail', contains('384000'))));
  }, skip: skip);
}

Uint8List _wave(int seconds, {int rate = _rate}) {
  final frames = rate * seconds;
  final pcm = ByteData(44 + frames * 4);
  void tag(int offset, String value) {
    for (var i = 0; i < value.length; ++i) {
      pcm.setUint8(offset + i, value.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  pcm.setUint32(4, pcm.lengthInBytes - 8, Endian.little);
  tag(8, 'WAVEfmt ');
  pcm.setUint32(16, 16, Endian.little);
  pcm.setUint16(20, 1, Endian.little);
  pcm.setUint16(22, 2, Endian.little);
  pcm.setUint32(24, rate, Endian.little);
  pcm.setUint32(28, rate * 4, Endian.little);
  pcm.setUint16(32, 4, Endian.little);
  pcm.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  pcm.setUint32(40, frames * 4, Endian.little);
  for (var i = 0; i < frames; i++) {
    final sample = (math.sin(i * math.pi * 2 * 1000 / rate) * 16000).round();
    pcm.setInt16(44 + i * 4, sample, Endian.little);
    pcm.setInt16(46 + i * 4, sample, Endian.little);
  }
  return pcm.buffer.asUint8List();
}
