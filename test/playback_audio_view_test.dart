import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/models/catalog_effect_settings.dart';
import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/core/models/effect_catalog.dart';
import 'package:Bloomee/core/models/steam_audio_settings.dart';
import 'package:Bloomee/core/models/viper_audio_settings.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/desktop_labels.dart';
import 'package:Bloomee/screens/screen/home_views/setting_view.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/audio_effects_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/custom_switch.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/player_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_slider_tile.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/steam_audio_view.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/viper_audio_view.dart';
import 'package:Bloomee/screens/screen/player_views/equalizer_view.dart';
import 'package:Bloomee/screens/screen/player_views/playback_audio_view.dart';
import 'package:Bloomee/screens/screen/player_views/steam_audio_editor.dart';
import 'package:Bloomee/screens/widgets/bloomee_ui_kit/bloomee_dialog.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/services/player/steam_audio_hrtf_library.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxdart/rxdart.dart';

import 'support/player_test_fixture.dart';

class _Engine extends TestPlayerEngine {
  final settings = BehaviorSubject.seeded(PlaybackAudioSettings.defaults);
  final availability = BehaviorSubject.seeded(true);
  final steamAvailability =
      BehaviorSubject.seeded(SteamAudioAvailability.unsupportedRuntime);
  SteamAudioPoint? previewPoint;
  @override
  Future<void> setSteamAudioPreviewPoint(SteamAudioPoint? point) async =>
      previewPoint = point;
  @override
  bool preGainAvailable = true;
  @override
  bool floatProcessingAvailable = true;
  @override
  bool oversamplingAvailable = true;
  @override
  bool catalogEffectsAvailable = true;
  bool hasAdvancedSteam = true;
  bool hasSteamSourceControls = false;
  @override
  bool get steamAudioSourceControlsAvailable =>
      steamAudioAvailable && hasSteamSourceControls;
  late SteamAudioHrtfLibrary localHrtfLibrary;
  @override
  SteamAudioHrtfLibrary get steamAudioHrtfLibrary => localHrtfLibrary;
  @override
  bool get steamAudioAdvancedAvailable =>
      steamAudioAvailable && hasAdvancedSteam;
  @override
  SteamAudioAvailability get steamAudioAvailability => steamAvailability.value;
  @override
  Stream<SteamAudioAvailability> get steamAudioAvailabilityStream =>
      steamAvailability.stream;
  @override
  bool get expandedViperAvailable => true;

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
    await Future.wait([
      super.closeStreams(),
      settings.close(),
      availability.close(),
      steamAvailability.close(),
    ]);
  }
}

class _Player extends TestMusicPlayer {
  final audioEngine = _Engine();
  Duration? crossfade;

  _Player() {
    engine = audioEngine;
  }

  @override
  Future<void> setPlaybackAudioSettings(PlaybackAudioSettings settings) async =>
      audioEngine.settings.add(settings);

  @override
  void setCrossfadeDuration(Duration duration) => crossfade = duration;
}

class _Picker extends FilePicker {
  PlatformFile? next;
  int calls = 0;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    calls++;
    expect(withReadStream, isTrue);
    if (next case final selected?) return FilePickerResult([selected]);
    return null;
  }
}

class _HrtfLibrary extends SteamAudioHrtfLibrary {
  final _profiles = <SteamAudioHrtfProfile>[];

  @override
  Future<List<SteamAudioHrtfProfile>> list() async => List.of(_profiles);

  @override
  Future<SteamAudioHrtfProfile> importSofa(
      String filename, Stream<List<int>> input) async {
    final bytes = await input.expand((chunk) => chunk).toList();
    if (bytes.length < 8) {
      throw const SteamAudioHrtfImportException(
          SteamAudioHrtfImportIssue.invalid);
    }
    final profile = (id: 'a' * 64, name: filename.replaceFirst('.sofa', ''));
    _profiles.add(profile);
    return profile;
  }

  @override
  Future<void> remove(String id) async =>
      _profiles.removeWhere((profile) => profile.id == id);
}

Future<void> _centerControl(WidgetTester tester, Finder control) async {
  await Scrollable.ensureVisible(tester.element(control), alignment: .5);
  await tester.pumpAndSettle();
}

