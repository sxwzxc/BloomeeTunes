import 'dart:async';
import 'dart:io';

import 'package:Bloomee/services/stems/stem_exporter.dart';
import 'package:Bloomee/services/stems/stem_models.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/stem_cache_fixture.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  final messenger = binding.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(StemExporter.channel, null);
    messenger.setMockMethodCallHandler(paths, null);
  });

  test('Android exports the accompaniment and holds it until saving ends',
      () async {
    final fixture = await TestStemCache.create();
    addTearDown(fixture.close);
    final requested = Completer<MethodCall>();
    final finish = Completer<bool>();
    messenger.setMockMethodCallHandler(StemExporter.channel, (call) {
      requested.complete(call);
      return finish.future;
    });
    final saving = const StemExporter(platform: TargetPlatform.android).saveAs(
      fixture.service,
      testStemSong,
      StemMode.instrumental,
      modeLabel: 'Instrumental',
    );
    try {
      final call = await requested.future.timeout(const Duration(seconds: 5));
      final source = File(call.arguments['path'] as String);
      expect(call.method, 'save');
      expect(call.arguments['name'], 'Demo_ One_Two - Instrumental.flac');
      expect(p.basename(source.path), 'instrumental.flac');
      expect(await fixture.service.clear(trackId: testStemSong.id), 1);
      expect(await source.readAsBytes(), TestStemCache.instrumentalBytes);
      expect(await fixture.original.readAsBytes(), TestStemCache.originalBytes);
      finish.complete(true);
      expect(await saving, StemExportResult.saved);
      expect(await source.exists(), isFalse);
    } finally {
      if (!finish.isCompleted) finish.complete(false);
    }
  });

  for (final save in [true, false]) {
    test('iOS stages vocals with the selected name and cleans up (save=$save)',
        () async {
      final fixture = await TestStemCache.create();
      addTearDown(fixture.close);
      messenger.setMockMethodCallHandler(paths, (_) async => fixture.dir.path);
      late File staged;
      messenger.setMockMethodCallHandler(StemExporter.channel, (call) async {
        staged = File(call.arguments['path'] as String);
        expect(p.basename(staged.path), 'Demo_ One_Two - Vocals.flac');
        expect(await staged.readAsBytes(), TestStemCache.vocalBytes);
        return save;
      });
      final result = await const StemExporter(platform: TargetPlatform.iOS)
          .saveAs(fixture.service, testStemSong, StemMode.vocals,
              modeLabel: 'Vocals');
      expect(
          result, save ? StemExportResult.saved : StemExportResult.cancelled);
      expect(staged.parent.existsSync(), isFalse);
      expect(
          (await fixture.service.availability(testStemSong)).bundle, isNotNull);
      expect(await fixture.original.readAsBytes(), TestStemCache.originalBytes);
    });
  }

  test('an unseparated song never opens the save dialog', () async {
    final fixture = await TestStemCache.create(ready: false);
    addTearDown(fixture.close);
    expect(
      await const StemExporter(platform: TargetPlatform.android).saveAs(
          fixture.service, testStemSong, StemMode.vocals,
          modeLabel: 'Vocals'),
      StemExportResult.unavailable,
    );
  });
}
