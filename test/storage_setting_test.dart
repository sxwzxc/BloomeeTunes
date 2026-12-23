import 'package:Bloomee/blocs/backup/backup_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_view.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/storage_setting.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

class _Settings extends Cubit<SettingsState> implements SettingsCubit {
  _Settings()
      : super(SettingsInitial().copyWith(
            autoBackup: true, autoSaveLyrics: true, historyClearTime: '30'));

  @override
  void setHistoryClearTime(String days) =>
      emit(state.copyWith(historyClearTime: days));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Backup extends Cubit<BackupState> implements BackupCubit {
  _Backup() : super(const BackupState());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final (size, appearance) in [
    (const Size(375, 760), ThemeMode.light),
    (const Size(667, 375), ThemeMode.dark),
    (const Size(1200, 800), ThemeMode.dark),
  ]) {
    testWidgets('storage hides backup and lyric settings at $size',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      tester.platformDispatcher.platformBrightnessTestValue =
          appearance == ThemeMode.light ? Brightness.dark : Brightness.light;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final settings = _Settings();
      final backup = _Backup();
      addTearDown(settings.close);
      addTearDown(backup.close);

      await tester.pumpWidget(MultiBlocProvider(
        providers: [
          BlocProvider<SettingsCubit>.value(value: settings),
          BlocProvider<BackupCubit>.value(value: backup),
        ],
        child: MaterialApp(
          theme: AppTheme().lightThemeData,
          darkTheme: AppTheme().defaultThemeData,
          themeMode: appearance,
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
      final labels =
          AppLocalizations.of(tester.element(find.byType(SettingsView)))!;
      final entry = find.text(labels.storageSettingTitle);
      await tester.scrollUntilVisible(entry, 100);
      await Scrollable.ensureVisible(tester.element(entry), alignment: .5);
      await tester.pumpAndSettle();
      expect(find.text(labels.settingsStorageSubtitle), findsNothing);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.byType(StorageSettings), findsOneWidget);

      for (final hidden in [
        labels.settingsBackupRestore,
        labels.backupSave,
        labels.backupShare,
        labels.storageRestoreBackup,
        labels.libraryRecoveryTitle,
        labels.backupRecoveryCopies,
        labels.settingsAutomatic,
        labels.storageAutoBackup,
        labels.storageAutoLyrics,
      ]) {
        expect(find.text(hidden), findsNothing);
      }

      await tester.tap(find.byType(SettingDropdownTile<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text(labels.storageDays(14)).last);
      await tester.pumpAndSettle();
      expect(settings.state.historyClearTime, '14');
      expect(settings.state.autoBackup, isTrue);
      expect(settings.state.autoSaveLyrics, isTrue);

      final reset = find.byType(SettingDestructiveTile);
      await tester.scrollUntilVisible(reset, 80);
      await Scrollable.ensureVisible(tester.element(reset), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(reset);
      await tester.pumpAndSettle();
      expect(find.text(labels.storageResetConfirmTitle), findsOneWidget);
      await tester.tap(find.text(labels.buttonCancel));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
