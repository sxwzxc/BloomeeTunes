import 'package:Bloomee/core/models/song_playback_stats.dart';
import 'package:Bloomee/services/db/playback_stat_entry.dart';
import 'package:isar_community/isar.dart';

class PlaybackStatsDAO {
  const PlaybackStatsDAO(this._db);

  final Future<Isar> _db;

  Future<void> add(Iterable<SongPlaybackStats> changes) async {
    final db = await _db;
    await db.writeTxn(() async {
      final collection = db.playbackStatEntrys;
      for (final change in changes) {
        final key = songIdentityKey(change.song);
        final entry = await collection.getBySongKey(key) ?? PlaybackStatEntry();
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
  }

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
