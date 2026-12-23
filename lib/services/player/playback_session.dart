import 'dart:async';
import 'package:Bloomee/utils/performance_probe.dart';
import 'dart:convert';
import 'dart:developer';

import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:Bloomee/services/backup/serial_executor.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:rxdart/rxdart.dart';

typedef QueueSnapshot = ({List<Track> tracks, int index, String title,
    bool shuffle, List<Track>? original, Set<String> orderedIds, String loop});

final class QueueStore {
  QueueStore(this._tracks, this._settings);
  factory QueueStore.local() => QueueStore(TrackDAO(DBProvider.db), SettingsDAO(DBProvider.db));

  final TrackDAO _tracks;
  final SettingsDAO _settings;
  List<Track>? _persisted;

  Future<void> save(QueueSnapshot snapshot) async {
    await _tracks.persistQueueState(snapshot.tracks,
        currentIndex: snapshot.index,
        title: snapshot.title,
        shuffle: snapshot.shuffle,
        unshuffledTrackIds: snapshot.original?.map((t) => t.id).toList() ?? const [],
        orderedTrackIds: snapshot.orderedIds,
        loopMode: snapshot.loop,
        upsertTracks: !identical(_persisted, snapshot.tracks));
    _persisted = snapshot.tracks;
  }

  Future<QueueSnapshot?> read() async {
    final raw = await _settings.getSettingStr(SettingKeys.lastQueueState);
    if (raw == null || raw.isEmpty) return null;
    final data = jsonDecode(raw) as Map<String, dynamic>;
    List<String> readIds(Object? value) => value is List
        ? value.whereType<String>().where((id) => id.isNotEmpty).toList()
        : const [];
    final ids = readIds(data['trackIds']);
    final byId = await _tracks.getTracksByMediaIds(ids);
    List<Track> resolve(List<String> list) => List.unmodifiable([
      for (final id in list.toSet()) if (byId[id] case final track?) track,
    ]);
    final tracks = resolve(ids);
    final index = data['currentIndex'] is int ? data['currentIndex'] as int : 0;
    final current = index >= 0 && index < ids.length ? ids[index] : null;
    final shuffle = data['shuffle'] == true;
    _persisted = tracks;
    return (
      tracks: tracks,
      index: tracks.isEmpty ? 0 : tracks.indexWhere((t) => t.id == current).clamp(0, tracks.length - 1),
      title: data['queueTitle'] is String ? data['queueTitle'] as String : 'Queue',
      shuffle: shuffle,
      original: shuffle ? resolve(readIds(data['unshuffledTrackIds'])) : null,
      orderedIds: shuffle ? readIds(data['orderedTrackIds']).toSet() : const <String>{},
      loop: data['loopMode'] is String ? data['loopMode'] as String : 'off',
    );
  }
}

typedef ResumeOptions = ({bool position, bool volume});
typedef PlaybackCheckpoint = ({String? id, Duration position, double volume, bool muted});

/// The small, device-only cursor is independent of the potentially very large
/// queue. A cursor is valid only for the exact track selected by queue restore.
final class PlaybackSession {
  PlaybackSession(this._settings, {
    required this.capture,
    required this.saveQueue,
    required this.onFailure,
    required bool supportsAppVolume,
  })  : _supportsAppVolume = supportsAppVolume,
        _options = BehaviorSubject.seeded(
            (position: true, volume: supportsAppVolume));

  final SettingsDAO _settings;
  final bool _supportsAppVolume;
  final PlaybackCheckpoint Function() capture;
  final Future<void> Function() saveQueue;
  final void Function() onFailure;
  final _writes = SerialExecutor();
  final BehaviorSubject<ResumeOptions> _options;
  ValueStream<ResumeOptions> get options => _options.stream;
  Timer? _debounce;
  Timer? _progress;
  bool _queueDirty = false;
  bool _reported = false;
  String? _lastWritten;

  Future<PlaybackCheckpoint?> restore() async {
    cancelTimers();
    final raw = await _settings.getSettingStr(SettingKeys.playbackCheckpoint);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map || json['v'] != 1) return null;
      final keep = (
        position: json['rememberPosition'] != false,
        volume: _supportsAppVolume && json['rememberVolume'] != false,
      );
      _options.add(keep);
      final level = json['volume'];
      final ms = json['ms'];
      return (
        id: keep.position && json['id'] is String ? json['id'] as String : null,
        position: Duration(milliseconds: ms is int && ms >= 0 && ms <= 9999999999 ? ms : 0),
        volume: keep.volume && level is num && level > 0 && level <= 1 ? level.toDouble() : 1.0,
        muted: keep.volume && json['muted'] == true,
      );
    } on FormatException catch (error) {
      log('Ignoring invalid playback cursor', name: 'PlaybackSession', error: error);
      return null;
    }
  }

  Future<void> setOptions(ResumeOptions options) {
    _options.add((
      position: options.position,
      volume: _supportsAppVolume && options.volume,
    ));
    return flush();
  }

  void changed({bool queue = false}) {
    _queueDirty |= queue;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 1), () => unawaited(flush()));
  }

  void advanced() {
    if (!_options.value.position) return;
    _progress ??= Timer(const Duration(seconds: 10), () => unawaited(flush()));
  }

  void cancelTimers() {
    _progress?.cancel();
    _progress = null;
    _debounce?.cancel();
    _debounce = null;
  }

  Future<void> flush({bool queue = false}) {
    cancelTimers();
    _queueDirty |= queue;
    return _writes.run(() async {
      final current = capture();
      final keep = _options.value;
      try {
        if (_queueDirty) {
          _queueDirty = false;
          try {
            await saveQueue();
            PerformanceProbe.count(PerfEvent.queueWrite);
          } catch (_) {
            _queueDirty = true;
            rethrow;
          }
        }
        final raw = jsonEncode({
          'v': 1,
          'rememberPosition': keep.position,
          'rememberVolume': keep.volume,
          if (keep.position && current.id != null) ...{
            'id': current.id,
            'ms': current.position.inMilliseconds,
          },
          if (keep.volume) ...{'volume': current.volume, 'muted': current.muted},
        });
        if (raw != _lastWritten) {
          await _settings.putSettingStr(SettingKeys.playbackCheckpoint, raw);
          PerformanceProbe.count(PerfEvent.checkpointWrite);
          _lastWritten = raw;
        }
        _reported = false;
      } catch (error, stack) {
        log('Could not persist playback', name: 'PlaybackSession', error: error, stackTrace: stack);
        if (!_reported) onFailure();
        _reported = true;
      }
    });
  }
}
