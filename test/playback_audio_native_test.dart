import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:Bloomee/services/bloomee_player.dart';
import 'package:audio_session/audio_session.dart';
import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/core/models/steam_audio_settings.dart';
import 'package:Bloomee/core/models/visualizer_frame.dart';
import 'package:Bloomee/src/rust/frb_generated.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:Bloomee/core/models/viper_audio_settings.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/ios_music_library.dart';
import 'package:Bloomee/services/player/ios_playback.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final libmpv = Platform.environment['BLOOMEE_TEST_LIBMPV'];
  final effectsExpected =
      Platform.environment['BLOOMEE_TEST_LIBMPV_EFFECTS'] != '0';
  final steamExpected = Platform.environment['BLOOMEE_TEST_STEAM_AUDIO'] == '1';

  test('legacy phone volume cannot attenuate unprocessed local PCM', () async {
    MediaKit.ensureInitialized(libmpv: libmpv);
    final temp = await Directory.systemTemp.createTemp('bloomee_volume_test_');
    addTearDown(() => temp.delete(recursive: true));
    final song = await File.fromUri(temp.uri.resolve('song.wav'))
        .writeAsBytes(_wave(440));

    Future<Float32List> render(String name,
        {required bool supportsAppVolume,
        double? legacyVolume,
        bool muted = false}) async {
      final a = Player();
      final engine =
          PlayerEngine(playerA: a, supportsAppVolume: supportsAppVolume);
      final native = a.platform as NativePlayer;
      final output = File.fromUri(temp.uri.resolve('$name.raw'));
      try {
        await native.setProperty('ao', 'pcm');
        await native.setProperty('options/ao-pcm-file', output.path);
        await native.setProperty('options/ao-pcm-waveheader', 'no');
        await native.setProperty('audio-format', 'float');
        await native.setProperty('untimed', 'yes');
        if (legacyVolume != null) {
          await engine.restoreVolume(legacyVolume, muted: muted);
        }
        expect(await engine.openDirect(song.uri, autoPlay: false),
            isA<EngineSuccess>());
        await _waitForAudio(native);
        expect(await native.getProperty('current-ao'), 'pcm');
        expect(await native.getProperty('af'), isEmpty);
        // Untimed output can jump to EOF before the playhead is published.
        final done = a.stream.completed.firstWhere((complete) => complete);
        await engine.play();
        await done.timeout(const Duration(seconds: 8));
      } finally {
        await engine.dispose();
      }
      return Float32List.sublistView(await output.readAsBytes());
    }

    final reference = await render('reference', supportsAppVolume: true);
    final phone = await render('phone',
        supportsAppVolume: false, legacyVolume: 0.5);
    expect(reference, isNotEmpty);
    expect(phone, hasLength(reference.length));
    var referencePower = 0.0;
    var phonePower = 0.0;
    var errorPower = 0.0;
    for (var i = 0; i < reference.length; i++) {
      referencePower += reference[i] * reference[i];
      phonePower += phone[i] * phone[i];
      final error = reference[i] - phone[i];
      errorPower += error * error;
    }
    expect(math.sqrt(phonePower / referencePower), closeTo(1, 1e-5),
        reason: 'Phone output must have the same level as the unity reference.');
    expect(math.sqrt(errorPower / referencePower), lessThan(1e-5));
    final legacyMuted = await render('phone-legacy-muted',
        supportsAppVolume: false, legacyVolume: 0.1, muted: true);
    expect(legacyMuted, orderedEquals(reference));

    final desktop = await render('desktop',
        supportsAppVolume: true, legacyVolume: 0.5);
    expect(desktop, hasLength(reference.length));
    final desktopPower = desktop.fold(0.0, (sum, value) => sum + value * value);
    expect(math.sqrt(desktopPower / referencePower), closeTo(0.125, 1e-5));
  }, skip: libmpv == null);

  test('system Music opens at unity and does not inherit a stopped duck',
      () async {
    MediaKit.ensureInitialized(libmpv: libmpv);
    final a = Player();
    final b = Player();
    final engine = PlayerEngine(
        playerA: a, playerB: b, iosSources: true, supportsAppVolume: false);
    addTearDown(engine.dispose);
    const system = IosMusicReference(IosMusicKind.system, ['42']);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final openVolumes = <Object?>[];
    final changes = <Object?>[];
    messenger.setMockMethodCallHandler(IosPlayback.channel, (call) async {
      final args = call.arguments as Map;
      switch (call.method) {
        case 'open':
          openVolumes.add(args['volume']);
          return {
            'session': args['session'],
            'position': 0,
            'duration': 6000,
            'buffered': 6000,
            'playing': true,
            'rate': 1.0,
          };
        case 'volume':
          changes.add(args['value']);
          return null;
        case 'close':
          return null;
        default:
          throw MissingPluginException(call.method);
      }
    });
    addTearDown(
        () => messenger.setMockMethodCallHandler(IosPlayback.channel, null));

    await engine.restoreVolume(0.5, muted: true);
    expect(await engine.openDirect(system.uri), isA<EngineSuccess>());
    expect(openVolumes, [1.0]);
    await engine.setVolume(0.2);
    expect(engine.volume, 1);
    expect(changes, isEmpty);
    await engine.setDucked(true);
    expect(changes, [0.35]);
    await engine.stop();
    expect(await engine.openDirect(system.uri), isA<EngineSuccess>());
    expect(openVolumes, [1.0, 1.0]);
    await engine.stop();
  }, skip: libmpv == null);

  test('focus regain clears ducking even after it escalates to an interruption',
      () async {
    MediaKit.ensureInitialized(libmpv: libmpv);
    final a = Player();
    final b = Player();
    final engine = PlayerEngine(playerA: a, playerB: b);
    addTearDown(engine.dispose);
    final native = a.platform as NativePlayer;

    Future<void> focus(bool begin, AudioInterruptionType type) =>
        BloomeeMusicPlayer.applyInterruptionVolume(
            engine, AudioInterruptionEvent(begin, type));
    Future<double> volume() async =>
        double.parse(await native.getProperty('volume'));

    await engine.setVolume(0.8);
    await focus(true, AudioInterruptionType.duck);
    expect(await volume(), closeTo(28, 0.001));
    expect(engine.volume, 0.8);
    await focus(true, AudioInterruptionType.pause);
    await engine.setVolume(0.6);
    await focus(false, AudioInterruptionType.pause);
    expect(await volume(), closeTo(60, 0.001));
    expect(engine.volume, 0.6);

    await focus(true, AudioInterruptionType.duck);
    await focus(true, AudioInterruptionType.unknown);
    expect(await volume(), closeTo(60, 0.001));
    await focus(true, AudioInterruptionType.duck);
    await focus(false, AudioInterruptionType.pause);
    expect(await volume(), closeTo(60, 0.001));

    await focus(true, AudioInterruptionType.duck);
    await engine.setVolume(0);
    await focus(false, AudioInterruptionType.duck);
    expect(await volume(), 0);
    expect(engine.unmutedVolume, 0.6);
  }, skip: libmpv == null);

  final spectrum = Platform.environment['BLOOMEE_TEST_SPECTRUM'];
  test('visualizer follows the playing source without enabling any filters',
      () async {
    MediaKit.ensureInitialized(libmpv: libmpv);
    if (spectrum == 'file') {
      await RustLib.init(
          externalLibrary: ExternalLibrary.open(
        Platform.environment['BLOOMEE_TEST_RUST']!,
      ));
    }
    final temp =
        await Directory.systemTemp.createTemp('bloomee_spectrum_test_');
    addTearDown(() => temp.delete(recursive: true));
    final low = await File('${temp.path}/low.wav').writeAsBytes(_wave(110));
    final high = await File('${temp.path}/high.wav').writeAsBytes(_wave(4300));
    final a = Player();
    final b = Player();
    final engine = PlayerEngine(playerA: a, playerB: b);
    addTearDown(engine.dispose);
    final first = a.platform as NativePlayer;
    final second = b.platform as NativePlayer;
    await first.setProperty('ao', 'null');
    await second.setProperty('ao', 'null');
    expect(
        (await first.getProperty('property-list'))
            .split(',')
            .contains('bloomee-spectrum'),
        spectrum == 'mpv');
    final listening = engine.visualizerFrames.listen((_) {});
    addTearDown(listening.cancel);
    if (spectrum == 'mpv') {
      await first.setProperty('options/audio-buffer', '0.85');
    }
    expect(await engine.openDirect(low.uri, autoPlay: false),
        isA<EngineSuccess>());
    await _waitForAudio(first);
    await engine.play();
    Future<VisualizerFrame> next(SignalState state) => engine.visualizerFrames
        .firstWhere((frame) => frame.state == state)
        .timeout(const Duration(seconds: 4));
    int peak(VisualizerFrame frame) =>
        frame.levels.indexOf(frame.levels.reduce(math.max));
    final bass = await next(SignalState.live);
    if (spectrum == 'mpv') {
      // The first note must not wait for the full 850 ms queue to drain.
      final pts = double.parse(await first.getProperty('audio-pts'));
      expect(pts, lessThan(.6));
    }
    expect(peak(bass), lessThan(9));
    expect(bass.wave.any((amp) => amp.abs() > .04), isTrue);
    expect(await first.getProperty('af'), isEmpty);
    await engine.pause();
    expect((await next(SignalState.quiet)).levels, isEmpty);
    await engine.seek(const Duration(milliseconds: 2600));
    await engine.play();
    expect(peak(await next(SignalState.live)), lessThan(9));
    await engine.setVolume(0);
    await next(SignalState.quiet);
    await engine.setVolume(.8);
    expect(peak(await next(SignalState.live)), lessThan(9));
    expect(await engine.preloadNext(high.uri, analysisUri: low.uri), isTrue);
    expect(peak(await next(SignalState.live)), lessThan(9));
    expect(await engine.crossfadeToPreloaded(const Duration(milliseconds: 300)),
        isA<EngineSuccess>());
    await engine.visualizerFrames
        .firstWhere((f) => f.state == SignalState.live && peak(f) > 28)
        .timeout(const Duration(seconds: 4));
    expect(await second.getProperty('af'), isEmpty);
    await engine.stop();
    await next(SignalState.idle);
  }, skip: libmpv == null || spectrum == null);

  test('native point preview keeps the saved path and reuses the filter',
      () async {
    MediaKit.ensureInitialized(libmpv: libmpv);
    final temp = await Directory.systemTemp.createTemp('bloomee_preview_test_');
    addTearDown(() => temp.delete(recursive: true));
    final song = File('${temp.path}/song.wav');
    await song.writeAsBytes(_wave(220));
    final a = Player();
    final b = Player();
    final engine = PlayerEngine(playerA: a, playerB: b);
    addTearDown(engine.dispose);
    final first = a.platform as NativePlayer;
    final second = b.platform as NativePlayer;
    await first.setProperty('ao', 'null');
    await second.setProperty('ao', 'null');
    final saved = PlaybackAudioSettings.defaults.copyWith(
      steamAudio: SteamAudioSettings.defaults.copyWith(
        enabled: true,
        mode: SteamAudioMode.sweep,
        periodSeconds: 12,
      ),
    );
    await engine.setPlaybackAudioSettings(saved);
    expect(await engine.openDirect(song.uri), isA<EngineSuccess>());
    await _waitForAudio(first);
    final original = await first.getProperty('af');
    await engine.setSteamAudioPreviewPoint(SteamAudioPoint.left);
    final preview = await first.getProperty('af');
    expect(preview, contains('@bloomee-steam-preview:bloomee-steam-audio'));
    expect(preview, contains('points=%5%-90/0:preview=yes'));
    expect(await second.getProperty('af'), preview);

    await Future.wait([
      engine.setSteamAudioPreviewPoint(SteamAudioPoint.front),
      engine.setSteamAudioPreviewPoint(SteamAudioPoint.above),
      engine.setSteamAudioPreviewPoint(SteamAudioPoint.right),
    ]);
    expect(await first.getProperty('af'), preview);
    expect(engine.playbackAudioSettings, saved);
    await engine.setSteamAudioPreviewPoint(null);
    expect(await first.getProperty('af'), original);
    expect(await second.getProperty('af'), original);
    expect(engine.playbackAudioSettings, saved);
  }, skip: libmpv == null || !steamExpected);

  test('native decks retain speed and supported effects through crossfade',
      () async {
    MediaKit.ensureInitialized(libmpv: libmpv);
    final temp = await Directory.systemTemp.createTemp('bloomee_audio_test_');
    addTearDown(() => temp.delete(recursive: true));
    final first = File('${temp.path}/first.wav');
    final second = File('${temp.path}/second.wav');
    await first.writeAsBytes(_wave(220));
    await second.writeAsBytes(_wave(330));

    final a = Player();
    final b = Player();
    final engine = PlayerEngine(playerA: a, playerB: b);
    addTearDown(engine.dispose);
    final aNative = a.platform as NativePlayer;
    final bNative = b.platform as NativePlayer;
    for (final native in [aNative, bNative]) {
      await native.setProperty('ao', 'null');
    }

    final configs = PlaybackAudioSettings.defaults.copyWith(
      steamAudio: SteamAudioSettings.defaults.copyWith(enabled: steamExpected),
      speed: 1.5,
      preGainDb: -6,
      floatProcessing: true,
      oversampling: AudioOversampling.x4,
      reverb: ReverbPreset.cathedral,
      stereoWidthEnabled: true,
      stereoWidth: 65,
      crossfeed: CrossfeedPreset.bs2bStrong,
      dynamicBass: true,
      bassGainDb: 7,
      compressor: true,
      viper: ViperAudioSettings.defaults
          .withEnabled(ViperEffect.differential, true)
          .withEnabled(ViperEffect.tube, true)
          .withEnabled(ViperEffect.limiter, true)
          .withValue(ViperEffect.limiter, ViperControl.limiterCeiling, -60),
    );
    if (effectsExpected) {
      await engine.setEqualizerBandGain(2, 3);
      await engine.setEqualizerEnabled(true);
    }
    await engine.setPlaybackAudioSettings(configs);
    expect(engine.audioEffectsAvailable, effectsExpected);
    if (steamExpected) expect(engine.steamAudioAvailable, isTrue);
    expect(engine.floatProcessingAvailable, isTrue);
    if (Platform.environment['BLOOMEE_TEST_LIBMPV_EXPANDED'] == '1') {
      expect(engine.expandedViperAvailable, isTrue);
      expect(engine.preGainAvailable, isTrue);
    }
    if (Platform.environment['BLOOMEE_TEST_LIBMPV_OVERSAMPLING'] == '1') {
      expect(engine.oversamplingAvailable, isTrue);
    }

    expect(await engine.openDirect(first.uri), isA<EngineSuccess>());
    expect(await engine.preloadNext(second.uri), isTrue);
    await _waitForAudio(aNative);
    await _waitForAudio(bNative);
    for (final native in [aNative, bNative]) {
      expect(double.parse(await native.getProperty('speed')), 1.5);
      final af = await native.getProperty('af');
      if (steamExpected) expect(af, contains('bloomee-steam-audio=period=8'));
      expect(
          af,
          engine.oversamplingAvailable
              ? contains(';34/4')
              : isNot(contains(';34/4')));
      const format = 'format=format=floatp';
      expect(af, anyOf(format, startsWith('$format,')));
      const gain = 'volume=volume=-6dB:precision=float';
      if (engine.preGainAvailable) {
        expect(af, matches('^$format,lavfi=graph=%[0-9]+%$gain'));
      }
      expect(
          af,
          effectsExpected
              ? allOf(
                  contains('scaletempo2,bloomee-dsp='),
                  contains('equalizer='),
                  contains('width=65:crossfeed=2:bassdb='),
                  contains('bassdb=7:compress=45:response=220'),
                  contains('7/0/100'),
                  engine.expandedViperAvailable
                      ? contains('12/0/-60/600/0')
                      : isNot(contains('12/0/-60/600/0')))
              : (engine.preGainAvailable
                  ? isNot(contains('bloomee-dsp='))
                  : format));
    }

    expect(await engine.crossfadeToPreloaded(const Duration(milliseconds: 300)),
        isA<EngineSuccess>());
    await engine.setSpeed(0.75);
    expect(engine.speed, 0.75);
    expect(double.parse(await aNative.getProperty('speed')), 0.75);
    expect(double.parse(await bNative.getProperty('speed')), 0.75);
    await engine.pause();
    expect(await bNative.getProperty('pause'), 'yes');
    await engine.seek(const Duration(seconds: 2));
    for (var i = 0; i < 50; i++) {
      final position = double.tryParse(await bNative.getProperty('time-pos'));
      if (position != null && (position - 2).abs() < 0.1) break;
      if (i == 49) fail('The active deck did not seek to 2 seconds');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await engine.play();
    expect(await bNative.getProperty('pause'), 'no');
    if (!effectsExpected) {
      await engine.setPlaybackAudioSettings(PlaybackAudioSettings.defaults);
      expect(await aNative.getProperty('af'), isEmpty);
      expect(await bNative.getProperty('af'), isEmpty);
      return;
    }

    await engine.setEqualizerEnabled(false);
    final afterEqToggle = await bNative.getProperty('af');
    expect(afterEqToggle, contains('bloomee-dsp='));
    expect(afterEqToggle, isNot(contains('equalizer=')));
    if (engine.preGainAvailable) {
      expect(afterEqToggle, contains('volume=volume=-6dB:precision=float'));
    }
    await engine
        .setPlaybackAudioSettings(PlaybackAudioSettings.defaults.copyWith(
      speed: 0.75,
      stereoWidthEnabled: true,
      stereoWidth: 45,
    ));
    expect(await bNative.getProperty('af'),
        contains('width=45:crossfeed=0:bassdb='));
    await _waitForAudio(bNative);
    await engine.setPlaybackAudioSettings(PlaybackAudioSettings.defaults);
    expect(await aNative.getProperty('af'), isEmpty);
    expect(await bNative.getProperty('af'), isEmpty);
  },
      skip: libmpv == null
          ? 'Set BLOOMEE_TEST_LIBMPV to a local mpv library'
          : false);

  test(
      'same-track handoff takes the latest seek and pause and holds its file lease',
      () async {
    MediaKit.ensureInitialized(libmpv: libmpv);
    final dir = await Directory.systemTemp.createTemp('bloomee_replace_audio_');
    addTearDown(() => dir.delete(recursive: true));
    final original = await File.fromUri(dir.uri.resolve('original.wav'))
        .writeAsBytes(_wave(220));
    final stem = await File.fromUri(dir.uri.resolve('alternative.wav'))
        .writeAsBytes(_wave(330));
    final a = Player();
    final b = Player();
    final engine = PlayerEngine(playerA: a, playerB: b);
    addTearDown(engine.dispose);
    final first = a.platform as NativePlayer;
    final second = b.platform as NativePlayer;
    for (final native in [first, second]) {
      await native.setProperty('ao', 'null');
    }
    await engine.setSpeed(0.8);
    await engine.setLoopMode(LoopMode.one);
    expect(await engine.openDirect(original.uri), isA<EngineSuccess>());
    await _waitForAudio(first);

    var releases = 0;
    var completions = 0;
    var handoffs = 0;
    final subscription = engine.completionStream.listen((_) => completions++);
    addTearDown(subscription.cancel);
    final switchSource = engine.replaceCurrentSource(
      stem.uri,
      isCurrent: () => true,
      release: () async {
        releases++;
      },
      onHandoff: () => handoffs++,
    );
    await engine.seek(const Duration(milliseconds: 3180));
    await engine.pause();
    expect(await switchSource, isA<EngineSuccess>());
    expect(handoffs, 1);
    expect((engine.position.inMilliseconds - 3180).abs(), lessThan(175));
    expect(await second.getProperty('pause'), 'yes');
    expect(engine.playing, isFalse);
    expect(engine.loopMode, LoopMode.one);
    expect(double.parse(await second.getProperty('speed')), 0.8);
    expect(completions, 0);
    expect(releases, 0);

    final wrong = engine.replaceCurrentSource(
      original.uri,
      isCurrent: () => false,
      onHandoff: () => handoffs++,
    );
    expect(await wrong, isA<EngineCanceled>());
    expect(handoffs, 1);
    expect(releases, 0);
    expect(
        await engine.replaceCurrentSource(original.uri, isCurrent: () => true),
        isA<EngineSuccess>());
    expect((engine.position.inMilliseconds - 3180).abs(), lessThan(175));
    await engine.stop();
    expect(releases, 1);
    expect(
        await engine.replaceCurrentSource(stem.uri,
            isCurrent: () => true,
            recoveryPosition: const Duration(seconds: 2)),
        isA<EngineSuccess>());
    expect(engine.playing, isFalse);
    expect((engine.position.inMilliseconds - 2000).abs(), lessThan(175));
  },
      skip: libmpv == null
          ? 'Set BLOOMEE_TEST_LIBMPV to a local mpv library'
          : false);

  group('linked iOS folder playback', () {
    const linked = IosMusicReference(
        IosMusicKind.folder, ['bookmark', 'Album', 'Original + #.wav']);
    late Directory dir;
    late File original;
    late File instrumental;
    late PlayerEngine engine;
    late NativePlayer first;
    late Set<String> tokens;
    late Completer<void> initialRelease;
    late FutureOr<String> Function() acquirePath;

    setUp(() async {
      MediaKit.ensureInitialized(libmpv: libmpv);
      dir = await Directory.systemTemp.createTemp('bloomee_ios_handoff_');
      final temp = dir;
      addTearDown(() => temp.delete(recursive: true));
      original = await File.fromUri(temp.uri.resolve('original.wav'))
          .writeAsBytes(_wave(220));
      instrumental = await File.fromUri(temp.uri.resolve('instrumental.wav'))
          .writeAsBytes(_wave(330));
      tokens = <String>{};
      var issued = 0;
      initialRelease = Completer<void>();
      acquirePath = () => original.path;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(IosMusicLibrary.channel, (call) async {
        switch (call.method) {
          case 'acquirePlayback':
            expect(call.arguments, {'uri': linked.uri.toString()});
            final path = await acquirePath();
            final token = '${++issued}';
            tokens.add(token);
            return {'path': path, 'token': token};
          case 'releaseAccess':
            final token = (call.arguments as Map)['token'] as String;
            expect(tokens.remove(token), isTrue);
            if (token == '1') initialRelease.complete();
            return null;
          default:
            throw MissingPluginException(call.method);
        }
      });
      addTearDown(() =>
          messenger.setMockMethodCallHandler(IosMusicLibrary.channel, null));
      final a = Player();
      final b = Player();
      engine = PlayerEngine(playerA: a, playerB: b, iosSources: true);
      addTearDown(engine.dispose);
      first = a.platform as NativePlayer;
      for (final player in [a, b]) {
        await (player.platform as NativePlayer).setProperty('ao', 'null');
      }
    });

    test('system Music requests only the playing session and respects silence',
        () async {
      const system = IosMusicReference(IosMusicKind.system, ['42']);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      int? session;
      var reads = 0;
      messenger.setMockMethodCallHandler(IosPlayback.channel, (call) async {
        final args = call.arguments as Map;
        if (call.method == 'open') {
          session = args['session'] as int;
          return {
            'session': session,
            'position': 2100,
            'duration': 6000,
            'buffered': 6000,
            'playing': true,
            'rate': 1.0
          };
        }
        if (call.method == 'spectrum') {
          expect(args['session'], session);
          expect(args['startMs'], 2000);
          reads++;
          final bytes = Uint8List(VisualizerFrame.byteCount * 80);
          for (int i = 0; i < 80; i++) {
            final offset = i * VisualizerFrame.byteCount;
            bytes[offset + 12] = 210;
            bytes.fillRange(
                offset + 48, offset + VisualizerFrame.byteCount, 128);
          }
          return bytes;
        }
        return null;
      });
      addTearDown(
          () => messenger.setMockMethodCallHandler(IosPlayback.channel, null));
      expect(await engine.openDirect(system.uri), isA<EngineSuccess>());
      expect(reads, 0);
      final frame = await engine.visualizerFrames
          .firstWhere((f) => f.state == SignalState.live)
          .timeout(const Duration(seconds: 3));
      expect(frame.levels[12], greaterThan(.5));
      expect(reads, 1);
      await engine.setVolume(0);
      expect((await engine.visualizerFrames.first).state, SignalState.quiet);
      expect(reads, 1);
      await engine.stop();
    });

    test('applies Steam Audio to a linked file and bypasses system Music',
        () async {
      const system = IosMusicReference(IosMusicKind.system, ['42']);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var systemOpens = 0;
      messenger.setMockMethodCallHandler(IosPlayback.channel, (call) async {
        if (call.method == 'close') return null;
        expect(call.method, 'open');
        final args = call.arguments as Map;
        expect(args['uri'], system.uri.toString());
        systemOpens++;
        return {
          'session': args['session'],
          'position': 0,
          'duration': 6000,
          'buffered': 6000,
          'playing': false,
          'rate': 0.0,
        };
      });
      addTearDown(
          () => messenger.setMockMethodCallHandler(IosPlayback.channel, null));
      final settings = PlaybackAudioSettings.defaults.copyWith(
        steamAudio: SteamAudioSettings.defaults.copyWith(
          enabled: true,
          mode: SteamAudioMode.custom,
          periodSeconds: 7,
        ),
      );
      await engine.setPlaybackAudioSettings(settings);

      Future<void> expectLinkedFile() async {
        expect(await engine.openDirect(linked.uri), isA<EngineSuccess>());
        await _waitForAudio(first);
        expect(tokens, hasLength(1));
        expect(
            engine.steamAudioAvailability,
            steamExpected
                ? SteamAudioAvailability.available
                : SteamAudioAvailability.unsupportedRuntime);
        expect(await first.getProperty('af'),
            steamExpected ? contains('bloomee-steam-audio=period=7') : isEmpty);
      }

      await expectLinkedFile();
      expect(systemOpens, 0);
      expect(await engine.openDirect(system.uri, autoPlay: false),
          isA<EngineSuccess>());
      expect(systemOpens, 1);
      expect(tokens, isEmpty);
      expect(
          engine.steamAudioAvailability,
          steamExpected
              ? SteamAudioAvailability.systemMusic
              : SteamAudioAvailability.unsupportedRuntime);
      expect(engine.playbackAudioSettings, settings);
      await expectLinkedFile();
      expect(systemOpens, 1);
    });

    test('returns from instrumental to the original at the same position',
        () async {
      expect(await engine.openDirect(linked.uri), isA<EngineSuccess>());
      await _waitForAudio(first);
      expect(tokens, {'1'});
      expect(
          await engine.replaceCurrentSource(instrumental.uri,
              isCurrent: () => true),
          isA<EngineSuccess>());
      await initialRelease.future.timeout(const Duration(seconds: 3));
      expect(tokens, isEmpty);

      const position = Duration(seconds: 2);
      await engine.seek(position);
      await engine.positionStream
          .firstWhere((value) => (value - position).inMilliseconds.abs() < 150)
          .timeout(const Duration(seconds: 3));
      final result =
          await engine.replaceCurrentSource(linked.uri, isCurrent: () => true);
      expect(result, isA<EngineSuccess>(),
          reason: result is EngineFailure ? result.error.toString() : null);
      expect((engine.position - position).inMilliseconds.abs(), lessThan(300));
      expect(await first.getProperty('pause'), 'no');
      expect(tokens, {'2'});

      await engine.stop();
      expect(tokens, isEmpty);
    });

    test('releases late access when a switch back to the original is canceled',
        () async {
      expect(await engine.openDirect(instrumental.uri), isA<EngineSuccess>());
      await _waitForAudio(first);
      final acquiring = Completer<void>();
      final path = Completer<String>();
      acquirePath = () {
        acquiring.complete();
        return path.future;
      };
      var current = true;
      final result =
          engine.replaceCurrentSource(linked.uri, isCurrent: () => current);
      await acquiring.future.timeout(const Duration(seconds: 3));
      current = false;
      path.complete(original.path);

      expect(await result, isA<EngineCanceled>());
      expect(tokens, isEmpty);
      expect(await first.getProperty('pause'), 'no');
    });

    test(
        'keeps playing instrumental and releases access when the original fails',
        () async {
      expect(await engine.openDirect(instrumental.uri), isA<EngineSuccess>());
      await _waitForAudio(first);
      acquirePath = () => dir.uri.resolve('missing.wav').toFilePath();

      expect(
          await engine.replaceCurrentSource(linked.uri, isCurrent: () => true),
          isA<EngineFailure>());
      expect(initialRelease.isCompleted, isTrue);
      expect(tokens, isEmpty);
      expect(await first.getProperty('pause'), 'no');
    });
  },
      skip: libmpv == null
          ? 'Set BLOOMEE_TEST_LIBMPV to a local mpv library'
          : false);

  test('standby is not activated by an obsolete source identity', () async {
    MediaKit.ensureInitialized(libmpv: libmpv);
    final dir = await Directory.systemTemp.createTemp('bloomee_preload_key_');
    addTearDown(() => dir.delete(recursive: true));
    final file = await File.fromUri(dir.uri.resolve('standby.wav'))
        .writeAsBytes(_wave(440));
    final engine = PlayerEngine();
    addTearDown(engine.dispose);
    const fresh = ('track', 'instrumental', 'revision2', 17);
    var releases = 0;
    expect(
        await engine.preloadNext(file.uri, identity: fresh, release: () async {
          releases++;
        }),
        isTrue);
    expect(engine.preloadMatches(fresh), isTrue);
    expect(
        await engine.activatePreloaded(
            autoPlay: false,
            identity: ('track', 'instrumental', 'revision1', 16)),
        isA<EngineCanceled>());
    expect(releases, 0);
    expect(await engine.activatePreloaded(autoPlay: false, identity: fresh),
        isA<EngineSuccess>());
    await engine.stop();
    expect(releases, 1);
  },
      skip: libmpv == null
          ? 'Set BLOOMEE_TEST_LIBMPV to a local mpv library'
          : false);
}

