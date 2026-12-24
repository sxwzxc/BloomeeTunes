// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'dart:developer';

import 'package:Bloomee/src/rust/api/plugin/models.dart' as plugin_models;
import 'package:xml/xml.dart';

part 'ttml_lyrics.dart';

enum LyricsProvider {
  plugin,
  none,
  local,
}

class Lyrics {
  final String id;
  final String artist;
  final String title;
  final String lyricsPlain;
  final LyricsProvider provider;
  final String? album;
  final String? lyricsSynced;
  ParsedLyrics? parsedLyrics;
  final String? url;
  final String? img;
  final String? duration;
  final String? mediaID;
  final int? offset;

  bool get hasSyncedContent =>
      (parsedLyrics?.hasTiming ?? false) && _hasParsedContent;

  bool get hasContent => lyricsPlain.trim().isNotEmpty || _hasParsedContent;

  bool get _hasParsedContent =>
      parsedLyrics?.lyrics.any((line) => line.text.isNotEmpty) ?? false;

  Lyrics({
    required this.artist,
    required this.title,
    required this.lyricsPlain,
    required this.id,
    required this.provider,
    this.url,
    this.img,
    this.lyricsSynced,
    this.album,
    this.duration,
    this.parsedLyrics,
    this.mediaID,
    this.offset,
  }) {
    if (lyricsSynced != null && parsedLyrics == null) {
      parsedLyrics = ParsedLyrics(
        syncedLyrics: lyricsSynced ?? '',
        duration: duration ?? '',
      );
    }
  }

  @override
  String toString() {
    return 'Lyrics{artist: $artist, title: $title, album: $album, lyrics: ${lyricsPlain.length} characters, duration: $duration, url: $url, id: $id, mediaID: $mediaID provider: $provider, offset: $offset}';
  }

  Lyrics copyWith({
    String? id,
    String? artist,
    String? title,
    String? lyricsPlain,
    LyricsProvider? provider,
    String? album,
    String? lyricsSynced,
    ParsedLyrics? parsedLyrics,
    String? url,
    String? img,
    String? duration,
    String? mediaID,
    int? offset,
  }) {
    return Lyrics(
      id: id ?? this.id,
      artist: artist ?? this.artist,
      title: title ?? this.title,
      lyricsPlain: lyricsPlain ?? this.lyricsPlain,
      provider: provider ?? this.provider,
      album: album ?? this.album,
      lyricsSynced: lyricsSynced ?? this.lyricsSynced,
      parsedLyrics: parsedLyrics ??
          (lyricsSynced == null && duration == null ? this.parsedLyrics : null),
      url: url ?? this.url,
      img: img ?? this.img,
      duration: duration ?? this.duration,
      mediaID: mediaID ?? this.mediaID,
      offset: offset ?? this.offset,
    );
  }
}

class LyricsSearchResults {
  final List<Lyrics>? lyrics;
  final String query;

  LyricsSearchResults({
    this.lyrics,
    required this.query,
  });
}

class ParsedLyricWord {
  final int textStart;
  final int textEnd;
  final Duration start;
  final Duration? end;

  const ParsedLyricWord({
    required this.textStart,
    required this.textEnd,
    required this.start,
    this.end,
  });
}

enum LyricSupplementKind { pronunciation, translation }

class LyricSupplement {
  final LyricSupplementKind kind;
  final String text;
  final String? language;

  const LyricSupplement(this.kind, this.text, {this.language});
}

class ParsedLyricRuby {
  const ParsedLyricRuby(
      {required this.textStart, required this.textEnd, required this.reading});

  final int textStart;
  final int textEnd;
  final String reading;
}

class ParsedLyric {
  final String text;
  final Duration start;
  final Duration? end;
  final List<ParsedLyricWord> words;
  final List<LyricSupplement> supplements;
  final List<ParsedLyricRuby> ruby;

  const ParsedLyric({
    required this.text,
    required this.start,
    this.end,
    this.words = const [],
    this.supplements = const [],
    this.ruby = const [],
  });

  String? get _rubyReading {
    if (ruby.isEmpty) return null;
    final reading = StringBuffer();
    var cursor = 0;
    for (final entry in ruby) {
      reading
        ..write(text.substring(cursor, entry.textStart))
        ..write(entry.reading);
      cursor = entry.textEnd;
    }
    reading.write(text.substring(cursor));
    return reading.toString();
  }

  String get textWithSupplements {
    final reading = _rubyReading;
    return [
      text,
      if (reading != null &&
          reading != text &&
          !supplements.any((entry) =>
              entry.kind == LyricSupplementKind.pronunciation &&
              entry.text == reading))
        reading,
      for (final kind in LyricSupplementKind.values)
        for (final supplement in supplements)
          if (supplement.kind == kind) supplement.text,
    ].join('\n');
  }

  @override
  String toString() {
    return '${start.inSeconds} : $text, ';
  }
}

