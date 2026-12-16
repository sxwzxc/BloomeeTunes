import 'dart:async';
import 'dart:developer';
import 'dart:io';

import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/ios_music_library.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rxdart/rxdart.dart';

import 'music_haptics.dart';
import 'ios_playback.dart';

enum EngineState { idle, loading, buffering, ready, completed, error }

enum LoopMode { off, one, all }

sealed class EngineResult {}

class EngineSuccess extends EngineResult {}

class EngineFailure extends EngineResult {
  final Object error;
  EngineFailure(this.error);
}

class EngineCanceled extends EngineResult {}

class EqualizerBand {
  final double centerFrequency;
  double gain;
  EqualizerBand(this.centerFrequency, {this.gain = 0.0});
}

/// FIX M-07: Replaced the 20-step await loop with a Timer.periodic that fires
/// at ~30fps and calls setVolume fire-and-forget. This eliminates 20 sequential
/// platform-channel round-trips and removes jitter from event-loop pressure.
class VolumeFader {
  bool _cancelled = false;
  Timer? _timer;

  Future<void> fade(
      Player player, double startVol, double endVol, Duration duration) async {
    cancel();
    _cancelled = false;
    if (duration <= Duration.zero) {
      await player.setVolume(endVol.clamp(0.0, 100.0));
      return;
    }

    final startMs = DateTime.now().millisecondsSinceEpoch;
    final endMs = startMs + duration.inMilliseconds;

    _timer = Timer.periodic(const Duration(milliseconds: 33), (t) {
      if (_cancelled) {
        t.cancel();
        return;
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      final frac = ((now - startMs) / (endMs - startMs)).clamp(0.0, 1.0);
      final vol = startVol + (endVol - startVol) * frac;
      // Fire and forget — do NOT await. Awaiting here would back-pressure the timer.
      player.setVolume(vol.clamp(0.0, 100.0));
      if (frac >= 1.0) t.cancel();
    });
  }

  void cancel() {
    _cancelled = true;
    _timer?.cancel();
    _timer = null;
  }

  void dispose() => cancel();
}

class PlayerEngine {
  static const double _eqMinGainDb = -15.0;
  static const double _eqMaxGainDb = 15.0;

  late final Player _playerA;
  late final Player _playerB;
  bool _aIsActive = true;
  bool _disposed = false;

  Player get _active => _aIsActive ? _playerA : _playerB;
  Player get _standby => _aIsActive ? _playerB : _playerA;

  late final BehaviorSubject<Player> _activePlayerSubject;

  Duration crossfadeDuration = Duration.zero;

  final VolumeFader _oldPlayerFader = VolumeFader();
  final VolumeFader _newPlayerFader = VolumeFader();
  Timer? _fadeCleanupTimer;
  Timer? _fadeOutCleanupTimer;

  int _generation = 0;
  bool _isTransitioning = false;
  bool _crossfadeTriggered = false;
  bool _suppressIdleUntilMediaLoads = false;

  Uri? _pendingPreloadUri;
  Map<String, String>? _pendingPreloadHeaders;
  Uri? _pendingPreloadAnalysis;
  Uri? _preloadedNextUri;
  Map<String, String>? _preloadedNextHeaders;
  Uri? _preloadedNextAnalysis;
  bool _standbyPreloaded = false;

  LoopMode _loopMode = LoopMode.off;
  double _userVolume = 1.0;
  double _playerAVolume = 100.0;
  double _playerBVolume = 100.0;
  bool _hasMedia = false;
  IosPlayback? _iosPlayback;
  final _iosAccess = <Player, IosMusicFileAccess>{};
  double _iosPlaybackRate = 0;
  bool _iosOpening = false;
  var _preloadGeneration = 0;
  final _musicHaptics = MusicHaptics();
  Uri? _nextHapticSource;
  final BehaviorSubject<MusicHapticsConfig> _musicHapticsConfigSubject =
      BehaviorSubject.seeded(MusicHapticsConfig.defaults);
  bool _hapticsPauseRequested = false;
  int _hapticsSeekEpoch = 0;
  bool _hapticsSeeking = false;

