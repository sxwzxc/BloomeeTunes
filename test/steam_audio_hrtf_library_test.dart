import 'dart:io';

import 'package:Bloomee/services/player/mpv_effect_audio_renderer.dart';
import 'package:Bloomee/services/player/steam_audio_hrtf_library.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _probe = [0x89, 0x48, 0x44, 0x46, 0x0d, 0x0a, 0x1a, 0x0a, 0x42];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('bundled SOFAs are registered, stage lazily and cannot be removed',
      () async {
    final directory = await Directory.systemTemp.createTemp('bundled-hrtf-');
    addTearDown(() => directory.delete(recursive: true));
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    final library = SteamAudioHrtfLibrary(directory: directory);
    expect(await library.list(), isEmpty);
    expect(await directory.list().toList(), isEmpty);

    for (final bundled in SteamAudioBundledHrtf.values) {
      expect(manifest.listAssets(), contains(bundled.asset));
      final staged = await Future.wait(
          List.generate(2, (_) => library.resolve(bundled.id)));
      final file = staged.first!;
      expect(staged.last?.path, file.path);
      expect(await file.length(), bundled.size);
      expect((await sha256.bind(file.openRead()).first).toString(), bundled.id);
      final dedup = await library.importSofa('Copy.sofa', file.openRead());
      expect(dedup.id, bundled.id);
      expect(await library.list(), isEmpty);
      await library.remove(bundled.id);
      expect(await file.exists(), isTrue);
      await file.writeAsBytes([0]);
      expect(await (await library.resolve(bundled.id))!.length(), bundled.size);
    }
  });

  test('publishes a validated local copy, deduplicates and restores by ID',
      () async {
    final root = await Directory.systemTemp.createTemp('bloomee-hrtf-');
    addTearDown(() => root.delete(recursive: true));
    var validations = 0;
    final library = SteamAudioHrtfLibrary(
        directory: root,
        validate: (file) async {
          expect(await file.readAsBytes(), _probe);
          expect(await SteamAudioHrtfLibrary(directory: root).list(), isEmpty);
          validations++;
        });
    final imported =
        await library.importSofa('Ear Profile.SOFA', Stream.value(_probe));
    expect(imported.name, 'Ear Profile');
    final duplicate =
        await library.importSofa('Duplicate.sofa', Stream.value(_probe));
    expect(duplicate, imported);
    expect(validations, 1);
    final restored = SteamAudioHrtfLibrary(directory: root);
    expect(await restored.list(), [imported]);
    expect(await (await restored.resolve(imported.id))!.readAsBytes(), _probe);
    expect(await restored.resolve('../unsafe'), isNull);
    await restored.remove(imported.id);
    expect(await restored.list(), isEmpty);
    expect(await restored.resolve(imported.id), isNull);
  });

  test('rejects wrong extension, bad header, oversized and SDK-invalid files',
      () async {
    final root = await Directory.systemTemp.createTemp('bloomee-hrtf-bad-');
    addTearDown(() => root.delete(recursive: true));
    var validations = 0;
    final library = SteamAudioHrtfLibrary(
        directory: root,
        validate: (_) async {
          validations++;
          throw const EffectAudioExportException(EffectAudioExportIssue.render);
        });
    Matcher isIssue(SteamAudioHrtfImportIssue issue) =>
        throwsA(isA<SteamAudioHrtfImportException>()
            .having((e) => e.issue, 'issue', issue));
    await expectLater(
        library.importSofa('not-a-sofa.zip', Stream.value(_probe)),
        isIssue(SteamAudioHrtfImportIssue.invalid));
    await expectLater(library.importSofa('not-HDF5.sofa', Stream.value([0, 1])),
        isIssue(SteamAudioHrtfImportIssue.invalid));
    await expectLater(
        library.importSofa('oversized.sofa',
            Stream.value(Uint8List(SteamAudioHrtfLibrary.maxBytes + 1))),
        isIssue(SteamAudioHrtfImportIssue.tooLarge));
    expect(validations, 0);
    await expectLater(library.importSofa('bad-sofa.sofa', Stream.value(_probe)),
        isIssue(SteamAudioHrtfImportIssue.invalid));
    expect(validations, 1);
    expect(await library.list(), isEmpty);
    expect(await root.list().toList(), isEmpty);
  });
}