class ParsedLyrics {
  static final _lineTimestamp = RegExp(r'\s*\[(\d+):(\d{2})(?:\.(\d{1,3}))?\]');
  static final _wordTimestamp = RegExp(r'<(\d+):(\d{2})(?:\.(\d{1,3}))?>');
  static const _translationSeparator = '\u2009';
  static final _kana = RegExp(r'[\u3041-\u3096\u30a1-\u30fa]');
  static final _han = RegExp(r'[\u3400-\u4dbf\u4e00-\u9fff]');

  List<ParsedLyric> lyrics = List.empty(growable: true);
  bool hasTiming = true;
  final String syncedLyrics;
  final String duration;

  ParsedLyrics({
    required this.syncedLyrics,
    required this.duration,
  }) {
    parseLyrics(syncedLyrics);
  }

  void parseLyrics(String syncedLyrics) {
    lyrics.clear();
    if (looksLikeTtml(syncedLyrics)) {
      final (timed, lines) = _parseTtmlLyrics(syncedLyrics);
      hasTiming = timed;
      lyrics.addAll(lines);
      return;
    }
    hasTiming = true;
    final sources = syncedLyrics.split('\n');
    final hasInlineTranslations =
        syncedLyrics.contains(_translationSeparator) &&
            _usesInlineTranslations(sources);
    final groups = <Duration, List<ParsedLyric>>{};
    for (final source in sources) {
      final line = source.trim();
      final starts = <Duration>[];
      var cursor = 0;
      while (true) {
        final tag = _lineTimestamp.matchAsPrefix(line, cursor);
        if (tag == null) break;
        final start = _parseTimestamp(tag);
        if (start != null) starts.add(start);
        cursor = tag.end;
      }
      if (starts.isEmpty) continue;
      final body = line.substring(cursor);
      final inline =
          hasInlineTranslations ? _splitInlineTranslation(body) : null;
      final (text, words) = _parseWords(inline?.$1 ?? body, starts.first);
      for (final start in starts) {
        final shift = start - starts.first;
        (groups[start] ??= []).add(ParsedLyric(
          text: text,
          start: start,
          words: shift == Duration.zero || words.isEmpty
              ? words
              : List.unmodifiable(words.map((word) => ParsedLyricWord(
                    textStart: word.textStart,
                    textEnd: word.textEnd,
                    start: word.start + shift,
                    end: word.end == null ? null : word.end! + shift,
                  ))),
          supplements: inline == null
              ? const []
              : [LyricSupplement(LyricSupplementKind.translation, inline.$2)],
        ));
      }
    }
    for (final time in groups.keys.toList()..sort()) {
      final group = groups[time]!;
      final unique = <String, ParsedLyric>{};
      for (final line in group) {
        final previous = unique[line.text];
        if (previous == null ||
            (previous.words.isEmpty &&
                (line.words.isNotEmpty || previous.supplements.isEmpty))) {
          unique[line.text] = line;
        }
      }
      final nonEmpty = unique.values.where((line) => line.text.isNotEmpty);
      final timed = nonEmpty.where((line) => line.words.isNotEmpty).toList();
      if (nonEmpty.isEmpty || timed.length > 1) {
        lyrics.addAll(nonEmpty.isEmpty ? [group.first] : nonEmpty);
        continue;
      }
      // Bilingual LRC repeats the cue time for its translation. Keep word
      // timing on the original even when the translation was listed first.
      final original = timed.firstOrNull ??
          nonEmpty.firstWhere((line) => line.supplements.isNotEmpty,
              orElse: () => nonEmpty.first);
      final included = <String>{original.text};
      lyrics.add(ParsedLyric(
        text: original.text,
        start: original.start,
        words: original.words,
        supplements: List.unmodifiable([
          for (final line in group)
            if (line.text == original.text)
              for (final supplement in line.supplements)
                if (included.add(supplement.text)) supplement,
          for (final line in nonEmpty)
            if (included.add(line.text))
              LyricSupplement(LyricSupplementKind.translation, line.text),
        ]),
      ));
    }
    log("ParsedLyrics: ${lyrics.length}");
  }

  static final _ttmlStart = RegExp(r'^<(?:\?xml\b|!--|(?:[\w.-]+:)?tt[\s>/])');

  static bool looksLikeTtml(String text) =>
      _ttmlStart.hasMatch(text.trimLeft());

  // An isolated thin space may be typography. Require a repeated two-column
  // pattern in at least half of the timed rows before treating it as markup.
  static bool _usesInlineTranslations(List<String> sources) {
    var cues = 0;
    var pairs = 0;
    for (final source in sources) {
      final line = source.trimLeft();
      final time = _lineTimestamp.matchAsPrefix(line);
      if (time == null) continue;
      cues++;
      if (_splitInlineTranslation(line.substring(time.end)) != null) pairs++;
    }
    return pairs >= 2 && pairs * 2 >= cues;
  }

