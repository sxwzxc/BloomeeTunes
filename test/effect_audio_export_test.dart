import 'dart:io';

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/ios_music_library.dart';
import 'package:Bloomee/services/player/effect_audio_export.dart';
import 'package:Bloomee/services/player/media_resolver_service.dart';
import 'package:Bloomee/services/player/mpv_effect_audio_renderer.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _linked =
    IosMusicReference(IosMusicKind.folder, ['folder42', 'some.wav']);
const _profile = (filterGraph: 'a checked graph', speed: 1.2);

Track _track(String id) => Track(
    id: id,
    title: 'Audio/Test: 2026',
    artists: const [],
    thumbnail: const Artwork(url: '', layout: ImageLayout.square),
    isExplicit: false);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test(
      'linked iOS export keeps its own read lease and writes only a temporary WAV',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final dir =
        await Directory.systemTemp.createTemp('effect_audio_export_test_');
    addTearDown(() => dir.delete(recursive: true));
    final input = await File.fromUri(dir.uri.resolve('original.wav'))
        .writeAsString('unmodified');
    final calls = <String>[];
    messenger.setMockMethodCallHandler(IosMusicLibrary.channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'acquireStemSource' => {'token': 'export-lease', 'path': input.path},
        'releaseAccess' => null,
        _ => throw StateError(call.method),
      };
    });
    const saving = MethodChannel('ls.bloomee/stem_export');
    messenger.setMockMethodCallHandler(saving, (call) async {
      calls.add(call.method);
      final path = call.arguments['path'] as String;
      expect(p.basename(path), 'Audio_Test_ 2026 - Effects.wav');
      expect(await File(path).readAsString(), 'rendered');
      return true;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(IosMusicLibrary.channel, null);
      messenger.setMockMethodCallHandler(saving, null);
    });
    final exporter = EffectAudioExporter(
      resolve: (_) async => ResolvedMediaSource(_linked.uri),
      temporaryDirectory: () async => dir,
      render: (source, output, profile, cancellation, progress) async {
        expect(calls, ['acquireStemSource']);
        expect(source, input.uri);
        expect(profile, _profile);
        await output.writeAsString('rendered');
      },
    );
    final audio = await exporter.render(
        _track(_linked.mediaId), _profile, EffectAudioExportCancellation(),
        nameSuffix: 'Effects', onProgress: (_) {});
    expect(await exporter.save(audio), isTrue);
    expect(calls, ['acquireStemSource', 'releaseAccess', 'saveEffect']);
    await audio.delete();
    expect(await audio.file.parent.exists(), isFalse);
    expect(await input.readAsString(), 'unmodified');
  });

  test(
      'cancelled jobs remove partial output and network locations never render',
      () async {
    final dir =
        await Directory.systemTemp.createTemp('cancelled_audio_export_test_');
    addTearDown(() => dir.delete(recursive: true));
    final input = await File.fromUri(dir.uri.resolve('original.wav'))
        .writeAsString('unmodified');
    var uri = input.uri;
    final cancellation = EffectAudioExportCancellation();
    var renderedTimes = 0;
    final exporter = EffectAudioExporter(
      resolve: (_) async => ResolvedMediaSource(uri),
      temporaryDirectory: () async => dir,
      render: (source, output, profile, token, progress) async {
        renderedTimes++;
        await output.writeAsString('partial');
        token.cancel();
      },
    );
    final track = _track('local::one');
    await expectLater(
        exporter.render(track, _profile, cancellation,
            nameSuffix: 'Effects', onProgress: (_) {}),
        throwsA(isA<EffectAudioExportException>()));
    expect(await dir.list().map((file) => file.path).toList(), [input.path]);

    uri = Uri.parse('https://example.invalid/audio.wav');
    await expectLater(
        exporter.render(track, _profile, EffectAudioExportCancellation(),
            nameSuffix: 'Effects', onProgress: (_) {}),
        throwsA(isA<EffectAudioExportException>()));
    expect(renderedTimes, 1);
  });
}
