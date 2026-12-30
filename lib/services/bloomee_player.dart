import 'dart:developer';
import 'dart:async';
import 'dart:io';

import 'package:Bloomee/core/adapters/track_adapter.dart';
import 'package:Bloomee/core/models/exported.dart' hide MediaItem;
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/core/models/song_playback_stats.dart';
import 'package:Bloomee/core/constants/sentinel_values.dart';
import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/repository/bloomee/settings_repository.dart';
import 'package:Bloomee/services/db/dao/history_dao.dart';
import 'package:Bloomee/services/db/dao/playback_stats_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/player/playback_preferences.dart';
import 'package:Bloomee/services/player/playback_session.dart';
import 'package:Bloomee/services/player/playback_slice.dart';
import 'package:Bloomee/services/player/playback_stats_tracker.dart';
import 'package:Bloomee/services/backup/serial_executor.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/player/media_resolver_service.dart';
import 'package:Bloomee/services/player/music_haptics.dart';
import 'package:Bloomee/utils/performance_probe.dart';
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
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:rxdart/rxdart.dart';

/// What a playlist's play button does (see
/// [BloomeeMusicPlayer.playOrResumePlaylist]).
enum PlaylistPlayAction { resume, resyncAndResume, load }

typedef _PreparedPlan = ({PlaybackPlan plan, int generation});
typedef _ResolvedPlayback = ({PlaybackPlan selected, PlaybackPlan? fallback});

/// Single visual playback contract consumed by transport controls.
class PlaybackUiSnapshot {
  final Track? track;
  final EngineState engineState;
  final bool isPlaying;
  final bool isResolving;
  final Duration position;
  final Duration duration;
  final Duration buffered;

  const PlaybackUiSnapshot({
    required this.track,
    required this.engineState,
    required this.isPlaying,
    required this.isResolving,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.buffered = Duration.zero,
  });

  bool get isLoading =>
      engineState == EngineState.loading ||
      (engineState == EngineState.buffering && !isPlaying);
  bool get isCompleted => engineState == EngineState.completed;
  bool get hasError => engineState == EngineState.error;

  String get trackKey {
    final value = track;
    if (value == null || isTrackNull(value)) return '';
    return [
      value.id,
      value.title,
      value.artists.map((artist) => '${artist.id}:${artist.name}').join('|'),
      value.album?.id ?? '',
      value.album?.title ?? '',
      value.durationMs?.toString() ?? '',
      value.thumbnail.url,
      value.thumbnail.urlLow ?? '',
      value.thumbnail.urlHigh ?? '',
      value.isExplicit,
    ].join('\u001f');
  }

