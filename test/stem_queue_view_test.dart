import 'package:Bloomee/core/models/exported.dart'
    show Artwork, ImageLayout, Track;
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/player_views/stem_queue_view.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/services/stems/stem_exporter.dart';
import 'package:Bloomee/services/stems/stem_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/player_test_fixture.dart';
import 'support/stem_cache_fixture.dart';

class _ResultPlayer extends TestMusicPlayer {
  _ResultPlayer({required super.stemService});

  final choices = <(String, StemMode)>[];

  @override
  Future<EngineResult> playStemResult(Track track, StemBundle bundle,
      StemMode mode, {required String queueTitle}) async {
    expect(track.id, bundle.trackId);
    expect(track.title, testStemSong.title);
    choices.add((track.id, mode));
    return EngineSuccess();
  }
}

Track _track(String name) => Track(
      id: 'local::$name',
      title: name,
      artists: const [],
      thumbnail: const Artwork(url: '', layout: ImageLayout.square),
      isExplicit: false,
    );

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 100; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (ready()) return;
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  }
  fail('Separation queue did not reach the expected state');
}

void main() {
  for (final size in [const Size(375, 812), const Size(740, 400)]) {
    testWidgets('batch add, reorder, export and delete stems at $size',
        (tester) async {
      final a = _track('Alpha');
      final b = _track('Beta');
      final c = _track('Gamma');
      final cache = (await tester
          .runAsync(() => TestStemCache.create(otherTracks: [a, b, c])))!;
      addTearDown(cache.close);
      cache.service.didChangeAppLifecycleState(AppLifecycleState.hidden);
      cache.service.setCurrentTrack(b.id);
      final player = _ResultPlayer(stemService: cache.service)..setCurrentTrack(b);
      addTearDown(player.closeStreams);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final exports = <MethodCall>[];
      messenger.setMockMethodCallHandler(StemExporter.channel, (call) async {
        exports.add(call);
        return true;
      });
      addTearDown(
          () => messenger.setMockMethodCallHandler(StemExporter.channel, null));
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(
            useMaterial3: true,
            brightness:
                size.width < size.height ? Brightness.dark : Brightness.light,
            platform: TargetPlatform.iOS),
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        scaffoldMessengerKey: SnackbarService.messengerKey,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2), disableAnimations: true),
          child: child!,
        ),
        home: StemQueueView(
          player: player,
          service: cache.service,
          loadTracks: () async =>
              [a, b, c, testStemSong, _track('Unsupported')],
          findTracks: (_) async => {},
        ),
      ));
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(StemQueueView));
      final l10n = AppLocalizations.of(context)!;
      final more = MaterialLocalizations.of(context).moreButtonTooltip;

      Future<void> openRowMenu(Finder row) async {
        final menu = find.descendant(of: row, matching: find.byTooltip(more));
        final target = tester.element(menu);
        final list = Scrollable.of(target, axis: Axis.vertical);
        await list.position
            .ensureVisible(target.findRenderObject()!, alignment: 0.5);
        // The scroll position changes before layout updates the hit target.
        await tester.pumpAndSettle();
        final visibleMenu = menu.hitTestable();
        expect(visibleMenu, findsOneWidget);
        await tester.tap(visibleMenu);
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byTooltip(l10n.stemQueueAdd));
      await _until(
          tester, () => find.byType(CheckboxListTile).evaluate().length == 3);
      await tester.pumpAndSettle();
      expect(find.text(testStemSong.title), findsNothing);
      expect(find.text('Unsupported'), findsNothing);
      await tester.tap(find.text(a.title));
      await tester.enterText(find.byType(TextField), c.title);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckboxListTile, c.title));
      await tester.enterText(find.byType(TextField), b.title);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckboxListTile, b.title));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.stemQueueAddSelected(3)));
      Iterable<String> waiting() =>
          cache.service.queueState.value.waiting.map((item) => item.track.id);
      await _until(tester, () => waiting().length == 3);
      await tester.pumpAndSettle();
      expect(waiting(), [b.id, a.id, c.id]);
      expect(find.text(l10n.stemQueueCurrent), findsOneWidget);

      final gamma = find.widgetWithText(ListTile, c.title);
      await openRowMenu(gamma);
      await tester.tap(find.text(l10n.stemQueueMoveUp));
      await tester.pumpAndSettle();
      expect(waiting(), [b.id, c.id, a.id]);

      await tester.tap(find.text(l10n.stemQueueReady));
      final result = find.widgetWithText(ListTile, testStemSong.title);
      await _until(tester, () => result.hitTestable().evaluate().isNotEmpty);

      final vocals = find.descendant(
          of: result, matching: find.byTooltip(l10n.stemModeVocals));
      final instrumental = find.descendant(
          of: result, matching: find.byTooltip(l10n.stemModeInstrumental));
      final menu = find.descendant(of: result, matching: find.byTooltip(more));
      expect(tester.getCenter(vocals).dx, lessThan(tester.getCenter(instrumental).dx));
      expect(tester.getCenter(instrumental).dx, lessThan(tester.getCenter(menu).dx));
      await tester.tap(find.text(testStemSong.title));
      await tester.pumpAndSettle();
      await tester.tap(vocals);
      await tester.pumpAndSettle();
      await tester.tap(instrumental);
      await tester.pumpAndSettle();
      expect(player.choices, [
        (testStemSong.id, StemMode.original),
        (testStemSong.id, StemMode.vocals),
        (testStemSong.id, StemMode.instrumental),
      ]);

      await openRowMenu(result);
      await tester.tap(find.text(l10n.stemExportVocals));
      await _until(
          tester, () => find.text(l10n.stemExportSaved).evaluate().isNotEmpty);
      expect(exports.single.arguments['path'], endsWith('vocals.flac'));

      await openRowMenu(result);
      await tester.tap(find.text(l10n.stemClearTrack));
      await tester.pumpAndSettle();
      expect(find.text(l10n.stemClearTrackConfirm), findsOneWidget);
      await tester.tap(find.text(l10n.buttonDelete));
      await _until(tester,
          () => find.text(l10n.stemQueueReadyEmpty).evaluate().isNotEmpty);
      expect(cache.original.readAsBytesSync(), TestStemCache.originalBytes);
      expect(waiting(), [b.id, c.id, a.id]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final (size, dark, locale, targetPlatform) in [
    (const Size(375, 812), true, const Locale('zh'), TargetPlatform.iOS),
    (const Size(740, 400), false, const Locale('de'), TargetPlatform.iOS),
    (const Size(1280, 768), true, const Locale('zh'), TargetPlatform.windows),
  ]) {
    testWidgets('delete all separated results without cancelling jobs at $size',
        (tester) async {
      final pending = _track('Waiting song');
      final separated = _track('Second result');
      final (cache, bundles) = (await tester.runAsync(() async {
        final cache = await TestStemCache.create(
            ready: false, otherTracks: [pending, separated]);
        addTearDown(cache.close);
        cache.service.didChangeAppLifecycleState(AppLifecycleState.hidden);
        await cache.service.request(pending, StemPriority.manual);
        return (
          cache,
          [await cache.publish(), await cache.publish(track: separated)]
        );
      }))!;
      final player = TestMusicPlayer(stemService: cache.service);
      addTearDown(player.closeStreams);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final platform = tester.binding.platformDispatcher;
      platform.platformBrightnessTestValue =
          dark ? Brightness.light : Brightness.dark;
      addTearDown(platform.clearPlatformBrightnessTestValue);
      final theme = AppTheme();

      await tester.pumpWidget(MaterialApp(
        theme: theme.lightThemeData.copyWith(platform: targetPlatform),
        darkTheme: theme.defaultThemeData.copyWith(platform: targetPlatform),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        scaffoldMessengerKey: SnackbarService.messengerKey,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2), disableAnimations: true),
          child: child!,
        ),
        home: StemQueueView(
          player: player,
          service: cache.service,
          findTracks: (_) async => {},
        ),
      ));
      final context = tester.element(find.byType(StemQueueView));
      final l10n = AppLocalizations.of(context)!;
      final deleteIcon = find.byIcon(Icons.delete_sweep_rounded);
      final deleteAll =
          find.widgetWithIcon(IconButton, Icons.delete_sweep_rounded);
      expect(deleteAll, findsNothing);
      final waiting = cache.service.queueState.value.waiting.single;
      expect(waiting.track.id, pending.id);

      await tester.tap(find.text(l10n.stemQueueReady));
      await _until(
          tester,
          () => tester
              .widgetList<IconButton>(deleteAll)
              .any((button) => button.onPressed != null));
      expect(find.byTooltip(l10n.stemQueueDeleteAll), findsOneWidget);
      expect(IconTheme.of(tester.element(deleteIcon)).color,
          Theme.of(context).colorScheme.error);
      expect(tester.getCenter(deleteAll).dx,
          greaterThan(tester.getCenter(find.byTooltip(l10n.stemQueueAdd)).dx));

      await tester.tap(deleteAll);
      await tester.pumpAndSettle();
      expect(find.text(l10n.stemQueueDeleteAllConfirm), findsOneWidget);
      final dialog = find.byType(AlertDialog);
      await tester.tap(
          find.descendant(of: dialog, matching: find.text(l10n.buttonCancel)));
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(deleteAll).onPressed, isNotNull);
      for (final bundle in bundles) {
        expect(bundle.file(StemMode.vocals).existsSync(), isTrue);
      }

      await tester.tap(deleteAll);
      await tester.pumpAndSettle();
      await tester.tap(
          find.descendant(of: dialog, matching: find.text(l10n.buttonDelete)));
      await _until(tester,
          () => find.text(l10n.stemQueueReadyEmpty).evaluate().isNotEmpty);
      expect(tester.widget<IconButton>(deleteAll).onPressed, isNull);
      for (final bundle in bundles) {
        expect(bundle.file(StemMode.vocals).existsSync(), isFalse);
        expect(bundle.file(StemMode.instrumental).existsSync(), isFalse);
      }
      expect(cache.original.readAsBytesSync(), TestStemCache.originalBytes);
      expect(
          cache.service.queueState.value.waiting.single.job.id, waiting.job.id);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
