import 'dart:async';
import 'package:Bloomee/utils/performance_probe.dart';
import 'dart:developer';
import 'dart:io';
import 'dart:math' show Random, max;

import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:flutter/widgets.dart';
import 'package:rxdart/rxdart.dart';

import 'stem_benchmark.dart';
import 'stem_inference.dart';
import 'stem_model.dart';
import 'stem_models.dart';
import 'stem_platform_policy.dart';
import 'stem_store.dart';

typedef StemAutomationSettings = ({bool enabled, bool next});

/// The only owner of the job queue. Neither the player nor a widget owns a
/// Rust job. Song preload and lookahead may be unavailable independently.
final class StemService with WidgetsBindingObserver implements StemScheduler {
  final StemSourceAccess _sources;
  final StemRunner _runner;
  final StemModel _model;
  final StemStore _store;
  final SettingsDAO? _settings;
  final StemPlatformPolicy? _policy;
  final bool _ios;
  final bool _windows;
  final Future<Set<StemInferenceMode>> Function() _probeQnn;
  late final _inferenceModes =
      StemInferenceMode.available(ios: _ios, windows: _windows, probeQnn: _probeQnn);
  bool _runtimeAvailable = true;
  late StemInferenceSettings _inference = defaultStemInference(ios: _ios);
  final _random = Random.secure();
  final _queue = <String, _Job>{};
  final _jobs = <String, StemJob>{};
  final _retryable = <String, StemQueueItem>{};
  final _queueState = BehaviorSubject.seeded(const StemQueueState());
  final _autoBlocked = <String>{};
  // Retain requests while their tracks are still current or next.
  final _autoRequested = <String>{};
  final _updates = StreamController<StemJob>.broadcast();
  final _bundles = StreamController<String?>.broadcast();
  final _automation = BehaviorSubject<StemAutomationSettings>.seeded(
      (enabled: false, next: true));
  Future<void>? _initializing;
  Timer? _sessionTimer;
  _Job? _active;
  StemBenchmarkSession? _benchmark;
  StemBenchmarkReport? _lastBenchmarkReport;
  String? _currentTrackId;
  Track? _automaticCurrent;
  Track? _automaticNext;
  StreamSubscription<String>? _expirySub;
  int _clearing = 0;
  bool _foreground = true;
  int _foregroundEpoch = 0;
  int? _nativeBackgroundEpoch;
  bool _screenAwakeRequested = false;
  bool _disposed = false;
  bool _observing = false;

  StemService(
      {required StemSourceAccess sources,
      required StemRunner runner,
      required StemModel model,
      required StemStore store,
      SettingsDAO? settings,
      StemPlatformPolicy? policy,
      bool? ios,
      bool windows = false,
      @visibleForTesting
      Future<Set<StemInferenceMode>> Function() probeQnn =
          StemInferenceMode.qnnModes})
      : _sources = sources,
        _runner = runner,
        _model = model,
        _store = store,
        _settings = settings,
        _policy = policy,
        _probeQnn = probeQnn,
        _windows = windows,
        _ios = ios ?? Platform.isIOS {
    _expirySub = policy?.expirations.listen((id) {
      if (_benchmark?.id == id) {
        unawaited(_cancelBenchmark(StemIssue.background));
        return;
      }
      final job = _active;
      if (job?.id != id) return;
      _autoBlocked.add(job!.track.id);
      unawaited(_stop(job, reason: StemIssue.background));
    });
  }

  bool supports(Track track) => _sources.supports(track);
  bool get supportsBenchmark => _runner is StemBenchmarkRunner;
  StemBenchmarkReport? get lastBenchmarkReport => _lastBenchmarkReport;
  Stream<StemJob> get updates => _updates.stream;
  Stream<String?> get bundleChanges => _bundles.stream;
  Stream<void> get cacheChanges => _store.changes;
  ValueStream<StemAutomationSettings> get automation => _automation.stream;
  ValueStream<StemQueueState> get queueState => _queueState.stream;
  bool get _canProcess =>
      _foreground && _nativeBackgroundEpoch != _foregroundEpoch;

  Future<List<StemInferenceMode>> inferenceModes() => _inferenceModes;

  Future<StemInferenceSettings> inferenceSettings() async {
    await initialize();
    return _inference;
  }

