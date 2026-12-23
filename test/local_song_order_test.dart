import 'package:Bloomee/core/models/song_playback_stats.dart';
import 'package:Bloomee/services/library_tools/local_song_order.dart';
import 'package:Bloomee/src/rust/api/plugin/models.dart';
import 'package:flutter_test/flutter_test.dart';

Track _track(String id, String title, String artist) => Track(
      id: id,
      title: title,
      artists: [ArtistSummary(id: '', name: artist)],
      thumbnail: const Artwork(url: '', layout: ImageLayout.square),
      isExplicit: false,
    );

void main() {
  final tracks = [
    _track('1', '朋友', 'Amy'),
    _track('2', 'Ann', '周杰伦'),
    _track('3', '#123', 'Bea'),
    _track('4', '晴天', '周杰伦'),
  ];
  final files = {
    '1': (name: 'Zulu.flac', modified: DateTime(2023)),
    '2': (name: '草莓.flac', modified: DateTime(2025)),
    '3': (name: '1.flac', modified: null),
    '4': (name: 'apple.flac', modified: DateTime(2024)),
  };
  final counts = {
    songIdentityKey(songIdentity(tracks[0])): 8,
    songIdentityKey(songIdentity(tracks[2])): 2,
    songIdentityKey(songIdentity(tracks[3])): 5,
  };
  List<LocalSongRow> order(LocalSongSort by, bool asc) => LocalSongOrder(
        by: by,
        ascending: asc,
        customIds: const ['3', '1', '4', '2'],
      ).sort(tracks, files: files, plays: counts);
  String ids(List<LocalSongRow> rows) => rows.map((row) => row.track.id).join();

  test('default order is newest first; unknown timestamps stay last', () {
    expect(ids(const LocalSongOrder().sort(tracks, files: files)), '2413');
    expect(ids(order(LocalSongSort.modified, true)), '1423');
  });

  test('title and filename group Chinese and Latin names in either direction',
      () {
    final title = order(LocalSongSort.title, true);
    expect(ids(title), '2143');
    expect(title.map((r) => r.section), ['A', 'P', 'Q', '#']);
    expect(ids(order(LocalSongSort.title, false)), '4123');
    final file = order(LocalSongSort.fileName, true);
    expect(ids(file), '4213');
    expect(file.map((r) => r.section), ['A', 'C', 'Z', '#']);
    expect(ids(order(LocalSongSort.fileName, false)), '1243');
    expect(alphabetKey(' Ａnn'), 'ann');
  });

  test('artist, play counts and custom ranks support both directions', () {
    expect(ids(order(LocalSongSort.artist, true)), '1324');
    expect(ids(order(LocalSongSort.artist, false)), '2431');
    expect(ids(order(LocalSongSort.playCount, true)), '2341');
    expect(ids(order(LocalSongSort.playCount, false)), '1432');
    expect(ids(order(LocalSongSort.custom, true)), '3142');
    expect(ids(order(LocalSongSort.custom, false)), '2413');
  });

  test('persisted order keeps valid ranks when the catalog changes', () {
    const original = LocalSongOrder(
        by: LocalSongSort.custom,
        ascending: true,
        customIds: ['2', 'removed', '1']);
    final restored = LocalSongOrder.decode(original.encode());
    expect(ids(restored.sort(tracks)), '2134');
    expect(LocalSongOrder.decode('{').by, LocalSongSort.modified);
    final copy = _track('different-file', ' Ann ', '周杰伦');
    expect(songIdentityKey(songIdentity(copy)),
        songIdentityKey(songIdentity(tracks[1])));
    expect(
        songIdentityKey(songIdentity(copy)),
        isNot(songIdentityKey(
            songIdentity(_track('different-artist', 'Ann', 'Amy')))));
  });
}
