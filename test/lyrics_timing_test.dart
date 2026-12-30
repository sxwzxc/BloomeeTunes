import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:Bloomee/utils/lyrics_timing.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/lyrics_test_documents.dart';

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

  test('lyric clock interpolation stays within one display tick', () {
    expect(
      lyricClockInterpolationDuration(const Duration(milliseconds: 80)),
      const Duration(milliseconds: 64),
    );
    expect(
      lyricClockInterpolationDuration(const Duration(milliseconds: 32)),
      const Duration(milliseconds: 32),
    );
    expect(
      lyricClockInterpolationDuration(const Duration(milliseconds: 601)),
      isNull,
    );
    expect(
      lyricClockInterpolationDuration(Duration.zero),
      isNull,
    );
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

  test('line sweep uses authored end, next start, or final track end', () {
    const next = Duration(seconds: 20);
    const trackEnd = Duration(seconds: 50);
    const authored = ParsedLyric(
        text: 'Authored',
        start: Duration(seconds: 10),
        end: Duration(seconds: 18));
    expect(lyricSweepEnd(authored, next, trackEnd: trackEnd), authored.end);
    expect(lyricSweepEnd(lines.first, next, trackEnd: trackEnd), next);
    expect(lyricSweepEnd(lines.last, null, trackEnd: trackEnd), trackEnd);
    expect(lyricSweepEnd(lines.last, null), isNull);
    expect(lyricSweepEnd(lines.last, null, trackEnd: next), isNull);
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

  test('bilingual LRC retains the timed original at each repeated timestamp',
      () {
    final parsed = ParsedLyrics(
      syncedLyrics: '[00:01]Translation first\n'
          '[00:01]<00:01>Original<00:01.5> line<00:02>\n'
          '[00:01]Translation first\n'
          '[00:01]\n'
          '[00:03]Plain original\n[00:03]Plain translation',
      duration: '',
    ).lyrics;
    expect(
        parsed.map((line) => line.text), ['Original line', 'Plain original']);
    expect(parsed.first.words, hasLength(2));
    expect(parsed.first.supplements.single.text, 'Translation first');
    expect(parsed.last.supplements.single.text, 'Plain translation');
    expect(lyricIndexAt(parsed, const Duration(seconds: 1)), 0);
  });

  test('TTML keeps original word ranges, keyed translations and ruby readings',
      () {
    final parsed = ParsedLyrics(syncedLyrics: annotatedTtml, duration: '');
    expect(parsed.hasTiming, isTrue);
    final [first, second] = parsed.lyrics;
    expect(first.text, '\u7a7a\u3068\u661f');
    expect(first.start.inMilliseconds, 10000);
    expect(first.end?.inMilliseconds, 13000);
    expect(first.words.map((w) => first.text.substring(w.textStart, w.textEnd)),
        ['\u7a7a', '\u661f']);
    expect(first.supplements.map((s) => (s.kind, s.language, s.text)), [
      (LyricSupplementKind.translation, 'fr', 'Une traduction'),
      (LyricSupplementKind.translation, 'en', 'The sky & stars'),
      (LyricSupplementKind.pronunciation, 'ja-Latn', 'sora to hoshi'),
    ]);

    expect(second.text, '\u591c');
    expect(second.words.single.start.inMilliseconds, 20100);
    expect(second.words.single.end?.inMilliseconds, 20400);
    expect(second.ruby.map((r) => (r.textStart, r.textEnd, r.reading)),
        [(0, 1, '\u3088\u308b')]);
    expect(second.supplements.single.kind, LyricSupplementKind.translation);
    expect(second.textWithSupplements, '\u591c\n\u3088\u308b\nNight');
  });

  test('inline bilingual LRC keeps the original timing and internal spaces',
      () {
    const first = '\u7a7a\u3092 \u898b\u308b';
    const second = '\u98a8\u304c\u5439\u304f';
    const firstTranslation = '\u4ef0\u671b\u5929\u7a7a';
    const secondTranslation = '\u5fae\u98ce\u5439\u8fc7';
    final parsed = ParsedLyrics(
      syncedLyrics: '[by:Fixture]\n'
          '[00:01]<00:01>\u7a7a\u3092 <00:01.5>\u898b\u308b<00:02>\u2009$firstTranslation\n'
          '[00:02][00:04]$second\u2009$secondTranslation\n'
          '[00:02]$secondTranslation\n'
          '[00:03]Credit with ordinary spaces',
      duration: '',
    ).lyrics;
    expect(parsed.map((line) => line.text),
        [first, second, 'Credit with ordinary spaces', second]);
    expect(parsed.first.words.map((word) => word.start.inMilliseconds),
        [1000, 1500]);
    expect(parsed.first.words.last.textEnd, first.length);
    expect(parsed.first.supplements.single.text, firstTranslation);
    expect(parsed[1].supplements.single.kind, LyricSupplementKind.translation);
    expect(parsed[1].supplements.single.text, secondTranslation);
    expect(parsed[2].supplements, isEmpty);
    expect(parsed[3].supplements.single.text, secondTranslation);
  });

  test('an isolated thin space remains part of the original lyric', () {
    const text = '\u8d70\u3063\u3066\u2009\u672a\u6765';
    final parsed = ParsedLyrics(
      syncedLyrics: '[00:01]$text\n[00:02]\u3042\u3044\u2009\u3046\u3048',
      duration: '',
    ).lyrics;
    expect(parsed.first.text, text);
    expect(parsed.every((line) => line.supplements.isEmpty), isTrue);
  });

  test('TTML supports relative offsets and does not invent untimed cues', () {
    final timed = ParsedLyrics(
      syncedLyrics: '<tt><body><div begin="1s"><p begin="2s" dur="2s">'
          '<span begin="100ms" end="1s">A line</span></p></div></body></tt>',
      duration: '',
    );
    final row = timed.lyrics.single;
    expect(row.start.inMilliseconds, 3000);
    expect(row.end?.inMilliseconds, 5000);
    expect(row.words.single.start.inMilliseconds, 3100);
    expect(row.words.single.end?.inMilliseconds, 4000);

    final untimed = ParsedLyrics(syncedLyrics: untimedTtml, duration: '');
    expect(untimed.hasTiming, isFalse);
    expect(untimed.lyrics.single.textWithSupplements,
        'Original without time\nReading\nTranslation without time');
    expect(
        ParsedLyrics(syncedLyrics: '<tt><body>', duration: '').lyrics, isEmpty);
  });
}
