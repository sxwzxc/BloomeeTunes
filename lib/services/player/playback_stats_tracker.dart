import 'dart:async';
import 'dart:developer';
import 'dart:math' as math;

import 'package:Bloomee/core/models/song_playback_stats.dart';
import 'package:Bloomee/services/backup/serial_executor.dart';

/// Counts actual media advancement, not time spent paused, buffering, or seeking.
class PlaybackStatsTracker {
  PlaybackStatsTracker(this._write, {int Function()? nowMs})
      : _nowMs = nowMs ?? (() => _clock.elapsedMilliseconds);

  static final _clock = Stopwatch()..start();
  final int Function() _nowMs;
  final Future<void> Function(Iterable<SongPlaybackStats>) _write;
  final _writes = SerialExecutor();
  final _pending = <String, SongPlaybackStats>{};
  _Listen? _current;
  bool get hasListen => _current != null;

  void begin(SongIdentity song, PlayOrigin origin, Duration position) {
    _current = _Listen(song, origin, position.inMilliseconds, _nowMs());
  }

  void discontinuity() => _current?.lastPositionMs = null;

  void restartAt(Duration position) {
    if (_current case final listen?) {
      listen.lastPositionMs = position.inMilliseconds;
      listen.lastSampleMs = _nowMs();
    }
  }

  void sample(Duration position, Duration duration, double speed,
      {bool repeat = false}) {
    var listen = _current;
    if (listen == null || speed <= 0 || !speed.isFinite) return;
    final pos = position.inMilliseconds;
    final end = duration.inMilliseconds;
    final now = _nowMs();
    final previous = listen.lastPositionMs;
    if (repeat &&
        previous != null &&
        end > 0 &&
        pos < previous &&
        previous >= end - math.min(2000, end ~/ 4) &&
        pos <= math.min(1000, end ~/ 4)) {
      _advance(listen, end, now, speed);
      finish(duration: duration, natural: true);
      listen = _current = _Listen(listen.song, PlayOrigin.automatic, 0, now);
    }
    _advance(listen, pos, now, speed);
  }

  void _advance(_Listen listen, int pos, int now, double speed) {
    final previous = listen.lastPositionMs;
    final elapsed = now - listen.lastSampleMs;
    listen.lastPositionMs = pos;
    listen.lastSampleMs = now;
    if (previous == null) return;
    final advance = pos - previous;
    if (advance <= 0 || advance > (elapsed + 350) * speed) return;
    listen.cover(previous, pos);
    listen.unwrittenMs += advance / speed;
    if (!listen.started || listen.unwrittenMs >= 15000) {
      _checkpoint(listen);
      unawaited(_save());
    }
  }

  void finish(
      {Duration duration = Duration.zero,
      bool natural = false,
      bool skipped = false}) {
    final listen = _current;
    _current = null;
    if (listen == null || !listen.started) return;
    _finish(listen, duration, natural: natural, skipped: skipped);
  }

  /// A normal crossfade leaves the old deck playing after the new track starts.
  /// Only credit the remainder if the outgoing deck actually reaches it.
  void Function(Duration)? detachForCrossfade(
      Duration position, Duration duration, double speed) {
    final listen = _current;
    _current = null;
    if (listen == null || !listen.started) return null;
    _checkpoint(listen);
    unawaited(_save());
    final start = position.inMilliseconds;
    final end = duration.inMilliseconds;
    return (actualEnd) {
      final reached = math.min(actualEnd.inMilliseconds, end);
      if (reached > start && speed > 0) {
        listen.cover(start, reached);
        listen.unwrittenMs += (reached - start) / speed;
      }
      _finish(listen, duration, natural: reached >= end - 350);
    };
  }

  void _finish(_Listen listen, Duration duration,
      {required bool natural, bool skipped = false}) {
    final length = duration.inMilliseconds;
    final tolerance = math.min(2000, (length * .05).round());
    final completed =
        natural && length > 0 && listen.coverage >= length - tolerance;
    _checkpoint(listen, completed: completed, skipped: skipped && !completed);
    unawaited(_save());
  }

  void _checkpoint(_Listen listen,
      {bool completed = false, bool skipped = false}) {
    final first = !listen.started && listen.unwrittenMs > 0;
    final ms = listen.unwrittenMs.floor();
    if (!first && ms == 0 && !completed && !skipped) return;
    listen.started |= first;
    listen.unwrittenMs -= ms;
    final origin = listen.origin;
    _add(SongPlaybackStats(
      song: listen.song,
      plays: first ? 1 : 0,
      selected: first && origin == PlayOrigin.selected ? 1 : 0,
      shuffled: first && origin == PlayOrigin.shuffled ? 1 : 0,
      completed: completed ? 1 : 0,
      skipped: skipped ? 1 : 0,
      listenedMs: ms,
    ));
  }

  void _add(SongPlaybackStats change) {
    final key = songIdentityKey(change.song);
    _pending.update(key, (old) => old + change, ifAbsent: () => change);
  }

  Future<void> flush() {
    if (_current case final listen?) _checkpoint(listen);
    return _save();
  }

  Future<void> _save() => _writes.run(() async {
        if (_pending.isEmpty) return;
        final changes = _pending.values.toList();
        _pending.clear();
        try {
          await _write(changes);
        } catch (error, stack) {
          for (final change in changes) {
            _add(change);
          }
          log('Could not save playback statistics',
              name: 'PlaybackStats', error: error, stackTrace: stack);
        }
      });
}

class _Listen {
  _Listen(this.song, this.origin, this.lastPositionMs, this.lastSampleMs);

  final SongIdentity song;
  final PlayOrigin origin;
  bool started = false;
  int? lastPositionMs;
  int lastSampleMs;
  double unwrittenMs = 0;
  final _ranges = <({int start, int end})>[];

  int get coverage =>
      _ranges.fold(0, (sum, range) => sum + range.end - range.start);

  void cover(int start, int end) {
    if (start < 0) start = 0;
    // Normal playback extends the last range; seeks may fill an earlier gap.
    var index = _ranges.length;
    while (index > 0 && _ranges[index - 1].start > end) {
      index--;
    }
    while (index > 0 && _ranges[index - 1].end >= start) {
      final prior = _ranges.removeAt(--index);
      start = math.min(start, prior.start);
      end = math.max(end, prior.end);
    }
    _ranges.insert(index, (start: start, end: end));
  }
}