  static (String, String)? _splitInlineTranslation(String line) {
    final separator = line.indexOf(_translationSeparator);
    if (separator < 0 ||
        line.indexOf(_translationSeparator, separator + 1) >= 0) {
      return null;
    }
    final original = line.substring(0, separator);
    final translation = line.substring(separator + 1).trim();
    if (!_kana.hasMatch(original) ||
        !_han.hasMatch(translation) ||
        _kana.hasMatch(translation) ||
        _wordTimestamp.hasMatch(translation)) {
      return null;
    }
    return (original, translation);
  }

  static Duration? _parseTimestamp(Match tag) {
    final minutes = int.tryParse(tag.group(1)!);
    final seconds = int.parse(tag.group(2)!);
    if (minutes == null || seconds >= 60) return null;
    return Duration(
      minutes: minutes,
      seconds: seconds,
      milliseconds: int.parse((tag.group(3) ?? '').padRight(3, '0')),
    );
  }

  static (String, List<ParsedLyricWord>) _parseWords(
      String source, Duration lineStart) {
    final tags = _wordTimestamp.allMatches(source).iterator;
    if (!tags.moveNext()) return (source.trim(), const []);

    final text = StringBuffer();
    final words = <ParsedLyricWord>[];
    var cursor = 0;
    var start = lineStart;
    var valid = true;

    void append(String part, Duration? end) {
      final from = text.length;
      text.write(part);
      if (part.trim().isNotEmpty) {
        words.add(ParsedLyricWord(
          textStart: from + part.length - part.trimLeft().length,
          textEnd: from + part.trimRight().length,
          start: start,
          end: end,
        ));
      }
    }

    do {
      final tag = tags.current;
      final end = _parseTimestamp(tag);
      final part = source.substring(cursor, tag.start);
      // A first tag can precede the enclosing line timestamp slightly.
      if (end == null ||
          (end < start && (cursor > 0 || part.trim().isNotEmpty))) {
        valid = false;
      }
      append(part, end);
      if (end != null) start = end;
      cursor = tag.end;
    } while (tags.moveNext());
    append(source.substring(cursor), null);

    final untrimmed = text.toString();
    final trimmed = untrimmed.trimLeft();
    if (!valid) return (trimmed.trimRight(), const []);
    final leading = untrimmed.length - trimmed.length;
    return (
      trimmed.trimRight(),
      List.unmodifiable(words.map((word) => ParsedLyricWord(
            textStart: word.textStart - leading,
            textEnd: word.textEnd - leading,
            start: word.start,
            end: word.end,
          ))),
    );
  }

  @override
  String toString() {
    return 'ParsedLyrics{lyrics: $lyrics, duration: $duration}';
  }
}

/// Convert a plugin [PluginLyrics] + [LyricsMetadata] to the app's [Lyrics] model.
///
/// Builds both [lyricsPlain] and [lyricsSynced] (LRC format) from
/// the structured [PluginLyrics.lines] so existing UI code (synced display,
/// plain text fallback, DB caching) works unchanged.
Lyrics pluginLyricsToLyrics(
  plugin_models.PluginLyrics pluginLyrics, {
  required String artist,
  required String title,
  String? album,
  BigInt? durationMs,
  String? mediaID,
}) {
  final plainBuf = StringBuffer();
  final syncedBuf = StringBuffer();
  bool hasTiming = false;

  final lines = pluginLyrics.lines ?? const <plugin_models.LyricsLine>[];

  for (final line in lines) {
    final text = (line.tokens != null && line.tokens!.isNotEmpty)
        ? line.tokens!.map((t) => t.text).join()
        : line.content;
    plainBuf.writeln(text);

    hasTiming = true;
    final ms = line.startMs;
    final min = (ms ~/ 60000).toString().padLeft(2, '0');
    final sec = ((ms % 60000) ~/ 1000).toString().padLeft(2, '0');
    final centis = ((ms % 1000) ~/ 10).toString().padLeft(2, '0');
    syncedBuf.writeln('[$min:$sec.$centis] $text');
  }

  final plainLyrics =
      (pluginLyrics.plain != null && pluginLyrics.plain!.trim().isNotEmpty)
          ? pluginLyrics.plain!.trim()
          : plainBuf.toString().trimRight();
  final syncedLyrics =
      (pluginLyrics.lrc != null && pluginLyrics.lrc!.trim().isNotEmpty)
          ? pluginLyrics.lrc!.trim()
          : (hasTiming ? syncedBuf.toString().trimRight() : null);
  final durationSec =
      durationMs != null ? (durationMs ~/ BigInt.from(1000)).toString() : null;

  return Lyrics(
    id: mediaID ?? '',
    artist: artist,
    title: title,
    album: album,
    lyricsPlain: plainLyrics,
    lyricsSynced: syncedLyrics,
    duration: durationSec,
    provider: LyricsProvider.plugin,
    mediaID: mediaID,
  );
}
