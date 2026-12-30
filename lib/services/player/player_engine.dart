import 'dart:async';
import 'dart:developer';
import 'dart:io';

import 'package:Bloomee/core/constants/app_brand.dart';
import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/core/models/steam_audio_settings.dart';
import 'package:Bloomee/core/models/visualizer_frame.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/ios_music_library.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:media_kit/media_kit.dart';
import 'package:rxdart/rxdart.dart';

import 'audio_output.dart';
import 'package:Bloomee/repository/bloomee/settings_repository.dart';
import 'deck_mixer.dart';
import 'playback_slice.dart';
import 'music_haptics.dart';
import 'package:Bloomee/utils/performance_probe.dart';
import 'ios_playback.dart';
import 'local_playback_uri.dart';
import 'playback_audio_filters.dart';
import 'steam_audio_hrtf_library.dart';
import 'visualizer_audio.dart';

enum EngineState { idle, loading, buffering, ready, completed, error }

/// Coherent transport state for visual playback consumers.
///
/// Native backends may update their playing and buffering properties in
/// separate callbacks. The engine publishes this value after the current
/// synchronous update batch so controls do not observe a half-updated pair.
class EngineUiSnapshot {
  final EngineState state;
  final bool playing;
  final Duration position;
  final Duration duration;
  final Duration buffered;

  const EngineUiSnapshot({
    required this.state,
    required this.playing,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.buffered = Duration.zero,
  });

  @override
  bool operator ==(Object other) =>
      other is EngineUiSnapshot &&
      other.state == state &&
      other.playing == playing &&
      other.position == position &&
      other.duration == duration &&
      other.buffered == buffered;

  @override
  int get hashCode => Object.hash(state, playing, position, duration, buffered);
}

enum SteamAudioAvailability {
  checking,
  unsupportedRuntime,
  systemMusic,
  bypassedOutput,
  available
}

enum LoopMode {
  off,
  one,
  all;

  LoopMode get next => switch (this) {
        off => all,
        all => one,
        one => off,
      };
}

sealed class EngineResult {}

class EngineSuccess extends EngineResult {}

class EngineFailure extends EngineResult {
  final Object error;
  EngineFailure(this.error);
}

class EngineCanceled extends EngineResult {}

typedef ReleasePlaybackSource = Future<void> Function();

/// Filters clock samples before they reach playback consumers.
///
/// A playing native deck cannot legitimately move backwards between adjacent
/// samples unless a seek or a deck switch is in progress. Native backends can
/// still deliver a stale sample from the previous polling interval, so short
/// backwards corrections are ignored. Large backwards jumps remain available
/// for recovery paths and are handled by the existing completion and switch
/// state machines.
@visibleForTesting
bool acceptNativePositionSample({
  required Duration previous,
  required Duration next,
  required bool playing,
  required bool seeking,
  required bool switchingTrack,
}) {
  if (next == previous) return false;
  if (next > previous || !playing || seeking || switchingTrack) return true;
  return previous - next > const Duration(milliseconds: 600);
}

/// Resolves the transport state that should be shown by playback controls.
///
/// Native decks can briefly report `playing = false` while they refill a
/// buffer or while a new active deck is being handed off. Keep the existing
/// visual playing state during that window when the user's play intent is
/// still active. Explicit pause, stop, completion and error states always win.
@visibleForTesting
bool resolveVisualPlaying({
  required bool nativePlaying,
  required bool previousVisualPlaying,
  required bool playIntent,
  required bool hasMedia,
  required EngineState state,
}) {
  if (!hasMedia || !playIntent) return false;
  if (state == EngineState.idle ||
      state == EngineState.completed ||
      state == EngineState.error) {
    return false;
  }
  return nativePlaying || previousVisualPlaying;
}

class _SourceReplacement {
  bool frozen = false;
  Duration? seek;
  int seekEpoch = 0;
}

class _PreparedAudio {
  final Uri uri;
  final Uri? analysisUri;
  final Object identity;
  ReleasePlaybackSource? release;

  final PlaybackSlice? slice;

  _PreparedAudio(
      this.uri, this.analysisUri, this.identity, this.release, this.slice);

  ReleasePlaybackSource? takeRelease() {
    final callback = release;
    release = null;
    return callback;
  }
}

class EqualizerBand {
  final double centerFrequency;
  double gain;
  EqualizerBand(this.centerFrequency, {this.gain = 0.0});
}

class PlayerEngine {
  static const double _eqMinGainDb = -15.0;
  static const double _eqMaxGainDb = 15.0;

  late final Player _playerA;
  late final Player _playerB;
  final bool _iosSources;

  /// Phones use the OS media volume. Deck fades and focus are still separate.
  final bool supportsAppVolume;
  bool _aIsActive = true;
  bool _disposed = false;

  Player get _active => _aIsActive ? _playerA : _playerB;
  Player get _standby => _aIsActive ? _playerB : _playerA;

  late final BehaviorSubject<Player> _activePlayerSubject;

  Duration crossfadeDuration = Duration.zero;

  late final DeckMixer _mixer;
  late final AudioOutput audioOutput;
  final _slices = <Player, PlaybackSlice>{};
  final _outputChanges = StreamController<void>.broadcast();
  Stream<void> get outputChanges => _outputChanges.stream;
  final _crossfades = StreamController<Object>.broadcast();
  Stream<Object> get crossfadeOpportunities => _crossfades.stream;
  bool get allowsOverlap =>
      audioOutput.allowsOverlap && !audioOutput.bypassProcessing;
  double get unmutedVolume => _mixer.unmutedVolume;

  int _generation = 0;
  bool get _isTransitioning => _mixer.fading;
  bool _crossfadeTriggered = false;
  bool _suppressIdleUntilMediaLoads = false;

  _PreparedAudio? _pendingPreload;
  _PreparedAudio? _preloaded;

  LoopMode _loopMode = LoopMode.off;
  double get _userVolume => _mixer.level;
  bool _hasMedia = false;
  bool _playIntent = false;
  _SourceReplacement? _replacement;
  final _sourceReleases = <Player, ReleasePlaybackSource>{};
  IosPlayback? _iosPlayback;
  final _iosAccess = <Player, IosMusicFileAccess>{};
  final _spectrum = <Player, DeckSpectrum>{};
  DeckSpectrum? _iosSpectrum;
  bool _nativeSpectrum = false;
  late final _visualizer = VisualizerFeed(
    () => Rx.combineLatest3(stateStream, playingStream, volumeStream,
        (EngineState state, bool playing, double volume) {
      if (state == EngineState.idle || state == EngineState.error) {
        return SignalState.idle;
      }
      if (state == EngineState.loading || state == EngineState.buffering) {
        return SignalState.acquiring;
      }
      return state == EngineState.ready && playing && volume > 0
          ? SignalState.live
          : SignalState.quiet;
    }).distinct(),
    _readVisualizer,
  );

  Stream<VisualizerFrame> get visualizerFrames => _visualizer.frames;

  Future<VisualizerFrame> _readVisualizer() async {
    const quiet = VisualizerFrame(SignalState.quiet);
    if (_disposed ||
        !_hasMedia ||
        !_playIntent ||
        _userVolume <= 0 ||
        _switchingTrack ||
        _seeking ||
        _replacement?.frozen == true) {
      return quiet;
    }
    final generation = _generation;
    final seek = _seekEpoch;
    final signals = <DeckSignal>[];
    var unavailable = false;
    if (_iosSpectrum case final ios?) {
      final signal = await ios.read(position, _iosPlaybackRate, _userVolume);
      if (signal != null) signals.add(signal);
      unavailable = ios.unavailable;
    } else {
      for (final player in [_active, if (_isTransitioning) _standby]) {
        final feed = _spectrum[player];
        final state = player.state;
        if (feed == null || !state.playing || state.buffering) continue;
        // Match mpv's cubic crossfade while keeping levels legible at low
        // listening volumes. Source PCM is upstream of the master fader.
        final fade = (state.volume / (100 * _userVolume)).clamp(0.0, 1.0);
        final signal = await feed.read(
            state.position, state.rate, fade * fade * fade * _userVolume);
        if (signal != null) signals.add(signal);
        unavailable |= feed.unavailable;
      }
    }
    if (_disposed ||
        generation != _generation ||
        seek != _seekEpoch ||
        !_playIntent ||
        _userVolume <= 0) {
      return quiet;
    }
    if (signals.isEmpty) {
      return VisualizerFrame(
          unavailable ? SignalState.unavailable : SignalState.acquiring);
    }
    return mixDeckSignals(signals);
  }

  void _primeSpectrum(Player deck) {
    final native = deck.platform;
    if (_nativeSpectrum && native is NativePlayer && _visualizer.hasListener) {
      // media_kit can fill the entire output queue before playback begins.
      // Arm the tap before load/seek/resume, without awaiting a meter request.
      native
          .getProperty(DeckSpectrum.property, waitForInitialization: false)
          .ignore();
    }
  }

  Future<void> _playDeck(Player deck) {
    _primeSpectrum(deck);
    return deck.play();
  }

  Duration _relative(Player deck, Duration value) =>
      _slices[deck]?.relative(value) ?? value;

  Duration _duration(Player deck) =>
      _slices[deck]?.length ?? deck.state.duration;

