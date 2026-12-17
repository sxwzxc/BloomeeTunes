import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/player_setting.dart';
import 'package:Bloomee/screens/screen/player_views/playback_audio_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxdart/rxdart.dart';

import 'support/player_test_fixture.dart';

class _Engine extends TestPlayerEngine {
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
  Future<void> closeStreams() async {
    await Future.wait(
        [super.closeStreams(), settings.close(), availability.close()]);
  }
}

class _Player extends TestMusicPlayer {
  final audioEngine = _Engine();

  _Player() {
    engine = audioEngine;
  }

  @override
  Future<void> setPlaybackAudioSettings(PlaybackAudioSettings settings) async =>
      audioEngine.settings.add(settings);
}

class _Settings extends Cubit<SettingsState> implements SettingsCubit {
  _Settings() : super(SettingsInitial());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final size in [const Size(375, 667), const Size(667, 375)]) {
    testWidgets('audio settings work at $size with large Chinese text',
        (tester) async {
      final player = _Player();
      final playerCubit = BloomeePlayerCubit(player);
      final settingsCubit = _Settings();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(() async {
        await settingsCubit.close();
        await playerCubit.close();
        await player.closeStreams();
      });
      await tester.pumpWidget(MultiBlocProvider(
        providers: [
          BlocProvider.value(value: playerCubit),
          BlocProvider<SettingsCubit>.value(value: settingsCubit),
        ],
        child: MaterialApp(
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
          home: const PlayerSettings(),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byType(PlayerSettings), findsOneWidget);
      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
          find.byType(PlaybackAudioSettingsSection), 80,
          scrollable: scrollable);
      expect(find.byType(BottomSheet), findsNothing);

      Future<void> tapChoice(String label) async {
        final choice = find.widgetWithText(ChoiceChip, label);
        await tester.scrollUntilVisible(choice, 80);
        await tester.ensureVisible(choice);
        await tester.pumpAndSettle();
        await tester.tap(choice);
        await tester.pumpAndSettle();
      }

      Future<void> choosePreset(String key, String label) async {
        final picker = find.byKey(Key(key));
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
      await choosePreset('audio-reverb-preset', '音乐厅');
      expect(player.engine.playbackAudioSettings.reverb, ReverbPreset.hall);
      await choosePreset('audio-reverb-preset', '自定义');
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
      final width = find.descendant(
        of: find.byKey(const Key('audio-stereo-width')),
        matching: find.byType(Slider),
      );
      await tester.scrollUntilVisible(width, 80, scrollable: scrollable);
      await tester.ensureVisible(width);
      await tester.pumpAndSettle();
      final track = tester.getRect(width);
      await tester
          .tapAt(Offset(track.left + track.width * 0.75, track.center.dy));
      await tester.pumpAndSettle();
      final newWidth = player.engine.playbackAudioSettings.stereoWidth;
      expect(newWidth, greaterThan(PlaybackAudioSettings.neutralWidth));
      await choosePreset('audio-crossfeed-preset', 'BS2B 强');
      expect(player.engine.playbackAudioSettings.crossfeed,
          CrossfeedPreset.bs2bStrong);
      final differential = find.widgetWithText(SwitchListTile, '差分环绕');
      await tester.scrollUntilVisible(differential, 80, scrollable: scrollable);
      await tester.ensureVisible(differential);
      await tester.pumpAndSettle();
      await tester.tap(differential);
      await tester.pumpAndSettle();
      expect(find.text('环绕强度'), findsOneWidget);
      expect(player.engine.playbackAudioSettings.differentialSurround, isTrue);

      player.audioEngine.availability.add(false);
      await tester.pumpAndSettle();
      expect(find.text('当前播放路径不支持 DSP 音效。'), findsOneWidget);
      expect(find.byKey(const Key('audio-crossfeed-preset')), findsNothing);
      expect(differential, findsNothing);
      final reset = find.byTooltip('恢复默认音效').hitTestable();
      await tester.scrollUntilVisible(reset, -80, scrollable: scrollable);
      await tester.pumpAndSettle();
      await tester.tap(reset);
      await tester.pumpAndSettle();
      expect(player.engine.playbackAudioSettings.speed, 1);
      expect(player.engine.playbackAudioSettings.stereoWidth, newWidth);
      expect(player.engine.playbackAudioSettings.crossfeed,
          CrossfeedPreset.bs2bStrong);
      expect(player.engine.playbackAudioSettings.differentialSurround, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
