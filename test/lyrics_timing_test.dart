import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:Bloomee/utils/lyrics_timing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final lines = [10, 20, 20, 40]
      .map((s) => ParsedLyric(
            text: '$s',
            start: Duration(seconds: s),
          ))
      .toList();

  test('has no active line before playback reaches the first lyric', () {
    expect(lyricIndexAt([], Duration.zero), -1);
    expect(lyricIndexAt(lines, const Duration(seconds: 9)), -1);
    expect(lyricIndexAt(lines, const Duration(seconds: 10)), 0);
  });

  test('finds the latest timestamp and handles backwards seeks', () {
    expect(lyricIndexAt(lines, const Duration(seconds: 20)), 2);
    expect(lyricIndexAt(lines, const Duration(seconds: 50)), 3);
    expect(lyricIndexAt(lines, const Duration(seconds: 15)), 0);
    expect(lyricIndexAt(lines, Duration.zero), -1);
  });

  test('offset-adjusted lyric seeks stay inside the track', () {
    expect(
        lyricSeekPosition(const Duration(seconds: 1),
            const Duration(seconds: 2), const Duration(minutes: 3)),
        Duration.zero);
    expect(
        lyricSeekPosition(const Duration(seconds: 10),
            const Duration(milliseconds: 500), Duration.zero),
        const Duration(milliseconds: 9500));
    expect(
        lyricSeekPosition(const Duration(seconds: 10),
            const Duration(seconds: -2), const Duration(seconds: 11)),
        const Duration(seconds: 11));
  });

  test('enhanced LRC keeps exact word ranges and repeated line timing', () {
    final lyrics = ParsedLyrics(
      syncedLyrics: '[ar: Artist]\r\n'
          '[00:01.250] [00:04.7]  <00:01.25>\u4f60<00:01.610> \ud83c\udfb5'
          '<00:02.10> <00:02.4>\r\n'
          '[00:03]An ordinary line [00:02]',
      duration: '',
    ).lyrics;

    expect(lyrics.map((line) => line.text), [
      '\u4f60 \ud83c\udfb5',
      'An ordinary line [00:02]',
      '\u4f60 \ud83c\udfb5',
    ]);
    expect(lyrics[1].words, isEmpty);
    for (final (line, shift) in [(lyrics[0], 0), (lyrics[2], 3450)]) {
      expect(
          line.words
              .map((word) => line.text.substring(word.textStart, word.textEnd)),
          ['\u4f60', '\ud83c\udfb5']);
      expect(line.words.map((word) => word.start.inMilliseconds - shift),
          [1250, 1610]);
      expect(line.words.map((word) => word.end!.inMilliseconds - shift),
          [1610, 2100]);
    }
  });

  test('missing end and malformed word times keep the line readable', () {
    final parsed = ParsedLyrics(
      syncedLyrics: '[00:01]Sing <00:01.5>along\n'
          '[00:02]<00:02>Keep <00:01.5>the words\n'
          '[00:03]<00:74>Still readable',
      duration: '',
    ).lyrics;
    expect(parsed[0].text, 'Sing along');
    expect(parsed[0].words.first.start, const Duration(seconds: 1));
    expect(parsed[0].words.last.end, isNull);
    expect(parsed[1].text, 'Keep the words');
    expect(parsed[1].words, isEmpty);
    expect(parsed[2].text, 'Still readable');
    expect(parsed[2].words, isEmpty);
  });
}