  Future<void> _openDeck(Player deck, Uri uri,
      {required bool play,
      Duration? start,
      PlaybackSlice? slice,
      required bool Function() current}) async {
    await audioOutput.beforeOpen(deck);
    if (!current()) return;
    _slices.remove(deck);
    if (slice != null) {
      _slices[deck] = slice;
      start = slice.start + _clampSeek(start ?? Duration.zero, slice.length);
    }
    final platform = deck.platform;
    _spectrum[deck] = _nativeSpectrum && platform is NativePlayer
        ? DeckSpectrum.mpv(platform)
        : DeckSpectrum.file(uri);
    _primeSpectrum(deck);
    await deck.open(Media(uri.toString(), start: start, end: slice?.end),
        play: play);
  }

  Future<void> _beforeOutputChange() async {
    if (_disposed || _switchingTrack || _replacement != null) {
      throw StateError('Audio source change in progress');
    }
    _mixer.cancel();
    _crossfadeTriggered = false;
    await clearPreload();
    if (!_disposed) await _mixer.restore(_active);
  }

  Future<void> _afterOutputChange() => _queueAudioUpdate(() async {
        if (audioOutput.bypassProcessing) _steamAudioPreviewPoint = null;
        await _applyAudioFilters(playbackAudioSettings);
        await Future.wait([_playerA.setRate(speed), _playerB.setRate(speed)]);
        if (_disposed) return;
        _updateAudioEffectsAvailability();
        _audioSettings.add(playbackAudioSettings);
        _outputChanges.add(null);
      });

  void restoreProgress(Duration position, Duration duration) {
    if (_disposed || _hasMedia || state != EngineState.idle) return;
    _positionSubject.add(position);
    _durationSubject.add(duration);
    _scheduleUiSnapshot();
  }

  double _iosPlaybackRate = 0;
  bool _iosOpening = false;
  var _preloadGeneration = 0;
  final _musicHaptics = MusicHaptics();
  Uri? _nextHapticSource;
  final BehaviorSubject<MusicHapticsConfig> _musicHapticsConfigSubject =
      BehaviorSubject.seeded(MusicHapticsConfig.defaults);
  bool _hapticsPauseRequested = false;
  int _seekEpoch = 0;
  bool _seeking = false;

  /// Last diagnostic per player. It is terminal only if playback unloads.
  final Map<Player, String> _nativeDiagnostics = {};
  Duration _lastPlaybackPosition = Duration.zero;

  /// A switch to the preloaded track is in flight. Until the players are
  /// swapped, positions from the outgoing player must not become the
  /// recovery position: a failure now belongs to the incoming track.
  bool _switchingTrack = false;

  /// Native EOF can reset the reported position before notifying completion.
  Duration get recoveryPosition => _lastPlaybackPosition;

  final BehaviorSubject<EngineState> _stateSubject =
      BehaviorSubject.seeded(EngineState.idle);
  final BehaviorSubject<bool> _playingSubject = BehaviorSubject.seeded(false);
  final BehaviorSubject<EngineUiSnapshot> _uiSnapshotSubject =
      BehaviorSubject.seeded(
          const EngineUiSnapshot(state: EngineState.idle, playing: false));
  bool _uiSnapshotScheduled = false;
  final BehaviorSubject<Duration> _positionSubject =
      BehaviorSubject.seeded(Duration.zero);
  final BehaviorSubject<Duration> _durationSubject =
      BehaviorSubject.seeded(Duration.zero);
  final BehaviorSubject<Duration> _bufferedSubject =
      BehaviorSubject.seeded(Duration.zero);
  final BehaviorSubject<double> _volumeSubject = BehaviorSubject.seeded(1.0);
  final _audioSettings = BehaviorSubject.seeded(PlaybackAudioSettings.defaults);
  final _audioEffectsAvailable = BehaviorSubject.seeded(false);
  final _steamAudioAvailability =
      BehaviorSubject.seeded(SteamAudioAvailability.checking);
  PlaybackDspSupport _dspSupport = PlaybackDspSupport.none;
  bool _nativePreGainAvailable = false;
  bool? _nativeSteamAudioAvailable;
  bool _nativeSteamAudioPreviewAvailable = false;
  bool _nativeSteamAudioAdvancedAvailable = false;
  bool _nativeSteamAudioSourceControlsAvailable = false;
  final SteamAudioHrtfLibrary steamAudioHrtfLibrary;
  SteamAudioPoint? _steamAudioPreviewPoint;
  Future<void>? _steamAudioPreviewUpdate;
  bool get _bloomeeDspAvailable => _dspSupport != PlaybackDspSupport.none;
  bool get expandedViperAvailable =>
      _dspSupport.index >= PlaybackDspSupport.expanded.index;
  bool get _supportsOversampling =>
      _dspSupport.index >= PlaybackDspSupport.oversampling.index;
  bool get catalogEffectsAvailable =>
      _iosPlayback == null && _dspSupport == PlaybackDspSupport.catalog;
  bool get oversamplingAvailable =>
      _iosPlayback == null && _supportsOversampling;
  bool get preGainAvailable => _iosPlayback == null && _nativePreGainAvailable;
  bool get floatProcessingAvailable =>
      _iosPlayback == null &&
      _playerA.platform is NativePlayer &&
      _playerB.platform is NativePlayer;
  Future<void> _audioUpdate = Future.value();
  final _appliedAudioFilters = <Player, ({String graph, bool livePreview})>{};

  final StreamController<void> _completionController =
      StreamController<void>.broadcast();
  final StreamController<String> _errorController =
      StreamController<String>.broadcast();

  late final List<StreamSubscription> _subs;
  late final Future<void> _nativeConfiguration;

  bool _eqEnabled = false;
  final List<EqualizerBand> _eqBands = [
    EqualizerBand(32),
    EqualizerBand(64),
    EqualizerBand(125),
    EqualizerBand(250),
    EqualizerBand(500),
    EqualizerBand(1000),
    EqualizerBand(2000),
    EqualizerBand(4000),
    EqualizerBand(8000),
    EqualizerBand(16000),
  ];
  static const Duration _eqApplyDebounce = Duration(milliseconds: 180);
  Timer? _eqApplyDebounceTimer;

  // FIX L-01: Reactive EQ streams so EqualizerView can subscribe and stay
  // in sync even if EQ state changes from outside the view (settings restore,
  // revive, eqSource toggle).
  final BehaviorSubject<bool> _eqEnabledSubject = BehaviorSubject.seeded(false);
  final BehaviorSubject<List<double>> _eqBandGainsSubject =
      BehaviorSubject.seeded(List.filled(10, 0.0));

  Stream<bool> get equalizerEnabledStream => _eqEnabledSubject.stream;
  Stream<List<double>> get equalizerBandGainsStream =>
      _eqBandGainsSubject.stream;

  PlayerEngine({
    Player? playerA,
    Player? playerB,
    SettingsRepository? outputSettings,
    SteamAudioHrtfLibrary? steamAudioHrtfLibrary,
    @visibleForTesting bool? iosSources,
    @visibleForTesting bool? supportsAppVolume,
  })  : steamAudioHrtfLibrary =
            steamAudioHrtfLibrary ?? SteamAudioHrtfLibrary(),
        _iosSources = iosSources ?? Platform.isIOS,
        supportsAppVolume =
            supportsAppVolume ?? !(Platform.isIOS || Platform.isAndroid) {
    _playerA = playerA ??
        Player(
            configuration: const PlayerConfiguration(
                title: AppBrand.name, bufferSize: 4 * 1024 * 1024));
    _playerB = playerB ??
        Player(
            configuration: const PlayerConfiguration(
                title: AppBrand.name, bufferSize: 4 * 1024 * 1024));

    _mixer = DeckMixer(_playerA, _playerB);
    audioOutput = AudioOutput(_playerA, _playerB,
        active: () => _active,
        settings: outputSettings,
        canChangeMode: () => !_hasMedia && state == EngineState.idle)
      ..onBeforeChange = _beforeOutputChange
      ..onAfterChange = _afterOutputChange;
    _nativeConfiguration = Future.wait([
      _configureNativePlayer(_playerA),
      _configureNativePlayer(_playerB),
    ])
        .then((supported) {
          _dspSupport = supported
              .map((player) => player.dsp)
              .reduce((a, b) => a.index < b.index ? a : b);
          _nativePreGainAvailable = supported.every((player) => player.preGain);
          _nativeSteamAudioAvailable =
              supported.every((player) => player.steamAudio);
          _nativeSteamAudioPreviewAvailable =
              supported.every((player) => player.steamAudioPreview);
          _nativeSteamAudioAdvancedAvailable =
              supported.every((player) => player.steamAudioAdvanced);
          _nativeSteamAudioSourceControlsAvailable =
              supported.every((player) => player.steamAudioSources);
        })
        .then((_) => audioOutput.initialize())
        .whenComplete(() {
          _nativeSteamAudioAvailable ??= false;
          if (!_disposed) _updateAudioEffectsAvailability();
        });

    _activePlayerSubject = BehaviorSubject.seeded(_playerA);
    _subs = _buildSubscriptions();
  }