  bool visuallyEquals(PlaybackUiSnapshot other) =>
      trackKey == other.trackKey &&
      engineState == other.engineState &&
      isPlaying == other.isPlaying &&
      isResolving == other.isResolving &&
      position == other.position &&
      duration == other.duration &&
      buffered == other.buffered;
}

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
/// Track loads are cancelable. Leases and deck generations additionally guard
/// operations already submitted to native players.
class BloomeeMusicPlayer extends BaseAudioHandler
    with SeekHandler, QueueHandler {
  late PlayerEngine engine;
  final _engines = BehaviorSubject<PlayerEngine>();
  ValueStream<PlayerEngine> get engines => _engines.stream;
  final _notices = StreamController<PlaybackNotice>.broadcast();
  Stream<PlaybackNotice> get notices => _notices.stream;
  late final PlayerErrorHandler _errorHandler =
      PlayerErrorHandler(notify: _notices.add);
  final QueueManager _queueManager;
  final SettingsRepository _settings;
  final Future<void> Function(Track) _recordPlay;
  late final PlaybackStatsTracker _stats;
  bool _statsSourceReady = false;
  late final PlaybackSession _session;
  ValueStream<ResumeOptions> get resumeOptions => _session.options;
  Future<void> setResumeOptions(ResumeOptions options) =>
      _session.setOptions(options);
  late RecentlyPlayedTracker _recentlyPlayedTracker;
  final MediaResolverService _resolver;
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
  CancelableCompleter<EngineResult>? _playCompleter;
  bool _playRequested = false;
  Duration _retryPosition = Duration.zero;
  CancelableOperation<_ResolvedPlayback>? _currentResolveOp;
  bool _isAdvancing = false;

  // ── Preload identity ───────────────────────────────────────────────────────
  _PreparedPlan? _preloadedPlan;
  ({Track track, StemMode mode})? _preloadTarget;
  int _preloadGeneration = 0;

  // ── Stream subscriptions ───────────────────────────────────────────────────
  StreamSubscription? _engineStateSub;
  StreamSubscription? _engineUiSub;
  StreamSubscription? _completionSub;
  StreamSubscription? _opportunitySub;
  StreamSubscription? _volumeSub;
  StreamSubscription? _outputSub;
  StreamSubscription? _errorSub;
  StreamSubscription? _queueSyncSub;
  StreamSubscription? _positionSuccessSub;
  StreamSubscription<String?>? _stemBundleSub;
  StreamSubscription<AudioInterruptionEvent>? _audioInterruptionSub;
  StreamSubscription<void>? _audioNoisySub;

  // ── Audio session state ────────────────────────────────────────────────────
  AudioSession? _audioSession;
  // True only when we paused due to an interruption with AudioInterruptionType.pause.
  // Per audio_session docs: only resume automatically on 'pause' end, never on 'unknown'.
  bool _shouldResumeAfterInterruption = false;
  int _transportRequest = 0;

  Future<void>? _revival;
  Future<void>? _shutdown;

  // ── Modular component accessors ───────────────────────────────────────────
  BehaviorSubject<bool> get shuffleMode => _queueManager.shuffleMode;
  BehaviorSubject<PlayerError?> get lastError => _errorHandler.lastError;

  @override
  BehaviorSubject<String> get queueTitle => _queueManager.queueTitle;

  Track _currentTrack = trackNull;
  Track get currentTrackInfo => _currentTrack;
  final BehaviorSubject<PlaybackUiSnapshot> _playbackUiSnapshot =
      BehaviorSubject.seeded(const PlaybackUiSnapshot(
    track: null,
    engineState: EngineState.idle,
    isPlaying: false,
    isResolving: false,
  ));
  bool _playbackUiSnapshotScheduled = false;
  ValueStream<PlaybackUiSnapshot> get playbackUiSnapshot =>
      _playbackUiSnapshot.stream;

  /// Unmodifiable.
  List<Track> get queueTracks => _queueManager.tracks;
  int get currentQueueIndex => _queueManager.currentIndex;

  /// The interrupted queue position while a one-off track is playing.
  int? get temporaryQueueAnchorIndex =>
      _queueManager.isPlayingTemporaryTrack ? currentQueueIndex : null;

  // ─── Constructor ───────────────────────────────────────────────────────────

  BloomeeMusicPlayer(
      {this.stemService,
      QueueManager? queueManager,
      SettingsDAO? settings,
      MediaResolverService? resolver,
      Future<void> Function(Track)? recordPlay})
      : _queueManager = queueManager ?? QueueManager(),
        _settings = SettingsRepository(settings ?? SettingsDAO(DBProvider.db)),
        _resolver = resolver ?? MediaResolverService.create(),
        _recordPlay = recordPlay ??
            HistoryDAO(DBProvider.db, TrackDAO(DBProvider.db)).recordPlay {
    _stats = PlaybackStatsTracker(PlaybackStatsDAO(DBProvider.db).add);
    _initEngine();
    _session = PlaybackSession(settings ?? SettingsDAO(DBProvider.db),
        supportsAppVolume: engine.supportsAppVolume,
        capture: _checkpoint,
        saveQueue: () =>
            _queueManager.persistQueueState(loopMode: loopMode.value),
        onFailure: () => _notices
            .add(const PlaybackNotice(PlaybackNoticeKind.sessionWrite)));
    _initModules();
    _initSubscriptions();
    _setupInterruptionListeners();
    _sessionReady = _restorePlayerPreferencesAndSession();
  }

  Future<void> _restorePlayerPreferencesAndSession() async {
    _restoringSession = true;
    try {
      await Future.wait([_restoreEngineSettings(), _restoreLastSession()]);
    } finally {
      _restoringSession = false;
    }
  }

  /// Restores the last queue and playback modes before the player is exposed.
  ///
  /// Intentionally does NOT auto-play — the user must tap play to resume.
  /// Guarded by [_isDisposed] so a rapid dispose() during cold start is safe.
  Future<void> _restoreLastSession() async {
    if (_isDisposed) return;
    try {
      final mode = await _queueManager.restoreQueueState();
      if (_isDisposed) return;
      final track = _queueManager.currentTrack;
      if (track != null) _updateCurrentTrack(track);
      if (mode != null) await _applyLoopMode(mode);
      final cursor = await _session.restore();
      if (_isDisposed) return;
      _retryPosition = Duration.zero;
      if (cursor != null) {
        await engine.restoreVolume(cursor.volume, muted: cursor.muted);
        if (_isDisposed) return;
        if (track != null && track.id == cursor.id) {
          final duration =
              Duration(milliseconds: track.durationMs?.toInt() ?? 0);
          if (duration <= Duration.zero || cursor.position < duration) {
            _retryPosition = cursor.position;
          }
          engine.restoreProgress(_retryPosition, duration);
        }
      }
    } catch (e) {
      log('Session restore failed: $e', name: 'BloomeeMusicPlayer');
    }
  }

  // ─── Engine & Module Initialization ───────────────────────────────────────

  void _initEngine() {
    _isDisposed = false;
    engine = PlayerEngine(outputSettings: _settings);
    _engines.add(engine);
    _schedulePlaybackUiSnapshot();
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
          break;

        case AudioInterruptionType.pause:
        case AudioInterruptionType.unknown:
          // Both map to "pause" on begin — the distinction matters only on END.
          _shouldResumeAfterInterruption =
              _playRequested || engine.playbackIntent;
          _playRequested = false;
          _transportRequest++;
          engine.pause(); // fire-and-forget — engine queues the command
      }
      unawaited(applyInterruptionVolume(engine, event));
      return;
    }

    // — Interruption ended —
    unawaited(applyInterruptionVolume(engine, event));
    switch (event.type) {
      case AudioInterruptionType.duck:
        break;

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

  @visibleForTesting
  static Future<void> applyInterruptionVolume(
          PlayerEngine engine, AudioInterruptionEvent event) =>
      // Focus can escalate from duck to pause/loss without a duck-end event.
      engine.setDucked(event.begin && event.type == AudioInterruptionType.duck);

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
    _statsSourceReady = false;
    _stats.finish();
    stemService?.setAutomaticTracks(null);
    final request = _transportRequest;
    final target = engine;
    _retryPosition = Duration.zero;
    _playRequested = false;
    await target.stop();
    if (!_isDisposed && request == _transportRequest) _session.changed();
    if ((releaseAudioSession || Platform.isIOS) &&
        !_isDisposed &&
        request == _transportRequest &&
        identical(target, engine)) {
      await _deactivateAudioSession();
    }
  }

  // ─── Engine Settings Restore ───────────────────────────────────────────────

  Future<void> reloadPreferences() async {
    await _audioSettingsWrite;
    if (!_isDisposed) await _restoreEngineSettings();
  }

  Future<void> _restoreEngineSettings() async {
    final target = engine;
    try {
      final audioSettings =
          await _settings.getSettingStr(SettingKeys.playbackAudioSettings);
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
      final prefs = await PlaybackPreferences.read(_settings);
      if (_isDisposed || engine != target) return;
      setCrossfadeDuration(Duration(seconds: prefs.crossfade));
      target.setMusicHapticsConfig(prefs.haptics);
      await target.configureEqualizer(prefs.gains,
          enabled: prefs.enabled && prefs.source == EqSourceValues.builtin);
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
      await _settings.putSettingStr(
        SettingKeys.playbackAudioSettings,
        target.playbackAudioSettings.toJson(),
      );
    });
    _audioSettingsWrite = operation.catchError((Object _, StackTrace __) {});
    return operation;
  }

  // ─── Module Init ───────────────────────────────────────────────────────────

  void _initModules() {
    _errorHandler.resetCircuitBreaker();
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
      record: _recordPlay,
    );
  }

  // ─── Subscriptions ─────────────────────────────────────────────────────────

  void _initSubscriptions() {
    _engineUiSub = engine.uiSnapshotStream.listen((_) {
      _schedulePlaybackUiSnapshot();
    });
    // Combine engine state signals into a single broadcast.
    (EngineState, bool)? lastSeparationState;
    _engineStateSub = Rx.combineLatest4(
      engine.stateStream,
      engine.playingStream,
      engine.bufferedStream,
      engine.speedStream,
      (s, pl, buf, spd) => (s, pl, buf, spd),
    ).distinct().listen((r) {
      final (s, pl, buf, spd) = r;
      _broadcastPlaybackState(s, pl, engine.position, buf, spd);
      final separationState = (s, pl);
      if (pl && separationState != lastSeparationState) {
        _syncAutomaticSeparation();
      }
      lastSeparationState = separationState;
    });

    // Mark a track as successfully playing only once we see real position
    // advancement — guards circuit breaker against false positives.
    _positionSuccessSub = engine.positionStream.listen((pos) {
      PerformanceProbe.count(PerfEvent.enginePosition);
      if (_statsSourceReady && engine.canSamplePlayback) {
        _stats.sample(pos, engine.duration, engine.speed,
            repeat: loopMode.value == LoopMode.one);
      }
      if (pos > Duration.zero &&
          engine.state == EngineState.ready &&
          engine.playing) {
        final track = _queueManager.currentTrack;
        if (track != null && track.id == _currentTrack.id && !_isLoadingTrack) {
          _errorHandler.markTrackSuccess(track.id);
          if (!_restoringSession && !_isDisposed) _session.advanced();
        }
      }
    });

    _completionSub = engine.completionStream.listen((_) => _onTrackCompleted());
    _opportunitySub =
        engine.crossfadeOpportunities.listen(_onCrossfadeOpportunity);
    _volumeSub = engine.volumeStream.skip(1).distinct().listen((_) {
      if (!_isDisposed && !_restoringSession) _session.changed();
    });
    _outputSub = engine.outputChanges.listen((_) {
      _clearPreloadedMarker();
      _refreshPreloadIfStale(force: true);
    });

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
      _syncAutomaticSeparation();
      _refreshPreloadIfStale(force: _preloadTarget == null);
      _schedulePersist();
    });
    _stemBundleSub = stemService?.bundleChanges.listen((trackId) {
      final next = _queueManager.peekNext(loopMode: loopMode.value);
      if (trackId == null || (next?.id == trackId && _timeToReplacePreload)) {
        _refreshPreloadIfStale(force: true);
      }
    });
  }

  PlaybackCheckpoint _checkpoint() {
    // Do not persist the position of a track absent from the restored cursor.
    final id = _queueManager.isPlayingTemporaryTrack
        ? null
        : _queueManager.currentTrack?.id;
    final position = id == null || id != _currentTrack.id
        ? Duration.zero
        : _isLoadingTrack ||
                engine.state == EngineState.idle ||
                engine.state == EngineState.error
            ? _retryPosition
            : engine.state == EngineState.completed
                ? Duration.zero
                : engine.position;
    return (
      id: id,
      position: position,
      volume: engine.unmutedVolume,
      muted: engine.volume == 0
    );
  }

  void _schedulePersist() {
    if (!_isDisposed && !_restoringSession) _session.changed(queue: true);
  }

  Future<void> _persistSession() async {
    if (!_isDisposed && !_restoringSession) await _session.flush(queue: true);
  }

  Future<void> flushSession({bool forceQueue = true}) async {
    await sessionReady;
    if (_isDisposed) return;
    await _audioSettingsWrite;
    await _stats.flush();
    await _session.flush(queue: forceQueue);
  }

  // ─── Playback State Broadcast ─────────────────────────────────────────────

  void _broadcastPlaybackState(EngineState state, bool playing,
      Duration position, Duration buffered, double speed) {
    PerformanceProbe.count(PerfEvent.mediaStatePublication);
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
    _schedulePlaybackUiSnapshot();
  }

  void _setResolving(bool value) {
    if (isResolving.isClosed) return;
    if (isResolving.valueOrNull != value) isResolving.add(value);
    _schedulePlaybackUiSnapshot();
  }

  void _schedulePlaybackUiSnapshot() {
    if (_isDisposed || _playbackUiSnapshotScheduled) return;
    _playbackUiSnapshotScheduled = true;
    scheduleMicrotask(() {
      _playbackUiSnapshotScheduled = false;
      if (_isDisposed || _playbackUiSnapshot.isClosed) return;
      final next = PlaybackUiSnapshot(
        track: isTrackNull(_currentTrack) ? null : _currentTrack,
        engineState: engine.state,
        isPlaying: engine.playing,
        isResolving: isResolving.valueOrNull ?? false,
        position: engine.position,
        duration: engine.duration,
        buffered: engine.buffered,
      );
      if (!_playbackUiSnapshot.value.visuallyEquals(next)) {
        _playbackUiSnapshot.add(next);
      }
    });
  }

  // ─── Public Playback Controls ─────────────────────────────────────────────

  /// Changes as soon as playback starts resolving a different input, including
  /// another play of the same track. A visual scrub never owns that new input.
  Object? get seekSource => _isDisposed || _isLoadingTrack || _replacingStem
      ? null
      : (engine, _playCompleter, currentTrackInfo.id);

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
      _notices.add(const PlaybackNotice(PlaybackNoticeKind.focusDenied));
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
            doPlay: true,
            initialPosition: _retryPosition,
            continueListen: engine.state == EngineState.error &&
                _currentTrack.id == track.id);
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
    await _stats.flush();
    if (!_isDisposed && !_restoringSession) await _session.flush();
  }

  @override
  Future<void> seek(Duration position) async {
    if (_isDisposed) return;
    _stats.discontinuity();
    if (engine.state == EngineState.idle &&
        _queueManager.currentTrack != null) {
      final duration = engine.duration;
      _retryPosition = Duration(
          milliseconds: position.inMilliseconds.clamp(
              0, duration > Duration.zero ? duration.inMilliseconds - 1 : 0));
      engine.restoreProgress(_retryPosition, duration);
    } else {
      await engine.seek(position);
    }
    if (!_isDisposed && !_restoringSession) _session.changed();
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

  /// Start a single song from the separation results without changing the
  /// preferred playback mode for subsequent songs.
  Future<EngineResult> playStemResult(
      Track track, StemBundle bundle, StemMode mode,
      {required String queueTitle}) async {
    if (_isDisposed) return EngineCanceled();
    if (bundle.trackId != track.id) {
      return EngineFailure('Mismatched stem bundle');
    }
    _errorHandler.resetCircuitBreaker();
    _shouldResumeAfterInterruption = false;
    _clearPreloadedMarker();
    _queueManager.loadTracks([track], title: queueTitle);
    return _enqueuePlayTrack(track, resultChoice: (bundle: bundle, mode: mode));
  }

  Future<int> clearStemCache({String? trackId, bool cancelJobs = true}) async {
    final service = stemService;
    if (service == null) return 0;
    if (!_isDisposed &&
        _audibleStem != null &&
        (trackId == null || trackId == _currentTrack.id)) {
      await selectStemMode(StemMode.original);
    }
    if (!_isDisposed &&
        (trackId == null || trackId == _preloadTarget?.track.id)) {
      _clearPreloadedMarker();
      await engine.clearPreload();
    }
    final deferred =
        await service.clear(trackId: trackId, cancelJobs: cancelJobs);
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
      if (!engine.allowsOverlap && recovery == null) {
        return EngineFailure(
            'Switch to shared, processed output to change sources');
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
    if (!engine.allowsOverlap) {
      final result = await engine.openDirect(plan.uri,
          analysisUri: plan.analysisUri,
          release: lease?.release,
          initialPosition: recovery ?? engine.position,
          autoPlay: _playRequested);
      if (current() && result is EngineSuccess) _setAudibleStem(plan);
      return result;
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
      await seek(Duration.zero);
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
    _syncAutomaticSeparation();
    _refreshPreloadIfStale(force: true);
    await applied;
  }

  void setCrossfadeDuration(Duration duration) {
    engine.crossfadeDuration = Duration(
        seconds: PlaybackPreferences.normalizeCrossfade(duration.inSeconds));
  }

  void setMusicHapticsConfig(MusicHapticsConfig config) {
    engine.setMusicHapticsConfig(config);
  }

  Future<void> applyEqualizerSettings(List<double> gains, bool enabled) =>
      engine.configureEqualizer(gains, enabled: enabled);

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

  Future<EngineResult> _enqueuePlayTrack(
    Track track, {
    bool doPlay = true,
    Duration? initialPosition,
    ({StemBundle bundle, StemMode mode})? resultChoice,
    PlayOrigin origin = PlayOrigin.selected,
    bool skipped = true,
    bool continueListen = false,
    bool naturalCrossfade = false,
  }) async {
    if (_isDisposed) return EngineCanceled();
    if (_statsSourceReady && engine.canSamplePlayback) {
      _stats.sample(engine.position, engine.duration, engine.speed);
    }
    _statsSourceReady = false;
    final outgoing = naturalCrossfade
        ? _stats.detachForCrossfade(
            engine.position, engine.duration, engine.speed)
        : null;
    if (continueListen && _stats.hasListen) {
      _stats.discontinuity();
    } else {
      _stats.finish(skipped: skipped);
      _stats.begin(
          songIdentity(track), origin, initialPosition ?? Duration.zero);
    }
    _transportRequest++;
    _resetAudibleStem();
    _playRequested = doPlay;
    _retryPosition = initialPosition ?? Duration.zero;
    // Every track change (skip, auto-advance, jump) funnels through here.
    _schedulePersist();

    // Cancel any in-flight play operation — user changed track.
    final prev = _playCompleter;
    final completer = CancelableCompleter<EngineResult>(
      onCancel: () => log('Track load cancelled: ${track.title}',
          name: 'BloomeeMusicPlayer'),
    );
    _playCompleter = completer;
    prev?.operation.cancel();

    _errorHandler.registerAttempt(track.id);
    unawaited(_doPlay(track, completer,
        doPlay: doPlay,
        initialPosition: initialPosition,
        resultChoice: resultChoice,
        outgoing: outgoing));
    return (await completer.operation.valueOrCancellation()) ??
        EngineCanceled();
  }

  Future<void> _doPlay(
    Track track,
    CancelableCompleter<EngineResult> token, {
    bool doPlay = true,
    Duration? initialPosition,
    ({StemBundle bundle, StemMode mode})? resultChoice,
    void Function(Duration)? outgoing,
  }) async {
    bool alive() => !token.isCanceled && !_isDisposed;
    void complete(EngineResult result) {
      if (!token.isCompleted && !token.isCanceled) token.complete(result);
    }

    Future<void> fail(EngineFailure result) async {
      _setResolving(false);
      if (resultChoice == null) {
        _errorHandler.handleError(_errorHandler.categorizeError(result.error),
            result.error.toString(), track, result.error);
      } else {
        // An explicit choice must not retry with a different audio source.
        try {
          await _stopPlaybackEngine();
        } catch (error) {
          log('Could not stop after a failed separation playback request',
              name: 'BloomeeMusicPlayer', error: error);
        }
      }
      if (alive()) complete(result);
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
          _playRequested = false;
          _setResolving(false);
          _notices.add(const PlaybackNotice(PlaybackNoticeKind.focusDenied));
          return complete(EngineCanceled());
        }
      }

      _currentResolveOp?.cancel();
      engine.setLoadingState();
      _setResolving(true);

      Future<_ResolvedPlayback> resolve() async {
        final choice = resultChoice;
        if (choice != null && choice.mode != StemMode.original) {
          return (
            selected: StemPlaybackResolver.cached(choice.bundle, choice.mode),
            fallback: null,
          );
        }
        final plans = await _stemResolver.forPlayback(
            track, choice == null ? _preferredStemMode : StemMode.original);
        return (selected: plans.selected, fallback: plans.original);
      }

      _currentResolveOp = CancelableOperation.fromFuture(resolve());
      final resolved = await _currentResolveOp!.valueOrCancellation();
      if (resolved == null || !alive()) return;
      var plan = resolved.selected;
      final fallback = resolved.fallback;
      final originalStandby = prepared;
      final bundle = plan.bundle;
      if (bundle != null &&
          fallback != null &&
          originalStandby?.plan.key == fallback.key &&
          engine.allowsOverlap &&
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
            faded = engine.allowsOverlap &&
                engine.playing &&
                engine.position < engine.duration &&
                engine.crossfadeDuration > Duration.zero &&
                _playRequested &&
                (initialPosition ?? Duration.zero) == Duration.zero;
            final left = Duration(
                microseconds:
                    ((engine.duration - engine.position).inMicroseconds /
                            engine.speed)
                        .round());
            final fade = left < engine.crossfadeDuration
                ? left
                : engine.crossfadeDuration;
            final opened = faded
                ? await engine.crossfadeToPreloaded(fade,
                    identity: identity, onOutgoingEnded: outgoing)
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
          slice: target.bundle == null
              ? PlaybackSlice.parse(target.key.trackId)
              : null,
          autoPlay: false,
          initialPosition: initialPosition,
          release: lease?.release,
        );
      }

      var result = await open(plan);
      if (result is EngineFailure && plan.bundle != null && alive()) {
        await _invalidateStem(plan.bundle!);
        if (fallback != null) {
          plan = fallback;
          if (alive()) result = await open(plan);
        }
      }
      if (!alive()) return;

      if (result is EngineFailure) {
        return await fail(result);
      }

      if (result is EngineCanceled) {
        _setResolving(false);
        return complete(result);
      }

      _setAudibleStem(plan);
      _stats.restartAt(engine.position);
      _statsSourceReady = true;
      if (!faded && _playRequested) {
        await engine.play();
      } else if (!_playRequested) {
        await engine.pause();
      }

      if (!alive()) return;
      _setResolving(false);
      _errorHandler.clearError();
      _preResolveNextTrack();
      complete(result);
      if (_playRequested) {
        _syncAutomaticSeparation();
      } else {
        stemService?.setAutomaticTracks(null);
      }
    } catch (e, stack) {
      if (!alive()) return;
      log('Play failed: ${track.title}: $e',
          name: 'BloomeeMusicPlayer', stackTrace: stack);
      await fail(EngineFailure(e));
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
    final next = _queueManager.peekNext(loopMode: loopMode.value);
    if (force ||
        next != _preloadTarget?.track ||
        _preferredStemMode != _preloadTarget?.mode) {
      _preResolveNextTrack();
    }
  }

  void _syncAutomaticSeparation() {
    final service = stemService;
    if (service == null ||
        _isDisposed ||
        _isLoadingTrack ||
        !engine.playing ||
        isTrackNull(_currentTrack)) {
      return;
    }
    final mode = loopMode.value;
    final next = mode != LoopMode.one &&
            _queueManager.currentTrack?.id == _currentTrack.id
        ? _queueManager.peekNext(loopMode: mode)
        : null;
    service.setAutomaticTracks(_currentTrack, next: next);
  }

  void _preResolveNextTrack() {
    if (_isDisposed) return;
    final next = _queueManager.peekNext(loopMode: loopMode.value);
    final preferred = _preferredStemMode;
    final previous = _preloadTarget?.track;
    final generation = ++_preloadGeneration;
    final targetEngine = engine;
    _preloadedPlan = null;
    engine.setNextMusicHapticsSource(null);
    _preloadTarget = next == null ? null : (track: next, mode: preferred);
    if (next == null ||
        loopMode.value == LoopMode.one ||
        !engine.allowsOverlap) {
      unawaited(engine.clearPreload());
      return;
    }

    bool isCurrent() =>
        !_isDisposed &&
        identical(engine, targetEngine) &&
        generation == _preloadGeneration &&
        _queueManager.peekNext(loopMode: loopMode.value) == next;
    unawaited(() async {
      try {
        // Do not keep a superseded deck/lease alive while resolving a new
        // queue target. Same-song stem upgrades retain their existing policy.
        if (previous != null && previous.id != next.id) {
          await targetEngine.clearPreload();
          if (!isCurrent()) return;
        }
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
              slice: PlaybackSlice.parse(plan.key.trackId),
              identity: (plan.key, generation),
              release: lease?.release);
          if (ok && isCurrent()) {
            _preloadedPlan = (plan: plan, generation: generation);
          }
          return ok;
        }

        final ok = await prepare(candidates.selected);
        if (!ok &&
            isCurrent() &&
            engine.allowsOverlap &&
            candidates.selected.bundle != null) {
          await _invalidateStem(candidates.selected.bundle!);
          if (isCurrent()) await prepare(candidates.original);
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

  void _onCrossfadeOpportunity(Object identity) {
    final prepared = _preloadedPlan;
    if (_isDisposed ||
        _isLoadingTrack ||
        _isAdvancing ||
        !_playRequested ||
        !engine.playing ||
        !engine.allowsOverlap ||
        _replacingStem ||
        prepared == null ||
        (prepared.plan.key, prepared.generation) != identity ||
        !engine.preloadMatches(identity) ||
        loopMode.value == LoopMode.one ||
        _queueManager.peekNext(loopMode: loopMode.value)?.id !=
            prepared.plan.key.trackId) {
      return;
    }
    unawaited(_advance(early: true));
  }

  void _onTrackCompleted() {
    if (_isDisposed ||
        _isLoadingTrack ||
        _isAdvancing ||
        loopMode.value == LoopMode.one) return;
    final duration = engine.duration;
    final lastSample = engine.recoveryPosition;
    final end = duration > lastSample &&
            duration - lastSample <= const Duration(milliseconds: 350)
        ? duration
        : lastSample;
    _stats.sample(end, duration, engine.speed);
    _stats.finish(duration: duration, natural: true);
    _statsSourceReady = false;
    unawaited(_advance(early: false));
  }

  PlayOrigin get _nextOrigin => _queueManager.currentWasShuffled
      ? PlayOrigin.shuffled
      : PlayOrigin.automatic;

  Future<void> _advance({required bool early}) async {
    _isAdvancing = true;
    try {
      final advanced = _queueManager.advanceToNext(loopMode: loopMode.value);
      if (advanced) {
        final next = _queueManager.currentTrack;
        if (next != null) {
          await _enqueuePlayTrack(next,
              origin: _nextOrigin, skipped: false, naturalCrossfade: early);
        }
      } else if (!early) {
        _resetAudibleStem();
        _clearPreloadedMarker();
        stemService?.setCurrentTrack(null);
        await _stopPlaybackEngine();
      }
    } finally {
      _isAdvancing = false;
    }
  }

  Future<void> _retryCurrentTrack() async {
    final track = _queueManager.currentTrack;
    if (track == null || !_playRequested || _isDisposed) return;
    _errorHandler.clearError();
    await _enqueuePlayTrack(track,
        doPlay: true,
        initialPosition: _retryPosition,
        continueListen: true,
        skipped: false);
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
  Future<void> revive() =>
      _revival ??= _revive().whenComplete(() => _revival = null);

  Future<void> _revive() async {
    await _shutdown;
    if (!_isDisposed && isPlayerHealthy) return;
    log('Reviving BloomeeMusicPlayer...', name: 'BloomeeMusicPlayer');

    if (!_isDisposed) await _cleanup();
    _playRequested = false;
    _isAdvancing = false;
    _replacingStem = false;
    _currentTrack = trackNull;
    mediaItem.add(null);
    _schedulePlaybackUiSnapshot();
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

    syncPublicState();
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
      continueListen: true,
      skipped: false,
    );
  }

  // ─── Queue Operations ─────────────────────────────────────────────────────

  /// Plays one track now, then continues from the remaining queue as before.
  Future<void> playTrackWithoutReplacingQueue(Track track) async {
    if (_isDisposed || track.id.trim().isEmpty || track.title.trim().isEmpty) {
      return;
    }
    _errorHandler.resetCircuitBreaker();
    _shouldResumeAfterInterruption = false;
    final selected = _queueManager.selectTemporaryTrack(track);
    await _enqueuePlayTrack(selected);
  }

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
    await _skipToFollowing(userInitiated: true);
  }

  /// Read-only transport preview; never advances shuffle or loads audio.
  Track? adjacentTransportTrack({required bool next}) =>
      _isDisposed || _isAdvancing || _isLoadingTrack
          ? null
          : next
              ? _queueManager.peekNext(loopMode: loopMode.value)
              : _queueManager.peekPrevious(loopMode: loopMode.value);

  Future<void> _internalSkipToNext() => _skipToFollowing(userInitiated: false);

  Future<void> _skipToFollowing({required bool userInitiated}) async {
    _isAdvancing = true;
    try {
      final advanced = _queueManager.advanceToNext(loopMode: loopMode.value);
      if (advanced) {
        final next = _queueManager.currentTrack;
        if (next != null) {
          await _enqueuePlayTrack(next,
              origin: _nextOrigin, skipped: userInitiated);
        }
      } else {
        _stats.finish(skipped: userInitiated);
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
        if (prev != null)
          await _enqueuePlayTrack(prev, origin: PlayOrigin.automatic);
      } else {
        _stats.finish(skipped: true);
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
    if (index < 0 || index >= _queueManager.length) return;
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
        _notices.add(const PlaybackNotice(PlaybackNoticeKind.emptyQueue));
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
        if (track != null) {
          await _enqueuePlayTrack(track,
              doPlay: true,
              origin: shuffling ? PlayOrigin.shuffled : PlayOrigin.selected);
        }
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
      currentTrackId:
          _queueManager.isPlayingTemporaryTrack ? null : current?.id,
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
    await flushSession();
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

  Future<void> _cleanup() =>
      _shutdown ??= _disposeEngine().whenComplete(() => _shutdown = null);

  Future<void> _disposeEngine() async {
    if (_isDisposed) return;
    _isDisposed = true;
    _statsSourceReady = false;
    _stats.finish();
    _session.cancelTimers();
    _errorHandler.cancelPendingRetry();
    _resetAudibleStem();
    stemService?.setAutomaticTracks(null);

    _playCompleter?.operation.cancel();
    _playCompleter = null;
    _clearPreloadedMarker();
    _currentResolveOp?.cancel();

    await Future.wait([
      _engineStateSub?.cancel() ?? Future.value(),
      _engineUiSub?.cancel() ?? Future.value(),
      _completionSub?.cancel() ?? Future.value(),
      _opportunitySub?.cancel() ?? Future.value(),
      _volumeSub?.cancel() ?? Future.value(),
      _outputSub?.cancel() ?? Future.value(),
      _errorSub?.cancel() ?? Future.value(),
      _queueSyncSub?.cancel() ?? Future.value(),
      _positionSuccessSub?.cancel() ?? Future.value(),
      _stemBundleSub?.cancel() ?? Future.value(),
      _audioInterruptionSub?.cancel() ?? Future.value(),
      _audioNoisySub?.cancel() ?? Future.value(),
    ]);

    _setResolving(false);
    await _recentlyPlayedTracker.dispose();

    try {
      await engine.dispose();
    } catch (_) {}
    await _stats.flush();
    await _deactivateAudioSession();

    if (!fromPlaylist.isClosed) fromPlaylist.add(false);
    if (!loopMode.isClosed) loopMode.add(LoopMode.off);

    await super.stop();
  }
}