Future<void> _waitForAudio(NativePlayer player) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (await player.getProperty('audio-out-params/channel-count') == '2') {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  fail('mpv did not initialize stereo audio');
}

Uint8List _wave(int frequency) {
  const rate = 44100;
  const duration = 6;
  const dataSize = rate * duration * 4;
  final bytes = ByteData(44 + dataSize);
  void writeTag(int offset, String tag) {
    for (var index = 0; index < tag.length; index++) {
      bytes.setUint8(offset + index, tag.codeUnitAt(index));
    }
  }

  writeTag(0, 'RIFF');
  bytes.setUint32(4, 36 + dataSize, Endian.little);
  writeTag(8, 'WAVEfmt ');
  bytes.setUint32(16, 16, Endian.little);
  bytes.setUint16(20, 1, Endian.little);
  bytes.setUint16(22, 2, Endian.little);
  bytes.setUint32(24, rate, Endian.little);
  bytes.setUint32(28, rate * 4, Endian.little);
  bytes.setUint16(32, 4, Endian.little);
  bytes.setUint16(34, 16, Endian.little);
  writeTag(36, 'data');
  bytes.setUint32(40, dataSize, Endian.little);
  for (var index = 0; index < rate * duration; index++) {
    final phase = 2 * math.pi * index * frequency / rate;
    bytes.setInt16(
        44 + index * 4, (4000 * math.sin(phase)).round(), Endian.little);
    bytes.setInt16(
        46 + index * 4, (4000 * math.cos(phase)).round(), Endian.little);
  }
  return bytes.buffer.asUint8List();
}