  Future<
      ({
        PlaybackDspSupport dsp,
        bool preGain,
        bool steamAudio,
        bool steamAudioPreview,
        bool steamAudioAdvanced,
        bool steamAudioSources,
      })> _configureNativePlayer(Player player) async {
    if (player.platform is NativePlayer) {
      final native = player.platform as NativePlayer;
      await native.observeProperty('idle-active', (value) async {
        if (value == 'yes') _handleNativeIdle(player);
      });
      if (MusicHaptics.isAndroid) {
        try {
          // Keep explicit outputs (including the old emulator's null driver).
          // AudioTrack updates the output delay from playback timestamps;
          // OpenSL ES estimates it once when opening the audio device.
          if (await native.getProperty('options/ao') == 'opensles') {
            await native.setProperty('options/ao', 'audiotrack,opensles');
          }
        } catch (error, stack) {
          log('Could not prefer Android AudioTrack output',
              name: 'PlayerEngine', error: error, stackTrace: stack);
        }
      }
      try {
        await native.setProperty('audio-pitch-correction', 'yes');
        // Keep read-ahead in memory for local playback and the standby player.
        await native.setProperty('cache-on-disk', 'no');
        await native.setProperty('cache', 'auto');
        await native.setProperty('cache-secs', '20');
        await native.setProperty('demuxer-readahead-secs', '20');
        await native.setProperty('demuxer-max-bytes', '${4 * 1024 * 1024}');
        await native.setProperty('demuxer-max-back-bytes', '${1024 * 1024}');
        await native.setProperty('ytdl', 'no');
        await native.setProperty('load-unsafe-playlists', 'no');
      } catch (error, stack) {
        log('Could not configure native playback buffering',
            name: 'PlayerEngine', error: error, stackTrace: stack);
      }
      final version = await native.getProperty('mpv-version');
      if (identical(player, _playerA)) {
        // Both decks use the same libmpv. Stock runtimes have no output tap.
        _nativeSpectrum = (await native.getProperty('property-list'))
            .split(',')
            .contains(DeckSpectrum.property);
      }
      final steamAudio = await _checkAudioFilter(native, steamAudioFilterName);
      final steamAudioPreview = steamAudio &&
          await _checkAudioFilter(native, '$steamAudioFilterName=preview=yes');
      final steamAudioAdvanced = steamAudio &&
          await _checkAudioFilter(
              native, '$steamAudioFilterName=source-distance-cm=100');
      final steamAudioSources = steamAudioAdvanced &&
          await _checkAudioFilter(
              native, '$steamAudioFilterName=stereo-angle=60:sofa-file=probe');
      if (steamAudioPreview) {
        await native.observeProperty('audio-out-params', (value) async {
          if (!_disposed &&
              value.isNotEmpty &&
              _steamAudioPreviewPoint != null) {
            // A new audio output chain starts with the preview's first point.
            unawaited(_restoreNativePreviewPoint(player, native));
          }
        });
      }
      return (
        dsp: detectPlaybackDspSupport(version),
        preGain: await _checkAudioFilter(native, 'lavfi-volume'),
        steamAudio: steamAudio,
        steamAudioPreview: steamAudioPreview,
        steamAudioAdvanced: steamAudioAdvanced,
        steamAudioSources: steamAudioSources,
      );
    }
    return (
      dsp: PlaybackDspSupport.none,
      preGain: false,
      steamAudio: false,
      steamAudioPreview: false,
      steamAudioAdvanced: false,
      steamAudioSources: false,
    );
  }

  Future<bool> _checkAudioFilter(NativePlayer native, String name) async {
    if (_disposed) return false;
    // Check the named filter at option-parse time without activating it.
    // The generic lavfi graph defers validation until the first audio frame.
    const option = 'options/af';
    final probe = '!$name';
    try {
      final saved = await native.getProperty(option);
      final candidate = saved.isEmpty ? probe : '$saved,$probe';
      try {
        await native.setProperty(option, candidate);
        return await native.getProperty(option) == candidate;
      } finally {
        if (!_disposed) await native.setProperty(option, saved);
      }
    } catch (error, stack) {
      if (!_disposed) {
        log('Could not check native audio filter $name',
            name: 'PlayerEngine', error: error, stackTrace: stack);
      }
      return false;
    }
  }

  List<StreamSubscription> _buildSubscriptions() {
    return [
      if (Platform.isIOS)
        IosPlayback.events.listen(_handleIosPlayback, onError: (Object e) {
          if (_iosPlayback != null) _triggerEngineFailure(e.toString());
        }),
      _activePlayerSubject.switchMap((p) => p.stream.playing).listen((playing) {
        if (_iosPlayback != null || _replacement?.frozen == true) return;
        // mpv briefly reports `playing = false` while it refills its read
        // buffer. The user's playback intent is still active in that window,
        // so exposing the transient native value makes every play control
        // swap glyphs and restart its animation. Preserve the pause command,
        // but keep the visual playing state through buffering.
        final visualPlaying = resolveVisualPlaying(
          nativePlaying: playing,
          previousVisualPlaying: _playingSubject.value,
          playIntent: _playIntent,
          hasMedia: _hasMedia,
          state: state,
        );
        _setPlaying(visualPlaying);
        _scheduleUiSnapshot();
        _deriveState();
      }),
      _activePlayerSubject
          .switchMap(
              (p) => p.stream.position.map((value) => _relative(p, value)))
          .listen((pos) {
        // Stop/open can leave one final sample queued on the transport
        // stream. It belongs to the previous source and must not overwrite
        // the zeroed snapshot while the next source is loading.
        if (_iosPlayback != null ||
            !_hasMedia ||
            _replacement?.frozen == true) {
          return;
        }
        if (!_acceptNativePosition(pos)) return;
        if (pos > Duration.zero && !_switchingTrack) {
          _lastPlaybackPosition = pos;
        }
        _positionSubject.add(pos);
        _scheduleUiSnapshot();
        _checkCrossfadeTrigger(pos);
        _syncMusicHaptics();
      }),
      _activePlayerSubject.switchMap((p) => p.stream.duration).listen((d) {
        if (_iosPlayback != null || _replacement?.frozen == true) return;
        _durationSubject.add(_slices[_active]?.length ?? d);
        _scheduleUiSnapshot();
        _deriveState();
      }),
      _activePlayerSubject.switchMap((p) => p.stream.buffer).listen((value) {
        if (_iosPlayback == null && _replacement?.frozen != true) {
          _bufferedSubject.add(_relative(_active, value));
          _scheduleUiSnapshot();
        }
      }),
      _activePlayerSubject
          .switchMap((p) => p.stream.buffering)
          .listen((_) => _deriveState()),
      _activePlayerSubject
          .switchMap((p) => p.stream.completed)
          .listen((completed) {
        if (_iosPlayback != null || _replacement?.frozen == true) return;
        if (completed && _hasMedia && !_disposed && !_switchingTrack) {
          final pos = recoveryPosition;
          final dur = _durationSubject.value;
          final endedEarly =
              dur > Duration.zero && (dur - pos) > const Duration(seconds: 2);
          // Unknown duration and nothing played: the stream died, it did not
          // finish. Treating it as a completion silently skipped the track.
          final endedUnplayed = dur <= Duration.zero && pos <= Duration.zero;
          if (endedEarly || endedUnplayed) {
            log('Abnormal EOF detected (pos: $pos, dur: $dur). Routing to error handler.',
                name: 'PlayerEngine');
            _triggerEngineFailure(
                'Abnormal EOF: Connection dropped prematurely');
          } else {
            _handleCompletion();
          }
        }
      }),
      _playerA.stream.error.listen((error) {
        unawaited(_handlePlayerDiagnostic(_playerA, error));
      }),
      _playerB.stream.error.listen((error) {
        unawaited(_handlePlayerDiagnostic(_playerB, error));
      }),
    ];
  }

  void _handleIosPlayback(Map<Object?, Object?> event) {
    if (_disposed || event['session'] != _iosPlayback?.id) return;
    if (event['error'] case final String error) {
      _triggerEngineFailure(error);
      return;
    }
    if (_iosOpening || !_hasMedia || state == EngineState.completed) return;
    final position = Duration(milliseconds: event['position'] as int);
    // iOS snapshots also carry duration, buffering, and playing state. Keep
    // equal-position snapshots so those fields can initialize or refresh even
    // when the clock itself has not advanced.
    if (!_acceptNativePosition(position, allowDuplicate: true)) return;
    _lastPlaybackPosition = position;
    _positionSubject.add(position);
    _durationSubject.add(Duration(milliseconds: event['duration'] as int));
    _bufferedSubject.add(Duration(milliseconds: event['buffered'] as int));
    final nextState =
        event['buffering'] == true ? EngineState.buffering : EngineState.ready;
    _setPlaying(resolveVisualPlaying(
      nativePlaying: event['playing'] == true,
      previousVisualPlaying: _playingSubject.value,
      playIntent: _playIntent,
      hasMedia: _hasMedia,
      state: nextState,
    ));
    _iosPlaybackRate = (event['rate'] as num).toDouble();
    _suppressIdleUntilMediaLoads = false;
    _setState(nextState);
    _scheduleUiSnapshot();
    if (event['ended'] == true) {
      _handleCompletion();
    } else {
      _syncMusicHaptics();
    }
  }

  /// Accept a native clock sample unless it is a short backwards correction
  /// from the same playing source. Media backends occasionally report a value
  /// from the previous polling interval after a newer value has already been
  /// delivered. Forward progress, explicit seeks, pauses, and track changes
  /// remain lossless.
  bool _acceptNativePosition(Duration position, {bool allowDuplicate = false}) {
    if (allowDuplicate && position == _positionSubject.value) return true;
    return acceptNativePositionSample(
      previous: _positionSubject.value,
      next: position,
      playing: _playingSubject.value,
      seeking: _seeking,
      switchingTrack: _switchingTrack,
    );
  }

