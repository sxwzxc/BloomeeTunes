import 'dart:developer';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Bloomee/core/adapters/track_adapter.dart';
import 'package:Bloomee/core/models/exported.dart' hide MediaItem;
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/core/constants/sentinel_values.dart';
import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/services/backup/serial_executor.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/player/media_resolver_service.dart';
import 'package:Bloomee/services/player/music_haptics.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/services/player/player_error_handler.dart';
import 'package:Bloomee/services/player/queue_manager.dart';
import 'package:Bloomee/services/player/recently_played_tracker.dart';
import 'package:Bloomee/services/stems/stem_models.dart';
import 'package:Bloomee/services/stems/stem_playback_resolver.dart';
import 'package:Bloomee/services/stems/stem_service.dart';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:async/async.dart';
import 'package:easy_debounce/easy_debounce.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:rxdart/rxdart.dart';

/// What a playlist's play button does (see
/// [BloomeeMusicPlayer.playOrResumePlaylist]).
enum PlaylistPlayAction { resume, resyncAndResume, load }

typedef _PreparedPlan = ({PlaybackPlan plan, int generation});

/// BloomeeTunes main audio player.
///
/// Extends [BaseAudioHandler] so the OS MediaSession contract is satisfied:
/// the notification, headset buttons, lock screen, and Android Auto all work
/// correctly without any extra native code.
///
/// ## Audio Session / Focus Lifecycle
/// AudioSession.configure() is called **before** this class is instantiated
/// (in audio_service_initializer.dart → setupPlayerCubit()). By the time the
/// first user tap reaches play(), the session is already fully configured and
/// setActive(true) → requestAudioFocus() is guaranteed to work.
///
/// ## Interruption Handling
/// The handler is **synchronous** — matches the official audio_session example.
/// Per the audio_session documentation:
///   - AudioInterruptionType.pause END → auto-resume (e.g. call ended)
///   - AudioInterruptionType.unknown END → do NOT auto-resume (user must press play)
/// The `_shouldResumeAfterInterruption` bool is a single field encoding one decision.
///
/// ## Concurrency
/// All play/resolve operations use [CancelableCompleter] / [CancelableOperation]
/// so that rapid track skipping never leaves orphaned network requests.
class BloomeeMusicPlayer extends BaseAudioHandler
    with SeekHandler, QueueHandler {
  late PlayerEngine engine;

  late PlayerErrorHandler _errorHandler;
  late QueueManager _queueManager;
  late RecentlyPlayedTracker _recentlyPlayedTracker;
  late MediaResolverService _resolver;
  late StemPlaybackResolver _stemResolver;
  final StemService? stemService;
  final _stemCommands = SerialExecutor();
  final _stemModes = BehaviorSubject.seeded(StemMode.original);
  PlaybackPlan? _audibleStem;
  StemMode _preferredStemMode = StemMode.original;
  int _stemRequest = 0;
  bool _replacingStem = false;

  StemMode get stemMode => _stemModes.value;
  Stream<StemMode> get stemModeStream => _stemModes.stream.distinct();

  // Long-lived stream subjects — kept open to prevent downstream StreamBuilder
  // widgets from entering error state when the player is revived.
  BehaviorSubject<bool> fromPlaylist = BehaviorSubject<bool>.seeded(false);
  BehaviorSubject<LoopMode> loopMode =
      BehaviorSubject<LoopMode>.seeded(LoopMode.off);
  BehaviorSubject<bool> isResolving = BehaviorSubject<bool>.seeded(false);

  bool _isDisposed = false;
  bool _restoringSession = false;
  late Future<void> _sessionReady;
  Future<void> get sessionReady => _sessionReady;
  Future<void> _audioSettingsWrite = Future.value();

  // ── Concurrency tokens ─────────────────────────────────────────────────────
  CancelableCompleter<void>? _playCompleter;
  bool _playRequested = false;
  Duration _retryPosition = Duration.zero;
  CancelableOperation<StemPlaybackPlans>? _currentResolveOp;
  bool _isAdvancing = false;

  // ── Preload identity ───────────────────────────────────────────────────────
  _PreparedPlan? _preloadedPlan;
  ({String id, StemMode mode})? _preloadTarget;
  int _preloadGeneration = 0;

  // ── Stream subscriptions ───────────────────────────────────────────────────
  StreamSubscription? _engineStateSub;
  StreamSubscription? _completionSub;
  StreamSubscription? _errorSub;
  StreamSubscription? _queueSyncSub;
  StreamSubscription? _positionSuccessSub;
  StreamSubscription<String?>? _stemBundleSub;
  StreamSubscription<bool>? _stemLookaheadSub;
  StreamSubscription<AudioInterruptionEvent>? _audioInterruptionSub;
  StreamSubscription<void>? _audioNoisySub;

  // ── Audio session state ────────────────────────────────────────────────────
  AudioSession? _audioSession;
  // Volume before duck — restored when duck ends.
  double? _volumeBeforeDuck;
  // True only when we paused due to an interruption with AudioInterruptionType.pause.
  // Per audio_session docs: only resume automatically on 'pause' end, never on 'unknown'.
  bool _shouldResumeAfterInterruption = false;
  int _transportRequest = 0;

  // ── M-12 ──────────────────────────────────────────────────────────────────
  Duration _savedPositionForRevive = Duration.zero;

  // ── Modular component accessors ───────────────────────────────────────────
  BehaviorSubject<bool> get shuffleMode => _queueManager.shuffleMode;
  BehaviorSubject<PlayerError?> get lastError => _errorHandler.lastError;

  @override
  BehaviorSubject<String> get queueTitle => _queueManager.queueTitle;

  Track _currentTrack = trackNull;
  Track get currentTrackInfo => _currentTrack;

  /// Unmodifiable.
  List<Track> get queueTracks => _queueManager.tracks;
  int get currentQueueIndex => _queueManager.currentIndex;

  // ─── Constructor ───────────────────────────────────────────────────────────

  BloomeeMusicPlayer({this.stemService}) {
    _initEngine();
    _initModules();
    _initSubscriptions();
    _setupInterruptionListeners();
    _sessionReady = _restorePlayerPreferencesAndSession();
  }

  Future<void> _restorePlayerPreferencesAndSession() async {
    await Future.wait([_restoreEngineSettings(), _restoreLastSession()]);
  }

  /// Restores the last queue and playback modes before the player is exposed.
  ///
  /// Intentionally does NOT auto-play — the user must tap play to resume.
  /// Guarded by [_isDisposed] so a rapid dispose() during cold start is safe.
  Future<void> _restoreLastSession() async {
    if (_isDisposed) return;
    _restoringSession = true;
    try {
      final mode = await _queueManager.restoreQueueState();
      if (_isDisposed || mode == null) return;
      final track = _queueManager.currentTrack;
      if (track != null) _updateCurrentTrack(track);
      await _applyLoopMode(mode);
    } catch (e) {
      log('Session restore failed: $e', name: 'BloomeeMusicPlayer');
    } finally {
      _restoringSession = false;
    }
  }

  // ─── Engine & Module Initialization ───────────────────────────────────────

  void _initEngine() {
    _isDisposed = false;
    engine = PlayerEngine();
  }

  /// Attaches to the already-configured AudioSession singleton and subscribes
  /// to interruption events. Since setupAudioSession() ran before this class
  /// was constructed, AudioSession.instance is guaranteed to be configured.
  ///
  /// This method is synchronous in its listener setup — it only calls `.then()`
  /// to retrieve the singleton, not to do async work. The listeners themselves
  /// are synchronous per the official audio_session example pattern.
  void _setupInterruptionListeners() {
    AudioSession.instance.then((session) {
      if (_isDisposed) return;
      _audioSession = session;

      // Cancel any existing subs first (safe for revive() calls).
      _audioInterruptionSub?.cancel();
      _audioNoisySub?.cancel();

      // Synchronous listener body: per audio_session official example, the
      // handler does NOT use async/await. Operations like pause/play are
      // called fire-and-forget — the engine queues them internally.
      _audioInterruptionSub =
          session.interruptionEventStream.listen(_handleInterruptionSync);

      _audioNoisySub = session.becomingNoisyEventStream
          .listen((_) => _onHeadphonesUnplugged());
    });
  }

  // ─── Interruption Handler ─────────────────────────────────────────────────

  /// Synchronous interruption handler.
  ///
  /// CRITICAL: This MUST be synchronous. The audio_session official example
  /// (pub.dev/packages/audio_session/example) uses synchronous calls throughout.
  /// Async handlers create a race: if BEGIN and END events arrive close together
  /// (short call, short notification), two async handlers can run concurrently
  /// and read/write `_shouldResumeAfterInterruption` in undefined order.
  ///
  /// Per the audio_session documentation:
  ///   - `pause` END   → interruption ended, auto-resume
  ///   - `unknown` END → interruption ended, do NOT auto-resume (user presses play)
  void _handleInterruptionSync(AudioInterruptionEvent event) {
    if (_isDisposed) return;

    if (event.begin) {
      switch (event.type) {
        case AudioInterruptionType.duck:
          // Lower volume to 35% for notifications/navigation. Restore on end.
          _volumeBeforeDuck ??= engine.volume;
          engine.setVolume((engine.volume * 0.35).clamp(0.0, 1.0));

        case AudioInterruptionType.pause:
        case AudioInterruptionType.unknown:
          // Both map to "pause" on begin — the distinction matters only on END.
          _shouldResumeAfterInterruption =
              _playRequested || engine.playbackIntent;
          _playRequested = false;
          _transportRequest++;
          engine.pause(); // fire-and-forget — engine queues the command
      }
      return;
    }

    // — Interruption ended —
    switch (event.type) {
      case AudioInterruptionType.duck:
        final prev = _volumeBeforeDuck;
        _volumeBeforeDuck = null;
        if (prev != null) engine.setVolume(prev.clamp(0.0, 1.0));

      case AudioInterruptionType.pause:
        // e.g. short phone call ended, alarm finished → auto-resume.
        if (_shouldResumeAfterInterruption) {
          _shouldResumeAfterInterruption = false;
          _resumePlaybackAfterInterruption();
        }

      case AudioInterruptionType.unknown:
        // Per audio_session docs: "The interruption ended but we should NOT resume."
        // This includes the case where the OS sends AUDIOFOCUS_LOSS (permanent)
        // followed later by AUDIOFOCUS_GAIN — the user should press play manually.
        _shouldResumeAfterInterruption = false;
    }
  }

  /// Re-requests audio focus and resumes playback after an interruption ends.
  /// Called fire-and-forget from the synchronous handler.
  void _resumePlaybackAfterInterruption() {
    final request = ++_transportRequest;
    _activateAudioSession().then((granted) {
      if (granted && !_isDisposed && request == _transportRequest) {
        _playRequested = true;
        engine.play();
      }
    }).catchError((Object e) {
      log('Resume after interruption failed: $e', name: 'BloomeeMusicPlayer');
    });
  }

  void _onHeadphonesUnplugged() {
    if (!_isDisposed) unawaited(pause());
  }

  // ─── Audio Session Activation ──────────────────────────────────────────────

  Future<bool> _activateAudioSession() async {
    try {
      final session = _audioSession ?? await AudioSession.instance;
      _audioSession = session;
      return await session.setActive(true);
    } catch (e) {
      log('setActive(true) failed: $e', name: 'BloomeeMusicPlayer');
      return false;
    }
  }

  Future<void> _deactivateAudioSession() async {
    try {
      await _audioSession?.setActive(false,
          avAudioSessionSetActiveOptions:
              AVAudioSessionSetActiveOptions.notifyOthersOnDeactivation);
    } catch (_) {}
  }

  // Only terminal stops release the shared iOS session. The engine also stops
  // its decks while moving between tracks, so it cannot own session teardown.
  Future<void> _stopPlaybackEngine({bool releaseAudioSession = false}) async {
    final request = _transportRequest;
    final target = engine;
    await target.stop();
    if ((releaseAudioSession || Platform.isIOS) &&
        !_isDisposed &&
        request == _transportRequest &&
        identical(target, engine)) {
      await _deactivateAudioSession();
    }
  }

  // ─── Engine Settings Restore ───────────────────────────────────────────────

  Future<void> reloadPreferences() => _restoreEngineSettings();

  Future<void> _restoreEngineSettings() async {
    final target = engine;
    try {
      final dao = SettingsDAO(DBProvider.db);
      final audioSettings =
          await dao.getSettingStr(SettingKeys.playbackAudioSettings);
      if (_isDisposed || engine != target) return;
      await target.setPlaybackAudioSettings(
        PlaybackAudioSettings.fromJson(audioSettings),
      );
    } catch (e) {
      log('Playback audio settings restore failed: $e',
          name: 'BloomeeMusicPlayer');
    }
    if (_isDisposed || engine != target) return;
    try {
      final dao = SettingsDAO(DBProvider.db);

      final cfStr = await dao.getSettingStr(SettingKeys.crossfadeDuration);
      engine.crossfadeDuration =
          Duration(seconds: int.tryParse(cfStr ?? '0') ?? 0);

      final hapticsEnabled =
          await dao.getSettingBool(SettingKeys.musicHapticsEnabled) ?? false;
      final hapticsJson =
          await dao.getSettingStr(SettingKeys.musicHapticsConfig);
      engine.setMusicHapticsConfig(
        MusicHapticsConfig.fromJson(
          hapticsJson,
          fallbackEnabled: hapticsEnabled,
        ).copyWith(enabled: hapticsEnabled),
      );

      final eqSource = await dao.getSettingStr(SettingKeys.eqSource);
      if (eqSource == EqSourceValues.device) {
        // Device EQ mode: in-app EQ must stay off.
        await engine.setEqualizerEnabled(false);
        return;
      }

      final gainsJson = await dao.getSettingStr(SettingKeys.eqBandGains);
      if (gainsJson != null) {
        try {
          final gains = (jsonDecode(gainsJson) as List)
              .map((e) => (e as num).toDouble())
              .toList();
          if (gains.length == 10) {
            await engine.setEqualizerBandGains(gains, immediate: true);
          }
        } catch (_) {}
      }

      final eqOn = await dao.getSettingBool(SettingKeys.eqEnabled) ?? false;
      await engine.setEqualizerEnabled(eqOn);
    } catch (e) {
      log('restoreEngineSettings failed: $e', name: 'BloomeeMusicPlayer');
    }
  }

  Future<void> setPlaybackAudioSettings(PlaybackAudioSettings settings) =>
      _writePlaybackAudioSettings(
          (target) => target.setPlaybackAudioSettings(settings));

  @override
  Future<void> setSpeed(double speed) =>
      _writePlaybackAudioSettings((target) => target.setSpeed(speed));

  Future<void> _writePlaybackAudioSettings(
    Future<void> Function(PlayerEngine) update,
  ) {
    final target = engine;
    final operation = _audioSettingsWrite.then((_) async {
      await sessionReady;
      if (_isDisposed || engine != target) return;
      await update(target);
      await SettingsDAO(DBProvider.db).putSettingStr(
        SettingKeys.playbackAudioSettings,
        target.playbackAudioSettings.toJson(),
      );
    });
    _audioSettingsWrite = operation.catchError((Object _, StackTrace __) {});
    return operation;
  }

  // ─── Module Init ───────────────────────────────────────────────────────────

  void _initModules() {
    _errorHandler = PlayerErrorHandler();
    _queueManager = QueueManager();
    _resolver = MediaResolverService.create();
    _stemResolver = StemPlaybackResolver(_resolver, stemService);

    _errorHandler.onSkipToNext = _internalSkipToNext;
    _errorHandler.onRetryCurrentTrack = _retryCurrentTrack;
    _errorHandler.onStopPlayback = () async {
      _resetAudibleStem();
      _playCompleter?.operation.cancel();
      _playCompleter = null;
      _currentResolveOp?.cancel();
      _clearPreloadedMarker();
      playbackState.add(playbackState.value.copyWith(
        processingState: AudioProcessingState.error,
        playing: false,
      ));
      await _stopPlaybackEngine();
    };

    _recentlyPlayedTracker = RecentlyPlayedTracker(
      engine,
      () => _queueManager.currentTrack,
    );
  }

  // ─── Subscriptions ─────────────────────────────────────────────────────────

  void _initSubscriptions() {
    // Combine engine state signals into a single broadcast.
    _engineStateSub = Rx.combineLatest4(
      engine.stateStream,
      engine.playingStream,
      engine.bufferedStream,
      engine.speedStream,
      (s, pl, buf, spd) => (s, pl, buf, spd),
    ).distinct().listen((r) {
      final (s, pl, buf, spd) = r;
      _broadcastPlaybackState(s, pl, engine.position, buf, spd);
    });

    // Mark a track as successfully playing only once we see real position
    // advancement — guards circuit breaker against false positives.
    _positionSuccessSub = engine.positionStream.listen((pos) {
      if (pos > Duration.zero &&
          engine.state == EngineState.ready &&
          engine.playing) {
        final track = _queueManager.currentTrack;
        if (track != null) _errorHandler.markTrackSuccess(track.id);
      }
    });

    _completionSub = engine.completionStream.listen((_) => _onTrackCompleted());

    _errorSub = engine.errorStream.listen((error) {
      log('Engine error: $error', name: 'BloomeeMusicPlayer');
      if (_audibleStem case final failed?) {
        unawaited(_recoverOriginal(failed, error));
        return;
      }
      final track = _queueManager.currentTrack;
      if (track != null) {
        if (engine.recoveryPosition > Duration.zero) {
          _retryPosition = engine.recoveryPosition;
        }
        if (_playRequested) {
          _errorHandler.handleError(
              _errorHandler.categorizeError(error), error, track);
        }
      }
    });

    _queueSyncSub = _queueManager.tracksStream.listen((tracks) {
      queue.add(tracks.map(trackToMediaItem).toList());
      _refreshPreloadIfStale(force: true);
      _schedulePersist();
    });
    _stemBundleSub = stemService?.bundleChanges.listen((trackId) {
      final next = _queueManager.peekNext(loopMode: loopMode.value);
      if (trackId == null || (next?.id == trackId && _timeToReplacePreload)) {
        _refreshPreloadIfStale(force: true);
      }
    });
    _stemLookaheadSub = stemService?.lookahead.distinct().listen((enabled) {
      if (!enabled) {
        stemService?.setLookahead(null);
      } else if (_preferredStemMode != StemMode.original) {
        _refreshPreloadIfStale(force: true);
      }
    });
  }

  /// Persists queue + current index shortly after the last change.
  ///
  /// Trailing debounce (not a leading throttle): bursts of queue edits and
  /// rapid track changes collapse into one write that captures the FINAL
  /// state. Must also run on index-only changes (auto-advance, skips), which
  /// do not emit on tracksStream.
  void _schedulePersist() {
    if (_isDisposed || _restoringSession) return;
    EasyDebounce.debounce(
      'persist_queue',
      const Duration(seconds: 1),
      () => unawaited(_persistSession()),
    );
  }

  Future<void> _persistSession() async {
    if (_isDisposed || _restoringSession) return;
    await _queueManager.persistQueueState(loopMode: loopMode.value);
  }

  // ─── Playback State Broadcast ─────────────────────────────────────────────

  void _broadcastPlaybackState(EngineState state, bool playing,
      Duration position, Duration buffered, double speed) {
    final processingState = switch (state) {
      EngineState.idle => AudioProcessingState.idle,
      EngineState.loading => AudioProcessingState.loading,
      EngineState.buffering => AudioProcessingState.buffering,
      EngineState.ready => AudioProcessingState.ready,
      EngineState.completed => AudioProcessingState.completed,
      EngineState.error => AudioProcessingState.error,
    };

    playbackState.add(PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        playing ? MediaControl.pause : MediaControl.play,
        MediaControl.skipToNext,
      ],
      processingState: processingState,
      systemActions: const {
        MediaAction.skipToPrevious,
        MediaAction.playPause,
        MediaAction.skipToNext,
        MediaAction.seek,
      },
      androidCompactActionIndices: const [0, 1, 2],
      updatePosition: position,
      updateTime: DateTime.now(),
      playing: playing,
      bufferedPosition: buffered,
      speed: speed,
    ));
  }

  // ─── Track Identity ───────────────────────────────────────────────────────

  Track get currentMedia => _queueManager.currentTrack ?? trackNull;

  void _updateCurrentTrack(Track track) {
    _currentTrack = track;
    stemService?.setCurrentTrack(isTrackNull(track) ? null : track.id);
    mediaItem.add(trackToMediaItem(track));
  }

  // ─── Public Playback Controls ─────────────────────────────────────────────

  @override
  Future<void> play() async {
    if (_isDisposed) return;
    final request = ++_transportRequest;
    _playRequested = true;
    _errorHandler.resetCircuitBreaker();
    _shouldResumeAfterInterruption = false;
    final granted = await _activateAudioSession();
    if (_isDisposed || request != _transportRequest) return;
    if (!granted) {
      _playRequested = false;
      SnackbarService.showMessage('Audio focus denied. Cannot start playback.');
      return;
    }
    if (_isLoadingTrack) return; // The current load uses the latest intent.
    if (_replacingStem && engine.state == EngineState.idle) {
      // A restored session may still be opening its first audio source.
      await engine.play();
      return;
    }
    // Cold resume: engine has nothing loaded, but queue has a track
    // (happens after session restore). Resolve and play the current track.
    if (engine.state == EngineState.idle || engine.state == EngineState.error) {
      final track = _queueManager.currentTrack;
      if (track != null) {
        await _enqueuePlayTrack(track,
            doPlay: true, initialPosition: _retryPosition);
        return;
      }
    }
    final current = _queueManager.currentTrack;
    if (current != null) _errorHandler.registerAttempt(current.id);
    await engine.play();
  }

  @override
  Future<void> pause() async {
    if (_isDisposed) return;
    _transportRequest++;
    _playRequested = false;
    _errorHandler.cancelPendingRetry();
    // Manual pause clears any pending auto-resume.
    _shouldResumeAfterInterruption = false;
    await engine.pause();
  }

  @override
  Future<void> seek(Duration position) async {
    if (_isDisposed) return;
    await engine.seek(position);
  }

  Future<void> seekNSecForward(Duration n) async {
    if (_isDisposed) return;
    final dur = engine.duration;
    await seek(engine.position + n > dur ? dur : engine.position + n);
  }

  Future<void> seekNSecBackward(Duration n) async {
    if (_isDisposed) return;
    final back = engine.position - n;
    await seek(back < Duration.zero ? Duration.zero : back);
  }

  Future<EngineResult> selectStemMode(StemMode mode) => _selectStemMode(mode);

  Future<int> clearStemCache({String? trackId}) async {
    final service = stemService;
    if (service == null) return 0;
    if (!_isDisposed &&
        _audibleStem != null &&
        (trackId == null || trackId == _currentTrack.id)) {
      await selectStemMode(StemMode.original);
    }
    if (!_isDisposed && (trackId == null || trackId == _preloadTarget?.id)) {
      _clearPreloadedMarker();
      await engine.clearPreload();
    }
    final deferred = await service.clear(trackId: trackId);
    if (!_isDisposed) _refreshPreloadIfStale(force: true);
    return deferred;
  }

  Future<EngineResult> _selectStemMode(StemMode mode, {Duration? recovery}) {
    final track = _currentTrack;
    final epoch = ++_stemRequest;
    final currentEngine = engine;
    bool current() =>
        !_isDisposed &&
        epoch == _stemRequest &&
        identical(engine, currentEngine) &&
        _currentTrack.id == track.id;
    return _stemCommands.run(() async {
      if (!current() || (_isLoadingTrack && recovery == null)) {
        return EngineCanceled();
      }
      if (recovery == null && mode == stemMode) {
        _preferredStemMode = mode;
        _preferenceChanged();
        return EngineSuccess();
      }
      _replacingStem = true;
      try {
        final original = await _stemResolver.original(track);
        if (!current()) return EngineCanceled();
        final plan = mode == StemMode.original
            ? original
            : await _stemResolver.separated(track, mode, original);
        if (!current()) return EngineCanceled();
        final result = plan == null
            ? EngineFailure('The requested stem is unavailable')
            : await _handOff(plan, current, recovery: recovery);
        if (result is EngineSuccess && current()) {
          if (recovery == null) _preferredStemMode = mode;
          return result;
        }
        if (result is EngineFailure && current() && mode != StemMode.original) {
          if (plan?.bundle case final failed?) {
            await stemService?.invalidate(failed);
          }
          if (_audibleStem != null && current()) {
            await _handOff(original, current);
          }
        }
        return result;
      } catch (error) {
        return current() ? EngineFailure(error) : EngineCanceled();
      } finally {
        _replacingStem = false;
        if (!_isDisposed && !_isLoadingTrack) _preferenceChanged();
      }
    });
  }

  Future<EngineResult> _handOff(PlaybackPlan plan, bool Function() current,
      {Duration? recovery}) async {
    final bundle = plan.bundle;
    final lease = bundle == null ? null : await stemService?.acquire(bundle);
    if (!current()) {
      await lease?.release();
      return EngineCanceled();
    }
    if (bundle != null && lease == null) {
      return EngineFailure('The stem file is missing or damaged');
    }
    return engine.replaceCurrentSource(plan.uri,
        analysisUri: plan.analysisUri,
        release: lease?.release,
        isCurrent: current,
        recoveryPosition: recovery ??
            (engine.state == EngineState.idle ? _retryPosition : null),
        onHandoff: () => _setAudibleStem(plan));
  }

  void _setAudibleStem(PlaybackPlan? plan) {
    _audibleStem = plan?.bundle == null ? null : plan;
    final actual = _audibleStem?.mode ?? StemMode.original;
    if (stemMode != actual) _stemModes.add(actual);
  }

  void _resetAudibleStem() {
    _stemRequest++;
    _setAudibleStem(null);
  }

  void _preferenceChanged() {
    if (_preferredStemMode == StemMode.original) {
      stemService?.setLookahead(null);
    }
    _refreshPreloadIfStale(force: true);
  }

  Future<void> _recoverOriginal(PlaybackPlan failed, String error) async {
    if (!identical(_audibleStem, failed)) return;
    final position = engine.recoveryPosition;
    final track = _currentTrack;
    final recovery = _selectStemMode(StemMode.original, recovery: position);
    try {
      await stemService?.invalidate(failed.bundle!);
    } catch (_) {
      // The original should still be loadable if maintenance is unavailable.
    }
    final result = await recovery;
    if (result is EngineFailure &&
        !_isDisposed &&
        _currentTrack.id == track.id) {
      _retryPosition = position;
      _setAudibleStem(null);
      if (_playRequested) {
        _errorHandler.handleError(
            _errorHandler.categorizeError(result.error), error, track);
      }
    }
  }

  @override
  Future<void> stop() async {
    _transportRequest++;
    _resetAudibleStem();
    stemService?.setCurrentTrack(null);
    stemService?.setLookahead(null);
    _playRequested = false;
    _retryPosition = Duration.zero;
    _errorHandler.resetCircuitBreaker();
    _shouldResumeAfterInterruption = false;
    _playCompleter?.operation.cancel();
    _playCompleter = null;
    _clearPreloadedMarker();
    _currentResolveOp?.cancel();
    playbackState.add(playbackState.value
        .copyWith(processingState: AudioProcessingState.idle));
    await _stopPlaybackEngine(releaseAudioSession: true);
    await super.stop();
  }

  @override
  Future<void> rewind() async {
    if (_isDisposed) return;
    if (engine.state == EngineState.ready ||
        engine.state == EngineState.buffering) {
      await engine.seek(Duration.zero);
    } else if (engine.state == EngineState.completed) {
      final track = _queueManager.currentTrack;
      if (track != null) await _enqueuePlayTrack(track, doPlay: true);
    }
  }

  // ─── Loop / Shuffle ────────────────────────────────────────────────────────

  void setLoopMode(LoopMode mode) {
    if (mode == loopMode.value) return;
    unawaited(_applyLoopMode(mode));
    unawaited(_persistSession());
  }

  Future<void> _applyLoopMode(LoopMode mode) async {
    loopMode.add(mode);
    final applied = engine.setLoopMode(mode);
    // Loop-all changes what follows the last track.
    if (mode == LoopMode.one) stemService?.setLookahead(null);
    _refreshPreloadIfStale(force: true);
    await applied;
  }

  void setCrossfadeDuration(Duration duration) {
    engine.crossfadeDuration = duration;
  }

  void setMusicHapticsConfig(MusicHapticsConfig config) {
    engine.setMusicHapticsConfig(config);
  }

  void setMusicHapticsEnabled(bool enabled) {
    engine.setMusicHapticsEnabled(enabled);
  }

  Future<void> shuffle(bool enabled) async {
    if (shuffleMode.value == enabled) return;
    _queueManager.setShuffle(enabled);
    await _persistSession();
  }

  // ─── Core Play Dispatch ────────────────────────────────────────────────────

  void _clearPreloadedMarker() {
    _preloadGeneration++;
    _preloadedPlan = null;
    _preloadTarget = null;
  }

  Future<void> _enqueuePlayTrack(
    Track track, {
    bool doPlay = true,
    Duration? initialPosition,
  }) {
    if (_isDisposed) return Future.value();
    _transportRequest++;
    _resetAudibleStem();
    _playRequested = doPlay;
    _retryPosition = initialPosition ?? Duration.zero;
    // Every track change (skip, auto-advance, jump) funnels through here.
    _schedulePersist();

    // Cancel any in-flight play operation — user changed track.
    final prev = _playCompleter;
    final completer = CancelableCompleter<void>(
      onCancel: () => log('Track load cancelled: ${track.title}',
          name: 'BloomeeMusicPlayer'),
    );
    _playCompleter = completer;
    prev?.operation.cancel();

    _errorHandler.registerAttempt(track.id);
    _doPlay(track, completer, doPlay: doPlay, initialPosition: initialPosition);
    return completer.operation.valueOrCancellation().then((_) {});
  }

  Future<void> _doPlay(
    Track track,
    CancelableCompleter<void> token, {
    bool doPlay = true,
    Duration? initialPosition,
  }) async {
    bool alive() => !token.isCanceled && !_isDisposed;
    void complete() {
      if (!token.isCompleted && !token.isCanceled) token.complete();
    }

    if (!alive()) return;

    var prepared = _preloadedPlan;
    _clearPreloadedMarker();

    try {
      _updateCurrentTrack(track);

      if (doPlay) {
        final granted = await _activateAudioSession();
        if (!alive()) return;
        if (!granted) {
          SnackbarService.showMessage(
              'Audio focus denied. Cannot start playback.');
          return complete();
        }
      }

      _currentResolveOp?.cancel();
      engine.setLoadingState();
      isResolving.add(true);

      _currentResolveOp = CancelableOperation.fromFuture(
          _stemResolver.forPlayback(track, _preferredStemMode));
      final resolved = await _currentResolveOp!.valueOrCancellation();
      if (resolved == null || !alive()) return;
      var plan = resolved.selected;
      final originalStandby = prepared;
      final bundle = plan.bundle;
      if (bundle != null &&
          originalStandby?.plan.key == resolved.original.key &&
          engine.playing &&
          engine.position < engine.duration &&
          engine.crossfadeDuration > Duration.zero &&
          _playRequested &&
          (initialPosition ?? Duration.zero) == Duration.zero &&
          engine.preloadMatches(
              (originalStandby!.plan.key, originalStandby.generation))) {
        // A stem that finished near the transition can still use the standby
        // deck. Never play the original just because it was preloaded first.
        final lease = await stemService?.acquire(bundle);
        if (!alive()) {
          await lease?.release();
          return;
        }
        if (lease != null) {
          final generation = ++_preloadGeneration;
          final ok = await engine.preloadNext(plan.uri,
              analysisUri: plan.analysisUri,
              identity: (plan.key, generation),
              release: lease.release);
          if (!alive()) return;
          if (ok) prepared = (plan: plan, generation: generation);
        }
      }
      var faded = false;
      Future<EngineResult> open(PlaybackPlan target) async {
        if (!alive()) return EngineCanceled();
        final standby = prepared;
        if (standby?.plan.key == target.key) {
          final identity = (standby!.plan.key, standby.generation);
          if (engine.preloadMatches(identity)) {
            faded = engine.crossfadeDuration > Duration.zero &&
                _playRequested &&
                (initialPosition ?? Duration.zero) == Duration.zero;
            final opened = faded
                ? await engine.crossfadeToPreloaded(engine.crossfadeDuration,
                    identity: identity)
                : await engine.activatePreloaded(
                    autoPlay: false, identity: identity);
            if (opened is! EngineCanceled || !alive()) {
              if (opened is EngineSuccess &&
                  !faded &&
                  alive() &&
                  initialPosition != null &&
                  initialPosition > Duration.zero) {
                await engine.seek(initialPosition);
              }
              return opened;
            }
          }
        }
        faded = false;
        final bundle = target.bundle;
        final lease =
            bundle == null ? null : await stemService?.acquire(bundle);
        if (!alive()) {
          await lease?.release();
          return EngineCanceled();
        }
        if (bundle != null && lease == null) {
          return EngineFailure('Stem audio is no longer valid');
        }
        await engine.stop(keepLoadingState: true);
        if (!alive()) {
          await lease?.release();
          return EngineCanceled();
        }
        return engine.openDirect(
          target.uri,
          analysisUri: target.analysisUri,
          autoPlay: false,
          initialPosition: initialPosition,
          release: lease?.release,
        );
      }

      var result = await open(plan);
      if (result is EngineFailure && plan.bundle != null && alive()) {
        await _invalidateStem(plan.bundle!);
        plan = resolved.original;
        if (alive()) result = await open(plan);
      }
      if (!alive()) return;

      if (result is EngineFailure) {
        isResolving.add(false);
        _errorHandler.handleError(
          _errorHandler.categorizeError(result.error),
          result.error.toString(),
          track,
          result.error,
        );
        return complete();
      }

      if (result is EngineCanceled) {
        isResolving.add(false);
        return complete();
      }

      _setAudibleStem(plan);
      if (!faded && _playRequested) {
        await engine.play();
      } else if (!_playRequested) {
        await engine.pause();
      }

      isResolving.add(false);
      _errorHandler.clearError();
      _preResolveNextTrack();
      complete();
    } catch (e, stack) {
      if (!alive()) return;
      isResolving.add(false);
      log('Play failed: ${track.title}: $e',
          name: 'BloomeeMusicPlayer', stackTrace: stack);
      _errorHandler.handleError(
          _errorHandler.categorizeError(e), e.toString(), track, e);
      complete();
    }
  }

  // ─── Preload ───────────────────────────────────────────────────────────────

  bool get _isLoadingTrack => !(_playCompleter?.isCompleted ?? true);
  bool get _timeToReplacePreload =>
      (engine.duration - engine.position).inMilliseconds >
      (engine.crossfadeDuration.inMilliseconds + 3000) * engine.speed;

  Future<void> _invalidateStem(StemBundle bundle) async {
    try {
      await stemService?.invalidate(bundle);
    } catch (error) {
      log('Could not retire a stale stem bundle',
          name: 'BloomeeMusicPlayer', error: error);
    }
  }

  /// Re-preloads when a queue edit or loop change altered the next track.
  /// Never while a track is loading.
  void _refreshPreloadIfStale({bool force = false}) {
    if (_isDisposed ||
        _isLoadingTrack ||
        _replacingStem ||
        engine.state == EngineState.idle) {
      return;
    }
    final nextId = _queueManager.peekNext(loopMode: loopMode.value)?.id;
    if (force ||
        nextId != _preloadTarget?.id ||
        _preferredStemMode != _preloadTarget?.mode) {
      _preResolveNextTrack();
    }
  }

  void _preResolveNextTrack() {
    if (_isDisposed) return;
    final next = _queueManager.peekNext(loopMode: loopMode.value);
    final preferred = _preferredStemMode;
    final generation = ++_preloadGeneration;
    final targetEngine = engine;
    _preloadedPlan = null;
    engine.setNextMusicHapticsSource(null);
    _preloadTarget = next == null ? null : (id: next.id, mode: preferred);
    if (next == null) {
      unawaited(engine.clearPreload());
      stemService?.setLookahead(null,
          currentTrackId:
              loopMode.value == LoopMode.one ? null : _currentTrack.id);
      return;
    }

    bool isCurrent() =>
        !_isDisposed &&
        identical(engine, targetEngine) &&
        generation == _preloadGeneration &&
        _queueManager.peekNext(loopMode: loopMode.value)?.id == next.id;
    unawaited(() async {
      try {
        final candidates = await _stemResolver.forPlayback(next, preferred);
        if (!isCurrent()) return;
        Future<bool> prepare(PlaybackPlan plan) async {
          final bundle = plan.bundle;
          final lease =
              bundle == null ? null : await stemService?.acquire(bundle);
          if (!isCurrent()) {
            await lease?.release();
            return false;
          }
          if (bundle != null && lease == null) return false;
          engine.setNextMusicHapticsSource(plan.analysisUri ?? plan.uri);
          final ok = await engine.preloadNext(plan.uri,
              analysisUri: plan.analysisUri,
              identity: (plan.key, generation),
              release: lease?.release);
          if (ok && isCurrent()) {
            _preloadedPlan = (plan: plan, generation: generation);
          }
          return ok;
        }

        final ok = await prepare(candidates.selected);
        var needsSeparation = candidates.selected.bundle == null;
        if (!ok && isCurrent() && candidates.selected.bundle != null) {
          await _invalidateStem(candidates.selected.bundle!);
          if (isCurrent()) await prepare(candidates.original);
          needsSeparation = true;
        }
        if (isCurrent()) {
          final processNext = preferred != StemMode.original &&
              needsSeparation &&
              loopMode.value != LoopMode.one;
          stemService?.setLookahead(processNext ? next : null,
              currentTrackId: _currentTrack.id);
        }
      } catch (error) {
        if (!isCurrent()) return;
        engine.setNextMusicHapticsSource(null);
        _clearPreloadedMarker();
        await engine.clearPreload();
      }
    }());
  }

  // ─── Completion / Auto-Next ────────────────────────────────────────────────

  void _onTrackCompleted() {
    if (loopMode.value == LoopMode.one || _isAdvancing) return;
    _isAdvancing = true;
    Future.microtask(() async {
      try {
        final advanced = _queueManager.advanceToNext(loopMode: loopMode.value);
        if (advanced) {
          final next = _queueManager.currentTrack;
          if (next != null) await _enqueuePlayTrack(next, doPlay: true);
        } else {
          _resetAudibleStem();
          _clearPreloadedMarker();
          stemService?.setCurrentTrack(null);
          stemService?.setLookahead(null);
          await _stopPlaybackEngine();
        }
      } finally {
        _isAdvancing = false;
      }
    });
  }

  Future<void> _retryCurrentTrack() async {
    final track = _queueManager.currentTrack;
    if (track == null || !_playRequested || _isDisposed) return;
    _errorHandler.clearError();
    await _enqueuePlayTrack(track,
        doPlay: true, initialPosition: _retryPosition);
  }

  // ─── Player Health ─────────────────────────────────────────────────────────

  bool get isPlayerHealthy {
    if (_isDisposed) return false;
    if (fromPlaylist.isClosed || loopMode.isClosed || isResolving.isClosed) {
      return false;
    }
    try {
      final _ = engine.state;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Rebuilds the engine and subscriptions when the OS has killed the
  /// underlying audio service (e.g. memory pressure, OEM task killers).
  Future<void> revive() async {
    if (!_isDisposed && isPlayerHealthy) return;
    log('Reviving BloomeeMusicPlayer...', name: 'BloomeeMusicPlayer');

    // Save position before engine teardown (M-12).
    try {
      _savedPositionForRevive = engine.position;
    } catch (_) {}

    if (fromPlaylist.isClosed) {
      fromPlaylist = BehaviorSubject<bool>.seeded(false);
    }
    if (loopMode.isClosed) {
      loopMode = BehaviorSubject<LoopMode>.seeded(LoopMode.off);
    }
    if (isResolving.isClosed) isResolving = BehaviorSubject<bool>.seeded(false);

    _shouldResumeAfterInterruption = false;

    _initEngine();
    _initModules();
    _initSubscriptions();
    _setupInterruptionListeners();
    _isDisposed = false;

    playbackState.add(playbackState.value.copyWith(
      processingState: AudioProcessingState.idle,
      playing: false,
    ));
    _sessionReady = _restorePlayerPreferencesAndSession();
    await _sessionReady;

    // M-12: reload last track at saved position (paused, no auto-play).
    final track = _queueManager.currentTrack;
    if (track != null) {
      Future.delayed(const Duration(milliseconds: 200), () async {
        if (!_isDisposed &&
            !_playRequested &&
            _queueManager.currentTrack?.id == track.id) {
          await _enqueuePlayTrack(track,
              doPlay: false, initialPosition: _savedPositionForRevive);
        }
      });
    }
  }

  void syncPublicState() {
    if (_isDisposed) return;
    queue.add(_queueManager.tracks.map(trackToMediaItem).toList());
    final current = _queueManager.currentTrack;
    if (current != null) _updateCurrentTrack(current);
    _broadcastPlaybackState(
      engine.state,
      engine.playing,
      engine.position,
      engine.buffered,
      engine.speed,
    );
  }

  /// Swaps [original] for [replacement] in the queue in place. If
  /// [original] is the current track it is reloaded as [replacement] at the
  /// same position; a dead current track (not loaded) starts afresh.
  Future<void> replaceTrackInQueue(Track replacement, {Track? original}) async {
    if (_isDisposed) return;
    final oldId = original?.id ?? replacement.id;
    final wasCurrent = _queueManager.currentTrack?.id == oldId;
    if (!_queueManager.replaceTrack(oldId, replacement)) return;
    if (!wasCurrent) return;
    if (oldId == replacement.id) {
      _updateCurrentTrack(replacement); // metadata refresh
      return;
    }
    final loaded = engine.state == EngineState.ready ||
        engine.state == EngineState.buffering;
    if (!loaded && !_playRequested) {
      _updateCurrentTrack(replacement); // loads when the user presses play
      return;
    }
    await _enqueuePlayTrack(
      replacement,
      doPlay: _playRequested,
      initialPosition: loaded ? engine.position : null,
    );
  }

  // ─── Queue Operations ─────────────────────────────────────────────────────

  @override
  Future<void> playMediaItem(MediaItem mi,
      {bool doPlay = true, Duration? initialPosition}) async {
    _errorHandler.resetCircuitBreaker();
    _shouldResumeAfterInterruption = false;
    await _enqueuePlayTrack(mediaItemToTrack(mi),
        doPlay: doPlay, initialPosition: initialPosition);
  }

  @override
  Future<void> skipToNext() async {
    _errorHandler.resetCircuitBreaker();
    _shouldResumeAfterInterruption = false;
    await _internalSkipToNext();
  }

  Future<void> _internalSkipToNext() async {
    _isAdvancing = true;
    try {
      final advanced = _queueManager.advanceToNext(loopMode: loopMode.value);
      if (advanced) {
        final next = _queueManager.currentTrack;
        if (next != null) await _enqueuePlayTrack(next, doPlay: true);
      } else {
        _playCompleter?.operation.cancel();
        _playCompleter = null;
        _currentResolveOp?.cancel();
        await _stopPlaybackEngine();
      }
    } finally {
      _isAdvancing = false;
    }
  }

  @override
  Future<void> skipToPrevious() async {
    _errorHandler.resetCircuitBreaker();
    _shouldResumeAfterInterruption = false;
    await _internalSkipToPrevious();
  }

  Future<void> _internalSkipToPrevious() async {
    _isAdvancing = true;
    try {
      final advanced =
          _queueManager.advanceToPrevious(loopMode: loopMode.value);
      if (advanced) {
        final prev = _queueManager.currentTrack;
        if (prev != null) await _enqueuePlayTrack(prev, doPlay: true);
      } else {
        _playCompleter?.operation.cancel();
        _playCompleter = null;
        await _stopPlaybackEngine();
      }
    } finally {
      _isAdvancing = false;
    }
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    _errorHandler.resetCircuitBreaker();
    _shouldResumeAfterInterruption = false;
    _isAdvancing = true;
    try {
      _queueManager.jumpTo(index);
      final track = _queueManager.currentTrack;
      if (track != null) await _enqueuePlayTrack(track, doPlay: true);
    } finally {
      _isAdvancing = false;
    }
  }

  Future<void> loadPlaylist(
    Playlist playlist, {
    int idx = 0,
    bool doPlay = false,
    bool shuffling = false,
  }) async {
    _errorHandler.resetCircuitBreaker();
    _shouldResumeAfterInterruption = false;
    _isAdvancing = true;
    try {
      fromPlaylist.add(true);
      _clearPreloadedMarker();

      final trackToPlay = (idx >= 0 && idx < playlist.tracks.length)
          ? playlist.tracks[idx]
          : null;

      final sanitized = playlist.tracks
          .where((t) => t.id.trim().isNotEmpty && t.title.trim().isNotEmpty)
          .toList();

      if (sanitized.isEmpty) {
        SnackbarService.showMessage('This section has no playable tracks.',
            duration: const Duration(seconds: 2));
        return;
      }

      int newIdx = 0;
      if (trackToPlay != null) {
        final pos = sanitized.indexWhere((t) => t.id == trackToPlay.id);
        newIdx = pos != -1 ? pos : 0;
      }

      final enablesShuffle = shuffling && !shuffleMode.value;
      _queueManager.loadTracks(sanitized,
          title: playlist.title, index: newIdx, shuffle: shuffling);
      if (enablesShuffle) unawaited(_persistSession());

      if (doPlay || shuffling) {
        final track = _queueManager.currentTrack;
        if (track != null) await _enqueuePlayTrack(track, doPlay: true);
      }
    } finally {
      _isAdvancing = false;
    }
  }

  /// Whether the queue is currently playing from the playlist [title].
  bool isQueueFromPlaylist(String title) {
    final current = _queueManager.currentTrack;
    return current != null && _queueManager.queueTitle.value == title;
  }

  /// The library's play button for a playlist: "locked" to that playlist.
  ///
  /// * The playlist is already the queue (its song is current and all of its
  ///   songs are queued): resume. Never reloads or restarts.
  /// * Its song is current but the queue has drifted (songs removed, queue
  ///   cleared, playlist edited since): rebuild the queue from the playlist
  ///   around the current song, then resume it without restarting.
  /// * Anything else (empty queue, another playlist, single songs): replace
  ///   the queue with the playlist and play it from the start.
  Future<void> playOrResumePlaylist(Playlist playlist) async {
    final current = _queueManager.currentTrack;
    switch (decidePlaylistPlay(
      queueTitle: _queueManager.queueTitle.value,
      currentTrackId: current?.id,
      queuedTrackIds: _queueManager.tracks.map((t) => t.id),
      playlist: playlist,
    )) {
      case PlaylistPlayAction.resume:
        await play();
      case PlaylistPlayAction.resyncAndResume:
        final idx = playlist.tracks.indexWhere((t) => t.id == current!.id);
        // doPlay: false keeps the engine on the current song; only the queue
        // around it is rebuilt.
        await loadPlaylist(playlist, idx: idx, doPlay: false);
        await play();
      case PlaylistPlayAction.load:
        await loadPlaylist(playlist, doPlay: true);
    }
  }

  @visibleForTesting
  static PlaylistPlayAction decidePlaylistPlay({
    required String queueTitle,
    required String? currentTrackId,
    required Iterable<String> queuedTrackIds,
    required Playlist playlist,
  }) {
    if (playlist.tracks.isEmpty) return PlaylistPlayAction.load;
    final playlistIds = {for (final t in playlist.tracks) t.id};
    final ownsCurrent = queueTitle == playlist.title &&
        currentTrackId != null &&
        playlistIds.contains(currentTrackId);
    if (!ownsCurrent) return PlaylistPlayAction.load;
    return queuedTrackIds.toSet().containsAll(playlistIds)
        ? PlaylistPlayAction.resume
        : PlaylistPlayAction.resyncAndResume;
  }

  /// "Add to queue" for a whole playlist.
  ///
  /// With nothing queued, the playlist becomes the queue (not started), so
  /// its play button then resumes it instead of loading it again. Otherwise
  /// its songs are appended in one step, skipping ones already queued.
  Future<void> addPlaylistToQueue(Playlist playlist) async {
    if (playlist.tracks.isEmpty) return;
    if (_queueManager.tracks.isEmpty) {
      await loadPlaylist(playlist, doPlay: false);
    } else {
      _queueManager.addTracks(playlist.tracks);
    }
  }

  @override
  Future<void> addQueueItem(MediaItem mi) async =>
      _queueManager.addTrack(mediaItemToTrack(mi));

  /// "Add to queue". Returns false if [track] is current or already upcoming.
  Future<bool> addQueueTrack(Track track) async =>
      _queueManager.addTrack(track);

  @override
  Future<void> addQueueItems(List<MediaItem> items) async =>
      _queueManager.addTracks(items.map(mediaItemToTrack));

  Future<void> updateQueueTracks(List<Track> tracks,
      {bool doPlay = false, int startIndex = 0, String? title}) async {
    _queueManager.loadTracks(tracks,
        index: startIndex, title: title ?? 'Queue');
    if (doPlay) {
      final t = _queueManager.currentTrack;
      if (t != null) await _enqueuePlayTrack(t, doPlay: true);
    }
  }

  /// "Play next". Returns false if [track] is the current track.
  Future<bool> addPlayNextTrack(Track track) async =>
      _queueManager.addPlayNext(track);

  @override
  Future<void> insertQueueItem(int index, MediaItem mi) async =>
      _queueManager.insertTrack(index, mediaItemToTrack(mi));

  /// The current track cannot be removed; skip it instead.
  @override
  Future<void> removeQueueItemAt(int index) async =>
      _queueManager.removeTrackAt(index);

  Future<void> moveQueueItem(int oldIndex, int newIndex) async =>
      _queueManager.moveTrack(oldIndex, newIndex);

  void clearQueue() {
    _clearPreloadedMarker();
    _queueManager.clearQueue();
  }

  @override
  Future<void> updateQueue(List<MediaItem> newQueue) =>
      updateQueueTracks(newQueue.map(mediaItemToTrack).toList());

  void setRecentlyPlayedThresholdSeconds(int s) =>
      _recentlyPlayedTracker.setThresholdSeconds(s);

  void setRecentlyPlayedPercentThreshold(double p) =>
      _recentlyPlayedTracker.setPercentThreshold(p);

  // ─── Lifecycle ─────────────────────────────────────────────────────────────

  @override
  Future<void> onTaskRemoved() async {
    // Always persist queue before the OS kills us — this is our last chance.
    await _sessionReady;
    await _persistSession();
    // Keep playing in background — only stop if nothing is active.
    if (!engine.playing) {
      await stop();
      await _cleanup();
    }
    return super.onTaskRemoved();
  }

  @override
  Future<void> onNotificationDeleted() async {
    await stop();
    return super.onNotificationDeleted();
  }

  Future<void> _cleanup() async {
    if (_isDisposed) return;
    _isDisposed = true;
    _resetAudibleStem();
    stemService?.setLookahead(null);

    _playCompleter?.operation.cancel();
    _playCompleter = null;
    _clearPreloadedMarker();
    _currentResolveOp?.cancel();

    await Future.wait([
      _engineStateSub?.cancel() ?? Future.value(),
      _completionSub?.cancel() ?? Future.value(),
      _errorSub?.cancel() ?? Future.value(),
      _queueSyncSub?.cancel() ?? Future.value(),
      _positionSuccessSub?.cancel() ?? Future.value(),
      _stemBundleSub?.cancel() ?? Future.value(),
      _stemLookaheadSub?.cancel() ?? Future.value(),
      _audioInterruptionSub?.cancel() ?? Future.value(),
      _audioNoisySub?.cancel() ?? Future.value(),
    ]);

    _errorHandler.dispose();
    _queueManager.dispose();
    await _recentlyPlayedTracker.dispose();

    try {
      await engine.dispose();
    } catch (_) {}
    await _deactivateAudioSession();

    fromPlaylist.add(false);
    loopMode.add(LoopMode.off);

    await super.stop();
  }
}