  /// Last native error message per player. media_kit also reports errors mpv
  /// recovers from (e.g. a reconnected `tcp:` read), so a diagnostic only
  /// means "failed" if the player then unloads (idle) on its own.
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
  final BehaviorSubject<Duration> _positionSubject =
      BehaviorSubject.seeded(Duration.zero);
  final BehaviorSubject<Duration> _durationSubject =
      BehaviorSubject.seeded(Duration.zero);
  final BehaviorSubject<Duration> _bufferedSubject =
      BehaviorSubject.seeded(Duration.zero);
  final BehaviorSubject<double> _volumeSubject = BehaviorSubject.seeded(1.0);
  final BehaviorSubject<double> _speedSubject = BehaviorSubject.seeded(1.0);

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

  PlayerEngine({Player? playerA, Player? playerB}) {
    _playerA = playerA ??
        Player(
            configuration: const PlayerConfiguration(
                title: 'BloomeeTunes', bufferSize: 4 * 1024 * 1024));
    _playerB = playerB ??
        Player(
            configuration: const PlayerConfiguration(
                title: 'BloomeeTunes', bufferSize: 4 * 1024 * 1024));

    _nativeConfiguration = Future.wait([
      _configureNativePlayer(_playerA),
      _configureNativePlayer(_playerB),
    ]).then((_) {});

    _activePlayerSubject = BehaviorSubject.seeded(_playerA);
    _subs = _buildSubscriptions();
  }

