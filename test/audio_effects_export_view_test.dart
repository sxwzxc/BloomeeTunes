import 'dart:async';
import 'dart:io';

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/audio_effects_export_view.dart';
import 'package:Bloomee/services/player/effect_audio_export.dart';
import 'package:Bloomee/services/player/media_resolver_service.dart';
import 'package:Bloomee/services/player/mpv_effect_audio_renderer.dart';
import 'package:Bloomee/services/player/playback_audio_filters.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/player_test_fixture.dart';

const _profile = (filterGraph: 'a checked graph', speed: 1.2);
const _saveChannel = MethodChannel('ls.bloomee/stem_export');
const _current = Track(
    id: 'local::current',
    title: 'Now playing song',
    artists: [ArtistSummary(id: 'alpha', name: 'First Artist')],
    thumbnail: Artwork(url: '', layout: ImageLayout.square),
    isExplicit: false);
const _other = Track(
    id: 'local::other',
    title: 'Another song',
    artists: [ArtistSummary(id: 'bravo', name: 'Other Artist')],
    thumbnail: Artwork(url: '', layout: ImageLayout.square),
    isExplicit: false);

class _Engine extends TestPlayerEngine {
  @override
  Future<AudioEffectsRenderProfile> captureAudioEffects() async => _profile;
}

class _Player extends TestMusicPlayer {
  _Player() {
    engine = _Engine();
    setCurrentTrack(_current);
  }

  @override
  Future<void> get sessionReady async {}
}

Widget _app(_Player player, EffectAudioExporter exporter) => MaterialApp(
      theme: AppTheme().defaultThemeData,
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.8), disableAnimations: true),
        child: child!,
      ),
      home: AudioEffectsExportView(
          player: player,
          exporter: exporter,
          loadTracks: () async => [_other, _current]),
    );

Future<void> _until(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 150; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (target.evaluate().isNotEmpty) return;
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
  }
  fail('Audio export never reached $target');
}

void main() {
  for (final size in [
    const Size(375, 667),
    const Size(740, 360),
    const Size(1280, 800)
  ]) {
    testWidgets('find a local song and retry a cancelled save at $size',
        (tester) async {
      final dir = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('effect_audio_widget_')))!;
      addTearDown(() => dir.delete(recursive: true));
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final player = _Player();
      addTearDown(player.closeStreams);
      Track? picked;
      var renders = 0;
      final input = File.fromUri(dir.uri.resolve('input.wav'));
      final exporter = EffectAudioExporter(
        resolve: (track) async {
          picked = track;
          return ResolvedMediaSource(input.uri);
        },
        temporaryDirectory: () async => dir,
        render: (source, output, profile, token, progress) async {
          renders++;
          expect(profile, _profile);
          expect(source, input.uri);
          progress(.5);
          await output.writeAsString('rendered');
        },
      );
      final saves = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_saveChannel, (call) async {
        expect(call.method, 'saveEffect');
        expect(call.arguments['name'], 'Another song - 音效.wav');
        final path = call.arguments['path'] as String;
        expect(File(path).existsSync(), isTrue);
        saves.add(path);
        return saves.length == 2;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_saveChannel, null));

      await tester.pumpWidget(_app(player, exporter));
      await tester.pumpAndSettle();
      final current = find.text(_current.title);
      final other = find.text(_other.title);
      final l10n = AppLocalizations.of(tester.element(current))!;
      expect(current, findsOneWidget);
      final scroll = find.byWidgetPredicate((widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down);
      await tester.scrollUntilVisible(other, 50, scrollable: scroll);
      expect(
          tester.getTopLeft(current).dy, lessThan(tester.getTopLeft(other).dy));
      final search = find.byKey(const ValueKey('audio-export-song-search'));
      await tester.ensureVisible(search);
      await tester.enterText(search, 'unknown title');
      await tester.pumpAndSettle();
      expect(current, findsOneWidget);
      expect(other, findsNothing);
      await tester.enterText(search, 'OTHER artist');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(current, findsOneWidget);
      await tester.scrollUntilVisible(other, 50, scrollable: scroll);
      await tester.pumpAndSettle();
      await tester.tap(other.hitTestable());
      final save = find.text(l10n.audioEffectsExportSave);
      await _until(tester, save);
      await tester.pumpAndSettle();
      final savedPath = saves.single;
      expect(picked, _other);
      expect(renders, 1);
      await tester.ensureVisible(save);
      await tester.tap(save);
      await _until(tester, find.text(l10n.stemExportSaved));
      expect(saves, [savedPath, savedPath]);
      expect(renders, 1);
      expect(File(savedPath).existsSync(), isFalse);
      expect(player.currentTrackInfo, _current);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('export cancellation never opens a save dialog', (tester) async {
    final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('effect_audio_cancel_')))!;
    addTearDown(() => dir.delete(recursive: true));
    final player = _Player();
    addTearDown(player.closeStreams);
    final ready = Completer<void>();
    final finish = Completer<void>();
    addTearDown(() {
      if (!finish.isCompleted) finish.complete();
    });
    EffectAudioExportCancellation? token;
    final exporter = EffectAudioExporter(
      resolve: (_) async => ResolvedMediaSource(dir.uri.resolve('input.wav')),
      temporaryDirectory: () async => dir,
      render: (source, file, profile, cancellation, progress) async {
        token = cancellation;
        await file.writeAsString('partial');
        ready.complete();
        await finish.future;
        cancellation.check();
      },
    );
    await tester.pumpWidget(_app(player, exporter));
    await tester.pumpAndSettle();
    final current = find.text(_current.title);
    final l10n = AppLocalizations.of(tester.element(current))!;
    await tester.tap(current);
    for (var i = 0; i < 150 && !ready.isCompleted; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    expect(ready.isCompleted, isTrue);
    await tester.tap(find.text(l10n.buttonCancel));
    expect(token?.isCancelled, isTrue);
    finish.complete();
    await _until(tester, current.hitTestable());
    await _until(
        tester, find.byKey(const ValueKey('audio-export-song-search')));
    expect(find.text(l10n.audioEffectsExportCancelled), findsOneWidget);
    expect(dir.listSync(), isEmpty);
  });

  testWidgets(
      'the current system Music track remains pinned but cannot be exported',
      (tester) async {
    final player = _Player();
    addTearDown(player.closeStreams);
    final track = Track(
        id: const IosMusicReference(IosMusicKind.system, ['123']).mediaId,
        title: 'System Music Song',
        artists: const [],
        thumbnail: _current.thumbnail,
        isExplicit: false);
    player.setCurrentTrack(track);
    await tester.pumpWidget(_app(player, EffectAudioExporter()));
    await tester.pumpAndSettle();
    final tile = find.widgetWithText(ListTile, track.title);
    expect(tile, findsOneWidget);
    expect(tester.widget<ListTile>(tile).onTap, isNull);
  });
}
