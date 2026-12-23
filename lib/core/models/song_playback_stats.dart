import 'dart:convert';

import 'package:Bloomee/src/rust/api/plugin/models.dart';

typedef SongIdentity = ({String title, String artist});

SongIdentity songIdentity(Track track) => (
      title: track.title.trim(),
      artist: track.artists.map((artist) => artist.name.trim()).join(', '),
    );

String songIdentityKey(SongIdentity song) =>
    jsonEncode([song.title.toLowerCase(), song.artist.toLowerCase()]);

enum PlayOrigin { selected, shuffled, automatic }

class SongPlaybackStats {
  const SongPlaybackStats({
    required this.song,
    this.plays = 0,
    this.shuffled = 0,
    this.selected = 0,
    this.completed = 0,
    this.skipped = 0,
    this.listenedMs = 0,
  });

  final SongIdentity song;
  final int plays, shuffled, selected, completed, skipped, listenedMs;

  SongPlaybackStats operator +(SongPlaybackStats other) => SongPlaybackStats(
        song: song,
        plays: plays + other.plays,
        shuffled: shuffled + other.shuffled,
        selected: selected + other.selected,
        completed: completed + other.completed,
        skipped: skipped + other.skipped,
        listenedMs: listenedMs + other.listenedMs,
      );
}
