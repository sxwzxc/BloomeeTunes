import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/player_views/stem_playback_control.dart';
import 'package:Bloomee/services/stems/stem_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icons_plus/icons_plus.dart';

import 'support/player_test_fixture.dart';
import 'support/stem_cache_fixture.dart';

void main() {
  testWidgets(
      'microphone sheet stays usable in short landscape with large text',
      (tester) async {
    final cache = (await tester.runAsync(TestStemCache.create))!;
    addTearDown(cache.close);
    final player = TestMusicPlayer(stemService: cache.service)
      ..setCurrentTrack(testStemSong);
    addTearDown(player.closeStreams);
    await tester.binding.setSurfaceSize(const Size(650, 310));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme().defaultThemeData,
      locale: const Locale('de'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: const TextScaler.linear(2),
          disableAnimations: true,
        ),
        child: child!,
      ),
      home: Scaffold(body: StemPlaybackButton(player: player)),
    ));
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(StemPlaybackButton));
    final l10n = AppLocalizations.of(context)!;
    final close = MaterialLocalizations.of(context).closeButtonTooltip;
    await tester.tap(find.byTooltip(l10n.stemSeparate));
    await tester.pump();

    final picker = find.byType(SegmentedButton<StemMode>);
    for (var i = 0; i < 100 && picker.evaluate().isEmpty; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text(testStemSong.title), findsOneWidget);
    expect(picker, findsOneWidget);
    expect(tester.widget<SegmentedButton<StemMode>>(picker).direction,
        Axis.vertical);
    expect(find.text(l10n.stemClearTrack), findsOneWidget);
    final vocals = find.text(l10n.stemModeVocals);
    await tester.ensureVisible(vocals);
    await tester.pumpAndSettle();
    await tester.tap(vocals);
    await tester.pumpAndSettle();
    expect(player.stemMode, StemMode.vocals);

    await tester.tap(find.byTooltip(close));
    await tester.pumpAndSettle();
    expect(picker, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final config in [
    (375.0, 640.0, Brightness.dark),
    (650.0, 310.0, Brightness.light)
  ]) {
    testWidgets(
        'mode controls fit ${config.$1} by ${config.$2} with scaled text',
        (tester) async {
      await tester.binding.setSurfaceSize(Size(config.$1, config.$2));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final player = TestMusicPlayer();
      addTearDown(player.closeStreams);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(brightness: config.$3, useMaterial3: true),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
            body: Builder(
                builder: (context) => MediaQuery(
                      data: MediaQuery.of(context).copyWith(
                          textScaler: const TextScaler.linear(2.2),
                          disableAnimations: true),
                      child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: SingleChildScrollView(
                            child: Column(
                              children: [
                                StemPlaybackButton(player: player),
                                StemModeSelector(
                                    player: player, announceReady: true),
                              ],
                            ),
                          )),
                    ))),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Original'), findsOneWidget);
      expect(find.text('Vocals'), findsOneWidget);
      expect(find.text('Instrumental'), findsOneWidget);
      expect(find.byIcon(MingCute.mic_line), findsOneWidget);
      expect(tester.takeException(), isNull);
      final picker = find.byType(SegmentedButton<StemMode>);
      await tester.ensureVisible(find.text('Vocals'));
      await tester.tap(find.text('Vocals'));
      await tester.pumpAndSettle();
      expect(tester.widget<SegmentedButton<StemMode>>(picker).selected,
          {StemMode.vocals});
      expect(find.byIcon(MingCute.mic_fill), findsOneWidget);
      await tester.ensureVisible(find.text('Instrumental'));
      await tester.tap(find.text('Instrumental'));
      await tester.pumpAndSettle();
      expect(player.stemMode, StemMode.instrumental);
      expect(find.byIcon(MingCute.mic_fill), findsOneWidget);
      await tester.ensureVisible(find.text('Original'));
      await tester.tap(find.text('Original'));
      await tester.pumpAndSettle();
      expect(player.stemMode, StemMode.original);
      expect(find.byIcon(MingCute.mic_line), findsOneWidget);
      expect(player.currentTrackInfo.id, 'current');
    });
  }
}
