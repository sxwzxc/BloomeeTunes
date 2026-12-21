import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:Bloomee/core/models/catalog_effect_settings.dart';
import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/services/player/mpv_effect_audio_renderer.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

const _rate = 48000;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final library = Platform.environment['BLOOMEE_TEST_LIBMPV'];
  final skip = library == null
      ? 'Set BLOOMEE_TEST_LIBMPV to the catalog playback runtime'
      : false;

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