  Future<void> _closeIosPlayback() async {
    final ios = _iosPlayback;
    _iosPlayback = null;
    _iosSpectrum = null;
    _iosOpening = false;
    _iosPlaybackRate = 0;
    if (ios != null && !_disposed) _updateAudioEffectsAvailability();
    await ios?.send('close').catchError((_) {});
  }

  Future<void> _handlePlayerDiagnostic(Player player, String error) async {
    if (_disposed) return;
    log('Native diagnostic: $error', name: 'PlayerEngine');
    final native = player.platform;
    if (native is! NativePlayer) {
      if (player == _active) _triggerEngineFailure(error);
      return;
    }
    _nativeDiagnostics[player] = error;
    final generation = _generation;
    // Native error streams contain log messages, not terminal playback events.
    // Only an unloaded player or premature EOF authorizes an application retry.
    final idle = await native.getProperty('idle-active');
    if (!_disposed && generation == _generation && idle == 'yes') {
      _handleNativeIdle(player);
    }
  }

  void _handleNativeIdle(Player player) {
    final diagnostic = _nativeDiagnostics[player];
    if (_disposed || _iosPlayback != null || diagnostic == null) return;
    if (player == _active &&
        _hasMedia &&
        !_switchingTrack &&
        _replacement?.frozen != true) {
      _triggerEngineFailure(diagnostic);
    } else if (player == _standby) {
      _preloaded = null;
    }
  }

  void _checkCrossfadeTrigger(Duration pos) {
    if (_disposed || !_hasMedia || crossfadeDuration <= Duration.zero) return;
    final prepared = _preloaded;
    if (!allowsOverlap ||
        prepared == null ||
        !_playIntent ||
        !playing ||
        _seeking ||
        _switchingTrack ||
        _standby.state.completed ||
        _standby.state.duration <= Duration.zero) return;
    if (_crossfadeTriggered ||
        _isTransitioning ||
        _replacement != null ||
        _loopMode == LoopMode.one) {
      return;
    }
    final dur = _durationSubject.value;
    if (dur <= Duration.zero) return;
    final remaining = dur - pos;
    final realTimeRemaining = remaining.inMicroseconds / speed;
    if (realTimeRemaining <= crossfadeDuration.inMicroseconds &&
        realTimeRemaining > 50000) {
      _crossfadeTriggered = true;
      _crossfades.add(prepared.identity);
    }
  }

  void _triggerEngineFailure(String error) {
    if (_disposed || state == EngineState.error) return;
    _hasMedia = false;
    setNextMusicHapticsSource(null);
    _musicHaptics.setSource(null);
    _suppressIdleUntilMediaLoads = false;
    _setPlaying(false);
    _setState(EngineState.error);
    _scheduleUiSnapshot();
    _errorController.add(error);
  }

  void _setPlaying(bool value) {
    if (_playingSubject.value == value) return;
    _playingSubject.add(value);
  }

  void _setState(EngineState value) {
    if (_stateSubject.value == value) return;
    _stateSubject.add(value);
  }

  void _scheduleUiSnapshot() {
    if (_disposed || _uiSnapshotScheduled) return;
    _uiSnapshotScheduled = true;
    scheduleMicrotask(() {
      _uiSnapshotScheduled = false;
      if (_disposed) return;
      final next = EngineUiSnapshot(
        state: state,
        playing: playing,
        position: position,
        duration: duration,
        buffered: buffered,
      );
      if (_uiSnapshotSubject.value != next) _uiSnapshotSubject.add(next);
    });
  }

  /// Stops [player] on purpose. The resulting idle state is our own doing,
  /// so diagnostics from its earlier playback must not turn it into a load
  /// failure (of whichever track is current by then).
  Future<void> _stopPlayer(Player player) async {
    _spectrum.remove(player);
    _slices.remove(player);
    _nativeDiagnostics.remove(player);
    final access = _iosAccess.remove(player);
    final release = _sourceReleases.remove(player);
    try {
      await player.stop();
    } catch (_) {
      // The player may already be closed by the transport.
    } finally {
      await access?.release().catchError((_) {});
      await _releaseSource(release);
    }
  }

  Future<void> _releaseSource(ReleasePlaybackSource? release) async {
    try {
      await release?.call();
    } catch (error) {
      log('Could not release playback source',
          name: 'PlayerEngine', error: error);
    }
  }

  /// Starts a switch to another track: from here on, a failure belongs to
  /// the incoming track, which has not played anything yet.
  void _beginTrackSwitch() {
    _switchingTrack = true;
    _lastPlaybackPosition = Duration.zero;
  }

  void _swapActivePlayer() {
    _aIsActive = !_aIsActive;
    _switchingTrack = false;
    final p = _active;
    _lastPlaybackPosition = _relative(p, p.state.position);
    _setPlaying(resolveVisualPlaying(
      nativePlaying: p.state.playing,
      previousVisualPlaying: _playingSubject.value,
      playIntent: _playIntent,
      hasMedia: _hasMedia,
      state: state,
    ));
    _positionSubject.add(_lastPlaybackPosition);
    _durationSubject.add(_duration(p));
    _bufferedSubject.add(_relative(p, p.state.buffer));
    _activePlayerSubject.add(p);
    _scheduleUiSnapshot();
    _deriveState();
    final diagnostic = _nativeDiagnostics[p];
    if (diagnostic != null) {
      unawaited(_handlePlayerDiagnostic(p, diagnostic));
    }
  }

  void _handleCompletion() {
    if (_disposed || !_hasMedia || _loopMode == LoopMode.one) return;
    _musicHaptics.suspend();
    _setPlaying(false);
    _setState(EngineState.completed);
    _scheduleUiSnapshot();
    _completionController.add(null);
  }

  void _deriveState() {
    if (_disposed || _iosPlayback != null || _replacement?.frozen == true) {
      return;
    }
    if (!_hasMedia) {
      if (!_suppressIdleUntilMediaLoads && state != EngineState.error) {
        _setState(EngineState.idle);
        _scheduleUiSnapshot();
      }
      return;
    }
    _suppressIdleUntilMediaLoads = false;
    final player = _active;
    if (player.state.buffering) {
      _setState(EngineState.buffering);
      _scheduleUiSnapshot();
    } else if (_isTransitioning) {
      _setState(EngineState.ready);
      _scheduleUiSnapshot();
    } else if (player.state.duration > Duration.zero ||
        player.state.position > Duration.zero ||
        player.state.playing) {
      _setState(EngineState.ready);
      _scheduleUiSnapshot();
    } else {
      _setState(EngineState.loading);
      _scheduleUiSnapshot();
    }
    _syncMusicHaptics();
  }

  MusicHapticsConfig get musicHapticsConfig => _musicHapticsConfigSubject.value;
  Stream<MusicHapticsConfig> get musicHapticsConfigStream =>
      _musicHapticsConfigSubject.stream;

  void setMusicHapticsConfig(MusicHapticsConfig config) {
    if (_disposed) return;
    final normalized = config.normalized();
    _musicHaptics.setConfig(normalized);
    _musicHapticsConfigSubject.add(normalized);
    _syncMusicHaptics();
  }

  void setMusicHapticsEnabled(bool enabled) {
    setMusicHapticsConfig(musicHapticsConfig.copyWith(enabled: enabled));
  }

  void previewMusicHaptics([MusicHapticsConfig? config]) {
    if (_disposed) return;
    _musicHaptics.preview(config ?? musicHapticsConfig);
  }

  void setNextMusicHapticsSource(Uri? source) {
    if (_disposed || (source != null && !_hasMedia)) return;
    _nextHapticSource = source;
    _musicHaptics.setNextSource(_loopMode == LoopMode.one ? null : source);
  }

  void _setHapticSource(Uri uri) {
    _hapticsPauseRequested = false;
    _seeking = false;
    _seekEpoch++;
    _musicHaptics.setSource(uri);
    _syncMusicHaptics();
  }

  void _syncMusicHaptics() {
    if (!MusicHaptics.isMobile) return;
    final player = _active.state;
    final useIos = _iosPlayback != null;
    if (_disposed ||
        !_hasMedia ||
        _switchingTrack ||
        _hapticsPauseRequested ||
        _seeking ||
        state != EngineState.ready ||
        !(useIos ? playing : player.playing) ||
        (!useIos && player.buffering) ||
        _userVolume == 0) {
      _musicHaptics.suspend();
      return;
    }
    _musicHaptics.sync(useIos ? position : player.position,
        useIos ? _iosPlaybackRate : player.rate);
  }