  Future<void> reloadPreferences() async {
    await initialize();
    final modes = await inferenceModes();
    final settings = _settings;
    if (_disposed || settings == null) return;
    final value = await settings.getSettingStr(SettingKeys.stemInference);
    if (_disposed) return;
    _inference = StoredStemInference.decode(value, modes, _inference);
    await _loadAutomation(settings);
  }

  Future<void> setInferenceSettings(StemInferenceSettings value) async {
    await initialize();
    final modes = await inferenceModes();
    if (value.primary == value.fallback ||
        !modes.contains(value.primary) ||
        !modes.contains(value.fallback)) {
      throw ArgumentError.value(value, 'value', 'Unsupported separation modes');
    }
    await _settings?.putSettingStr(SettingKeys.stemInference, value.encode());
    _inference = value;
  }

  void setCurrentTrack(String? trackId) {
    if (_disposed || _currentTrackId == trackId) return;
    _currentTrackId = trackId;
    _publishQueue();
  }

  @override
  StemJob? jobFor(String trackId) => _jobs[trackId];

  void observe() {
    if (_observing) return;
    final binding = WidgetsBinding.instance;
    _observing = true;
    binding.addObserver(this);
    final state = binding.lifecycleState;
    if (state != null) didChangeAppLifecycleState(state);
    unawaited(initialize());
  }

  Future<void> initialize() => _initializing ??= _initialize();

  Future<void> _initialize() async {
    try {
      final modes = await inferenceModes();
      _runtimeAvailable = modes.isNotEmpty;
      final defaults = _windows
          ? (primary: modes.contains(StemInferenceMode.directMl)
                ? StemInferenceMode.directMl : StemInferenceMode.cpu4,
             fallback: modes.contains(StemInferenceMode.directMl)
                ? StemInferenceMode.cpu4 : StemInferenceMode.cpu2)
          : defaultStemInference(
          ios: _ios, hasQnnHtp: modes.contains(StemInferenceMode.qnnHtp));
      _inference = defaults;
      final value = await _settings?.getSettingStr(SettingKeys.stemInference);
      if (value != null) {
        _inference = StoredStemInference.decode(value, modes, defaults);
      }
    } catch (error) {
      log('Could not load separation modes', name: 'StemService', error: error);
    }
    try {
      if (_settings case final settings?) await _loadAutomation(settings);
      for (final job in await _store.recover()) {
        if (!_disposed) _record(job);
      }
    } catch (e, stack) {
      log('Stem recovery failed',
          name: 'StemService', error: e, stackTrace: stack);
    }
  }

  Future<StemAvailability> availability(Track track) async {
    if (!supports(track)) {
      return (
        eligible: false,
        bundle: null,
        issue: StemIssue.unsupportedSource
      );
    }
    await initialize();
    try {
      final source = await _sources.lookup(track);
      if (source == null) {
        return (
          eligible: false,
          bundle: null,
          issue: StemIssue.sourceUnavailable
        );
      }
      return (eligible: true, bundle: await _store.lookup(source), issue: null);
    } on StemException catch (error) {
      return (eligible: false, bundle: null, issue: error.issue);
    }
  }

  Future<StemLease?> acquire(StemBundle bundle) => _store.acquire(bundle);

  Future<void> invalidate(StemBundle bundle) async {
    await _store.invalidate(bundle);
    if (!_disposed) _bundles.add(bundle.trackId);
  }

  Future<StemCacheStats> stats() async {
    await initialize();
    return _store.stats();
  }

  Future<List<StemBundle>> cachedBundles() async {
    await initialize();
    return _store.bundles();
  }