void main() {
  for (final size in [
    const Size(375, 667),
    const Size(740, 400),
    const Size(1280, 800)
  ]) {
    testWidgets('library effects can be searched, enabled, and edited at $size',
        (tester) async {
      final player = _Player();
      final settings = TestSettingsCubit();
      addTearDown(player.closeStreams);
      addTearDown(settings.close);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await tester.runAsync(CatalogEffect.load);
      await tester.pumpWidget(BlocProvider<SettingsCubit>.value(
        value: settings,
        child: MaterialApp(
          theme: AppTheme().defaultThemeData,
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.8),
                disableAnimations: true),
            child: child!,
          ),
          home: AudioEffectsSettings(player: player),
        ),
      ));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      final l10n = await AppLocalizations.delegate.load(const Locale('zh'));
      expect(find.text(l10n.audioDaisyEffects), findsOneWidget);
      expect(find.text(l10n.audioAirwindowsEffects), findsOneWidget);
      final search = find.byKey(const ValueKey('audio-effect-search'));
      final presets =
          find.widgetWithText(SettingNavTile, l10n.desktopAudioPresets);
      final export = find.byKey(const ValueKey('audio-effects-export'));
      void expectEntryOrder() {
        expect(tester.getBottomLeft(search).dy,
            lessThan(tester.getTopLeft(presets).dy));
        expect(tester.getBottomLeft(presets).dy,
            lessThan(tester.getTopLeft(export).dy));
      }

      expectEntryOrder();
      final general =
          find.widgetWithText(SettingNavTile, l10n.audioGeneralSettings);
      final equalizer =
          find.widgetWithText(SettingNavTile, l10n.playerSettingEqualizer);
      expect(equalizer, findsNothing);
      for (final query in [l10n.playerSettingEqualizer, 'EQ']) {
        await tester.enterText(search, query);
        await tester.pumpAndSettle();
        expect(general, findsOneWidget);
        expect(equalizer, findsNothing);
      }
      await tester.enterText(search, l10n.playerSettingCrossfade);
      await tester.pumpAndSettle();
      expectEntryOrder();
      expect(find.widgetWithText(SettingNavTile, l10n.audioGeneralSettings),
          findsOneWidget);
      expect(
          find.widgetWithText(SettingSliderTile, l10n.playerSettingCrossfade),
          findsNothing);
      expect(find.text(l10n.audioEffectNoResults), findsNothing);
      await tester.enterText(search, l10n.audioSteamAirAbsorption);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(SettingNavTile, l10n.audioSteamAudio),
          findsOneWidget);
      expect(find.widgetWithText(SettingNavTile, l10n.audioGeneralSettings),
          findsNothing);
      expect(find.text(l10n.audioEffectNoResults), findsNothing);
      await tester.enterText(search, 'DaisySP 自动哇音');
      await tester.pumpAndSettle();
      expect(find.text(l10n.playerSettingCrossfade), findsNothing);
      final result = find.byKey(const ValueKey('daisysp.autowah'));
      expect(result, findsOneWidget);
      await tester.ensureVisible(result);
      await tester.tap(result);
      await tester.pumpAndSettle();
      final toggle = find.descendant(
        of: find.byKey(const ValueKey('audio-effect-enable')),
        matching: find.byType(BloomeeSwitch),
      );
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(
          player
              .engine.playbackAudioSettings.catalog['daisysp.autowah'].enabled,
          isTrue);

      final slider = find.descendant(
          of: find.byKey(const ValueKey('effect-parameter-0')),
          matching: find.byType(Slider));
      await tester.ensureVisible(slider);
      await tester.pumpAndSettle();
      final track = tester.getRect(slider);
      await tester
          .tapAt(Offset(track.left + track.width * .8, track.center.dy));
      await tester.pumpAndSettle();
      expect(
          player.engine.playbackAudioSettings.catalog['daisysp.autowah'].values
              .first,
          greaterThan(.65));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final (library, size, locale) in [
    (EffectLibrary.daisysp, const Size(375, 667), const Locale('zh')),
    (EffectLibrary.airwindows, const Size(375, 667), const Locale('de')),
    (EffectLibrary.airwindows, const Size(740, 400), const Locale('en')),
    (EffectLibrary.daisysp, const Size(1280, 800), const Locale('zh')),
  ]) {
    testWidgets('reset affects all ${library.name} effects at $size ($locale)',
        (tester) async {
      final player = _Player();
      addTearDown(player.closeStreams);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final effects = (await tester.runAsync(CatalogEffect.load))!;
      final daisy = library == EffectLibrary.daisysp;
      final active = daisy ? 'daisysp.overdrive' : 'airwindows.mojo';
      final disabled = daisy ? 'daisysp.wavefolder' : 'airwindows.dyno';
      final other = daisy ? 'airwindows.mojo' : 'daisysp.overdrive';
      List<double> changedValues(String id) => List.filled(
          effects.firstWhere((effect) => effect.id == id).parameters.length,
          .9);
      final unchanged = CatalogEffectRack.empty
          .update(other, enabled: true, values: changedValues(other));
      final initial = PlaybackAudioSettings.defaults.copyWith(
        preGainDb: -6,
        catalog: unchanged
            .update(active, enabled: true, values: changedValues(active))
            .update(disabled, values: changedValues(disabled)),
      );
      player.audioEngine.settings.add(initial);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme().defaultThemeData,
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.8),
              disableAnimations: true),
          child: child!,
        ),
        home: AudioEffectsSettings(player: player, library: library),
      ));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const ValueKey('audio-effect-search')), active);
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey(disabled)), findsNothing);

      final l10n = await AppLocalizations.delegate.load(locale);
      final reset = find.byKey(const ValueKey('audio-effect-reset-library'));
      final dialog = find.byType(BloomeeDialogSurface);
      Finder dialogLabel(String text) =>
          find.descendant(of: dialog, matching: find.text(text));
      Future<void> openReset() async {
        await tester.ensureVisible(reset);
        await tester.tap(reset);
        await tester.pumpAndSettle();
        expect(dialogLabel(l10n.audioEffectResetLibraryConfirm(library.label)),
            findsOneWidget);
      }

      expect(tester.getSize(reset).height, greaterThanOrEqualTo(48));
      await openReset();
      await tester.tap(dialogLabel(l10n.buttonCancel));
      await tester.pumpAndSettle();
      expect(player.engine.playbackAudioSettings, initial);

      await openReset();
      await tester.tap(dialogLabel(l10n.storageResetButton));
      await tester.pumpAndSettle();
      expect(player.engine.playbackAudioSettings,
          initial.copyWith(catalog: unchanged));
      expect(tester.widget<ListTile>(reset).enabled, isFalse);

      final row = find.byKey(ValueKey(active));
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      final toggle = find.byKey(const ValueKey('audio-effect-enable'));
      expect(tester.widget<SettingToggleTile>(toggle).value, isFalse);
      final slider = find.descendant(
        of: find.byKey(const ValueKey('effect-parameter-0')),
        matching: find.byType(Slider),
      );
      final expected = effects.firstWhere((effect) => effect.id == active);
      await tester.scrollUntilVisible(slider, 80,
          scrollable: find.byType(Scrollable).first);
      expect(tester.widget<Slider>(slider).value,
          expected.parameters.first.initial);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('Steam Audio controls stay visible without native support',
      (tester) async {
    final player = _Player();
    final engine = player.audioEngine;
    final selected = SteamAudioSettings.defaults.copyWith(
      enabled: true,
      mode: SteamAudioMode.fixed,
      fixedPoint: SteamAudioPoint.left,
    );
    engine.settings
        .add(PlaybackAudioSettings.defaults.copyWith(steamAudio: selected));
    engine.steamAvailability.add(SteamAudioAvailability.checking);
    addTearDown(player.closeStreams);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 667);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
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
      home: SteamAudioView(player: player),
    ));
    await tester.pumpAndSettle();

    final toggle = find.byKey(const Key('steam-audio-toggle'));
    final editor = find.byKey(const Key('steam-audio-editor'));
    final importer = find.byKey(const Key('steam-audio-hrtf-import'));
    final l10n = await AppLocalizations.delegate.load(const Locale('zh'));
    void expectDisabled(String reason) {
      expect(find.text(l10n.audioSteamHrtfGroup), findsOneWidget);
      expect(tester.widget<SettingToggleTile>(toggle).onChanged, isNull);
      expect(tester.widget<SettingToggleTile>(toggle).value, isFalse);
      expect(tester.widget<ListTile>(editor).enabled, isFalse);
      expect(tester.widget<ListTile>(editor).onTap, isNull);
      expect(tester.widget<ListTile>(importer).onTap, isNull);
      expect(find.text(reason), findsOneWidget);
      expect(engine.playbackAudioSettings.steamAudio, selected);
    }

    expectDisabled(l10n.audioSteamChecking);
    engine.steamAvailability.add(SteamAudioAvailability.unsupportedRuntime);
    await tester.pumpAndSettle();
    expectDisabled(l10n.audioSteamUnavailable);

    engine.availability.add(false);
    engine.steamAvailability.add(SteamAudioAvailability.systemMusic);
    await tester.pumpAndSettle();
    expectDisabled(l10n.audioSteamSystemMusic);

    engine.steamAvailability.add(SteamAudioAvailability.bypassedOutput);
    await tester.pumpAndSettle();
    expectDisabled(l10n.audioSteamOutputBypass);

    engine.hasAdvancedSteam = false;
    engine.steamAvailability.add(SteamAudioAvailability.available);
    await tester.pumpAndSettle();
    expect(find.text(l10n.audioSteamSystemMusic), findsNothing);
    expect(find.text(l10n.audioEffectsUnavailable), findsNothing);
    expect(tester.widget<ListTile>(editor).onTap, isNotNull);
    expect(tester.widget<SettingToggleTile>(toggle).value, isTrue);
    expect(find.text(l10n.audioSteamAdvancedUnavailable), findsOneWidget);
    final attenuation = find.byKey(const Key('steam-audio-attenuation'));
    await tester.scrollUntilVisible(attenuation, 80,
        scrollable: find.byType(Scrollable).first);
    expect(tester.widget<SettingToggleTile>(attenuation).onChanged, isNull);
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(375, 667), const Size(667, 375)]) {
    testWidgets('previews a Steam Audio point before saving the path at $size',
        (tester) async {
      final player = _Player();
      player.audioEngine.steamAvailability
          .add(SteamAudioAvailability.available);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(player.closeStreams);
      await tester.pumpWidget(MaterialApp(
        theme: size.width < size.height ? ThemeData.dark() : ThemeData.light(),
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
        home: SteamAudioView(player: player),
      ));
      await tester.pumpAndSettle();

      Future<void> tap(Finder control) async {
        await _centerControl(tester, control);
        await tester.tap(control);
        await tester.pumpAndSettle();
      }

      final toggle = find.descendant(
        of: find.byKey(const Key('steam-audio-toggle')),
        matching: find.byType(BloomeeSwitch),
      );
      final route = find.byKey(const Key('steam-audio-editor'));
      await tap(toggle);
      expect(player.engine.playbackAudioSettings.steamAudio.enabled, isTrue);
      await tap(route);
      final editor = find.byType(SteamAudioEditor);
      expect(editor, findsOneWidget);
      final engine = player.audioEngine;
      final l10n = await AppLocalizations.delegate.load(const Locale('zh'));
      expect(engine.previewPoint, isNull);
      await tap(find.byKey(const Key('steam-mode-fixed')));
      expect(engine.previewPoint, SteamAudioPoint.front);
      final azimuth =
          find.descendant(of: editor, matching: find.byType(Slider)).first;
      await tester.ensureVisible(azimuth);
      await tester.pumpAndSettle();
      final drag = await tester.startGesture(tester.getCenter(azimuth));
      await drag.moveBy(const Offset(50, 0));
      await tester.pump();
      final degrees = tester.widget<Slider>(azimuth).value.round();
      expect(degrees, greaterThan(0));
      expect(engine.previewPoint, SteamAudioPoint(degrees, 0));
      await drag.up();
      await tap(find.widgetWithText(ChoiceChip, l10n.audioSteamAbove));
      expect(engine.previewPoint, SteamAudioPoint.above);
      expect(player.engine.playbackAudioSettings.steamAudio.mode,
          SteamAudioMode.clockwise);
      await tap(find.byKey(const Key('steam-audio-apply')));
      expect(engine.previewPoint, isNull);
      expect(player.engine.playbackAudioSettings.steamAudio.fixedPoint,
          SteamAudioPoint.above);

      await tap(route);
      expect(engine.previewPoint, SteamAudioPoint.above);
      await tap(find.byKey(const Key('steam-mode-sweep')));
      expect(engine.previewPoint, isNull);
      await tap(find.byKey(const Key('steam-mode-custom')));
      await tap(find.byKey(const Key('steam-point-2')));
      expect(engine.previewPoint, SteamAudioPoint.back);
      await tap(find.byKey(const Key('steam-point-0')));
      await tap(find.byTooltip(l10n.audioSteamAddPoint));
      expect(engine.previewPoint, SteamAudioPoint(45, 0));
      await tap(find.byTooltip(l10n.audioSteamMoveEarlier));
      expect(engine.previewPoint, SteamAudioPoint(45, 0));
      expect(
          engine.playbackAudioSettings.steamAudio.mode, SteamAudioMode.fixed);
      await tap(find.byKey(const Key('steam-audio-apply')));
      expect(engine.previewPoint, isNull);
      final saved = player.engine.playbackAudioSettings.steamAudio;
      expect(saved.mode, SteamAudioMode.custom);
      expect(saved.customPoints, hasLength(5));
      expect(saved.customPoints.first, SteamAudioPoint(45, 0));

      await tap(route);
      expect(engine.previewPoint, saved.customPoints.first);
      await tap(find.byTooltip(l10n.audioSteamRemovePoint));
      expect(engine.previewPoint, SteamAudioPoint.front);
      await tap(find.byTooltip(l10n.buttonCancel));
      expect(engine.previewPoint, isNull);
      expect(player.engine.playbackAudioSettings.steamAudio, saved);
      await tap(toggle);
      expect(player.engine.playbackAudioSettings.steamAudio,
          saved.copyWith(enabled: false));
      await tap(route);
      expect(engine.previewPoint, saved.customPoints.first);
      expect(engine.playbackAudioSettings.steamAudio.enabled, isFalse);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(editor, findsNothing);
      expect(engine.previewPoint, isNull);
      expect(engine.playbackAudioSettings.steamAudio,
          saved.copyWith(enabled: false));
      expect(tester.takeException(), isNull);
    });
  }

  for (final (size, locale, brightness) in [
    (const Size(375, 667), const Locale('zh'), Brightness.dark),
    (const Size(740, 400), const Locale('de'), Brightness.light),
  ]) {
    testWidgets('dual source angle and SOFA selection at $size',
        (tester) async {
      final player = _Player();
      final engine = player.audioEngine;
      addTearDown(player.closeStreams);
      engine.localHrtfLibrary = _HrtfLibrary();
      engine.steamAvailability.add(SteamAudioAvailability.available);
      final picker = _Picker();
      FilePicker.platform = picker;
      addTearDown(() => FilePicker.platform = _Picker());
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme().lightThemeData,
        darkTheme: AppTheme().defaultThemeData,
        themeMode:
            brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.8),
              disableAnimations: true,
              platformBrightness: brightness == Brightness.dark
                  ? Brightness.light
                  : Brightness.dark),
          child: child!,
        ),
        home: SteamAudioView(player: player),
      ));
      await tester.pumpAndSettle();
      final l10n = await AppLocalizations.delegate.load(locale);
      final importTile = find.byKey(const Key('steam-audio-hrtf-import'));
      expect(find.text(l10n.audioSteamSourcesUnavailable), findsOneWidget);
      await tester.scrollUntilVisible(importTile, 80,
          scrollable: find.byType(Scrollable).first);
      expect(tester.widget<ListTile>(importTile).onTap, isNull);
      engine.hasSteamSourceControls = true;
      engine.steamAvailability.add(SteamAudioAvailability.available);
      await tester.pumpAndSettle();
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(0);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(importTile, 80,
          scrollable: find.byType(Scrollable).first);

      final selector = find.byKey(const Key('steam-audio-hrtf'));
      Future<void> choose(String label) async {
        await _centerControl(tester, selector);
        await tester.tap(selector);
        await tester.pumpAndSettle();
        final sheet = find.byType(BottomSheet);
        final option = find.descendant(of: sheet, matching: find.text(label));
        if (option.evaluate().isEmpty) {
          await tester.scrollUntilVisible(option, 60,
              scrollable: find.descendant(
                  of: sheet, matching: find.byType(Scrollable)));
        }
        await _centerControl(tester, option);
        await tester.tap(option);
        await tester.pumpAndSettle();
      }

      await choose(l10n.audioSteamHrtfKemarNormal);
      expect(engine.playbackAudioSettings.steamAudio.rendering.hrtfProfileId,
          SteamAudioBundledHrtf.kemarNormal.id);
      expect(find.byTooltip(l10n.audioSteamHrtfRemove), findsNothing);
      expect(picker.calls, 0);
      await choose(l10n.audioSteamHrtfKemarLarge);
      await choose('SADIE II KU100');

      final bytes = [0x89, 0x48, 0x44, 0x46, 0x0d, 0x0a, 0x1a, 0x0a, 7];
      const name = 'KEMAR Personal Reference With A Long Filename';
      picker.next = PlatformFile(
          name: '$name.sofa',
          size: bytes.length,
          readStream: Stream.value(bytes));
      await _centerControl(tester, importTile);
      expect(tester.widget<ListTile>(importTile).onTap, isNotNull);
      await tester.tap(importTile);
      await tester.pumpAndSettle();
      expect(picker.calls, 1);
      expect(find.text(l10n.audioSteamHrtfInvalid), findsNothing);
      expect(find.text(l10n.audioSteamHrtfStorageError), findsNothing);
      final importedId =
          engine.playbackAudioSettings.steamAudio.rendering.hrtfProfileId;
      expect(importedId, isNotEmpty);
      expect(find.text(name), findsOneWidget);

      picker.next = PlatformFile(
          name: 'broken.sofa', size: 1, readStream: Stream.value([1]));
      await _centerControl(tester, importTile);
      await tester.tap(importTile);
      await tester.pumpAndSettle();
      expect(find.text(l10n.audioSteamHrtfInvalid), findsOneWidget);
      expect(engine.playbackAudioSettings.steamAudio.rendering.hrtfProfileId,
          importedId);

      await choose(l10n.audioSteamHrtfDefault);
      expect(engine.playbackAudioSettings.steamAudio.rendering.hrtfProfileId,
          isEmpty);
      await choose(name);
      expect(engine.playbackAudioSettings.steamAudio.rendering.hrtfProfileId,
          importedId);

      final toggle = find.descendant(
          of: find.byKey(const Key('steam-audio-stereo-sources')),
          matching: find.byType(BloomeeSwitch));
      final angle = find.descendant(
          of: find.byKey(const Key('steam-audio-stereo-angle')),
          matching: find.byType(Slider));
      await tester.scrollUntilVisible(toggle, 100,
          scrollable: find.byType(Scrollable).first);
      await _centerControl(tester, toggle);
      expect(tester.widget<Slider>(angle).value, 30);
      expect(engine.playbackAudioSettings.steamAudio.rendering.wetGainDb, 3);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(angle, findsNothing);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await _centerControl(tester, angle);
      final track = tester.getRect(angle);
      expect(track.height, greaterThanOrEqualTo(48));
      await tester
          .tapAt(Offset(track.left + track.width * .7, track.center.dy));
      await tester.pumpAndSettle();
      expect(engine.playbackAudioSettings.steamAudio.rendering.stereoSources,
          isTrue);
      expect(engine.playbackAudioSettings.steamAudio.rendering.stereoAngle,
          greaterThan(100));
      expect(engine.playbackAudioSettings.steamAudio.enabled, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final (size, locale, brightness) in [
    (const Size(375, 667), const Locale('zh'), Brightness.dark),
    (const Size(740, 400), const Locale('de'), Brightness.light),
  ]) {
    testWidgets('advanced Steam Audio settings and a live radius at $size',
        (tester) async {
      final player = _Player();
      final engine = player.audioEngine;
      engine.steamAvailability.add(SteamAudioAvailability.available);
      final initial = PlaybackAudioSettings.defaults.copyWith(preGainDb: -4);
      engine.settings.add(initial);
      addTearDown(player.closeStreams);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData.light(),
        darkTheme: ThemeData.dark(),
        themeMode:
            brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.8),
            disableAnimations: true,
            platformBrightness: brightness == Brightness.dark
                ? Brightness.light
                : Brightness.dark,
          ),
          child: child!,
        ),
        home: SteamAudioView(player: player),
      ));
      await tester.pumpAndSettle();
      final l10n = await AppLocalizations.delegate.load(locale);
      Finder slider(String key) => find.descendant(
          of: find.byKey(Key(key)), matching: find.byType(Slider));
      Finder toggle(String key) => find.descendant(
          of: find.byKey(Key(key)), matching: find.byType(BloomeeSwitch));

      Future<void> reveal(Finder control) async {
        if (control.evaluate().isEmpty) {
          await tester.scrollUntilVisible(control, 80,
              scrollable: find.byType(Scrollable).first);
        }
        await _centerControl(tester, control);
      }

      Future<void> tap(Finder control) async {
        await reveal(control);
        await tester.tap(control);
        await tester.pumpAndSettle();
      }

      Future<void> adjust(String key, double fraction) async {
        final control = slider(key);
        await reveal(control);
        final track = tester.getRect(control);
        expect(track.height, greaterThanOrEqualTo(48));
        await tester.tapAt(
            Offset(track.left + track.width * fraction, track.center.dy));
        await tester.pumpAndSettle();
      }

      await reveal(find.text(l10n.audioSteamDistanceInactive));
      await tap(toggle('steam-audio-attenuation'));
      await adjust('steam-audio-distance', .55);
      await adjust('steam-audio-reference', .36);
      await adjust('steam-audio-air', .4);
      await adjust('steam-audio-spread', .25);
      await tap(find.byKey(const Key('steam-audio-order')));
      final sheet = find.byType(BottomSheet);
      await tap(find.descendant(of: sheet, matching: find.text('2')));
      await adjust('steam-audio-mix', .8);
      await adjust('steam-audio-gain', .85);
      final edited = engine.playbackAudioSettings.steamAudio.rendering;
      expect(edited.distanceAttenuation, isTrue);
      expect(edited.distanceCm, greaterThan(200));
      expect(edited.referenceDistanceCm, greaterThan(100));
      expect(edited.airAbsorption, greaterThan(0));
      expect(edited.spreadDegrees, greaterThan(0));
      expect(edited.ambisonicOrder, 2);
      expect(edited.spatialMix, inExclusiveRange(0, 100));
      expect(edited.wetGainDb, greaterThan(0));

      final route = find.byKey(const Key('steam-audio-editor'));
      final top = find.byKey(const Key('steam-audio-toggle'));
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(0);
      await tester.pumpAndSettle();
      await tap(route);
      await tap(find.byKey(const Key('steam-mode-fixed')));
      await tap(toggle('steam-point-distance-toggle'));
      expect(engine.previewPoint?.distanceCm, edited.distanceCm);
      await adjust('steam-point-distance', .72);
      final radius = engine.previewPoint!.distanceCm!;
      expect(radius, greaterThan(edited.distanceCm));
      await tap(find.widgetWithText(ChoiceChip, l10n.audioSteamAbove));
      expect(engine.previewPoint, SteamAudioPoint(0, 75, distanceCm: radius));
      expect(engine.playbackAudioSettings.steamAudio.fixedPoint,
          SteamAudioPoint.front);
      await tap(find.byKey(const Key('steam-audio-apply')));
      expect(engine.previewPoint, isNull);
      final committed = engine.playbackAudioSettings.steamAudio;
      expect(committed.fixedPoint, SteamAudioPoint(0, 75, distanceCm: radius));
      expect(committed.rendering, edited);
      expect(committed.enabled, isFalse);
      await tap(find.byTooltip(l10n.audioEffectResetParameters));
      expect(
          engine.playbackAudioSettings,
          initial.copyWith(
              steamAudio:
                  committed.copyWith(rendering: SteamAudioRendering.defaults)));
      expect(top, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final size in [const Size(375, 667), const Size(667, 375)]) {
    testWidgets('audio settings work at $size with large Chinese text',
        (tester) async {
      final player = _Player();
      final savedSteam = SteamAudioSettings.defaults.copyWith(
        enabled: true,
        mode: SteamAudioMode.counterclockwise,
      );
      player.audioEngine.settings
          .add(PlaybackAudioSettings.defaults.copyWith(steamAudio: savedSteam));
      final playerCubit = BloomeePlayerCubit(player);
      final settingsCubit = TestSettingsCubit()..setCrossfadeDuration(4);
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
          home: const SettingsView(),
        ),
      ));
      await tester.pumpAndSettle();
      final l10n = await AppLocalizations.delegate.load(const Locale('zh'));
      await tester.tap(find.text(l10n.settingsPlayer));
      await tester.pumpAndSettle();
      expect(find.byType(PlayerSettings), findsOneWidget);
      expect(find.byType(PlaybackAudioSettingsSection), findsNothing);
      expect(find.text(l10n.playerSettingEqualizer), findsNothing);
      expect(find.text(l10n.playerSettingCrossfade), findsNothing);
      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(l10n.audioSettingsTitle));
      await tester.tap(find.text(l10n.audioSettingsTitle));
      await tester.pumpAndSettle();
      expect(find.byType(AudioEffectsSettings), findsOneWidget);
      final general =
          find.widgetWithText(SettingNavTile, l10n.audioGeneralSettings);
      final steam = find.widgetWithText(SettingNavTile, l10n.audioSteamAudio);
      final viper = find.widgetWithText(SettingNavTile, l10n.viperGroup);
      final daisy = find.widgetWithText(SettingNavTile, l10n.audioDaisyEffects);
      expect(
          tester.getTopLeft(general).dy, lessThan(tester.getTopLeft(steam).dy));
      expect(
          tester.getTopLeft(steam).dy, lessThan(tester.getTopLeft(viper).dy));
      expect(
          tester.getTopLeft(viper).dy, lessThan(tester.getTopLeft(daisy).dy));
      expect(find.text(l10n.audioSteamUnavailable), findsOneWidget);
      expect(find.byKey(const Key('steam-audio-toggle')), findsNothing);
      expect(find.text(l10n.playerSettingCrossfade), findsNothing);

      Future<void> openEntry(Finder entry) async {
        await _centerControl(tester, entry);
        await tester.tap(entry);
        await tester.pumpAndSettle();
      }

      Future<void> back() async {
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
      }

      await openEntry(steam);
      expect(find.byType(SteamAudioView), findsOneWidget);
      expect(find.text(l10n.audioSteamUnavailable), findsOneWidget);
      expect(find.byType(PlaybackAudioSettingsSection), findsNothing);
      await back();
      await openEntry(general);
      final equalizer =
          find.widgetWithText(SettingNavTile, l10n.playerSettingEqualizer);
      await openEntry(equalizer);
      expect(find.byType(EqualizerView), findsOneWidget);
      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();
      expect(find.byType(EqualizerView), findsNothing);
      expect(equalizer, findsOneWidget);
      expect(find.byKey(const Key('steam-audio-toggle')), findsNothing);
      expect(find.text(l10n.viperDifferential), findsNothing);
      final crossfade = find.descendant(
        of: find.widgetWithText(SettingSliderTile, l10n.playerSettingCrossfade),
        matching: find.byType(Slider),
      );
      expect(tester.widget<Slider>(crossfade).value, 4);
      await _centerControl(tester, crossfade);
      await tester.tap(crossfade);
      await tester.pumpAndSettle();
      expect(settingsCubit.state.crossfadeDuration, 6);
      expect(player.crossfade, const Duration(seconds: 6));
      final scrollable = find.byType(Scrollable).first;
      expect(find.byType(BottomSheet), findsNothing);

      Future<void> reveal(Finder finder) async {
        if (finder.evaluate().isEmpty) {
          await tester.scrollUntilVisible(finder, 80, scrollable: scrollable);
        }
        await _centerControl(tester, finder);
      }

      Future<void> tapToggle(String label) async {
        final tile = find.widgetWithText(SettingToggleTile, label);
        final toggle =
            find.descendant(of: tile, matching: find.byType(BloomeeSwitch));
        await reveal(toggle);
        expect(tester.getSize(toggle), const Size.square(48));
        await tester.tap(toggle);
        await tester.pumpAndSettle();
      }

      Future<void> choosePreset(String key, String label) async {
        final picker = find.byKey(Key(key));
        await reveal(picker);
        await tester.tap(picker);
        await tester.pumpAndSettle();
        final menu = find.descendant(
            of: find.byType(BottomSheet), matching: find.byType(Scrollable));
        final option =
            find.descendant(of: menu, matching: find.text(label)).hitTestable();
        await tester.scrollUntilVisible(option, 65, scrollable: menu);
        await tester.pumpAndSettle();
        await tester.tap(option);
        await tester.pumpAndSettle();
      }

      Finder slider(String key) => find.descendant(
            of: find.byKey(Key(key)),
            matching: find.byType(Slider),
          );

      Future<void> adjust(String key, double fraction) async {
        final control = slider(key);
        await reveal(control);
        final track = tester.getRect(control);
        await tester.tapAt(
            Offset(track.left + track.width * fraction, track.center.dy));
        await tester.pumpAndSettle();
      }

      expect(player.engine.playbackAudioSettings.floatProcessing, isFalse);
      await tapToggle(l10n.audioFloatProcessing);
      expect(find.byType(PlaybackAudioSettingsSection), findsOneWidget);
      expect(find.text('空间音效'), findsOneWidget);
      expect(find.text('动态处理'), findsOneWidget);
      expect(player.engine.playbackAudioSettings.floatProcessing, isTrue);
      await choosePreset('audio-oversampling', '4\u00d7');
      expect(player.engine.playbackAudioSettings.oversampling,
          AudioOversampling.x4);
      await adjust('audio-pre-gain', 0.65);
      expect(player.engine.playbackAudioSettings.preGainDb, lessThan(0));
      await adjust('audio-speed', 0.72);
      expect(player.engine.playbackAudioSettings.speed, greaterThan(1.4));
      await choosePreset('audio-reverb-preset', '音乐厅');
      expect(player.engine.playbackAudioSettings.reverb, ReverbPreset.hall);
      await choosePreset('audio-reverb-preset', '自定义');
      expect(find.text('混响比例'), findsOneWidget);
      final width = slider('audio-stereo-width');
      expect(width, findsNothing);
      await tapToggle('声场宽度');
      expect(player.engine.playbackAudioSettings.stereoWidthEnabled, isTrue);
      await adjust('audio-stereo-width', 0.88);
      final newWidth = player.engine.playbackAudioSettings.stereoWidth;
      expect(newWidth, greaterThan(PlaybackAudioSettings.defaultWidth));
      await choosePreset('audio-crossfeed-preset', 'BS2B 强');
      expect(player.engine.playbackAudioSettings.crossfeed,
          CrossfeedPreset.bs2bStrong);
      await tapToggle('声场宽度');
      expect(width, findsNothing);
      expect(player.engine.playbackAudioSettings.stereoWidth, newWidth);
      expect(player.engine.playbackAudioSettings.effectiveStereoWidth,
          PlaybackAudioSettings.neutralWidth);
      expect(player.engine.playbackAudioSettings.crossfeed,
          CrossfeedPreset.bs2bStrong);
      await tapToggle('声场宽度');
      expect(tester.widget<Slider>(width).value, newWidth.toDouble());
      expect(find.text('侧声扩散'), findsNothing);

      expect(find.text('低音最大增益'), findsNothing);
      expect(find.text('压缩强度'), findsNothing);
      await tapToggle('动态低音增强');
      await tapToggle('动态范围压缩');
      expect(find.text('低音最大增益'), findsOneWidget);
      expect(find.text('压缩强度'), findsOneWidget);
      expect(player.engine.playbackAudioSettings.dynamicBass, isTrue);
      expect(player.engine.playbackAudioSettings.compressor, isTrue);

      await back();
      await openEntry(viper);
      expect(find.byType(ViperAudioView), findsOneWidget);
      expect(find.text(l10n.playerSettingCrossfade), findsNothing);
      expect(find.byKey(const Key('steam-audio-toggle')), findsNothing);
      await tapToggle('差分环绕');
      expect(
          player.engine.playbackAudioSettings.viper
              .enabled(ViperEffect.differential),
          isTrue);
      expect(
          tester
              .widget<Slider>(slider('audio-viper-differential-leftDelay'))
              .value,
          0);
      expect(
          tester
              .widget<Slider>(slider('audio-viper-differential-rightDelay'))
              .value,
          100);
      await adjust('audio-viper-differential-rightDelay', 0.58);
      expect(
          player.engine.playbackAudioSettings.viper
              .value(ViperEffect.differential, ViperControl.rightDelay),
          greaterThan(100));

      await back();
      await openEntry(general);
      player.audioEngine.oversamplingAvailable = false;
      player.audioEngine.availability.add(false);
      await tester.pumpAndSettle();
      final unavailable = find.text(l10n.audioEffectsUnavailable);
      await reveal(unavailable);
      expect(unavailable.hitTestable(), findsOneWidget);
      expect(find.byKey(const Key('audio-crossfeed-preset')), findsNothing);
      expect(find.text('差分环绕'), findsNothing);
      expect(find.text(l10n.audioPreGain), findsOneWidget);
      expect(find.text(l10n.audioFloatProcessing), findsOneWidget);
      expect(find.byKey(const Key('audio-oversampling')), findsNothing);
      final reset = find.byTooltip('恢复默认音效').hitTestable();
      await tester.scrollUntilVisible(reset, -80, scrollable: scrollable);
      await tester.pumpAndSettle();
      await tester.tap(reset);
      await tester.pumpAndSettle();
      expect(player.engine.playbackAudioSettings.speed, 1);
      expect(player.engine.playbackAudioSettings.preGainDb, 0);
      expect(player.engine.playbackAudioSettings.floatProcessing, isFalse);
      expect(player.engine.playbackAudioSettings.oversampling,
          AudioOversampling.x4);
      expect(player.engine.playbackAudioSettings.stereoWidthEnabled, isTrue);
      expect(player.engine.playbackAudioSettings.stereoWidth, newWidth);
      expect(player.engine.playbackAudioSettings.crossfeed,
          CrossfeedPreset.bs2bStrong);
      expect(player.engine.playbackAudioSettings.steamAudio, savedSteam);
      expect(
          player.engine.playbackAudioSettings.viper
              .enabled(ViperEffect.differential),
          isTrue);
      player.audioEngine.preGainAvailable = false;
      player.audioEngine.floatProcessingAvailable = false;
      player.audioEngine.availability.add(false);
      await tester.pumpAndSettle();
      expect(find.text(l10n.audioPreGain), findsNothing);
      expect(find.text(l10n.audioFloatProcessing), findsNothing);

      final beforeViperReset = player.engine.playbackAudioSettings;
      await back();
      player.audioEngine.availability.add(true);
      await openEntry(viper);
      await tester.tap(find.byTooltip(l10n.audioEffectResetAll));
      await tester.pumpAndSettle();
      final confirm = find.descendant(
          of: find.byType(BloomeeDialogSurface),
          matching: find.text(l10n.storageResetButton));
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(player.engine.playbackAudioSettings,
          beforeViperReset.copyWith(viper: ViperAudioSettings.defaults));
      expect(settingsCubit.state.crossfadeDuration, 6);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