  EngineState get state => _stateSubject.value;
  bool get playing => _playingSubject.value;
  bool get canSamplePlayback =>
      playing &&
      state == EngineState.ready &&
      !_seeking &&
      !_switchingTrack &&
      _replacement?.frozen != true;
  bool get playbackIntent => _playIntent;
  bool get usingAlternativeSource => _sourceReleases.containsKey(_active);
  Duration get position => _positionSubject.value;
  Duration get duration => _durationSubject.value;
  Duration get buffered => _bufferedSubject.value;
  double get volume => _volumeSubject.value;
  PlaybackAudioSettings get playbackAudioSettings => _audioSettings.value;
  Stream<PlaybackAudioSettings> get playbackAudioSettingsStream =>
      _audioSettings.stream;
  bool get audioEffectsAvailable => _audioEffectsAvailable.value;
  Stream<bool> get audioEffectsAvailableStream => _audioEffectsAvailable.stream;
  SteamAudioAvailability get steamAudioAvailability =>
      _steamAudioAvailability.value;
  Stream<SteamAudioAvailability> get steamAudioAvailabilityStream =>
      _steamAudioAvailability.stream;
  bool get steamAudioAvailable =>
      steamAudioAvailability == SteamAudioAvailability.available;
  bool get steamAudioAdvancedAvailable =>
      steamAudioAvailable && _nativeSteamAudioAdvancedAvailable;
  bool get steamAudioSourceControlsAvailable =>
      steamAudioAvailable && _nativeSteamAudioSourceControlsAvailable;
  double get speed =>
      audioOutput.bypassProcessing ? 1.0 : playbackAudioSettings.speed;
  LoopMode get loopMode => _loopMode;
  Stream<EngineState> get stateStream => _stateSubject.stream.distinct();
  Stream<bool> get playingStream => _playingSubject.stream.distinct();
  Stream<EngineUiSnapshot> get uiSnapshotStream => _uiSnapshotSubject.stream;
  EngineUiSnapshot get uiSnapshot => _uiSnapshotSubject.value;
  // Native backends can publish the same clock value more than once while
  // switching from their transport thread to the UI thread. Every playback
  // surface subscribes to this stream, so duplicate samples should not cause
  // each surface to restart its own interpolation or repaint work.
  Stream<Duration> get positionStream => _positionSubject.stream.distinct();
  Stream<Duration> get durationStream => _durationSubject.stream.distinct();
  Stream<Duration> get bufferedStream => _bufferedSubject.stream.distinct();
  Stream<double> get volumeStream => _volumeSubject.stream;
  Stream<double> get speedStream =>
      playbackAudioSettingsStream.map((_) => speed).distinct();
  Stream<void> get completionStream => _completionController.stream;
  Stream<String> get errorStream => _errorController.stream;

  void setLoadingState() {
    if (_disposed) return;
    setNextMusicHapticsSource(null);
    _musicHaptics.setSource(null);
    _suppressIdleUntilMediaLoads = true;
    _setState(EngineState.loading);
    _scheduleUiSnapshot();
  }

  Future<EngineResult> openDirect(Uri uri,
      {Uri? analysisUri,
      bool autoPlay = true,
      Duration? initialPosition,
      PlaybackSlice? slice,
      ReleasePlaybackSource? release}) async {
    if (_disposed || !isLocalPlaybackUri(uri, ios: _iosSources)) {
      await _releaseSource(release);
      return EngineFailure('Only local audio files can be played');
    }
    _replacement = null;
    _playIntent = autoPlay;
    _switchingTrack = false;
    _lastPlaybackPosition = initialPosition ?? Duration.zero;
    final gen = ++_generation;
    _nativeDiagnostics.remove(_active);

    _mixer.cancel();
    _crossfadeTriggered = false;
    _hasMedia = false;

    setLoadingState();
    IosMusicFileAccess? acquiring;
    var attached = false;

    try {
      await Future.wait([_closeIosPlayback(), clearPreload()]);
      if (_disposed || _generation != gen) return EngineCanceled();
      if (_iosSources && IosPlayback.handles(uri)) {
        if (release != null) {
          return EngineFailure('Invalid alternative audio source');
        }
        final ios = IosPlayback();
        _iosPlayback = ios;
        _iosSpectrum = DeckSpectrum.ios(ios);
        _updateAudioEffectsAvailability();
        _iosOpening = true;
        await _stopPlayer(_active);
        if (_disposed || _generation != gen) return EngineCanceled();
        final snapshot = await ios.open(uri,
            play: autoPlay,
            loop: _loopMode == LoopMode.one,
            volume: _userVolume,
            speed: speed,
            position: initialPosition ?? Duration.zero);
        if (_disposed || _generation != gen) return EngineCanceled();
        if (snapshot == null ||
            snapshot.isEmpty ||
            state == EngineState.error) {
          throw StateError('AVPlayer could not open the selected resource');
        }
        _iosOpening = false;
        _hasMedia = true;
        _handleIosPlayback(snapshot);
        _setHapticSource(analysisUri ?? uri);
        return EngineSuccess();
      }
      await _nativeConfiguration;
      if (_disposed || _generation != gen) return EngineCanceled();
      final player = _active;
      if (_iosAccess.containsKey(player) ||
          _sourceReleases.containsKey(player)) {
        await _stopPlayer(player);
      }
      if (_iosSources && uri.isScheme(IosMusicReference.scheme)) {
        acquiring = await IosMusicLibrary.acquireForPlayback(uri);
      }
      if (_disposed || _generation != gen) return EngineCanceled();
      final playbackUri = acquiring?.uri ?? uri;
      if (acquiring != null) {
        _iosAccess[player] = acquiring;
        acquiring = null;
      }
      await _mixer.restore(player);
      if (_disposed || _generation != gen) return EngineCanceled();
      if (release != null) {
        _sourceReleases[player] = release;
        attached = true;
      }
      await _openDeck(player, playbackUri,
          start: initialPosition,
          play: autoPlay,
          slice: slice,
          current: () => !_disposed && _generation == gen);
      if (release != null) {
        bool current() => !_disposed && _generation == gen;
        await _waitForSource(player, current);
        if (current() &&
            initialPosition != null &&
            initialPosition > Duration.zero) {
          final target = _clampSeek(initialPosition, player.state.duration);
          await player.seek(target);
          await _waitForSeek(player, target, current);
        }
      }
      if (_disposed || _generation != gen) return EngineCanceled();

      _hasMedia = true;
      _deriveState();
      _setHapticSource(analysisUri ?? uri);
      return EngineSuccess();
    } catch (e) {
      if (_generation != gen) return EngineCanceled();
      await _closeIosPlayback();
      if (_generation != gen) return EngineCanceled();
      if (release == null) {
        _triggerEngineFailure(e.toString());
      } else if (attached) {
        await _stopPlayer(_active);
      }
      return EngineFailure(e);
    } finally {
      await acquiring?.release().catchError((_) {});
      if (!attached) await _releaseSource(release);
    }
  }

  /// Open a sibling source paused on the standby deck. Until it is seekable,
  /// the current deck remains authoritative. No song/queue event is emitted.
  Future<EngineResult> replaceCurrentSource(
    Uri uri, {
    Uri? analysisUri,
    ReleasePlaybackSource? release,
    Duration? recoveryPosition,
    void Function()? onHandoff,
    required bool Function() isCurrent,
  }) async {
    if (_disposed ||
        !allowsOverlap ||
        (!_hasMedia && recoveryPosition == null) ||
        _iosPlayback != null ||
        _replacement != null ||
        !isLocalPlaybackUri(uri, ios: _iosSources) ||
        (_iosSources && IosPlayback.handles(uri))) {
      await _releaseSource(release);
      return EngineFailure('The current playback source cannot be replaced');
    }
    final gen = ++_generation;
    final old = _active;
    final next = _standby;
    final transaction = _SourceReplacement();
    _replacement = transaction;
    bool active() =>
        !_disposed &&
        gen == _generation &&
        identical(_replacement, transaction);
    bool wanted() => active() && isCurrent();
    IosMusicFileAccess? acquiring;
    var attached = false;
    var swapped = false;

    try {
      _mixer.cancel();
      await clearPreload();
      await _stopPlayer(next);
      if (!wanted()) return EngineCanceled();
      await _mixer.restore(old);
      if (!wanted()) return EngineCanceled();
      if (_iosSources && uri.isScheme(IosMusicReference.scheme)) {
        acquiring = await IosMusicLibrary.acquireForPlayback(uri);
        if (!wanted()) return EngineCanceled();
      }
      final playbackUri = acquiring?.uri ?? uri;
      if (acquiring != null) {
        _iosAccess[next] = acquiring;
        acquiring = null;
      }
      if (release != null) {
        _sourceReleases[next] = release;
        attached = true;
      }
      await _openDeck(next, playbackUri, play: false, current: wanted);
      await _waitForSource(next, wanted);
      if (!wanted()) return EngineCanceled();

      transaction.frozen = true;
      _musicHaptics.suspend();
      await old.pause();
      if (!wanted()) return EngineCanceled();
      final resume = recoveryPosition ?? old.state.position;
      await _mixer.restore(next);
      while (wanted()) {
        final epoch = transaction.seekEpoch;
        final target =
            _clampSeek(transaction.seek ?? resume, next.state.duration);
        if (target > Duration.zero || next.state.position > Duration.zero) {
          await next.seek(target);
          await _waitForSeek(next, target, wanted);
        }
        if (epoch == transaction.seekEpoch) break;
      }
      if (!wanted()) return EngineCanceled();

      _replacement = null;
      _crossfadeTriggered = false;
      _hasMedia = true;
      _swapActivePlayer();
      swapped = true;
      _setHapticSource(analysisUri ?? uri);
      onHandoff?.call();
      unawaited(_stopPlayer(old));
      if (_playIntent) await _playDeck(next);
      return _disposed || gen != _generation
          ? EngineCanceled()
          : EngineSuccess();
    } catch (error) {
      return _disposed || gen != _generation
          ? EngineCanceled()
          : EngineFailure(error);
    } finally {
      if (active()) {
        await _stopPlayer(next);
        if (active()) {
          _replacement = null;
          if (!swapped && transaction.frozen) {
            // A superseded request must leave the old deck usable too.
            try {
              if (transaction.seek case final seek?) await old.seek(seek);
              if (_playIntent && gen == _generation && !_disposed) {
                await _playDeck(old);
              }
            } catch (error) {
              log('Could not resume the previous source',
                  name: 'PlayerEngine', error: error);
            }
          }
        }
      }
      await acquiring?.release().catchError((_) {});
      if (!attached) await _releaseSource(release);
    }
  }

