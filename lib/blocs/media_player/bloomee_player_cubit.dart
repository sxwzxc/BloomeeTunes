import 'dart:async';

import 'package:Bloomee/core/models/visualizer_frame.dart';
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:Bloomee/services/player/music_haptics.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/core/adapters/track_adapter.dart';
import 'package:audio_service/audio_service.dart';
import 'package:Bloomee/utils/performance_probe.dart';
import 'package:bloc/bloc.dart';
import 'package:rxdart/rxdart.dart';
part 'bloomee_player_state.dart';

class BloomeePlayerCubit extends Cubit<BloomeePlayerState> {
  final BloomeeMusicPlayer bloomeePlayer;
  final Stream<PlayerEngine> _engines;
  final double Function()? _unmutedVolume;
  double _lastVolume = 1;
  late final _progress = StreamController<ProgressBarStreams>.broadcast(
    onListen: _connectProgress,
    onCancel: _disconnectProgress,
  );
  late final Stream<ProgressBarStreams> progressStreams = _progress.stream;
  StreamSubscription<ProgressBarStreams>? _progressConnection;
  bool _progressWindowVisible = true;

  ProgressBarStreams get progressSnapshot {
    final engine = bloomeePlayer.engine;
    return ProgressBarStreams(
        position: engine.position,
        duration: engine.duration,
        buffered: engine.buffered,
        isPlaying: engine.playing);
  }

  BloomeePlayerCubit(
    this.bloomeePlayer, {
    Stream<PlayerEngine>? engines,
    double Function()? unmutedVolume,
  })  : _engines = engines ??
            Rx.defer(() => Stream.value(bloomeePlayer.engine), reusable: true),
        _unmutedVolume = unmutedVolume,
        super(BloomeePlayerState(isReady: true)) {
    bloomeePlayer.syncPublicState();
  }

  void setProgressWindowVisible(bool visible) {
    if (visible == _progressWindowVisible || isClosed) return;
    _progressWindowVisible = visible;
    if (visible && _progress.hasListener) {
      _connectProgress();
    } else {
      unawaited(_disconnectProgress());
    }
  }

  void _connectProgress() {
    if (!_progressWindowVisible || _progressConnection != null) return;
    PerformanceProbe.count(PerfEvent.uiProgressConnect);
    // The first listener resumes all four fields from the same engine. New
    // views can read its current snapshot even across a zero-listener gap.
    _progressConnection = _engines
        .switchMap((engine) => Rx.combineLatest4(
              engine.positionStream,
              engine.durationStream,
              engine.bufferedStream,
              engine.playingStream,
              (Duration position, Duration duration, Duration buffered,
                      bool playing) =>
                  ProgressBarStreams(
                      position: position,
                      duration: duration,
                      buffered: buffered,
                      isPlaying: playing),
            ))
        .distinct((a, b) =>
            a.position == b.position &&
            a.duration == b.duration &&
            a.buffered == b.buffered &&
            a.isPlaying == b.isPlaying)
        .listen((sample) {
      PerformanceProbe.count(PerfEvent.uiProgressSample);
      _progress.add(sample);
    }, onError: _progress.addError);
  }

  Future<void> _disconnectProgress() async {
    final connection = _progressConnection;
    _progressConnection = null;
    if (connection != null) {
      PerformanceProbe.count(PerfEvent.uiProgressDisconnect);
      await connection.cancel();
    }
  }

  late final stateStream = _engines.switchMap((e) => e.stateStream).distinct();
  late final playingStream =
      _engines.switchMap((e) => e.playingStream).distinct();
  late final positionStream =
      _engines.switchMap((e) => e.positionStream).distinct();
  late final durationStream =
      _engines.switchMap((e) => e.durationStream).distinct();
  late final volumeStream =
      _engines.switchMap((e) => e.volumeStream).distinct();
  late final musicHapticsConfigStream =
      _engines.switchMap((e) => e.musicHapticsConfigStream);
  // Visual analysis stops with the last visible canvas.
  late final Stream<VisualizerFrame> visualizerFrames =
      _engines.switchMap((e) => e.visualizerFrames);

  Stream<PlaybackUiSnapshot> get playbackUiSnapshot {
    try {
      return bloomeePlayer.playbackUiSnapshot;
    } catch (_) {
      EngineState initialState = EngineState.ready;
      var initialPlaying = true;
      try {
        initialState = bloomeePlayer.engine.state;
        initialPlaying = bloomeePlayer.engine.playing;
      } catch (_) {
        // Legacy test doubles expose the streams but not synchronous getters.
      }
      return Rx.combineLatest4<MediaItem?, EngineState, bool, bool,
          PlaybackUiSnapshot>(
        bloomeePlayer.mediaItem,
        stateStream,
        playingStream,
        bloomeePlayer.isResolving,
        (media, state, playing, resolving) => PlaybackUiSnapshot(
          track: media == null ? null : mediaItemToTrack(media),
          engineState: state,
          isPlaying: playing,
          isResolving: resolving,
        ),
      ).startWith(
        PlaybackUiSnapshot(
          track: bloomeePlayer.mediaItem.valueOrNull == null
              ? null
              : mediaItemToTrack(bloomeePlayer.mediaItem.valueOrNull!),
          engineState: initialState,
          isPlaying: initialPlaying,
          isResolving: bloomeePlayer.isResolving.valueOrNull ?? false,
        ),
      );
    }
  }

  Duration get position => bloomeePlayer.engine.position;
  Duration get duration => bloomeePlayer.engine.duration;
  double get volume => bloomeePlayer.engine.volume;
  bool get playing => bloomeePlayer.engine.playing;
  MusicHapticsConfig get musicHapticsConfig =>
      bloomeePlayer.engine.musicHapticsConfig;
  void previewMusicHaptics(MusicHapticsConfig config) =>
      bloomeePlayer.engine.previewMusicHaptics(config);

  Future<void> setVolume(double value) {
    if (volume > 0) _lastVolume = volume;
    return bloomeePlayer.engine.setVolume(value);
  }

  Future<void> toggleMute() =>
      setVolume(volume > 0 ? 0 : _unmutedVolume?.call() ?? _lastVolume);

  void switchShowLyrics({bool? value}) {
    emit(BloomeePlayerState(
        isReady: true, showLyrics: value ?? !state.showLyrics));
  }

  @override
  Future<void> close() async {
    // audio_service owns the handler independently of the Flutter view.
    await _disconnectProgress();
    unawaited(_progress.close());
    return super.close();
  }
}
