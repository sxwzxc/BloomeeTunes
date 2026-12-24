import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_view.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/about.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/audio_effects_scaffold.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/country_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/screen/home_views/windows_settings_view.dart';
import 'package:Bloomee/screens/screen/player_views/visualizer_settings_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'support/player_test_fixture.dart';

class _Settings extends TestSettingsCubit {
  @override
  void setLanguageCode(String value) =>
      emit(state.copyWith(languageCode: value));
}

class _EffectsEngine extends TestPlayerEngine {
  @override
  bool get audioEffectsAvailable => false;
  @override
  Stream<bool> get audioEffectsAvailableStream => Stream.value(false);
  @override
  bool get preGainAvailable => false;
  @override
  bool get floatProcessingAvailable => false;
  @override
  bool get oversamplingAvailable => false;
}

void main() {
  const windows = TargetPlatformVariant({TargetPlatform.windows});

  testWidgets('Windows settings edit in place and keep nested routes on resize',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1344, 820);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final settings = _Settings();
    final player = TestMusicPlayer()..engine = _EffectsEngine();
    final playback = BloomeePlayerCubit(player);
    final visualizer = VisualizerCubit(null);
    addTearDown(() async {
      await visualizer.close();
      await playback.close();
      await player.closeStreams();
      await settings.close();
    });

    final theme = AppTheme();
    await tester.pumpWidget(MultiBlocProvider(
      providers: [
        BlocProvider<SettingsCubit>.value(value: settings),
        BlocProvider.value(value: playback),
        BlocProvider.value(value: visualizer),
      ],
      child: BlocBuilder<SettingsCubit, SettingsState>(
        builder: (context, state) => MaterialApp(
          theme: theme.lightThemeData,
          darkTheme: theme.defaultThemeData,
          themeMode: state.themeMode,
          themeAnimationDuration: Duration.zero,
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: const SettingsView(),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final shell = find.byType(WindowsSettingsView);
    final labels = AppLocalizations.of(tester.element(shell))!;
    Finder entry(String name) => find.byKey(ValueKey(name));
    final appearance = entry('appearance');
    final dark =
        find.widgetWithText(RadioListTile<ThemeMode>, labels.playerThemeDark);
    expect(
        tester.getRect(appearance).right, lessThan(tester.getRect(dark).left));
    expect(Theme.of(tester.element(dark)).brightness, Brightness.light);
    await tester.tap(dark);
    await tester.pumpAndSettle();
    expect(settings.state.themeMode, ThemeMode.dark);
    expect(Theme.of(tester.element(dark)).brightness, Brightness.dark);
    expect(find.byType(Dialog), findsNothing);

    Future<void> select(String name) async {
      await tester.tap(entry(name));
      await tester.pumpAndSettle();
    }

    await select('language');
    final language = find.byType(CountrySettings);
    expect(language, findsOneWidget);
    expect(entry('language').hitTestable(), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);
    await tester.tap(find.byType(SettingDropdownTile<String>));
    await tester.pumpAndSettle();
    expect(find.byType(SimpleDialog), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    await tester.tap(find.text('English').last);
    await tester.pumpAndSettle();
    expect(settings.state.languageCode, 'en');

    await select('effects');
    await tester
        .tap(find.widgetWithText(SettingNavTile, labels.audioGeneralSettings));
    await tester.pumpAndSettle();
    final audioPanel = find.byType(AudioEffectsScaffold);
    final subpage = tester.element(audioPanel);
    expect(find.byType(BackButton), findsOneWidget);
    expect(entry('effects').hitTestable(), findsOneWidget);
    expect(tester.getRect(entry('effects')).right,
        lessThan(tester.getRect(audioPanel).left + 1));

    tester.view.physicalSize = const Size(520, 680);
    await tester.pumpAndSettle();
    expect(entry('effects'), findsNothing);
    expect(tester.element(audioPanel), same(subpage));
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SettingNavTile, labels.audioGeneralSettings),
        findsOneWidget);
    expect(entry('effects'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(entry('effects').hitTestable(), findsOneWidget);
    expect(audioPanel, findsNothing);

    tester.view.physicalSize = const Size(1100, 720);
    await tester.pumpAndSettle();
    await select('visualizer');
    expect(find.byType(VisualizerSettingsPane), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, labels.visualizerCover));
    await tester.pumpAndSettle();
    expect(visualizer.state[VisualSurface.player].playerMode,
        PlayerVisualMode.cover);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: windows);

  testWidgets(
      'compact Windows category list scrolls at 2x and returns with focus',
      (tester) async {
    PackageInfo.setMockInitialValues(
      appName: 'AsterTune',
      packageName: 'astertune',
      version: '1.2.3',
      buildNumber: '4',
      buildSignature: '',
      installerStore: null,
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(380, 560);
    addTearDown(tester.view.reset);
    final settings = _Settings();
    addTearDown(settings.close);
    await tester.pumpWidget(BlocProvider<SettingsCubit>.value(
      value: settings,
      child: MaterialApp(
        theme: AppTheme().defaultThemeData,
        locale: const Locale('de'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(2),
            highContrast: true,
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: const SettingsView(),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(RadioListTile<ThemeMode>), findsNothing);
    final about = find.byKey(const ValueKey('about'));
    await tester.scrollUntilVisible(about, 180);
    await tester.pumpAndSettle();
    await tester.tap(about);
    await tester.pumpAndSettle();
    expect(find.byType(About), findsOneWidget);
    expect(find.byType(ParticleBackground), findsNothing);
    expect(find.byType(AnimatedWaveform), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(about.hitTestable(), findsOneWidget);
    final button = tester.widget<InkWell>(
        find.descendant(of: about, matching: find.byType(InkWell)));
    expect(button.focusNode!.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
  }, variant: windows);
}
