import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/player_views/playback_audio_view.dart';
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxdart/rxdart.dart';

class _Engine implements PlayerEngine {
  final settings = BehaviorSubject.seeded(PlaybackAudioSettings.defaults);
  final availability = BehaviorSubject.seeded(true);

  @override
  PlaybackAudioSettings get playbackAudioSettings => settings.value;
  @override
  Stream<PlaybackAudioSettings> get playbackAudioSettingsStream =>
      settings.stream;
  @override
  bool get audioEffectsAvailable => availability.value;
  @override
  Stream<bool> get audioEffectsAvailableStream => availability.stream;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Player implements BloomeeMusicPlayer {
  final audioEngine = _Engine();

  @override
  PlayerEngine get engine => audioEngine;

  @override
  Future<void> setPlaybackAudioSettings(PlaybackAudioSettings settings) async =>
      audioEngine.settings.add(settings);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final size in [const Size(375, 667), const Size(667, 375)]) {
    testWidgets('audio sheet works at $size with large Chinese text',
        (tester) async {
      final player = _Player();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(player.audioEngine.settings.close);
      addTearDown(player.audioEngine.availability.close);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme().defaultThemeData,
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.6),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: Scaffold(body: Builder(builder: (context) {
          return TextButton(
            onPressed: () => showPlaybackAudioControls(context, player),
            child: const Text('Open'),
          );
        })),
      ));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      Future<void> tapChoice(String label) async {
        final choice = find.widgetWithText(ChoiceChip, label);
        await tester.scrollUntilVisible(choice, 80);
        await tester.ensureVisible(choice);
        await tester.pumpAndSettle();
        await tester.tap(choice);
        await tester.pumpAndSettle();
      }

      Future<void> chooseRoom(String label) async {
        final picker = find.byKey(const Key('audio-reverb-preset'));
        await tester.scrollUntilVisible(picker, 80);
        await tester.ensureVisible(picker);
        await tester.pumpAndSettle();
        await tester.tap(picker);
        await tester.pumpAndSettle();
        final menu = find.byType(Scrollable).last;
        final option =
            find.descendant(of: menu, matching: find.text(label)).hitTestable();
        await tester.scrollUntilVisible(option, 65, scrollable: menu);
        await tester.pumpAndSettle();
        await tester.tap(option);
        await tester.pumpAndSettle();
      }

      await tapChoice('1.5\u00d7');
      expect(player.engine.playbackAudioSettings.speed, 1.5);
      await chooseRoom('音乐厅');
      expect(player.engine.playbackAudioSettings.reverb, ReverbPreset.hall);
      await chooseRoom('自定义');
      await tester.scrollUntilVisible(find.text('混响比例'), 70);
      expect(find.text('混响比例'), findsOneWidget);
      for (final label in ['动态低音增强', '动态范围压缩']) {
        final toggle = find.widgetWithText(SwitchListTile, label);
        await tester.scrollUntilVisible(toggle, 80);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
      }
      expect(player.engine.playbackAudioSettings.dynamicBass, isTrue);
      expect(player.engine.playbackAudioSettings.compressor, isTrue);
      await tapChoice('耳机空间');
      expect(player.engine.playbackAudioSettings.surround,
          SurroundMode.headphones);

      player.audioEngine.availability.add(false);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('当前播放路径不支持 DSP 音效。'), 60);
      expect(find.text('当前播放路径不支持 DSP 音效。'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '耳机空间'), findsNothing);
      await tester.tap(find.byTooltip('恢复默认音效'));
      await tester.pumpAndSettle();
      expect(player.engine.playbackAudioSettings.speed, 1);
      expect(player.engine.playbackAudioSettings.surround,
          SurroundMode.headphones);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
