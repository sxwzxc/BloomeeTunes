import 'dart:async';

import 'package:Bloomee/core/models/visualizer_frame.dart';
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:Bloomee/services/player/music_haptics.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:bloc/bloc.dart';
import 'package:rxdart/rxdart.dart';
part 'bloomee_player_state.dart';

class BloomeePlayerCubit extends Cubit<BloomeePlayerState> {
  final BloomeeMusicPlayer bloomeePlayer;
  final Stream<PlayerEngine> _engines;
  final double Function()? _unmutedVolume;
  double _lastVolume = 1;
  late final ValueStream<ProgressBarStreams> progressStreams;
  late final StreamSubscription<ProgressBarStreams> _progressConnection;

  BloomeePlayerCubit(this.bloomeePlayer, {
    Stream<PlayerEngine>? engines,
    double Function()? unmutedVolume,
  })  : _engines = engines ?? Rx.defer(() => Stream.value(bloomeePlayer.engine), reusable: true),
        _unmutedVolume = unmutedVolume,
        super(BloomeePlayerState(isReady: true)) {
    bloomeePlayer.syncPublicState();
    // Keep progress connected through zero-listener gaps when the full and
    // mini players exchange visibility. Switch all four values atomically.
    final progress = _engines.switchMap((engine) => Rx.combineLatest4(
          engine.positionStream,
          engine.durationStream,
          engine.bufferedStream,
          engine.playingStream,
          (Duration position, Duration duration, Duration buffered, bool playing) =>
              ProgressBarStreams(position: position, duration: duration,
                  buffered: buffered, isPlaying: playing),
        )).publishValueSeeded(ProgressBarStreams(
          position: Duration.zero, duration: Duration.zero,
          buffered: Duration.zero, isPlaying: false,
        ));
    _progressConnection = progress.connect();
    progressStreams = progress;
  }

  late final stateStream = _engines.switchMap((e) => e.stateStream).distinct();
  late final playingStream = _engines.switchMap((e) => e.playingStream).distinct();
  late final positionStream = _engines.switchMap((e) => e.positionStream);
  late final durationStream = _engines.switchMap((e) => e.durationStream).distinct();
  late final volumeStream = _engines.switchMap((e) => e.volumeStream).distinct();
  late final musicHapticsConfigStream = _engines.switchMap((e) => e.musicHapticsConfigStream);
  // Unlike progress, visual analysis must stop with the last visible canvas.
  late final Stream<VisualizerFrame> visualizerFrames =
      _engines.switchMap((e) => e.visualizerFrames);

  Duration get position => bloomeePlayer.engine.position;
  Duration get duration => bloomeePlayer.engine.duration;
  double get volume => bloomeePlayer.engine.volume;
  bool get playing => bloomeePlayer.engine.playing;
  MusicHapticsConfig get musicHapticsConfig => bloomeePlayer.engine.musicHapticsConfig;
  void previewMusicHaptics(MusicHapticsConfig config) =>
      bloomeePlayer.engine.previewMusicHaptics(config);

  Future<void> setVolume(double value) {
    if (volume > 0) _lastVolume = volume;
    return bloomeePlayer.engine.setVolume(value);
  }

  Future<void> toggleMute() => setVolume(volume > 0 ? 0 : _unmutedVolume?.call() ?? _lastVolume);

  void switchShowLyrics({bool? value}) {
    emit(BloomeePlayerState(isReady: true, showLyrics: value ?? !state.showLyrics));
  }

  @override
  Future<void> close() async {
    // audio_service owns the handler independently of the Flutter view.
    await _progressConnection.cancel();
    return super.close();
  }
}
