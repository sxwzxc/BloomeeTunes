import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_view.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/country_setting.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/player_test_fixture.dart';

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
      platform.platformBrightnessTestValue = Brightness.light;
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
      final initialSurface = surface();
      expect(brightness(), Brightness.light);
      expect(settings.state.themeMode, ThemeMode.system);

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
    }
  });
}
