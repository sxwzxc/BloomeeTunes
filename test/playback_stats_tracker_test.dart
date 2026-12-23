import 'dart:async';
import 'dart:io';

import 'package:Bloomee/core/models/song_playback_stats.dart';
import 'package:Bloomee/services/db/dao/playback_stats_dao.dart';
import 'package:Bloomee/services/db/playback_stat_entry.dart';
import 'package:Bloomee/services/player/playback_stats_tracker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';

import 'support/isar_test_support.dart';

const _song = (title: 'Song', artist: 'Artist');
const _duration = Duration(seconds: 10);

void main() {
  test('play-count stream skips duration-only writes and refreshes on commit',
      () async {
    await initializeTestIsar();
    final dir = await Directory.systemTemp.createTemp('playback_counts_');
    addTearDown(() => dir.delete(recursive: true));
    final db = await Isar.open([PlaybackStatEntrySchema],
        directory: dir.path, name: 'playback_counts', inspector: false);
    addTearDown(db.close);
    final dao = PlaybackStatsDAO(Future.value(db));
    final observer = PlaybackStatsDAO(Future.value(db));
    final initial = <Map<String, int>>[];
    final ready = Completer<void>();
    final changed = Completer<Map<String, int>>();
    final reader = observer.watchPlayCounts().listen((counts) {
      initial.add(counts);
      if (!ready.isCompleted) ready.complete();
      if (counts.isNotEmpty && !changed.isCompleted) changed.complete(counts);
    });
    addTearDown(reader.cancel);
    await ready.future;
    expect(initial, [<String, int>{}]);

    await dao.add(const [SongPlaybackStats(song: _song, listenedMs: 4000)]);
    final info = await dao.watch().first;
    expect(info.single.listenedMs, 4000);
    expect(initial, hasLength(1));

    await dao.add(const [SongPlaybackStats(song: _song, plays: 1)]);
    expect(await changed.future, {songIdentityKey(_song): 1});
    expect(initial, hasLength(2));
    await reader.cancel();
  });

  late PlaybackStatsTracker tracker;
  late SongPlaybackStats stats;
  late int now;
  setUp(() {
    stats = const SongPlaybackStats(song: _song);
    now = 0;
    tracker = PlaybackStatsTracker((deltas) async {
      for (final delta in deltas) {
        stats += delta;
      }
    }, nowMs: () => now);
  });

  void playTo(int position, int elapsed,
      {double speed = 1, bool repeat = false}) {
    now += elapsed;
    tracker.sample(Duration(milliseconds: position), _duration, speed,
        repeat: repeat);
  }

  test('play origin and actual listening time survive pause and retry',
      () async {
    tracker.begin(_song, PlayOrigin.selected, Duration.zero);
    playTo(1000, 1000);
    tracker.discontinuity();
    playTo(1000, 9000);
    playTo(3000, 1000, speed: 2);
    tracker.restartAt(const Duration(seconds: 3));
    playTo(4000, 1000);
    tracker.finish(skipped: true);
    await tracker.flush();
    expect(stats.plays, 1);
    expect(stats.selected, 1);
    expect(stats.skipped, 1);
    expect(stats.completed, 0);
    expect(stats.listenedMs, 3000);
  });

  test('no play for an unopened track; seeking to the end is not completion',
      () async {
    tracker.begin(_song, PlayOrigin.shuffled, Duration.zero);
    tracker.finish(skipped: true);
    tracker.begin(_song, PlayOrigin.shuffled, Duration.zero);
    playTo(1000, 1000);
    tracker.discontinuity();
    playTo(9000, 100);
    playTo(10000, 1000);
    tracker.finish(duration: _duration, natural: true);
    await tracker.flush();
    expect(stats.plays, 1);
    expect(stats.shuffled, 1);
    expect(stats.completed, 0);
    expect(stats.skipped, 0);
    expect(stats.listenedMs, 2000);
  });

  test('natural loop counts the completed track once and starts a new play',
      () async {
    tracker.begin(_song, PlayOrigin.shuffled, Duration.zero);
    playTo(9800, 9800, repeat: true);
    playTo(50, 250, repeat: true);
    playTo(1050, 1000, repeat: true);
    tracker.finish(skipped: true);
    await tracker.flush();
    expect(stats.plays, 2);
    expect(stats.shuffled, 1);
    expect(stats.completed, 1);
    expect(stats.skipped, 1);
    expect(stats.listenedMs, 11050);
  });

  test('an interrupted crossfade credits only the part the old deck played',
      () async {
    tracker.begin(_song, PlayOrigin.automatic, Duration.zero);
    playTo(7000, 7000);
    final ended =
        tracker.detachForCrossfade(const Duration(seconds: 7), _duration, 1);
    ended!(const Duration(seconds: 8));
    await tracker.flush();
    expect(stats.listenedMs, 8000);
    expect(stats.completed, 0);
  });

  test('stats merge by title and artist and persist after reopening Isar',
      () async {
    await initializeTestIsar();
    final dir = await Directory.systemTemp.createTemp('playback_stats_');
    addTearDown(() => dir.delete(recursive: true));
    Future<Isar> open() => Isar.open([PlaybackStatEntrySchema],
        directory: dir.path, name: 'song_stats', inspector: false);
    var db = await open();
    await PlaybackStatsDAO(Future.value(db)).add(const [
      SongPlaybackStats(song: _song, plays: 2, selected: 1, listenedMs: 1000),
      SongPlaybackStats(
          song: (title: 'song', artist: 'artist'),
          plays: 1,
          completed: 1,
          shuffled: 1,
          listenedMs: 500),
      SongPlaybackStats(song: (title: 'Song', artist: 'Other'), plays: 1),
    ]);
    await db.close();
    db = await open();
    addTearDown(db.close);
    final rows = await PlaybackStatsDAO(Future.value(db)).watch().first;
    expect(rows, hasLength(2));
    final merged = rows.singleWhere((row) => row.song.artist == 'artist');
    expect(merged.plays, 3);
    expect(merged.listenedMs, 1500);
    expect((merged.shuffled, merged.selected, merged.completed), (1, 1, 1));
  });
}