  Future<void> _waitForSource(Player player, bool Function() alive) async {
    final time = Stopwatch()..start();
    while (alive()) {
      if (player.state.duration > Duration.zero) return;
      final diagnostic = _nativeDiagnostics[player];
      final native = player.platform;
      if (diagnostic != null && native is NativePlayer) {
        if (await native.getProperty('idle-active') == 'yes') {
          throw StateError(diagnostic);
        }
      }
      if (time.elapsed >= const Duration(seconds: 5)) {
        throw StateError('Audio source did not open');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Future<void> _waitForSeek(
      Player player, Duration position, bool Function() alive) async {
    final time = Stopwatch()..start();
    while (alive()) {
      if ((player.state.position - position).abs() <=
          const Duration(milliseconds: 170)) {
        return;
      }
      if (time.elapsed >= const Duration(seconds: 3)) {
        throw StateError('Audio source did not seek');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Duration _clampSeek(Duration position, Duration duration) {
    final end = duration.inMilliseconds;
    return Duration(
        milliseconds: position.inMilliseconds.clamp(0, end > 0 ? end - 1 : 0));
  }

  Future<EngineResult> activatePreloaded(
      {bool autoPlay = true, Object? identity}) async {
    final prepared = _preloaded;
    if (_disposed ||
        !allowsOverlap ||
        prepared == null ||
        (identity != null && prepared.identity != identity)) {
      return EngineCanceled();
    }

    _replacement = null;
    _playIntent = autoPlay;
    final gen = ++_generation;
    _mixer.cancel();
    _crossfadeTriggered = false;

    setLoadingState();
    _beginTrackSwitch();
    final oldPlayer = _active;
    final newPlayer = _standby;
    final nextUri = prepared.uri;
    final nextAnalysis = prepared.analysisUri;
    final alternative = _sourceReleases.containsKey(newPlayer);
    _preloaded = null;
    ++_preloadGeneration;

    try {
      // Not awaited: the new track starts without waiting for the old one to
      // unload. Its idle notification may arrive before the swap below.
      _stopPlayer(oldPlayer);
      if (_generation != gen || _disposed) return EngineCanceled();

      await _mixer.restore(newPlayer);
      if (_generation != gen || _disposed) return EngineCanceled();

      if (_playIntent) {
        try {
          await _playDeck(newPlayer);
        } catch (e) {
          log('Standby file closed. Reopening it.', name: 'PlayerEngine');
          await _openDeck(newPlayer, _iosAccess[newPlayer]?.uri ?? nextUri,
              play: _playIntent,
              slice: prepared.slice,
              current: () => !_disposed && _generation == gen);
        }
      }

      if (_generation != gen || _disposed) return EngineCanceled();

      _hasMedia = true;

      _swapActivePlayer();
      _setHapticSource(nextAnalysis ?? nextUri);

      return EngineSuccess();
    } catch (e) {
      if (_generation != gen) return EngineCanceled();
      _switchingTrack = false;
      _stopPlayer(newPlayer);
      if (!alternative) _triggerEngineFailure(e.toString());
      return EngineFailure(e);
    }
  }

  Future<EngineResult> crossfadeToPreloaded(Duration duration,
      {Object? identity, void Function(Duration)? onOutgoingEnded}) async {
    final prepared = _preloaded;
    if (_disposed ||
        !allowsOverlap ||
        prepared == null ||
        (identity != null && prepared.identity != identity)) {
      return EngineCanceled();
    }

    _mixer.cancel();

    _replacement = null;
    _playIntent = true;
    final gen = ++_generation;
    _crossfadeTriggered = false;

    setLoadingState();
    _beginTrackSwitch();

    final oldPlayer = _active;
    final outgoingDuration = _duration(oldPlayer);
    final newPlayer = _standby;
    final nextUri = prepared.uri;
    final nextAnalysis = prepared.analysisUri;
    final alternative = _sourceReleases.containsKey(newPlayer);
    _preloaded = null;
    ++_preloadGeneration;

    try {
      await _mixer.prepare(newPlayer);
      if (_generation != gen || _disposed) return EngineCanceled();
      try {
        if (_playIntent) await _playDeck(newPlayer);
      } catch (e) {
        log('Standby file closed. Reopening it.', name: 'PlayerEngine');
        await _openDeck(newPlayer, _iosAccess[newPlayer]?.uri ?? nextUri,
            play: _playIntent,
            slice: prepared.slice,
            current: () => !_disposed && _generation == gen);
      }

      if (_generation != gen || _disposed) return EngineCanceled();

      _hasMedia = true;

      _swapActivePlayer();
      _setHapticSource(nextAnalysis ?? nextUri);

      _mixer.start(duration, () => unawaited(_finishFade(gen, oldPlayer)),
          play: _playIntent,
          onEnd: onOutgoingEnded == null
              ? null
              : () {
                  final state = oldPlayer.state;
                  onOutgoingEnded(state.completed
                      ? outgoingDuration
                      : _relative(oldPlayer, state.position));
                });
      return EngineSuccess();
    } catch (e) {
      if (_generation != gen) return EngineCanceled();
      _switchingTrack = false;
      _mixer.cancel();
      await _stopPlayer(newPlayer);
      if (_generation != gen || _disposed) return EngineCanceled();
      await _mixer.restore(oldPlayer).catchError((_) {});
      if (!alternative) _triggerEngineFailure(e.toString());
      return EngineFailure(e);
    }
  }

  Future<void> _finishFade(int gen, Player outgoing) async {
    if (_disposed || gen != _generation || !_isTransitioning) return;
    _mixer.notifyEnd();
    await _stopPlayer(outgoing);
    if (_disposed || gen != _generation || !_isTransitioning) return;
    _mixer.cancel();
    if (_pendingPreload case final pending?) {
      _pendingPreload = null;
      unawaited(preloadNext(pending.uri,
          analysisUri: pending.analysisUri,
          identity: pending.identity,
          slice: pending.slice,
          release: pending.takeRelease()));
    }
  }

  Future<void> stop({bool keepLoadingState = false}) async {
    if (_disposed) return;
    setNextMusicHapticsSource(null);
    _musicHaptics.setSource(null);
    _switchingTrack = false;
    _replacement = null;
    _playIntent = false;
    _lastPlaybackPosition = Duration.zero;
    final gen = ++_generation;
    ++_preloadGeneration;
    _nativeDiagnostics.clear();

    _mixer.cancel();
    _crossfadeTriggered = false;
    _hasMedia = false;
    _preloaded = null;
    final pending = _pendingPreload;
    _pendingPreload = null;

    if (!keepLoadingState) _suppressIdleUntilMediaLoads = false;

    _positionSubject.add(Duration.zero);
    _durationSubject.add(Duration.zero);
    _bufferedSubject.add(Duration.zero);
    _setPlaying(false);
    _scheduleUiSnapshot();

    try {
      await Future.wait([
        _closeIosPlayback(),
        _stopPlayer(_playerA),
        _stopPlayer(_playerB),
        _releaseSource(pending?.takeRelease())
      ]);
      if (gen != _generation || _disposed) return;
      if (!keepLoadingState && _mixer.ducked) {
        // Stopping can release audio focus without a matching duck-end event.
        await setDucked(false);
      } else {
        await _mixer.restore(_active);
      }
    } catch (e) {
      log('Stop error: $e', name: 'PlayerEngine');
    }

    if (!_disposed && gen == _generation && !keepLoadingState) {
      _setState(EngineState.idle);
      _scheduleUiSnapshot();
    }
  }

  Future<void> play() async {
    if (_disposed) return;
    _playIntent = true;
    _hapticsPauseRequested = false;
    if (_replacement?.frozen == true) return;
    final ios = _iosPlayback;
    if (ios == null) {
      await Future.wait([
        _playDeck(_active),
        if (_isTransitioning && !_switchingTrack && !_standby.state.completed)
          _playDeck(_standby),
      ]);
      if (_playIntent && !_disposed) _mixer.resume();
    } else {
      await ios.send('play');
    }
  }

  Future<void> pause() async {
    if (_disposed) return;
    _playIntent = false;
    _hapticsPauseRequested = true;
    _musicHaptics.suspend();
    final ios = _iosPlayback;
    if (ios == null) {
      if (_replacement?.frozen == true) {
        _setPlaying(false);
        _scheduleUiSnapshot();
        return;
      }
      _mixer.pause();
      await Future.wait(
          [_active.pause(), if (_isTransitioning) _standby.pause()]);
    } else {
      await ios.send('pause');
    }
  }

  Future<void> seek(Duration position) async {
    if (_disposed) return;
    final ios = _iosPlayback;
    final actualDuration = ios == null ? _duration(_active) : duration;
    if (actualDuration <= Duration.zero) return;
    final clamped = Duration(
        milliseconds:
            position.inMilliseconds.clamp(0, actualDuration.inMilliseconds));
    final swap = _replacement;
    if (swap != null) {
      swap.seekEpoch++;
      swap.seek = clamped;
      if (swap.frozen) {
        _positionSubject.add(clamped);
        _scheduleUiSnapshot();
        return;
      }
    }
    _lastPlaybackPosition = clamped;
    _crossfadeTriggered = false;
    final epoch = ++_seekEpoch;
    _seeking = true;
    _musicHaptics.suspend();
    try {
      if (ios == null) {
        if (_isTransitioning && !_switchingTrack) {
          final gen = _generation;
          _mixer.pause();
          await _finishFade(gen, _standby);
          if (_disposed || _generation != gen || _seekEpoch != epoch) return;
          await _mixer.restore(_active);
          if (_disposed || _generation != gen || _seekEpoch != epoch) return;
        }
        _primeSpectrum(_active);
        final slice = _slices[_active];
        await _active.seek(slice == null ? clamped : slice.start + clamped);
      } else {
        await ios.seek(clamped);
      }
    } finally {
      if (_seekEpoch == epoch) _seeking = false;
    }
  }

  Future<void> setVolume(double value) async {
    if (_disposed || !supportsAppVolume || !value.isFinite) return;
    final applied = _mixer.setVolume(value);
    _volumeSubject.add(_mixer.volume);
    _syncMusicHaptics();
    await Future.wait([
      applied,
      if (_iosPlayback case final ios?) ios.send('volume', _userVolume)
    ]);
  }

  Future<void> restoreVolume(double level, {required bool muted}) async {
    if (_disposed || !supportsAppVolume) return;
    _mixer.unmutedVolume = level;
    await setVolume(muted ? 0 : level);
  }

  Future<void> setDucked(bool active) async {
    if (_disposed || active == _mixer.ducked) return;
    await _mixer.duck(active);
    await _iosPlayback?.send('volume', _userVolume);
  }

  Future<void> setSpeed(double speed) => _changePlaybackAudioSettings(
        (current) => current.copyWith(speed: speed),
      );

  Future<void> setPlaybackAudioSettings(PlaybackAudioSettings settings) =>
      _changePlaybackAudioSettings((_) => settings);

  Future<void> setSteamAudioPreviewPoint(SteamAudioPoint? point) {
    if (_disposed || (point != null && !steamAudioAvailable)) {
      return Future.value();
    }
    if (point == _steamAudioPreviewPoint) {
      return _steamAudioPreviewUpdate ?? Future.value();
    }
    _steamAudioPreviewPoint = point;
    // While a native update is pending, only keep the most recent position.
    return _steamAudioPreviewUpdate ??= _queueAudioUpdate(() async {
      SteamAudioPoint? applied;
      do {
        applied = _steamAudioPreviewPoint;
        await _applyAudioFilters(playbackAudioSettings);
      } while (!_disposed && applied != _steamAudioPreviewPoint);
    }).whenComplete(() => _steamAudioPreviewUpdate = null);
  }

  Future<void> _changePlaybackAudioSettings(
    PlaybackAudioSettings Function(PlaybackAudioSettings) change,
  ) =>
      _queueAudioUpdate(() async {
        final current = playbackAudioSettings;
        final next = change(current);
        if (current == next) return;
        await _applyAudioFilters(next);
        if (!audioOutput.bypassProcessing && current.speed != next.speed) {
          // mpv retains the rate across open/stop. Set both handles so the
          // standby player is already at the right rate when the fade starts.
          await Future.wait([
            _playerA.setRate(next.speed),
            _playerB.setRate(next.speed),
          ]);
          if (_iosPlayback case final ios?) {
            _musicHaptics.suspend();
            await ios.send('speed', next.speed);
          }
        }
        if (_disposed) return;
        _audioSettings.add(next);
        _syncMusicHaptics();
      });

  void _updateAudioEffectsAvailability() {
    _audioEffectsAvailable.add(_iosPlayback == null && _bloomeeDspAvailable);
    _steamAudioAvailability.add(switch (_nativeSteamAudioAvailable) {
      null => SteamAudioAvailability.checking,
      false => SteamAudioAvailability.unsupportedRuntime,
      true when _iosPlayback != null => SteamAudioAvailability.systemMusic,
      true when audioOutput.bypassProcessing =>
        SteamAudioAvailability.bypassedOutput,
      true => SteamAudioAvailability.available,
    });
  }

  Future<void> _queueAudioUpdate(Future<void> Function() update) {
    final operation = _audioUpdate.then((_) async {
      if (_disposed) return;
      await _nativeConfiguration;
      if (!_disposed) await update();
    });
    _audioUpdate = operation.catchError((Object _, StackTrace __) {});
    return operation;
  }

  Future<void> setLoopMode(LoopMode mode) async {
    if (_disposed) return;
    _loopMode = mode;
    _musicHaptics
        .setNextSource(mode == LoopMode.one ? null : _nextHapticSource);
    await _iosPlayback?.send('loop', mode == LoopMode.one);
    final mpvMode =
        mode == LoopMode.one ? PlaylistMode.single : PlaylistMode.none;
    await Future.wait(
        [_playerA.setPlaylistMode(mpvMode), _playerB.setPlaylistMode(mpvMode)]);
  }

  Future<bool> preloadNext(Uri uri,
      {Uri? analysisUri,
      Object? identity,
      PlaybackSlice? slice,
      ReleasePlaybackSource? release}) async {
    if (_disposed ||
        !allowsOverlap ||
        _replacement != null ||
        !isLocalPlaybackUri(uri, ios: _iosSources)) {
      await _releaseSource(release);
      return false;
    }
    if (_iosSources && (_iosPlayback != null || IosPlayback.handles(uri))) {
      await _releaseSource(release);
      await clearPreload();
      return false;
    }
    final key = identity ?? (uri, analysisUri);
    if (_preloaded?.identity == key || _pendingPreload?.identity == key) {
      await _releaseSource(release);
      return true;
    }
    final preload = ++_preloadGeneration;
    PerformanceProbe.count(PerfEvent.preloadRequest);
    _crossfadeTriggered = false;
    final descriptor = _PreparedAudio(uri, analysisUri, key, release, slice);
    final oldPending = _pendingPreload;
    _pendingPreload = null;
    unawaited(_releaseSource(oldPending?.takeRelease()));

    if (_isTransitioning) {
      _preloaded = null;
      _pendingPreload = descriptor;
      return true;
    }

    IosMusicFileAccess? acquiring;
    final player = _standby;
    _preloaded = null;
    bool current() =>
        !_disposed && preload == _preloadGeneration && player == _standby;
    try {
      await _nativeConfiguration;
      if (!current() || !allowsOverlap) return false;
      if (_iosAccess.containsKey(player) ||
          _sourceReleases.containsKey(player)) {
        await _stopPlayer(player);
      }
      if (!current()) return false;
      if (_iosSources && uri.isScheme(IosMusicReference.scheme)) {
        acquiring =
            await IosMusicLibrary.acquireForPlayback(uri, preloading: true);
      }
      if (!current()) return false;
      final playbackUri = acquiring?.uri ?? uri;
      if (acquiring != null) {
        _iosAccess[player] = acquiring;
        acquiring = null;
      }
      _nativeDiagnostics.remove(player);
      await _mixer.silence(player);
      if (!current()) return false;
      if (descriptor.takeRelease() case final attached?) {
        _sourceReleases[player] = attached;
      }
      await _openDeck(player, playbackUri,
          play: false, slice: slice, current: current);
      await _waitForSource(player, current);
      if (!current()) return false;
      _preloaded = descriptor;
      PerformanceProbe.count(PerfEvent.preloadReady);
      log('Preloaded next track: $uri', name: 'PlayerEngine');
      return true;
    } catch (e) {
      if (!current()) return false;
      log('Preload failed: $e', name: 'PlayerEngine');
      _preloaded = null;
      await _stopPlayer(player);
      return false;
    } finally {
      await acquiring?.release().catchError((_) {});
      await _releaseSource(descriptor.takeRelease());
    }
  }

  Future<void> clearPreload() async {
    PerformanceProbe.count(PerfEvent.preloadClear);
    ++_preloadGeneration;
    _preloaded = null;
    final pending = _pendingPreload;
    _pendingPreload = null;
    await Future.wait([
      _releaseSource(pending?.takeRelease()),
      if (!_isTransitioning && !_switchingTrack && _replacement == null)
        _stopPlayer(_standby),
    ]);
  }

  bool get isPreloaded => _preloaded != null || _pendingPreload != null;
  bool preloadMatches(Object identity) => _preloaded?.identity == identity;

  // ── Equalizer ──────────────────────────────────────────────────────────────

  List<EqualizerBand> get equalizerBands => List.unmodifiable(_eqBands);
  bool get equalizerEnabled => _eqEnabled;

  Future<void> configureEqualizer(List<double> gains,
      {required bool enabled}) async {
    if (_disposed || gains.length != _eqBands.length) return;
    _eqApplyDebounceTimer?.cancel();
    _eqEnabled = enabled;
    for (var i = 0; i < gains.length; i++) {
      _eqBands[i].gain = gains[i].clamp(_eqMinGainDb, _eqMaxGainDb);
    }
    _eqEnabledSubject.add(enabled);
    _eqBandGainsSubject
        .add(_eqBands.map((band) => band.gain).toList(growable: false));
    await _applyEqualizer();
  }

  Future<void> setEqualizerEnabled(bool enabled) async {
    _eqEnabled = enabled;
    _eqEnabledSubject.add(enabled);
    _eqApplyDebounceTimer?.cancel();
    await _applyEqualizer();
  }

  Future<void> setEqualizerBandGain(int bandIndex, double gain,
      {bool immediate = false}) async {
    if (bandIndex < 0 || bandIndex >= _eqBands.length) return;
    _eqBands[bandIndex].gain = gain.clamp(_eqMinGainDb, _eqMaxGainDb);
    _eqBandGainsSubject
        .add(_eqBands.map((b) => b.gain).toList(growable: false));
    if (!_eqEnabled) return;
    if (immediate) {
      _eqApplyDebounceTimer?.cancel();
      await _applyEqualizer();
      return;
    }
    _scheduleEqualizerApply();
  }

  Future<void> setEqualizerBandGains(List<double> gains,
      {bool immediate = false}) async {
    final count =
        gains.length < _eqBands.length ? gains.length : _eqBands.length;
    for (var i = 0; i < count; i++) {
      _eqBands[i].gain = gains[i].clamp(_eqMinGainDb, _eqMaxGainDb);
    }
    _eqBandGainsSubject
        .add(_eqBands.map((b) => b.gain).toList(growable: false));
    if (!_eqEnabled) return;
    if (immediate) {
      _eqApplyDebounceTimer?.cancel();
      await _applyEqualizer();
      return;
    }
    _scheduleEqualizerApply();
  }

  Future<void> resetEqualizer() async {
    for (final band in _eqBands) {
      band.gain = 0.0;
    }
    _eqBandGainsSubject
        .add(_eqBands.map((b) => b.gain).toList(growable: false));
    _eqApplyDebounceTimer?.cancel();
    await _applyEqualizer();
  }

  void _scheduleEqualizerApply() {
    if (_disposed) return;
    _eqApplyDebounceTimer?.cancel();
    _eqApplyDebounceTimer = Timer(_eqApplyDebounce, () {
      if (_disposed || !_eqEnabled) return;
      _applyEqualizer();
    });
  }

  Future<void> _applyEqualizer() async {
    try {
      await _queueAudioUpdate(() => _applyAudioFilters(playbackAudioSettings));
    } catch (e) {
      log('Equalizer apply error: $e', name: 'PlayerEngine');
    }
  }

  Future<void> _restoreNativePreviewPoint(
      Player player, NativePlayer native) async {
    try {
      await _queueAudioUpdate(() async {
        final point = _steamAudioPreviewPoint;
        if (point != null &&
            _appliedAudioFilters[player]?.livePreview == true) {
          await _sendNativePreviewPoint(native, point);
        }
      });
    } catch (error, stack) {
      log('Could not update Steam Audio preview after audio reconfiguration',
          name: 'PlayerEngine', error: error, stackTrace: stack);
    }
  }

  Future<void> _sendNativePreviewPoint(
          NativePlayer native, SteamAudioPoint point) =>
      native.command([
        'af-command',
        steamAudioPreviewLabel,
        'point',
        steamAudioPointOption(point,
            includeDistance: _nativeSteamAudioAdvancedAvailable),
      ]);

  String _buildAudioGraph(PlaybackAudioSettings settings,
          {SteamAudioPoint? preview,
          bool livePreview = false,
          String? sofaPath}) =>
      buildPlaybackAudioFilter(settings,
          dspAvailable: _bloomeeDspAvailable,
          expandedViper: expandedViperAvailable,
          preGainAvailable: _nativePreGainAvailable,
          oversamplingAvailable: _supportsOversampling,
          catalogAvailable: _dspSupport == PlaybackDspSupport.catalog,
          steamAudioAvailable: _nativeSteamAudioAvailable == true,
          steamAudioAdvancedAvailable: _nativeSteamAudioAdvancedAvailable,
          steamAudioSourceControlsAvailable:
              _nativeSteamAudioSourceControlsAvailable,
          steamAudioSofaPath: sofaPath,
          steamAudioPreview: preview,
          liveSteamAudioPreview: livePreview,
          equalizer: _eqEnabled ? _equalizerFilters() : const []);

  Future<String?> _resolveSteamAudioSofa(SteamAudioSettings steam) async {
    if (!_nativeSteamAudioSourceControlsAvailable ||
        steam.rendering.hrtfProfileId.isEmpty ||
        steam.rendering.spatialMix == 0) {
      return null;
    }
    try {
      final sofa =
          await steamAudioHrtfLibrary.resolve(steam.rendering.hrtfProfileId);
      return sofa?.path;
    } catch (error, stack) {
      log('Could not resolve the selected Steam Audio HRTF',
          name: 'PlayerEngine', error: error, stackTrace: stack);
      return null;
    }
  }

  /// Snapshot committed effects, including EQ and tempo, for another file
  /// decoder. Hardware volume, the current deck and editor previews are excluded.
  Future<AudioEffectsRenderProfile?> captureAudioEffects() async {
    await _nativeConfiguration;
    await _audioUpdate;
    if (_disposed || _playerA.platform is! NativePlayer) return null;
    final settings = playbackAudioSettings;
    final steam = settings.steamAudio;
    final sofaPath = steam.enabled ? await _resolveSteamAudioSofa(steam) : null;
    if (_disposed ||
        (steam.enabled &&
            steam.rendering.spatialMix > 0 &&
            steam.rendering.hrtfProfileId.isNotEmpty &&
            sofaPath == null)) {
      return null;
    }
    final actual = _buildAudioGraph(settings, sofaPath: sofaPath);
    final requested = buildPlaybackAudioFilter(settings,
        catalogAvailable: true,
        steamAudioAvailable: true,
        steamAudioAdvancedAvailable: true,
        steamAudioSourceControlsAvailable: true,
        steamAudioSofaPath: sofaPath,
        equalizer: _eqEnabled ? _equalizerFilters() : const []);
    // An export must not silently omit an effect saved on a different runtime.
    if (actual != requested) return null;
    return (filterGraph: actual, speed: settings.speed);
  }

  Future<void> _applyAudioFilters(PlaybackAudioSettings settings) async {
    final bypass = audioOutput.bypassProcessing;
    final point = !bypass &&
            steamAudioAvailable &&
            settings.steamAudio.rendering.spatialMix > 0
        ? _steamAudioPreviewPoint
        : null;
    final livePreview = point != null && _nativeSteamAudioPreviewAvailable;
    final sofaPath = !bypass && (point != null || settings.steamAudio.enabled)
        ? await _resolveSteamAudioSofa(settings.steamAudio)
        : null;
    if (_disposed) return;
    String build(SteamAudioPoint? preview) => _buildAudioGraph(settings,
        preview: preview, livePreview: livePreview, sofaPath: sofaPath);
    // A live preview's point can change without changing its filter graph.
    final filter = (
      graph: bypass ? '' : build(livePreview ? SteamAudioPoint.front : point),
      livePreview: livePreview,
    );
    final initial = livePreview ? build(point) : filter.graph;
    for (final player in [_active, _standby]) {
      final platform = player.platform;
      if (platform is! NativePlayer) continue;
      final previous =
          _appliedAudioFilters[player] ?? (graph: '', livePreview: false);
      if (previous == filter) {
        if (livePreview && player.state.audioParams.sampleRate != null) {
          await _sendNativePreviewPoint(platform, point);
        }
        continue;
      }
      await platform.setProperty('af', initial);
      // media_kit's setter does not propagate libmpv's return code.
      final applied = await platform.getProperty('af');
      if (applied != initial) {
        throw StateError('mpv rejected the playback audio filter: $applied');
      }
      _appliedAudioFilters[player] = filter;
    }
  }

  Iterable<String> _equalizerFilters() sync* {
    for (var i = 0; i < _eqBands.length; i++) {
      final band = _eqBands[i];
      if (band.gain.abs() < 0.05) continue;

      final width = switch (i) {
        0 || 1 => 1.8,
        8 || 9 => 1.6,
        _ => 1.25,
      };

      yield 'equalizer=f=${band.centerFrequency}:t=o:w=$width:g=${band.gain.toStringAsFixed(2)}';
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final stopVisualizer = _visualizer.close();
    _spectrum.clear();
    ++_preloadGeneration;
    final pending = _pendingPreload;
    _pendingPreload = null;
    _musicHaptics.setEnabled(false);
    _musicHaptics.setSource(null);
    ++_generation;
    _mixer.cancel();
    _eqApplyDebounceTimer?.cancel();
    await _closeIosPlayback();

    for (final sub in _subs) {
      await sub.cancel();
    }

    await stopVisualizer;
    await _nativeConfiguration;
    await _audioUpdate;
    await audioOutput.dispose();
    await _outputChanges.close();
    await _crossfades.close();
    await _activePlayerSubject.close();
    await Future.wait([_playerA.dispose(), _playerB.dispose()]);
    final releases = _sourceReleases.values.toList();
    _sourceReleases.clear();
    await _releaseSource(pending?.takeRelease());
    for (final release in releases) {
      await _releaseSource(release);
    }
    for (final access in _iosAccess.values) {
      await access.release().catchError((_) {});
    }
    _iosAccess.clear();
    await _stateSubject.close();
    await _playingSubject.close();
    await _uiSnapshotSubject.close();
    await _positionSubject.close();
    await _durationSubject.close();
    await _bufferedSubject.close();
    await _volumeSubject.close();
    await _audioSettings.close();
    await _audioEffectsAvailable.close();
    await _steamAudioAvailability.close();
    await _completionController.close();
    await _errorController.close();
    await _eqEnabledSubject.close();
    await _eqBandGainsSubject.close();
    await _musicHapticsConfigSubject.close();
  }
}
