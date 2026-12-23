import 'dart:async';

import 'package:Bloomee/core/models/song_playback_stats.dart';
import 'package:Bloomee/services/db/playback_stat_entry.dart';
import 'package:Bloomee/utils/performance_probe.dart';
import 'package:isar_community/isar.dart';

class PlaybackStatsDAO {
  const PlaybackStatsDAO(this._db);

  final Future<Isar> _db;
  static final _countChanges = Expando<StreamController<void>>();

  static StreamController<void> _changesFor(Isar db) =>
      _countChanges[db] ??= StreamController<void>.broadcast();

  Future<void> add(Iterable<SongPlaybackStats> changes) async {
    final db = await _db;
    var playCountsChanged = false;
    await db.writeTxn(() async {
      final collection = db.playbackStatEntrys;
      for (final change in changes) {
        final key = songIdentityKey(change.song);
        final entry = await collection.getBySongKey(key) ?? PlaybackStatEntry();
        playCountsChanged |= change.plays != 0;
        entry
          ..songKey = key
          ..title = change.song.title
          ..artist = change.song.artist
          ..plays += change.plays
          ..shuffled += change.shuffled
          ..selected += change.selected
          ..completed += change.completed
          ..skipped += change.skipped
          ..listenedMs += change.listenedMs;
        await collection.put(entry);
      }
    });
    PerformanceProbe.count(PerfEvent.statsWrite);
    if (playCountsChanged) _countChanges[db]?.add(null);
  }

  /// Ranking only needs committed play counts, not ongoing listen time.
  /// All writes to these statistics go through [add].
  Stream<Map<String, int>> watchPlayCounts() => Stream.multi((controller) {
        StreamSubscription<void>? subscription;
        var cancelled = false;
        var reading = false;
        var dirty = false;
        controller.onCancel = () async {
          cancelled = true;
          await subscription?.cancel();
        };

        Future<void> refresh(Isar db) async {
          if (cancelled) return;
          dirty = true;
          if (reading) return;
          reading = true;
          try {
            do {
              dirty = false;
              PerformanceProbe.count(PerfEvent.playCountRead);
              final rows = await db.playbackStatEntrys
                  .filter().not().playsEqualTo(0).findAll();
              if (cancelled) return;
              controller.add({for (final row in rows) row.songKey: row.plays});
            } while (dirty);
          } catch (error, stack) {
            if (!cancelled) controller.addError(error, stack);
          } finally {
            reading = false;
          }
        }

        unawaited(() async {
          try {
            final db = await _db;
            if (cancelled) return;
            subscription = _changesFor(db).stream.listen((_) => refresh(db));
            await refresh(db);
          } catch (error, stack) {
            if (!cancelled) controller.addError(error, stack);
          }
        }());
      });

  Stream<List<SongPlaybackStats>> watch() async* {
    final db = await _db;
    final collection = db.playbackStatEntrys;
    await for (final _ in collection.watchLazy(fireImmediately: true)) {
      yield [
        for (final entry in await collection.where().findAll())
          SongPlaybackStats(
            song: (title: entry.title, artist: entry.artist),
            plays: entry.plays,
            shuffled: entry.shuffled,
            selected: entry.selected,
            completed: entry.completed,
            skipped: entry.skipped,
            listenedMs: entry.listenedMs,
          ),
      ];
    }
  }
}