  Future<void> _configureNativePlayer(Player player) async {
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
        // media_kit enables disk caching by default. In that mode mpv's byte
        // limit caps packet metadata, not downloaded audio. Bound both time
        // and in-memory bytes, including the paused standby player.
        await native.setProperty('cache-on-disk', 'no');
        await native.setProperty('cache', 'auto');
        await native.setProperty('cache-secs', '20');
        await native.setProperty('demuxer-readahead-secs', '20');
        await native.setProperty('demuxer-max-bytes', '${4 * 1024 * 1024}');
        await native.setProperty('demuxer-max-back-bytes', '${1024 * 1024}');
        await native.setProperty('network-timeout', '15');
        await native.setProperty('stream-lavf-o',
            'reconnect=1,reconnect_streamed=1,reconnect_delay_max=5');
      } catch (error, stack) {
        log('Could not configure native playback buffering',
            name: 'PlayerEngine', error: error, stackTrace: stack);
      }
    }
  }

  List<StreamSubscription> _buildSubscriptions() {
    return [
      if (Platform.isIOS)
        IosPlayback.events.listen(_handleIosPlayback, onError: (Object e) {
          if (_iosPlayback != null) _triggerEngineFailure(e.toString());
        }),
      _activePlayerSubject.switchMap((p) => p.stream.playing).listen((playing) {
        if (_iosPlayback != null) return;
        _playingSubject.add(playing && state != EngineState.error);
        _deriveState();
      }),
      _activePlayerSubject.switchMap((p) => p.stream.position).listen((pos) {
        if (_iosPlayback != null) return;
        if (pos > Duration.zero && !_switchingTrack) {
          _lastPlaybackPosition = pos;
        }
        _positionSubject.add(pos);
        _checkCrossfadeTrigger(pos);
        _syncMusicHaptics();
      }),
      _activePlayerSubject.switchMap((p) => p.stream.duration).listen((d) {
        if (_iosPlayback != null) return;
        _durationSubject.add(d);
        _deriveState();
      }),
      _activePlayerSubject.switchMap((p) => p.stream.buffer).listen((value) {
        if (_iosPlayback == null) _bufferedSubject.add(value);
      }),
      _activePlayerSubject
          .switchMap((p) => p.stream.buffering)
          .listen((_) => _deriveState()),
      _activePlayerSubject
          .switchMap((p) => p.stream.completed)
          .listen((completed) {
        if (_iosPlayback != null) return;
        if (completed && _hasMedia && !_disposed && !_crossfadeTriggered) {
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
      _activePlayerSubject.switchMap((p) => p.stream.volume).listen((v) {
        if (!_isTransitioning && _iosPlayback == null) {
          _volumeSubject.add((v / 100.0).clamp(0.0, 1.0));
        }
      }),
      _playerA.stream.error.listen((error) {
        unawaited(_handlePlayerDiagnostic(_playerA, error));
      }),
      _playerB.stream.error.listen((error) {
        unawaited(_handlePlayerDiagnostic(_playerB, error));
      }),
      _playerA.stream.volume.listen((v) => _playerAVolume = v),
      _playerB.stream.volume.listen((v) => _playerBVolume = v),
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
    _lastPlaybackPosition = position;
    _positionSubject.add(position);
    _durationSubject.add(Duration(milliseconds: event['duration'] as int));
    _bufferedSubject.add(Duration(milliseconds: event['buffered'] as int));
    _playingSubject.add(event['playing'] == true);
    _iosPlaybackRate = (event['rate'] as num).toDouble();
    _suppressIdleUntilMediaLoads = false;
    _stateSubject.add(
        event['buffering'] == true ? EngineState.buffering : EngineState.ready);
    if (event['ended'] == true) {
      _handleCompletion();
    } else {
      _syncMusicHaptics();
    }
  }

  Future<void> _closeIosPlayback() async {
    final ios = _iosPlayback;
    _iosPlayback = null;
    _iosOpening = false;
    _iosPlaybackRate = 0;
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
    if (player == _active && _hasMedia) {
      _triggerEngineFailure(diagnostic);
    } else if (player == _standby) {
      _standbyPreloaded = false;
    }
  }

  void _checkCrossfadeTrigger(Duration pos) {
    if (_disposed || !_hasMedia || crossfadeDuration <= Duration.zero) return;
    if (Platform.isIOS && !_standbyPreloaded) return;
    if (_crossfadeTriggered || _isTransitioning || _loopMode == LoopMode.one) {
      return;
    }
    final dur = _durationSubject.value;
    if (dur <= Duration.zero) return;
    final remaining = dur - pos;
    if (remaining <= crossfadeDuration && remaining.inMilliseconds > 50) {
      _crossfadeTriggered = true;
      _handleCompletion();
    }
  }

  void _triggerEngineFailure(String error) {
    if (_disposed || state == EngineState.error) return;
    _hasMedia = false;
    setNextMusicHapticsSource(null);
    _musicHaptics.setSource(null);
    _suppressIdleUntilMediaLoads = false;
    _playingSubject.add(false);
    _stateSubject.add(EngineState.error);
    _errorController.add(error);
  }

  /// Stops [player] on purpose. The resulting idle state is our own doing,
  /// so diagnostics from its earlier playback must not turn it into a load
  /// failure (of whichever track is current by then).
  Future<void> _stopPlayer(Player player) async {
    _nativeDiagnostics.remove(player);
    final access = _iosAccess.remove(player);
    try {
      await player.stop();
    } catch (_) {
      // The player may already be closed by the transport.
    } finally {
      await access?.release().catchError((_) {});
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
    _lastPlaybackPosition = p.state.position;
    _playingSubject.add(p.state.playing);
    _positionSubject.add(p.state.position);
    _durationSubject.add(p.state.duration);
    _bufferedSubject.add(p.state.buffer);
    _activePlayerSubject.add(p);
    _deriveState();
    final diagnostic = _nativeDiagnostics[p];
    if (diagnostic != null) {
      unawaited(_handlePlayerDiagnostic(p, diagnostic));
    }
  }

  void _handleCompletion() {
    if (_disposed || !_hasMedia || _loopMode == LoopMode.one) return;
    _musicHaptics.suspend();
    _stateSubject.add(EngineState.completed);
    _completionController.add(null);
  }

  void _deriveState() {
    if (_disposed || _iosPlayback != null) return;
    if (!_hasMedia) {
      if (!_suppressIdleUntilMediaLoads && state != EngineState.error) {
        _stateSubject.add(EngineState.idle);
      }
      return;
    }
    _suppressIdleUntilMediaLoads = false;
    final player = _active;
    if (player.state.buffering) {
      _stateSubject.add(EngineState.buffering);
    } else if (_isTransitioning) {
      _stateSubject.add(EngineState.ready);
    } else if (player.state.duration > Duration.zero ||
        player.state.position > Duration.zero ||
        player.state.playing) {
      _stateSubject.add(EngineState.ready);
    } else {
      _stateSubject.add(EngineState.loading);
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

  void _setHapticSource(Uri uri, Map<String, String>? headers) {
    _hapticsPauseRequested = false;
    _hapticsSeeking = false;
    _hapticsSeekEpoch++;
    _musicHaptics.setSource(uri, headers: headers);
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
        _hapticsSeeking ||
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
  Duration get position => _positionSubject.value;
  Duration get duration => _durationSubject.value;
  Duration get buffered => _bufferedSubject.value;
  double get volume => _volumeSubject.value;
  double get speed => _speedSubject.value;
  LoopMode get loopMode => _loopMode;
  Stream<EngineState> get stateStream => _stateSubject.stream;
  Stream<bool> get playingStream => _playingSubject.stream;
  Stream<Duration> get positionStream => _positionSubject.stream;
  Stream<Duration> get durationStream => _durationSubject.stream;
  Stream<Duration> get bufferedStream => _bufferedSubject.stream;
  Stream<double> get volumeStream => _volumeSubject.stream;
  Stream<double> get speedStream => _speedSubject.stream;
  Stream<void> get completionStream => _completionController.stream;
  Stream<String> get errorStream => _errorController.stream;

  void setLoadingState() {
    if (_disposed) return;
    setNextMusicHapticsSource(null);
    _musicHaptics.setSource(null);
    _suppressIdleUntilMediaLoads = true;
    _stateSubject.add(EngineState.loading);
  }

  Future<EngineResult> openDirect(Uri uri,
      {Map<String, String>? httpHeaders,
      Uri? analysisUri,
      bool autoPlay = true,
      Duration? initialPosition}) async {
    if (_disposed) return EngineFailure('Engine disposed');
    _switchingTrack = false;
    _lastPlaybackPosition = initialPosition ?? Duration.zero;
    final gen = ++_generation;
    _nativeDiagnostics.remove(_active);

    _oldPlayerFader.cancel();
    _newPlayerFader.cancel();
    _fadeCleanupTimer?.cancel();
    _fadeOutCleanupTimer?.cancel();

    _isTransitioning = false;
    _crossfadeTriggered = false;
    _hasMedia = false;

    setLoadingState();
    IosMusicFileAccess? acquiring;

    try {
      await _closeIosPlayback();
      if (_disposed || _generation != gen) return EngineCanceled();
      if (Platform.isIOS && IosPlayback.handles(uri)) {
        final ios = IosPlayback();
        _iosPlayback = ios;
        _iosOpening = true;
        await Future.wait([_stopPlayer(_active), clearPreload()]);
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
        _setHapticSource(analysisUri ?? uri, null);
        return EngineSuccess();
      }
      await _nativeConfiguration;
      if (_disposed || _generation != gen) return EngineCanceled();
      final player = _active;
      if (_iosAccess.containsKey(player)) await _stopPlayer(player);
      if (Platform.isIOS && uri.scheme == IosMusicReference.scheme) {
        acquiring = await IosMusicLibrary.acquireForPlayback(uri);
      }
      if (_disposed || _generation != gen) return EngineCanceled();
      final playbackUri = acquiring?.uri ?? uri;
      if (acquiring != null) {
        _iosAccess[player] = acquiring;
        acquiring = null;
      }
      await player.setVolume(_userVolume * 100.0);
      if (_disposed || _generation != gen) return EngineCanceled();
      if (Platform.isIOS) await player.setRate(speed);
      if (_disposed || _generation != gen) return EngineCanceled();
      await player.open(
          Media(playbackUri.toString(),
              httpHeaders: httpHeaders, start: initialPosition),
          play: autoPlay);
      if (_disposed || _generation != gen) return EngineCanceled();

      _hasMedia = true;
      // FIX M-09: Apply EQ only to active player after open; standby gets it
      // when it becomes active (after _swapActivePlayer in crossfade paths).
      if (_eqEnabled) await _applyEqualizerToPlayer(_active);
      _deriveState();
      _setHapticSource(analysisUri ?? uri, httpHeaders);
      return EngineSuccess();
    } catch (e) {
      if (_generation != gen) return EngineCanceled();
      await _closeIosPlayback();
      if (_generation != gen) return EngineCanceled();
      _triggerEngineFailure(e.toString());
      return EngineFailure(e);
    } finally {
      await acquiring?.release().catchError((_) {});
    }
  }

  Future<EngineResult> activatePreloaded({bool autoPlay = true}) async {
    if (_disposed || !_standbyPreloaded || _preloadedNextUri == null) {
      if (_pendingPreloadUri != null) {
        final uri = _pendingPreloadUri!;
        final headers = _pendingPreloadHeaders;
        final analysis = _pendingPreloadAnalysis;
        _pendingPreloadUri = null;
        _pendingPreloadHeaders = null;
        _pendingPreloadAnalysis = null;
        return openDirect(uri,
            httpHeaders: headers, analysisUri: analysis, autoPlay: autoPlay);
      }
      return EngineFailure('Not preloaded');
    }

    final gen = ++_generation;
    _oldPlayerFader.cancel();
    _newPlayerFader.cancel();
    _fadeCleanupTimer?.cancel();
    _fadeOutCleanupTimer?.cancel();
    _isTransitioning = false;
    _crossfadeTriggered = false;

    setLoadingState();
    _beginTrackSwitch();
    final oldPlayer = _active;
    final newPlayer = _standby;
    final nextUri = _preloadedNextUri!;
    final nextHeaders = _preloadedNextHeaders;
    final nextAnalysis = _preloadedNextAnalysis;

    try {
      // Not awaited: the new track starts without waiting for the old one to
      // unload. Its idle notification may arrive before the swap below.
      _stopPlayer(oldPlayer);
      if (_generation != gen || _disposed) return EngineCanceled();

      await newPlayer.setVolume(_userVolume * 100.0);
      if (_generation != gen || _disposed) return EngineCanceled();

      if (autoPlay) {
        try {
          await newPlayer.play();
        } catch (e) {
          log('Socket dropped while idle on standby. Executing fallback re-open.',
              name: 'PlayerEngine');
          await newPlayer.open(
              Media((_iosAccess[newPlayer]?.uri ?? nextUri).toString(),
                  httpHeaders: nextHeaders),
              play: true);
        }
      }

      if (_generation != gen || _disposed) return EngineCanceled();

      _standbyPreloaded = false;
      _preloadedNextUri = null;
      _hasMedia = true;

      _swapActivePlayer();
      _setHapticSource(nextAnalysis ?? nextUri, nextHeaders);
      // FIX M-09: Apply EQ to the newly active player after swap.
      if (_eqEnabled) await _applyEqualizerToPlayer(_active);

      return EngineSuccess();
    } catch (e) {
      if (_generation != gen) return EngineCanceled();
      _switchingTrack = false;
      _stopPlayer(newPlayer);
      _standbyPreloaded = false;
      _triggerEngineFailure(e.toString());
      return EngineFailure(e);
    }
  }

  Future<EngineResult> crossfadeToPreloaded(Duration duration) async {
    if (_disposed) return EngineFailure('Engine disposed');

    if (!_standbyPreloaded) {
      if (_pendingPreloadUri != null) {
        final uri = _pendingPreloadUri!;
        final headers = _pendingPreloadHeaders;
        final analysis = _pendingPreloadAnalysis;
        _pendingPreloadUri = null;
        _pendingPreloadHeaders = null;
        _pendingPreloadAnalysis = null;
        return openDirect(uri,
            httpHeaders: headers, analysisUri: analysis, autoPlay: true);
      }
      return EngineFailure('Not preloaded');
    }

    _oldPlayerFader.cancel();
    _newPlayerFader.cancel();
    _fadeCleanupTimer?.cancel();
    _fadeOutCleanupTimer?.cancel();

    final gen = ++_generation;
    _isTransitioning = true;
    _crossfadeTriggered = false;

    setLoadingState();
    _beginTrackSwitch();

    final oldPlayer = _active;
    final newPlayer = _standby;
    final oldStartVol = _aIsActive ? _playerAVolume : _playerBVolume;
    final nextUri = _preloadedNextUri!;
    final nextHeaders = _preloadedNextHeaders;
    final nextAnalysis = _preloadedNextAnalysis;

    try {
      await newPlayer.setVolume(0.0);
      try {
        await newPlayer.play();
      } catch (e) {
        log('Socket dropped while idle on standby. Executing fallback re-open.',
            name: 'PlayerEngine');
        await newPlayer.open(
            Media((_iosAccess[newPlayer]?.uri ?? nextUri).toString(),
                httpHeaders: nextHeaders),
            play: true);
      }

      if (_generation != gen || _disposed) {
        _stopPlayer(newPlayer);
        return EngineCanceled();
      }

      _standbyPreloaded = false;
      _preloadedNextUri = null;
      _hasMedia = true;

      _swapActivePlayer();
      _setHapticSource(nextAnalysis ?? nextUri, nextHeaders);
      // FIX M-09: Apply EQ to the new active player immediately after swap.
      if (_eqEnabled) await _applyEqualizerToPlayer(_active);

      _oldPlayerFader.fade(oldPlayer, oldStartVol, 0.0, duration);
      _newPlayerFader.fade(newPlayer, 0.0, _userVolume * 100.0, duration);

      _fadeCleanupTimer = Timer(duration, () async {
        if (!_disposed) {
          _oldPlayerFader.cancel();
          _newPlayerFader.cancel();
          await _stopPlayer(oldPlayer);
          await oldPlayer.setVolume(_userVolume * 100.0).catchError((_) {});
          await newPlayer.setVolume(_userVolume * 100.0).catchError((_) {});
          _isTransitioning = false;

          if (_pendingPreloadUri != null) {
            final uri = _pendingPreloadUri!;
            final headers = _pendingPreloadHeaders;
            _pendingPreloadUri = null;
            _pendingPreloadHeaders = null;
            preloadNext(uri, httpHeaders: headers);
          }
        }
      });

      return EngineSuccess();
    } catch (e) {
      if (_generation != gen) return EngineCanceled();
      _switchingTrack = false;
      _oldPlayerFader.cancel();
      _newPlayerFader.cancel();
      _fadeCleanupTimer?.cancel();
      _isTransitioning = false;
      _active.setVolume(_userVolume * 100.0).catchError((_) {});
      _triggerEngineFailure(e.toString());
      return EngineFailure(e);
    }
  }

  void fadeOutActive(Duration duration) {
    if (_disposed) return;
    _musicHaptics.setSource(null);
    if (_iosPlayback != null) {
      unawaited(_closeIosPlayback());
      return;
    }
    final player = _active;
    if (!player.state.playing) {
      _stopPlayer(player);
      return;
    }
    _isTransitioning = true;
    final startVol = (_aIsActive ? _playerAVolume : _playerBVolume)
        .clamp(0.0, _userVolume * 100.0);
    _oldPlayerFader.cancel();
    _oldPlayerFader.fade(player, startVol, 0.0, duration);
    _fadeOutCleanupTimer?.cancel();
    _fadeOutCleanupTimer = Timer(duration, () {
      if (!_disposed) {
        _oldPlayerFader.cancel();
        _stopPlayer(player);
        player.setVolume(_userVolume * 100.0).catchError((_) {});
        _isTransitioning = false;
      }
    });
  }

  Future<void> stop({bool keepLoadingState = false}) async {
    if (_disposed) return;
    setNextMusicHapticsSource(null);
    _musicHaptics.setSource(null);
    _switchingTrack = false;
    _lastPlaybackPosition = Duration.zero;
    ++_generation;
    ++_preloadGeneration;
    _nativeDiagnostics.clear();

    _oldPlayerFader.cancel();
    _newPlayerFader.cancel();
    _fadeCleanupTimer?.cancel();
    _fadeOutCleanupTimer?.cancel();

    _isTransitioning = false;
    _crossfadeTriggered = false;
    _hasMedia = false;
    _standbyPreloaded = false;
    _preloadedNextUri = null;
    _preloadedNextHeaders = null;
    _preloadedNextAnalysis = null;
    _pendingPreloadUri = null;
    _pendingPreloadHeaders = null;
    _pendingPreloadAnalysis = null;

    if (!keepLoadingState) _suppressIdleUntilMediaLoads = false;

    _positionSubject.add(Duration.zero);
    _durationSubject.add(Duration.zero);
    _bufferedSubject.add(Duration.zero);
    _playingSubject.add(false);

    try {
      await _closeIosPlayback();
      await Future.wait([_stopPlayer(_playerA), _stopPlayer(_playerB)]);
      final vol = _userVolume * 100.0;
      await Future.wait([_playerA.setVolume(vol), _playerB.setVolume(vol)]);
    } catch (e) {
      log('Stop error: $e', name: 'PlayerEngine');
    }

    if (!keepLoadingState) _stateSubject.add(EngineState.idle);
  }

  Future<void> play() async {
    if (_disposed) return;
    _hapticsPauseRequested = false;
    final ios = _iosPlayback;
    if (ios == null) {
      await _active.play();
    } else {
      await ios.send('play');
    }
  }

  Future<void> pause() async {
    if (_disposed) return;
    _hapticsPauseRequested = true;
    _musicHaptics.suspend();
    final ios = _iosPlayback;
    if (ios == null) {
      await _active.pause();
    } else {
      await ios.send('pause');
    }
  }

  Future<void> seek(Duration position) async {
    if (_disposed) return;
    final ios = _iosPlayback;
    final actualDuration = ios == null ? _active.state.duration : duration;
    if (actualDuration <= Duration.zero) return;
    final clamped = Duration(
        milliseconds:
            position.inMilliseconds.clamp(0, actualDuration.inMilliseconds));
    _lastPlaybackPosition = clamped;
    final epoch = ++_hapticsSeekEpoch;
    _hapticsSeeking = true;
    _musicHaptics.suspend();
    try {
      if (ios == null) {
        await _active.seek(clamped);
      } else {
        await ios.seek(clamped);
      }
    } finally {
      if (_hapticsSeekEpoch == epoch) _hapticsSeeking = false;
    }
  }

  Future<void> setVolume(double value) async {
    if (_disposed) return;
    _userVolume = value.clamp(0.0, 1.0);
    _syncMusicHaptics();
    await _iosPlayback?.send('volume', _userVolume);
    if (!_isTransitioning) {
      final vol = _userVolume * 100.0;
      await Future.wait([_playerA.setVolume(vol), _playerB.setVolume(vol)]);
    }
    _volumeSubject.add(_userVolume);
  }

  Future<void> setSpeed(double speed) async {
    if (_disposed) return;
    final ios = _iosPlayback;
    if (ios == null) {
      await _active.setRate(speed);
    } else {
      _musicHaptics.suspend();
      await ios.send('speed', speed);
    }
    _syncMusicHaptics();
    _speedSubject.add(speed);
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
      {Map<String, String>? httpHeaders, Uri? analysisUri}) async {
    if (_disposed) return false;
    if (Platform.isIOS && (_iosPlayback != null || IosPlayback.handles(uri))) {
      await clearPreload();
      return false;
    }
    final preload = ++_preloadGeneration;
    if (_standbyPreloaded &&
        _preloadedNextUri == uri &&
        _preloadedNextAnalysis == analysisUri &&
        _preloadedNextHeaders == httpHeaders) {
      return true;
    }

    if (_isTransitioning) {
      _pendingPreloadUri = uri;
      _pendingPreloadHeaders = httpHeaders;
      _pendingPreloadAnalysis = analysisUri;
      _preloadedNextUri = uri;
      _preloadedNextHeaders = httpHeaders;
      _preloadedNextAnalysis = analysisUri;
      return true;
    }

    IosMusicFileAccess? acquiring;
    final player = _standby;
    _standbyPreloaded = false;
    try {
      await _nativeConfiguration;
      if (_disposed || preload != _preloadGeneration) return false;
      if (_iosAccess.containsKey(player)) await _stopPlayer(player);
      if (_disposed || preload != _preloadGeneration) return false;
      if (Platform.isIOS && uri.scheme == IosMusicReference.scheme) {
        acquiring =
            await IosMusicLibrary.acquireForPlayback(uri, preloading: true);
      }
      if (_disposed || preload != _preloadGeneration || player != _standby) {
        return false;
      }
      final playbackUri = acquiring?.uri ?? uri;
      if (acquiring != null) {
        _iosAccess[player] = acquiring;
        acquiring = null;
      }
      _nativeDiagnostics.remove(player);
      await player.setVolume(0);
      if (_disposed || preload != _preloadGeneration) return false;
      if (Platform.isIOS) await player.setRate(speed);
      if (_disposed || preload != _preloadGeneration) return false;
      await player.open(Media(playbackUri.toString(), httpHeaders: httpHeaders),
          play: false);
      if (_disposed || preload != _preloadGeneration) return false;
      _preloadedNextUri = uri;
      _preloadedNextHeaders = httpHeaders;
      _preloadedNextAnalysis = analysisUri;
      _standbyPreloaded = true;
      _pendingPreloadUri = null;
      _pendingPreloadHeaders = null;
      _pendingPreloadAnalysis = null;
      log('Preloaded next track: $uri', name: 'PlayerEngine');
      return true;
    } catch (e) {
      if (_disposed || preload != _preloadGeneration) return false;
      log('Preload failed: $e', name: 'PlayerEngine');
      _preloadedNextUri = null;
      _preloadedNextHeaders = null;
      _preloadedNextAnalysis = null;
      _standbyPreloaded = false;
      if (_iosAccess.containsKey(player)) await _stopPlayer(player);
      return false;
    } finally {
      await acquiring?.release().catchError((_) {});
    }
  }

  Future<void> clearPreload() async {
    ++_preloadGeneration;
    _preloadedNextUri = null;
    _preloadedNextHeaders = null;
    _preloadedNextAnalysis = null;
    _standbyPreloaded = false;
    _pendingPreloadUri = null;
    _pendingPreloadHeaders = null;
    _pendingPreloadAnalysis = null;
    if (!_isTransitioning) await _stopPlayer(_standby);
  }

  bool get isPreloaded => _standbyPreloaded || _pendingPreloadUri != null;

  // ── Equalizer ──────────────────────────────────────────────────────────────

  List<EqualizerBand> get equalizerBands => List.unmodifiable(_eqBands);
  bool get equalizerEnabled => _eqEnabled;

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

  /// FIX M-09: Applies the EQ filter with context-awareness.
  /// - During normal playback: apply to active player only.
  /// - When not transitioning: apply to both players so the standby
  ///   is ready for preload and crossfade with the correct filter.
  /// - After a crossfade completes: re-apply to the now-active player
  ///   via the post-crossfade Timer in crossfadeToPreloaded.
  Future<void> _applyEqualizer() async {
    if (_disposed) return;
    try {
      final filter = _eqEnabled ? _buildEqualizerFilter() : '';
      log('Applying EQ filter: ${filter.isEmpty ? '<off>' : filter}',
          name: 'PlayerEngine');

      if (_isTransitioning) {
        // During crossfade, only update the new active player (post-swap).
        // The old player is fading out and will be stopped soon anyway.
        await _applyEqualizerToPlayer(_active);
      } else {
        // Outside of transition, apply to both so preloaded standby is ready.
        await Future.wait([
          _applyEqualizerToPlayer(_playerA),
          _applyEqualizerToPlayer(_playerB),
        ]);
      }
    } catch (e) {
      log('Equalizer apply error: $e', name: 'PlayerEngine');
    }
  }

  Future<void> _applyEqualizerToPlayer(Player player) async {
    if (_disposed) return;
    try {
      final filter = _eqEnabled ? _buildEqualizerFilter() : '';
      final platform = player.platform;
      if (platform is NativePlayer) {
        await platform.setProperty('af', filter);
      }
    } catch (e) {
      log('Equalizer apply to player error: $e', name: 'PlayerEngine');
    }
  }

  String _buildEqualizerFilter() {
    final parts = <String>[];
    for (var i = 0; i < _eqBands.length; i++) {
      final band = _eqBands[i];
      if (band.gain.abs() < 0.05) continue;

      final width = switch (i) {
        0 || 1 => 1.8,
        8 || 9 => 1.6,
        _ => 1.25,
      };

      parts.add(
        'equalizer=f=${band.centerFrequency}:t=o:w=$width:g=${band.gain.toStringAsFixed(2)}',
      );
    }
    if (parts.isEmpty) return '';
    return 'lavfi=[${parts.join(',')}]';
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _musicHaptics.setEnabled(false);
    _musicHaptics.setSource(null);
    ++_generation;
    await _closeIosPlayback();

    _oldPlayerFader.dispose();
    _newPlayerFader.dispose();
    _fadeCleanupTimer?.cancel();
    _fadeOutCleanupTimer?.cancel();
    _eqApplyDebounceTimer?.cancel();
    _isTransitioning = false;

    for (final sub in _subs) {
      await sub.cancel();
    }

    await _nativeConfiguration;
    await _activePlayerSubject.close();
    await Future.wait([_playerA.dispose(), _playerB.dispose()]);
    for (final access in _iosAccess.values) {
      await access.release().catchError((_) {});
    }
    _iosAccess.clear();
    await _stateSubject.close();
    await _playingSubject.close();
    await _positionSubject.close();
    await _durationSubject.close();
    await _bufferedSubject.close();
    await _volumeSubject.close();
    await _speedSubject.close();
    await _completionController.close();
    await _errorController.close();
    await _eqEnabledSubject.close();
    await _eqBandGainsSubject.close();
    await _musicHapticsConfigSubject.close();
  }
}
