import 'dart:io';

import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/repository/bloomee/settings_repository.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';

import 'support/isar_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeTestIsar);

  test('all views and previously selected styles survive reopening Isar',
      () async {
    final dir =
        await Directory.systemTemp.createTemp('bloomee_visual_settings_');
    Future<Isar> open() => Isar.open(DBProvider.schemas,
        name: 'visualizer_test', directory: dir.path, inspector: false);
    var db = await open();
    addTearDown(() async {
      if (db.isOpen) await db.close();
      await dir.delete(recursive: true);
    });
    VisualizerCubit create() =>
        VisualizerCubit(SettingsRepository(SettingsDAO(Future.value(db))));
    final visual = create();
    const retro = VisualizerProfile(VisualStyle.retro);
    for (final page in VisualSurface.values) {
      final profile = retro.copyWith(
          params: retro.params
              .copyWith(bands: 16 + page.index, palette: VisualPalette.amber),
          showLyrics: page == VisualSurface.stage,
          enabled: page != VisualSurface.lyrics);
      visual.update(page, profile.copyWith(style: VisualStyle.stars));
      await visual.flush();
      visual.update(page, profile.copyWith(style: VisualStyle.halo));
    }
    visual.setIntensity(145);
    visual.setCosmicPalette(VisualPalette.violet);
    final player = visual.state[VisualSurface.player];
    visual.update(
        VisualSurface.player,
        player.copyWith(
            style: VisualStyle.blackHole, playerMode: PlayerVisualMode.both));
    await visual.close();
    expect(visual.state.saveFailed, isFalse);
    await db.close();
    db = await open();
    final restored = create();
    addTearDown(restored.close);
    final settings =
        await restored.stream.first.timeout(const Duration(seconds: 3));
    expect(settings, visual.state);
    expect(settings.intensity, 145);
    expect(settings[VisualSurface.player].playerMode, PlayerVisualMode.both);
    expect(settings.forDisplay(VisualSurface.player).params.palette,
        VisualPalette.violet);
    for (final page in VisualSurface.values) {
      expect(
          settings[page].style,
          page == VisualSurface.player
              ? VisualStyle.blackHole
              : VisualStyle.halo);
      final saved = settings[page].copyWith(style: VisualStyle.retro).params;
      expect(saved.bands, 16 + page.index);
      expect(saved.palette, VisualPalette.amber);
    }
    expect(settings[VisualSurface.lyrics].enabled, isFalse);
    expect(settings[VisualSurface.stage].showLyrics, isTrue);
  });
}
