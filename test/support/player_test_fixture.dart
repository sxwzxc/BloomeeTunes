import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/adapters/track_adapter.dart';
import 'package:Bloomee/core/models/exported.dart' hide MediaItem;
import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/services/player/audio_output.dart';
import 'package:Bloomee/services/player/playback_session.dart';
import 'package:media_kit/media_kit.dart' as kit;
import 'package:Bloomee/core/models/visualizer_frame.dart';
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:Bloomee/services/player/music_haptics.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/services/stems/stem_models.dart';
import 'package:Bloomee/services/stems/stem_service.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:rxdart/rxdart.dart';

class TestLibraryCubit extends Cubit<LibraryItemsState>
    implements LibraryItemsCubit {
  TestLibraryCubit() : super(const LibraryItemsLoaded(playlists: []));

  @override
  Future<bool> isTrackLiked(Track track) async => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class TestSettingsCubit extends Cubit<SettingsState> implements SettingsCubit {
  TestSettingsCubit({PlayerTheme? theme})
      : super(SettingsInitial().copyWith(
            settingsReady: true,
            playerTheme:
                theme ?? PlayerTheme.defaults.copyWith(animated: false)));

  @override
  Future<void> setPlayerTheme(PlayerTheme theme) async =>
      emit(state.copyWith(playerTheme: theme));

  @override
  Future<void> setThemeMode(ThemeMode mode) async =>
      emit(state.copyWith(themeMode: mode));

  @override
  void setCrossfadeDuration(int seconds) =>
      emit(state.copyWith(crossfadeDuration: seconds));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// Exercise the production screen and controls without native audio or a DB.
class _TestDeck implements kit.Player {
  @override
  kit.PlatformPlayer? get platform => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class TestPlayerEngine implements PlayerEngine {
  @override
  bool supportsAppVolume = true;
  @override
  final audioOutput =
      AudioOutput(_TestDeck(), _TestDeck(), active: _TestDeck.new);
  final signals =
      BehaviorSubject.seeded(const VisualizerFrame(SignalState.quiet));
  @override
  Stream<VisualizerFrame> get visualizerFrames => signals.stream;
  @override
  PlaybackAudioSettings get playbackAudioSettings =>
      PlaybackAudioSettings.defaults;
  @override
  Stream<PlaybackAudioSettings> get playbackAudioSettingsStream =>
      Stream.value(playbackAudioSettings);
  @override
  SteamAudioAvailability get steamAudioAvailability =>
      SteamAudioAvailability.unsupportedRuntime;
  @override
  Stream<SteamAudioAvailability> get steamAudioAvailabilityStream =>
      Stream.value(steamAudioAvailability);
  @override
  bool get steamAudioAvailable =>
      steamAudioAvailability == SteamAudioAvailability.available;
  @override
  bool get steamAudioAdvancedAvailable => false;
  @override
  bool get steamAudioSourceControlsAvailable => false;

  final positions =
      BehaviorSubject<Duration>.seeded(const Duration(seconds: 31));
  final _volumes = BehaviorSubject<double>.seeded(0.7);
  @override
  Duration get position => positions.value;
  @override
  Duration get duration => const Duration(minutes: 3);
  @override
  Duration get buffered => const Duration(minutes: 1);
  @override
  bool get playing => true;
  @override
  Stream<Duration> get positionStream => positions.stream;
  @override
  Stream<Duration> get durationStream => Stream.value(duration);
  @override
  Stream<Duration> get bufferedStream =>
      Stream.value(const Duration(minutes: 1));
  @override
  Stream<bool> get playingStream => Stream.value(true);
  @override
  Stream<EngineState> get stateStream => Stream.value(EngineState.ready);
  @override
  double get volume => _volumes.value;
  @override
  Stream<double> get volumeStream => _volumes.stream;
  @override
  Future<void> setVolume(double value) async => _volumes.add(value);
  @override
  MusicHapticsConfig get musicHapticsConfig => MusicHapticsConfig.defaults;
  @override
  Stream<MusicHapticsConfig> get musicHapticsConfigStream =>
      Stream.value(MusicHapticsConfig.defaults);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  Future<void> closeStreams() async {
    await Future.wait([positions.close(), _volumes.close(), signals.close()]);
  }
}

class TestMusicPlayer implements BloomeeMusicPlayer {
  @override
  PlayerEngine engine = TestPlayerEngine();
  @override
  late final BehaviorSubject<PlayerEngine> engines =
      BehaviorSubject.seeded(engine);
  @override
  final BehaviorSubject<ResumeOptions> resumeOptions =
      BehaviorSubject.seeded((position: false, volume: false));
  @override
  final StemService? stemService;
  final _stemModes = BehaviorSubject.seeded(StemMode.original);
  @override
  StemMode get stemMode => _stemModes.value;
  @override
  Stream<StemMode> get stemModeStream => _stemModes.stream;
  Duration? lastSeek;
  int _playInstance = 0;
  int nextCommands = 0;
  int previousCommands = 0;

  @override
  Object get seekSource => (engine, _playInstance, currentTrackInfo.id);
  @override
  final mediaItem = BehaviorSubject<MediaItem?>();
  @override
  final queue = BehaviorSubject<List<MediaItem>>();
  @override
  final queueTitle = BehaviorSubject.seeded('Recently');
  @override
  final loopMode = BehaviorSubject.seeded(LoopMode.off);
  @override
  final shuffleMode = BehaviorSubject.seeded(false);
  @override
  final isResolving = BehaviorSubject.seeded(false);
  @override
  Track currentTrackInfo = const Track(
    id: 'current',
    title: 'Good For You (feat. A\$AP Rocky)',
    artists: [],
    thumbnail: Artwork(url: '', layout: ImageLayout.square),
    isExplicit: false,
  );
  @override
  Track get currentMedia => currentTrackInfo;

  @override
  int? temporaryQueueAnchorIndex;

  TestMusicPlayer({this.stemService}) {
    final current = trackToMediaItem(currentTrackInfo).copyWith(
      artUri: Uri.parse('asset:preview-artwork'),
    );
    mediaItem.add(current);
    queue.add([
      current,
      ...List.generate(
          12,
          (i) => MediaItem(
                id: 'song_$i',
                title: 'Queue track ${i + 1}',
                artist: 'Artist',
              ))
    ]);
  }

  void setCurrentTrack(Track track) {
    _playInstance++;
    currentTrackInfo = track;
    mediaItem.add(trackToMediaItem(track));
  }

  @override
  void syncPublicState() {}
  @override
  void setLoopMode(LoopMode mode) => loopMode.add(mode);
  @override
  Future<void> skipToPrevious() async {
    previousCommands++;
  }

  @override
  Future<void> skipToNext() async {
    nextCommands++;
  }

  @override
  Track? adjacentTransportTrack({required bool next}) {
    final entries = queue.value;
    final index = entries.indexWhere((item) => item.id == currentTrackInfo.id);
    if (index < 0 || entries.isEmpty) return null;
    var target = index + (next ? 1 : -1);
    if (loopMode.value == LoopMode.all) target %= entries.length;
    return target < 0 || target >= entries.length
        ? null
        : mediaItemToTrack(entries[target]);
  }

  @override
  Future<void> removeQueueItemAt(int index) async {
    final items = [...queue.value];
    if (index < 0 ||
        index >= items.length ||
        index == temporaryQueueAnchorIndex ||
        items[index].id == mediaItem.valueOrNull?.id) return;
    queue.add(items..removeAt(index));
  }

  @override
  Future<void> moveQueueItem(int oldIndex, int newIndex) async {
    final items = [...queue.value];
    final target = (oldIndex < newIndex ? newIndex - 1 : newIndex)
        .clamp(0, items.length - 1);
    items.insert(target, items.removeAt(oldIndex));
    queue.add(items);
  }

  @override
  Future<void> seek(Duration position) async {
    lastSeek = position;
    if (engine is TestPlayerEngine) {
      (engine as TestPlayerEngine).positions.add(position);
    }
  }

  @override
  Future<void> pause() async {}
  @override
  Future<void> play() async {}
  @override
  Future<EngineResult> selectStemMode(StemMode mode) async {
    _stemModes.add(mode);
    return EngineSuccess();
  }

  @override
  Future<int> clearStemCache({String? trackId, bool cancelJobs = true}) async =>
      await stemService?.clear(trackId: trackId, cancelJobs: cancelJobs) ?? 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  Future<void> closeStreams() async {
    if (engine is TestPlayerEngine) {
      await (engine as TestPlayerEngine).closeStreams();
    }
    await Future.wait([
      engines.close(),
      resumeOptions.close(),
      mediaItem.close(),
      queue.close(),
      queueTitle.close(),
      loopMode.close(),
      shuffleMode.close(),
      isResolving.close(),
      _stemModes.close(),
    ]);
  }
}