  Future<StemBenchmarkReport> runBenchmark(
    Track track, {
    required Set<StemBenchmarkMode> modes,
    required int passes,
    required void Function(StemBenchmarkProgress) progress,
    required bool Function() isPlaying,
  }) async {
    final runner = _runner;
    if (runner is! StemBenchmarkRunner ||
        !supports(track) ||
        modes.isEmpty ||
        passes < 1 ||
        passes > 3) {
      throw const StemBenchmarkFailure('unavailable');
    }
    if (_disposed || !_canProcess) {
      throw const StemBenchmarkFailure('background');
    }
    if (_active != null ||
        _queue.isNotEmpty ||
        _clearing > 0 ||
        _benchmark != null) {
      throw const StemBenchmarkFailure('busy');
    }
    final session = _benchmark = StemBenchmarkSession(_jobId());
    final selected = modes.toList(growable: false);
    _sessionTimer?.cancel();
    try {
      await initialize();
      if (session.token.cancelled) {
        throw StemBenchmarkFailure(session.stoppedBy?.name ?? 'cancelled');
      }
      try {
        runner.begin(session.id);
      } catch (_) {
        throw const StemBenchmarkFailure('busy');
      }
      try {
        unawaited(_syncScreenAwake());
        final report = await StemBenchmark(
                sources: _sources,
                model: _model,
                store: _store,
                runner: runner,
                benchmarkRunner: runner as StemBenchmarkRunner,
                policy: _policy)
            .run(session, track, selected, passes, progress, isPlaying,
                _cancelBenchmark);
        return _lastBenchmarkReport = report;
      } finally {
        await _ignore(() => runner.finish(session.id));
      }
    } finally {
      _benchmark = null;
      session.done.complete();
      _drain();
      _scheduleIdleSessionRelease();
      if (!_disposed) _publishQueue();
    }
  }

  Future<void> cancelBenchmark() => _cancelBenchmark(StemIssue.cancelled);

  Future<void> _cancelBenchmark(StemIssue reason) async {
    final session = _benchmark;
    if (session == null || session.token.cancelled) return;
    session.stoppedBy = reason;
    session.token.cancel();
    unawaited(_syncScreenAwake());
    await Future.wait([
      _ignore(() => _sources.cancel(session.id)),
      _ignore(() => _runner.cancel(session.id)),
    ]);
  }

