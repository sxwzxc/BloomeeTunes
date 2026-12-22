import 'dart:async';
import 'dart:typed_data';

import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/core/models/visualizer_frame.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/repository/bloomee/settings_repository.dart';
import 'package:Bloomee/screens/widgets/visualizer/visualizer_motion.dart';
import 'package:Bloomee/services/player/visualizer_audio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxdart/rxdart.dart';

class _Store implements SettingsRepository {
  final loading = Completer<String?>();
  final saving = Completer<void>();
  final writes = <String>[];
  bool fail = false;

  @override
  Future<String?> getSettingStr(String key, {String? defaultValue}) =>
      loading.future;

  @override
  Future<void> putSettingStr(String key, String value) async {
    expect(key, SettingKeys.visualizer);
    writes.add(value);
    if (fail) throw StateError('Disk full');
    await saving.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const player = VisualSurface.player;
  const lyrics = VisualSurface.lyrics;
  const stage = VisualSurface.stage;
  const defaults = VisualizerSettings.defaults;
  const retro = VisualizerProfile(VisualStyle.retro);
  const quiet = VisualizerFrame(SignalState.quiet);
  const bytes = VisualizerFrame.byteCount;
  VisualizerFrame transient(double level) => VisualizerFrame.live(
        Float32List(48)
          ..[0] = level
          ..[23] = level / 2
          ..[47] = level / 4,
        Float32List(128)..[64] = -level,
      );

  test('independent surfaces and per-style parameters survive a restart', () {
    final vfd = retro.params.copyWith(
        bands: 12,
        segmented: false,
        palette: VisualPalette.cyan,
        fall: 60,
        grid: false);
    final scope = VisualParams.defaults(VisualStyle.scope)
        .copyWith(sensitivity: 180, trails: 11);
    final saved = defaults
        .update(
            player,
            retro
                .copyWith(params: vfd)
                .copyWith(style: VisualStyle.scope, params: scope))
        .update(lyrics, retro.copyWith(enabled: false))
        .update(stage, defaults[stage].copyWith(showLyrics: true));
    final restored = VisualizerSettings.fromJson(saved.toJson());
    expect(restored, saved);
    expect(restored[player].params, scope);
    expect(restored[player].copyWith(style: VisualStyle.retro).params, vfd);
    expect(restored[lyrics].enabled, isFalse);
    expect(restored[lyrics].params, retro.params);
    expect(restored[stage].showLyrics, isTrue);
    expect(restored[stage].style, VisualStyle.halo);
  });

  test(
      'legacy player modes migrate and shared controls leave old styles intact',
      () {
    for (final enabled in [true, false]) {
      final old =
          VisualizerSettings.fromJson('{"player":{"enabled":$enabled}}');
      expect(old[player].playerMode,
          enabled ? PlayerVisualMode.visualizer : PlayerVisualMode.cover);
      expect(old.intensity, 100);
      expect(old.cosmicPalette, isNull);
    }
    final custom = defaults
        .update(
            player,
            retro.copyWith(
                playerMode: PlayerVisualMode.both, style: VisualStyle.tunnel))
        .update(stage, defaults[stage].copyWith(style: VisualStyle.plasma))
        .withIntensity(165)
        .withCosmicPalette(VisualPalette.artwork);
    final saved = VisualizerSettings.fromJson(custom.toJson());
    expect(saved, custom);
    expect(saved.forDisplay(player).params.palette, VisualPalette.artwork);
    expect(saved.forDisplay(stage).params.palette, VisualPalette.artwork);
    expect(saved.forDisplay(lyrics), defaults[lyrics]);
    expect(saved.withCosmicPalette(null).forDisplay(stage).params.palette,
        VisualPalette.violet);
    expect(VisualizerSettings.fromJson('{"intensity":500}').intensity, 200);
    expect(VisualizerSettings.fromJson('{"intensity":"x","cosmicPalette":123}'),
        defaults);
  });

  test('bass onsets decay under sustained notes and recover after silence', () {
    const profile = VisualizerProfile(VisualStyle.kaleidoscope);
    final motion = VisualizerMotion();
    addTearDown(motion.dispose);
    motion.accept(transient(.85), profile);
    expect(motion.beat, greaterThan(.7));
    for (var i = 0; i < 24; i++) {
      motion.advance(.025, profile);
      motion.accept(transient(.85), profile);
    }
    expect(motion.beat, 0);
    expect(motion.treble, greaterThan(0));
    motion.accept(quiet, profile);
    motion.advance(.15, profile);
    expect(motion.bass, inExclusiveRange(0, .85));
    motion.advance(.5, profile);
    final phase = motion.phase;
    expect(phase, greaterThan(0));
    expect(motion.moving, isFalse);
    motion.advance(.25, profile);
    expect(motion.phase, phase);
    motion.accept(transient(.7), profile);
    expect(motion.beat, greaterThan(0));
    motion.intensity = 50;
    motion.reconfigure(profile, reduced: false);
    expect(motion.bass, closeTo(.35, 1e-5));
    expect(motion.phase, phase);
    motion.accept(quiet, profile, reduced: true);
    motion.accept(transient(1), profile, reduced: true);
    expect(motion.beat, 0);
  });

  test('unknown effects and malformed data cannot corrupt other surfaces', () {
    for (final raw in [null, '', '{', '[]', 'true', '42']) {
      expect(VisualizerSettings.fromJson(raw), defaults);
    }
    final prefs = VisualizerSettings.fromJson('''{
      "player":{"style":"future","retro":{"palette":"invalid","bands":2,"fall":900,"speed":false,"holdMs":"50"}},
      "lyrics":{"style":"scope","scope":{"trails":-2}},"stage":{"enabled":false}
    }''');
    expect(prefs[player].style, VisualStyle.retro);
    expect(prefs[player].params, retro.params.copyWith(bands: 12, fall: 220));
    expect(prefs[lyrics].params.trails, 1);
    expect(prefs[stage].enabled, isTrue);
  });

  test('late load merges other pages; writes coalesce, serialize and retry',
      () async {
    final store = _Store();
    final cubit = VisualizerCubit(store);
    cubit.update(player, retro.copyWith(enabled: false));
    cubit.update(player, retro.copyWith(style: VisualStyle.stars));
    cubit.setIntensity(155);
    cubit.setCosmicPalette(VisualPalette.gold);
    final saving = cubit.flush();
    await Future<void>.delayed(Duration.zero);
    expect(store.writes, isEmpty);
    store.loading.complete(
        defaults.update(lyrics, retro.copyWith(enabled: false)).toJson());
    await Future<void>.delayed(Duration.zero);
    expect(store.writes, hasLength(1));
    expect(cubit.state[player].style, VisualStyle.stars);
    expect(cubit.state.intensity, 155);
    expect(cubit.state.cosmicPalette, VisualPalette.gold);
    expect(cubit.state[lyrics].enabled, isFalse);
    cubit.update(stage, defaults[stage].copyWith(showLyrics: true));
    final queued = cubit.flush();
    await Future<void>.delayed(Duration.zero);
    expect(store.writes, hasLength(1));
    store.saving.complete();
    await Future.wait([saving, queued]);
    expect(store.writes, hasLength(2));
    expect(VisualizerSettings.fromJson(store.writes.last), cubit.state);
    store.fail = true;
    cubit.update(player, retro);
    await cubit.flush();
    expect(cubit.state.saveFailed, isTrue);
    store.fail = false;
    cubit.update(player, retro.copyWith(enabled: false));
    await cubit.close();
    expect(VisualizerSettings.fromJson(store.writes.last), cubit.state);
    expect(cubit.state.saveFailed, isFalse);
  });

  test(
      'bars align bass to treble; peaks attack, hold and accelerate on silence',
      () {
    final motion = VisualizerMotion();
    addTearDown(motion.dispose);
    final profile = retro.copyWith(params: retro.params.copyWith(bands: 12));
    motion.accept(transient(1), profile);
    expect(motion.bars[0], 1);
    expect(motion.bars[5], .5);
    expect(motion.bars[11], .25);
    expect(motion.peaks[0], 1);
    motion.accept(quiet, profile);
    motion.advance(.3, profile);
    expect(motion.bars[0], inExclusiveRange(0, 1));
    expect(motion.peaks[0], 1);
    motion.advance(.1, profile);
    final first = motion.peaks[0];
    expect(first, lessThan(1));
    motion.advance(.1, profile);
    expect(first - motion.peaks[0], greaterThan(1 - first));
    motion.accept(transient(.96), profile);
    expect(motion.peaks[0], closeTo(.96, 1e-6));
    motion.advance(.25, profile);
    motion.advance(1.2, profile);
    expect(motion.moving, isFalse);
    expect([...motion.bars, ...motion.peaks, ...motion.wave], everyElement(0));
  });

  test('changing bands cannot keep an expired frame alive', () {
    final motion = VisualizerMotion();
    addTearDown(motion.dispose);
    final wide = retro.copyWith(params: retro.params.copyWith(bands: 48));
    motion.accept(transient(1), retro);
    motion.advance(.17, retro);
    motion.reconfigure(wide, reduced: false);
    expect(motion.bars[47], .25);
    motion.advance(.03, wide);
    expect(motion.bars[47], lessThan(.25));
    motion.reconfigure(retro, reduced: false);
    expect(motion.bars, everyElement(0));
    expect(motion.moving, isFalse);
  });

  test('fall is time-based; reduced motion has no animated decay', () {
    double after(int hz, int speed) {
      final profile =
          retro.copyWith(params: retro.params.copyWith(fall: speed));
      final motion = VisualizerMotion()
        ..accept(transient(1), profile)
        ..accept(quiet, profile);
      for (int i = 0; i < hz ~/ 2; i++) {
        motion.advance(1 / hz, profile);
      }
      final peak = motion.peaks[0];
      motion.dispose();
      return peak;
    }

    expect(after(30, 100), closeTo(after(144, 100), 1e-5));
    expect(after(60, 200), lessThan(after(60, 50)));
    final motion = VisualizerMotion()
      ..accept(transient(1), retro, reduced: true);
    expect(motion.bars[0], 1);
    motion.accept(quiet, retro, reduced: true);
    expect(motion.peaks[0], 0);
    expect(motion.moving, isFalse);
    motion.dispose();
  });

  test(
      'only exact wire frames are accepted; crossfade adds powers and mixes PCM',
      () {
    final low = Uint8List(bytes)
      ..fillRange(48, bytes, 128)
      ..[0] = 200
      ..[48] = 255;
    final high = Uint8List(bytes)
      ..fillRange(48, bytes, 128)
      ..[47] = 200
      ..[48] = 1;
    final encoded =
        'v1:${low.map((v) => v.toRadixString(16).padLeft(2, '0')).join()}';
    expect(decodeSpectrumProperty(encoded), low);
    for (final bad in [
      '',
      'v1',
      '${encoded}00',
      encoded.replaceFirst('v1', 'v2'),
      encoded.replaceFirst('c8', 'g8')
    ]) {
      expect(decodeSpectrumProperty(bad), isNull);
    }
    final first = mixDeckSignals([(bytes: low, gain: 1.0)]);
    final mixed =
        mixDeckSignals([(bytes: low, gain: .5), (bytes: high, gain: .5)]);
    expect(mixed.levels[0], lessThan(first.levels[0]));
    expect(mixed.levels[47], greaterThan(0));
    expect(mixed.wave[0], closeTo(0, 1e-6));
    expect(mixDeckSignals([(bytes: low, gain: 0.0)]).state, SignalState.quiet);
    expect(mixDeckSignals([(bytes: Uint8List(bytes), gain: 1.0)]).state,
        SignalState.quiet);
  });

  test('a second surface gets pause immediately but cannot replay it on reopen',
      () async {
    final playback = BehaviorSubject.seeded(SignalState.quiet);
    var reads = 0;
    final feed = VisualizerFeed(() => playback.stream, () async {
      reads++;
      return transient(.8);
    });
    final player = feed.frames.listen((_) {});
    await Future<void>.delayed(Duration.zero);
    final preview = await feed.frames.first.timeout(const Duration(seconds: 1));
    expect(preview.state, SignalState.quiet);
    expect(reads, 0);
    await player.cancel();
    playback.add(SignalState.live);
    final reopened =
        await feed.frames.first.timeout(const Duration(seconds: 1));
    expect(reopened.state, SignalState.live);
    expect(reads, 1);
    await feed.close();
    await playback.close();
  });

  test('one poller drops a pending read on pause and can reconnect', () async {
    final playback = BehaviorSubject.seeded(SignalState.live);
    final first = Completer<VisualizerFrame>();
    var calls = 0, starts = 0;
    final feed = VisualizerFeed(() {
      starts++;
      return Rx.combineLatest2(playback, Stream.value(true), (a, b) => a);
    }, () => ++calls == 1 ? first.future : Future.value(transient(.5)));
    final frames = <SignalState>[];
    final a = feed.frames.listen((f) => frames.add(f.state));
    final b = feed.frames.listen((_) {});
    await Future<void>.delayed(Duration.zero);
    expect(calls, 1);
    await b.cancel();
    playback.add(SignalState.quiet);
    await Future<void>.delayed(Duration.zero);
    first.complete(transient(1));
    await Future<void>.delayed(Duration.zero);
    expect(frames, [SignalState.quiet]);
    await a.cancel();
    playback.add(SignalState.live);
    final resumed =
        await feed.frames.take(2).toList().timeout(const Duration(seconds: 2));
    expect(starts, 2);
    expect(resumed.map((f) => f.state), everyElement(SignalState.live));
    expect(calls, 3);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(calls, 3);
    await feed.close();
    await playback.close();
  });

  testWidgets(
      'window cache prefetches, follows seeks and retries only cancellation',
      (tester) async {
    final reads = <int>[];
    final windows = SpectrumWindows((start) async {
      reads.add(start);
      if (start == 6000) return Uint8List(0);
      if (start == 8000 && reads.where((s) => s == start).length == 1) {
        return null;
      }
      return Uint8List(bytes * 80)
        ..[0] = start ~/ 2000
        ..[bytes] = 100;
    });
    expect(windows.at(0), isNull);
    expect(windows.at(100), isNull);
    await tester.pump();
    expect(windows.at(49)!.first, 100);
    windows.at(1550);
    await tester.pump();
    expect(windows.at(2000)!.first, 1);
    expect(reads, [0, 2000]);
    windows.at(6000);
    await tester.pump();
    expect(windows.unavailableAt(7000), isTrue);
    expect(windows.at(7000), isNull);
    windows.at(8000);
    await tester.pump();
    expect(windows.unavailableAt(8000), isFalse);
    windows.at(8000);
    await tester.pump();
    expect(windows.at(8000)!.first, 4);
    expect(windows.at(0), isNull);
    expect(reads, [0, 2000, 6000, 8000, 8000, 0]);
  });
}
