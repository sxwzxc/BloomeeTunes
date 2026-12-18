import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/player_views/stem_playback_control.dart';
import 'package:Bloomee/services/stems/stem_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icons_plus/icons_plus.dart';

import 'support/player_test_fixture.dart';

void main() {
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