  String _jobId() => List.generate(
      16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();

  Future<void> _loadAutomation(SettingsDAO settings) async {
    final enabled = await settings.getSettingBool(SettingKeys.stemAutoSeparate);
    final next = await settings.getSettingBool(SettingKeys.stemAutoLookahead);
    if (!_disposed) {
      _setAutomation((enabled: enabled ?? false, next: next ?? true));
    }
  }

  Future<void> setAutoSeparateEnabled(bool enabled) async {
    await initialize();
    if (_disposed || enabled == _automation.value.enabled) return;
    _setAutomation((enabled: enabled, next: _automation.value.next));
    await _settings?.putSettingBool(SettingKeys.stemAutoSeparate, enabled);
  }

  Future<void> setLookaheadEnabled(bool enabled) async {
    await initialize();
    if (_disposed || enabled == _automation.value.next) return;
    _setAutomation((enabled: _automation.value.enabled, next: enabled));
    await _settings?.putSettingBool(SettingKeys.stemAutoLookahead, enabled);
  }

  void _setAutomation(StemAutomationSettings settings) {
    if (_automation.value == settings) return;
    _automation.add(settings);
    _syncAutomaticJobs();
  }

  void setAutomaticTracks(Track? current, {Track? next}) {
    if (_disposed) return;
    if (_automaticCurrent?.id == current?.id && _automaticNext?.id == next?.id) {
      return;
    }
    _automaticCurrent = current;
    _automaticNext = next;
    _syncAutomaticJobs();
  }

  List<Track> get _automaticTracks {
    final current = _automaticCurrent;
    final next = _automaticNext;
    final settings = _automation.value;
    if (!settings.enabled || current == null) return const [];
    return [
      if (supports(current)) current,
      if (settings.next &&
          next != null &&
          next.id != current.id &&
          supports(next))
        next,
    ];
  }

  void _syncAutomaticJobs() {
    final desired = _automaticTracks.map((track) => track.id).toSet();
    _autoRequested.retainAll(desired);
    for (final job in [..._queue.values, if (_active case final job?) job]) {
      if (job.priority == StemPriority.lookahead &&
          !desired.contains(job.track.id)) {
        unawaited(_stop(job, reason: StemIssue.background));
      }
    }
    if (desired.isNotEmpty) unawaited(_requestAutomaticJobs());
  }

  Future<void> _requestAutomaticJobs() async {
    await initialize();
    if (_disposed || !_canProcess) return;
    var added = false;
    for (final track in _automaticTracks) {
      if (_autoRequested.contains(track.id)) continue;
      final existing = _running(track.id) ?? _queue[track.id];
      if (existing != null && !existing.token.cancelled) {
        _autoRequested.add(track.id);
      } else if (_enqueue(track, StemPriority.lookahead, null)) {
        _autoRequested.add(track.id);
        added = true;
      }
    }
    if (added) _startWaiting();
  }

  @override
  Future<void> request(Track track, StemPriority priority,
      {StemNotice? notice}) async {
    await initialize();
    if (_enqueue(track, priority, notice)) _startWaiting();
  }

  /// Enqueue the whole selection before starting work, so the current song
  /// can take priority even when it was selected last.
  Future<int> requestBatch(Iterable<Track> tracks, {StemNotice? notice}) async {
    await initialize();
    var accepted = 0;
    for (final track in tracks) {
      if (_enqueue(track, StemPriority.manual, notice)) accepted++;
    }
    if (accepted > 0) _startWaiting();
    return accepted;
  }

  bool _enqueue(Track track, StemPriority priority, StemNotice? notice) {
    if (_disposed || !_runtimeAvailable || _clearing > 0 || !supports(track)) return false;
    if (priority == StemPriority.lookahead &&
        (!_canProcess ||
            _autoBlocked.contains(track.id) ||
            !_automaticTracks.any((target) => target.id == track.id))) {
      return false;
    }

    final existing = _running(track.id) ?? _queue[track.id];
    if (existing != null) {
      if (priority == StemPriority.manual &&
          existing.priority != priority &&
          (!existing.token.cancelled || existing.resumeInForeground)) {
        existing.priority = priority;
        existing.notice = notice;
        _record(existing.snapshot);
        if (existing == _active && existing.reserved) {
          unawaited(_retainBackground(existing));
        }
        return true;
      }
      return false;
    }

    _retryable.remove(track.id);
    if (priority == StemPriority.manual) _autoBlocked.remove(track.id);
    final job = _Job(_jobId(), track, priority, notice);
    _queue[track.id] = job;
    _record(job.snapshot);
    return true;
  }

  void _startWaiting() {
    final active = _active;
    if (active?.priority == StemPriority.lookahead &&
        active!.track.id != _currentTrackId &&
        _queue.values.any((job) =>
            job.priority == StemPriority.manual ||
            job.track.id == _currentTrackId)) {
      unawaited(_stop(active, reason: StemIssue.background));
    } else {
      _drain();
    }
    _publishQueue();
  }

  /// Reorder manually queued songs. Active, current and automatic jobs are
  /// intentionally not movable by the list.
  void movePending(String trackId, {String? beforeTrackId}) {
    if (_disposed || trackId == beforeTrackId) return;
    final candidates = _queue.values
        .where((job) =>
            job.priority == StemPriority.manual &&
            job.track.id != _currentTrackId)
        .toList();
    final index = candidates.indexWhere((job) => job.track.id == trackId);
    if (index < 0) return;
    final job = candidates.removeAt(index);
    final target = beforeTrackId == null
        ? candidates.length
        : candidates.indexWhere((job) => job.track.id == beforeTrackId);
    if (target < 0) return;
    candidates.insert(target, job);
    for (final item in candidates) {
      _queue.remove(item.track.id);
      _queue[item.track.id] = item;
    }
    _publishQueue();
  }

  void _publishQueue() {
    if (_disposed) return;
    final active = _active;
    final current = _queue[_currentTrackId];
    final rest = _queue.values.where((job) => job != current);
    _queueState.add(StemQueueState(
      currentTrackId: _currentTrackId,
      active: active != null && !active.phase.terminal ? active.item : null,
      waiting: List.unmodifiable([
        if (current != null) current.item,
        for (final job in rest)
          if (job.priority == StemPriority.manual) job.item,
        for (final job in rest)
          if (job.priority == StemPriority.lookahead) job.item,
      ]),
      retryable: List.unmodifiable(_retryable.values.toList().reversed),
    ));
    unawaited(_syncScreenAwake());
  }

  Future<void> _syncScreenAwake() async {
    final policy = _policy;
    if (policy == null) return;
    final queue = _queueState.value;
    final awake = !_disposed &&
        _canProcess &&
        (queue.active != null ||
            queue.waiting.isNotEmpty ||
            (_benchmark?.token.cancelled == false));
    if (awake == _screenAwakeRequested) return;
    _screenAwakeRequested = awake;
    try {
      await policy.setScreenAwake(awake);
    } catch (error) {
      log('Could not update screen wake state',
          name: 'StemService', error: error);
    }
  }

  void _drain() {
    if (_disposed ||
        !_canProcess ||
        _benchmark != null ||
        _active != null ||
        _clearing > 0 ||
        _queue.isEmpty) {
      return;
    }
    final job = _queue[_currentTrackId] ??
        _queue.values.firstWhere((e) => e.priority == StemPriority.manual,
            orElse: () => _queue.values.first);
    _queue.remove(job.track.id);
    _sessionTimer?.cancel();
    _active = job;
    job.time.start();
    unawaited(_run(job));
  }

  Future<void> _run(_Job job) async {
    final inference = _inference;
    final foregroundEpoch = _foregroundEpoch;
    var interruptedForForeground = false;
    Directory? work;
    PreparedStemInput? input;
    Timer? monitor;
    try {
      _phase(job, StemPhase.preparing, 0, determinate: false);
      final source = await _sources.lookup(job.track);
      if (source == null) {
        throw const StemException(StemIssue.sourceUnavailable);
      }
      job.token.check();
      final cached = await _store.lookup(source);
      final lease = cached == null ? null : await _store.acquire(cached);
      if (lease != null) {
        await lease.release();
        job.token.check();
        _result(job);
        return;
      }
      final milliseconds = job.track.durationMs?.toInt() ?? 0;
      final frames = milliseconds.clamp(0, 1000000000) * 441 ~/ 10;
      final required = 32 * 1024 * 1024 +
          frames * 25 +
          (source.uri.isScheme('content') ? source.bytes : 0);
      final denied = await _policy?.check(job.priority, required);
      job.token.check();
      if (denied != null) throw StemException(denied);
      _runner.begin(job.id);
      job.reserved = true;
      job.token.nativeCancelled = () => _runner.wasCancelled(job.id);
      await _retainBackground(job);
      job.token.check();
      if (_policy != null) {
        monitor = Timer.periodic(
            const Duration(seconds: 6), (_) => unawaited(_checkPressure(job)));
      }
      work = await _store.createWork(job.id, job: job.snapshot);
      input = await _sources.prepare(
          source,
          work,
          job.id,
          job.token,
          (_, done, total) =>
              _progress(job, StemPhase.preparing, done, total, 0, 0.025));
      final digest = await _runner.fingerprint(
          job.id,
          input.file,
          job.token,
          (_, done, total) =>
              _progress(job, StemPhase.preparing, done, total, 0.025, 0.05));
      await _checkSource(job, source);
      final reused = await _store.reuse(source, digest, job.token);
      if (reused == null) {
        final model = await _model.prepare(work, job.id, job.token);
        final output =
            await _separate(job, source, model, input.file, work, inference);
        _phase(job, StemPhase.committing, 0.99, determinate: false);
        await _checkSource(job, source);
        await _store.commit(
            jobId: job.id,
            source: source,
            sourceSha256: digest,
            work: work,
            output: output,
            trackTitle: job.track.title,
            cancellation: job.token);
      }
      // After the pointer rename, publication wins if cancellation races it.
      _result(job);
    } catch (error, stack) {
      final issue = switch (error) {
        StemException e => e.issue,
        FileSystemException _ => StemIssue.storage,
        _ => StemIssue.unexpected,
      };
      if (_ios &&
          (issue == StemIssue.background || issue == StemIssue.cancelled) &&
          !job.token.cancelled) {
        // A UIKit notification can reach Rust before Flutter sees the change.
        if (foregroundEpoch == _foregroundEpoch) {
          _nativeBackgroundEpoch = foregroundEpoch;
        }
        job.resumeInForeground = true;
      }
      final interrupted = job.interruption ??
          (issue == StemIssue.cancelled && !job.token.cancelled
              ? StemIssue.background
              : null);
      if (job.resumeInForeground) {
        interruptedForForeground = true;
        if (job.phase != StemPhase.cancelling) {
          _phase(job, StemPhase.cancelling, job.progress, determinate: false);
        }
      } else if (interrupted != null ||
          issue == StemIssue.cancelled ||
          job.token.cancelled) {
        _markStopped(job, interrupted);
      } else {
        log('Separation job failed',
            name: 'StemService', error: error, stackTrace: stack);
        _phase(job, StemPhase.failed, job.progress, issue: issue);
      }
    } finally {
      monitor?.cancel();
      job.token.nativeCancelled = null;
      if (job.reserved) await _ignore(() => _runner.finish(job.id));
      if (input != null) await _ignore(input.release);
      if (job.backgroundRequest != null) {
        await job.backgroundRequest;
        await _ignore(
            () async => _policy?.end(job.id, job.phase == StemPhase.succeeded));
      }
      if (work != null) await _ignore(() => _store.discardWork(work!));
      _active = null;
      if (!_disposed && interruptedForForeground) {
        if (job.resumeInForeground) {
          final pending = _Job(_jobId(), job.track, job.priority, job.notice);
          final waiting = {job.track.id: pending, ..._queue};
          _queue
            ..clear()
            ..addAll(waiting);
          _record(pending.snapshot);
        } else {
          _markStopped(job, job.interruption);
        }
      }
      job.done.complete();
      if (!_disposed) {
        _drain();
        _scheduleIdleSessionRelease();
        _publishQueue();
        if (_automaticTracks.isNotEmpty) unawaited(_requestAutomaticJobs());
      }
    }
  }

  void _scheduleIdleSessionRelease() {
    _sessionTimer?.cancel();
    _sessionTimer = null;
    if (_disposed || _active != null || _benchmark != null) return;
    if (!_foreground) {
      // The earlier background notification may have raced an active worker.
      // Reclaim once native finish() has actually returned.
      unawaited(_releaseIdleSession());
    } else {
      _sessionTimer = Timer(const Duration(minutes: 2), () {
        _sessionTimer = null;
        unawaited(_releaseIdleSession());
      });
    }
  }

  Future<void> _releaseIdleSession() {
    PerformanceProbe.count(PerfEvent.idleStemRelease);
    return _ignore(_runner.releaseIdleSession);
  }

  Future<StemOutput> _separate(_Job job, StemSource source, File model,
      File input, Directory work, StemInferenceSettings settings) async {
    StemException? failure;
    for (final mode in [settings.primary, settings.fallback]) {
      job.token.check();
      if (!_foreground) {
        const background = StemException(StemIssue.background);
        if (_ios) throw background;
        final admitted =
            job.background || (await job.backgroundRequest ?? false);
        job.token.check();
        if (!admitted && !_foreground) {
          job.interruption = StemIssue.background;
          throw background;
        }
      }
      if (failure != null) {
        log('Retrying separation with ${mode.name}',
            name: 'StemService', error: failure);
        await _checkSource(job, source);
        job.progress = 0.05;
        job.time.reset();
        _phase(job, StemPhase.preparing, 0.05, determinate: false);
      }

      // Keep partial output from either backend out of the publish directory.
      final attempt =
          await Directory.fromUri(work.uri.resolve('attempt/')).create();
      try {
        job.token.check();
        final output = await _runner.run(
            jobId: job.id,
            mode: mode,
            model: model,
            input: input,
            work: attempt,
            cancellation: job.token,
            progress: (phase, done, total) {
              if (phase == StemPhase.separating) {
                _progress(job, phase, done, total, 0.05, 0.90);
              } else if (phase == StemPhase.encoding) {
                _progress(job, phase, done, total, 0.90, 0.99);
              }
            });
        job.token.check();
        for (final stem in [StemMode.vocals, StemMode.instrumental]) {
          final name = '${stem.name}.flac';
          await File.fromUri(attempt.uri.resolve(name))
              .rename(File.fromUri(work.uri.resolve(name)).path);
        }
        return output;
      } on StemException catch (error) {
        job.token.check();
        if (error.issue != StemIssue.inference) rethrow;
        failure = error;
        await attempt.delete(recursive: true);
      }
    }
    throw failure ?? const StemException(StemIssue.inference);
  }

  Future<void> _retainBackground(_Job job) async {
    final policy = _policy;
    final notice = job.notice;
    if (_ios ||
        policy == null ||
        notice == null ||
        job.priority != StemPriority.manual ||
        !_foreground ||
        job.token.cancelled) {
      return;
    }
    job.backgroundRequest ??= () async {
      try {
        return await policy.begin(job.id, job.track.title, notice);
      } catch (e) {
        log('Background protection unavailable', name: 'StemService', error: e);
        return false;
      }
    }();
    job.background = await job.backgroundRequest!;
  }

  Future<void> _checkPressure(_Job job) async {
    if (job.checkingPressure || job.token.cancelled || job.phase.terminal) {
      return;
    }
    job.checkingPressure = true;
    try {
      final denied = await _policy!.check(job.priority, 32 * 1024 * 1024);
      if (_active == job && denied != null) await _stop(job, reason: denied);
    } catch (e) {
      log('Device resource check failed', name: 'StemService', error: e);
    } finally {
      job.checkingPressure = false;
    }
  }

  Future<void> _checkSource(_Job job, StemSource source) async {
    job.token.check();
    final fresh = await _sources.lookup(job.track);
    job.token.check();
    if (source.revision != fresh?.revision) {
      throw const StemException(StemIssue.sourceChanged);
    }
  }

  void _result(_Job job) {
    _phase(job, StemPhase.succeeded, 1);
    if (!_disposed) _bundles.add(job.track.id);
  }

  void _progress(
      _Job job, StemPhase phase, int done, int? total, double from, double to) {
    if (job.token.cancelled) return;
    final known = total != null && total > 0;
    final progress =
        known ? from + (to - from) * (done / total).clamp(0, 1) : from;
    final processed = progress - 0.05;
    final micros = job.time.elapsedMicroseconds;
    final eta =
        known && micros > 1000000 && processed > 0.025 && progress < 0.99
            ? Duration(
                microseconds: (micros * (1 - progress) / processed)
                    .clamp(0, 86400000000)
                    .round())
            : null;
    _phase(job, phase, progress, determinate: known, remaining: eta);
  }

  void _phase(_Job job, StemPhase phase, double progress,
      {bool determinate = true, StemIssue? issue, Duration? remaining}) {
    job.phase = phase;
    job.progress = max(job.progress, progress);
    job.determinate = determinate;
    job.issue = issue;
    job.remaining = remaining;
    if (!_disposed) {
      if (job.priority == StemPriority.manual &&
          (phase == StemPhase.failed || phase == StemPhase.interrupted)) {
        _retryable[job.track.id] = job.item;
        if (_retryable.length > 128) _retryable.remove(_retryable.keys.first);
      }
      _record(job.snapshot);
      _publishQueue();
    }
    final units = determinate ? (job.progress * 1000).floor() : -1;
    if (job.background &&
        !phase.terminal &&
        (units < 0 ||
            job.lastPlatformUnits < 0 ||
            (units - job.lastPlatformUnits).abs() >= 10)) {
      if (job.lastPlatformUnits != units) {
        job.lastPlatformUnits = units;
        unawaited(_ignore(() => _policy!.progress(job.id, units)));
      }
    }
  }

  void _record(StemJob job) {
    _jobs.remove(job.trackId);
    _jobs[job.trackId] = job;
    if (_jobs.length > 128) {
      for (final id in _jobs.keys.toList()) {
        if (_jobs[id]!.phase.terminal && id != job.trackId) {
          _jobs.remove(id);
          break;
        }
      }
    }
    _updates.add(job);
  }

  @override
  Future<void> cancel(String trackId) async {
    _autoBlocked.add(trackId);
    final job = _running(trackId) ?? _queue[trackId];
    if (job != null) await _stop(job);
    if (_retryable.remove(trackId) != null) _publishQueue();
  }

  _Job? _running(String trackId) {
    final active = _active;
    return active != null &&
            active.track.id == trackId &&
            !active.phase.terminal
        ? active
        : null;
  }

  void _markStopped(_Job job, StemIssue? issue) {
    _phase(job, issue == null ? StemPhase.cancelled : StemPhase.interrupted,
        job.progress,
        issue: issue);
  }

  Future<void> _stop(_Job job,
      {StemIssue? reason, bool resumeInForeground = false}) async {
    if (job.phase.terminal) return;
    if (job.resumeInForeground && !resumeInForeground) {
      job.resumeInForeground = false;
      job.interruption = reason;
    }
    if (job.token.cancelled) return job.done.future;
    job.token.cancel();
    job.resumeInForeground = resumeInForeground;
    job.interruption = reason;
    if (job != _active) {
      _queue.remove(job.track.id);
      _markStopped(job, reason);
      job.done.complete();
      return;
    }
    _phase(job, StemPhase.cancelling, job.progress, determinate: false);
    await Future.wait([
      _ignore(() => _sources.cancel(job.id)),
      _ignore(() => _runner.cancel(job.id))
    ]);
    await job.done.future;
  }

  /// When [cancelJobs] is false, only published results are removed.
  Future<int> clear({String? trackId, bool cancelJobs = true}) async {
    await initialize();
    if (!cancelJobs) return _clearResults(trackId);
    _clearing++;
    try {
      final jobs = [..._queue.values, if (_active != null) _active!]
          .where((j) => trackId == null || j.track.id == trackId)
          .toList();
      if (trackId != null) _autoBlocked.add(trackId);
      if (trackId == null) {
        _autoBlocked.addAll(_automaticTracks.map((track) => track.id));
      }
      await Future.wait(jobs.map(_stop));
      return await _clearResults(trackId);
    } finally {
      _clearing--;
      _drain();
    }
  }

  Future<int> _clearResults(String? trackId) async {
    final result = await _store.clear(trackId: trackId);
    if (!_disposed) _bundles.add(trackId);
    return result;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_windows) return;
    final before = _foreground;
    final wasAllowed = _canProcess;
    _foreground = state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    if (_foreground && (!before || state == AppLifecycleState.resumed)) {
      _foregroundEpoch++;
    }
    if (_foreground == before && _canProcess == wasAllowed) return;
    unawaited(_syncScreenAwake());
    if (_foreground) {
      _drain();
      if (_automaticTracks.isNotEmpty) {
        _autoRequested.removeWhere(
            (id) => jobFor(id)?.phase == StemPhase.interrupted);
        unawaited(_requestAutomaticJobs());
      }
    } else {
      unawaited(_cancelBenchmark(StemIssue.background));
      if (_active case final job?) {
        if (_ios) {
          unawaited(_stop(job,
              reason: StemIssue.background, resumeInForeground: true));
        } else {
          unawaited(() async {
            final allowed =
                job.background || (await job.backgroundRequest ?? false);
            if (!_foreground && _active == job && !allowed) {
              await _stop(job, reason: StemIssue.background);
            }
          }());
        }
      }
      _scheduleIdleSessionRelease();
    }
  }

