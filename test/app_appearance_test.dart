import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/astertune_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_view.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/country_setting.dart';
import 'package:Bloomee/screens/widgets/bloomee_ui_kit/bloomee_dialog.dart';
import 'package:Bloomee/screens/widgets/create_playlist_bottomsheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/player_test_fixture.dart';

class _RecordingLibrary extends TestLibraryCubit {
  final names = <String>[];

  @override
  Future<void> createPlaylist(String name) async => names.add(name);
}

void main() {
  for (final size in [
    const Size(375, 812),
    const Size(740, 375),
    const Size(1280, 760),
  ]) {
    testWidgets(
        'appearance chooser follows the system and honors overrides at $size',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final platform = tester.binding.platformDispatcher;
      platform.platformBrightnessTestValue = Brightness.dark;
      addTearDown(platform.clearPlatformBrightnessTestValue);
      final settings = TestSettingsCubit();
      addTearDown(settings.close);
      final theme = AppTheme();
      await tester.pumpWidget(BlocProvider<SettingsCubit>.value(
        value: settings,
        child: BlocBuilder<SettingsCubit, SettingsState>(
          builder: (context, state) => MaterialApp(
            theme: theme.lightThemeData,
            darkTheme: theme.defaultThemeData,
            themeMode: state.themeMode,
            themeAnimationDuration: Duration.zero,
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(2),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: const SettingsView(),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final view = find.byType(SettingsView);
      final labels = AppLocalizations.of(tester.element(view))!;
      Color surface() => Theme.of(tester.element(view)).scaffoldBackgroundColor;
      Brightness brightness() => Theme.of(tester.element(view)).brightness;
      AsterTuneTheme appearance() => AsterTuneTheme.of(tester.element(view));
      final initialSurface = surface();
      expect(brightness(), Brightness.light);
      expect(appearance(), same(AsterTuneTheme.liquidFrost));
      expect(settings.state.themeMode, ThemeMode.light);

      Future<void> choose(String label) async {
        await tester.tap(find.text(labels.playerThemeTone));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(RadioListTile<ThemeMode>, label));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await choose(labels.playerThemeDark);
      expect(settings.state.themeMode, ThemeMode.dark);
      expect(brightness(), Brightness.dark);
      expect(appearance(), same(AsterTuneTheme.twilightNebula));
      expect(surface(), isNot(initialSurface));
      platform.platformBrightnessTestValue = Brightness.dark;
      await tester.pumpAndSettle();
      await choose(labels.playerThemeLight);
      expect(settings.state.themeMode, ThemeMode.light);
      expect(surface(), initialSurface);
      await choose(labels.playerThemeSystem);
      expect(brightness(), Brightness.dark);
      platform.platformBrightnessTestValue = Brightness.light;
      await tester.pumpAndSettle();
      expect(brightness(), Brightness.light);

      // Navigate with the app explicitly light while the platform is dark.
      platform.platformBrightnessTestValue = Brightness.dark;
      await settings.setThemeMode(ThemeMode.light);
      await tester.pumpAndSettle();
      final language = find.text(labels.countrySettingLanguageLabel);
      await tester.scrollUntilVisible(language, 150,
          scrollable:
              find.descendant(of: view, matching: find.byType(Scrollable)));
      await tester.ensureVisible(language);
      await tester.pumpAndSettle();
      await tester.tap(language);
      await tester.pumpAndSettle();
      final country = find.byType(CountrySettings);
      final scaffold =
          find.descendant(of: country, matching: find.byType(Scaffold));
      expect(tester.widget<Scaffold>(scaffold).backgroundColor, initialSurface);
      await settings.setThemeMode(ThemeMode.dark);
      await tester.pumpAndSettle();
      expect(tester.widget<Scaffold>(scaffold).backgroundColor,
          theme.defaultThemeData.colorScheme.surface);
      expect(tester.takeException(), isNull);
    });
  }

  test('body text and primary actions contrast with both app surfaces', () {
    final theme = AppTheme();
    for (final data in [theme.lightThemeData, theme.defaultThemeData]) {
      final colors = data.colorScheme;
      double contrast(Color foreground, Color background) {
        final surface = background.computeLuminance() + .05;
        final ink = foreground.computeLuminance() + .05;
        return ink > surface ? ink / surface : surface / ink;
      }

      final surfaces = [
        colors.surface,
        colors.surfaceContainerLow,
        colors.surfaceContainerHigh,
        colors.surfaceContainerHighest
      ];
      for (final surface in surfaces) {
        for (final foreground in [
          colors.onSurface,
          colors.onSurfaceVariant,
          colors.primary,
          colors.secondary,
          colors.error
        ]) {
          expect(contrast(foreground, surface), greaterThanOrEqualTo(4.5),
              reason: '${colors.brightness}: $foreground over $surface');
        }
      }
      expect(contrast(colors.onPrimary, colors.primary),
          greaterThanOrEqualTo(4.5));
      expect(contrast(colors.onError, colors.error), greaterThanOrEqualTo(4.5));
      expect(data.popupMenuTheme.color, colors.surfaceContainerHigh);
      expect(data.dialogTheme.backgroundColor, colors.surfaceContainerHigh);
      expect(data.bottomSheetTheme.modalBackgroundColor,
          colors.surfaceContainerLow);

      final appearance = data.extension<AsterTuneTheme>()!;
      expect(appearance.colors, colors);
      expect(appearance.navigation.sigma, 24);
      expect(appearance.navigation.tint.a, lessThan(.7));
      expect(appearance.miniPlayer.sigma, 20);
      expect(data.dialogTheme.barrierColor, appearance.modalBarrier);
      expect(data.bottomSheetTheme.modalBarrierColor, appearance.modalBarrier);
      final worstBackdrop = appearance.isDark ? Colors.white : Colors.black;
      final nav = Color.alphaBlend(appearance.navigation.tint, worstBackdrop);
      final mini = Color.alphaBlend(appearance.miniPlayer.tint, worstBackdrop);
      for (final (ink, surface) in [
        (appearance.navigationIdle, nav),
        (appearance.navigationSelectedLabel, nav),
        (appearance.miniTitle, mini),
        (appearance.miniSubtitle, mini),
      ]) {
        expect(contrast(ink, surface), greaterThanOrEqualTo(4.5),
            reason: '${colors.brightness} glass: $ink over $surface');
      }
      if (appearance.isDark) {
        for (var sample = 0; sample <= 10; sample++) {
          final fill = Color.lerp(appearance.accent.colors.first,
              appearance.accent.colors.last, sample / 10)!;
          expect(contrast(colors.onPrimary, fill), greaterThanOrEqualTo(4.5));
        }
      }
    }
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('Dialogs use $mode raised surfaces and keep their actions',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize =
          mode == ThemeMode.light ? const Size(375, 812) : const Size(740, 375);
      tester.view.viewInsets = const FakeViewPadding(bottom: 86);
      addTearDown(tester.view.reset);
      final library = _RecordingLibrary();
      addTearDown(library.close);
      var confirmed = false;
      await tester.pumpWidget(BlocProvider<LibraryItemsCubit>.value(
        value: library,
        child: MaterialApp(
          theme: AppTheme().lightThemeData,
          darkTheme: AppTheme().defaultThemeData,
          themeMode: mode,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.6),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: Scaffold(
              body: Builder(
                  builder: (context) => Column(children: [
                        TextButton(
                            onPressed: () => createPlaylistDialog(context),
                            child: const Text('Playlist')),
                        TextButton(
                          onPressed: () => showBloomeeDialog<void>(
                            context: context,
                            title: 'Apply settings?',
                            actions: [
                              BloomeeDialogAction.filled('Confirm',
                                  onPressed: () => confirmed = true)
                            ],
                          ),
                          child: const Text('Settings'),
                        ),
                      ]))),
        ),
      ));
      final theme = mode == ThemeMode.light
          ? AsterTuneTheme.liquidFrost
          : AsterTuneTheme.twilightNebula;
      Future<void> open(String button) async {
        await tester.tap(find.text(button));
        await tester.pumpAndSettle();
        final dialog = find.byType(Dialog);
        final context = tester.element(dialog);
        expect(ModalRoute.of(context)!.barrierColor, theme.modalBarrier);
        expect(
            find.descendant(
                of: dialog,
                matching: find.byWidgetPredicate((w) =>
                    w is Material &&
                    w.color == theme.colors.surfaceContainerHigh)),
            findsOneWidget);
      }

      await open('Playlist');
      final labels = AppLocalizations.of(tester.element(find.byType(Dialog)))!;
      final create =
          find.widgetWithText(FilledButton, labels.createPlaylistDialogCreate);
      expect(tester.widget<FilledButton>(create).onPressed, isNull);
      await tester.enterText(find.byType(TextField), '  Evening Mix  ');
      await tester.pumpAndSettle();
      await tester.tap(create);
      await tester.pumpAndSettle();
      expect(library.names, ['Evening Mix']);

      await open('Settings');
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(confirmed, isTrue);
      expect(tester.takeException(), isNull);
    });
  }
}