  @override
  void didHaveMemoryPressure() {
    unawaited(_cancelBenchmark(StemIssue.memory));
    if (_active case final job?) {
      unawaited(_stop(job, reason: StemIssue.memory));
    }
    unawaited(_ignore(_runner.releaseIdleSession));
  }

  Future<void> _ignore(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      log('Stem worker cleanup failed', name: 'StemService', error: e);
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _sessionTimer?.cancel();
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    await _syncScreenAwake();
    if (_benchmark case final session?) {
      await cancelBenchmark();
      await session.done.future;
    }
    _queue.clear();
    if (_active case final job?) {
      await _stop(job);
      await job.done.future;
    }
    await _ignore(_runner.releaseIdleSession);
    await _expirySub?.cancel();
    await _policy?.dispose();
    await _store.dispose();
    await _updates.close();
    await _bundles.close();
    await _queueState.close();
    await _automation.close();
  }
}

class _Job {
  final String id;
  final Track track;
  final token = StemCancellation();
  final time = Stopwatch();
  final done = Completer<void>();
  StemPriority priority;
  StemPhase phase = StemPhase.queued;
  StemIssue? issue;
  StemIssue? interruption;
  Duration? remaining;
  double progress = 0;
  bool determinate = false;
  StemNotice? notice;
  bool reserved = false;
  bool background = false;
  bool resumeInForeground = false;
  bool checkingPressure = false;
  int lastPlatformUnits = -2;
  Future<bool>? backgroundRequest;

  _Job(this.id, this.track, this.priority, this.notice);

  StemQueueItem get item => (track: track, job: snapshot);

  StemJob get snapshot => StemJob(
      id: id,
      trackId: track.id,
      priority: priority,
      phase: phase,
      progress: progress,
      remaining: remaining,
      issue: issue,
      determinate: determinate);
}
