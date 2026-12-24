import 'dart:async';
import 'dart:isolate';

import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:kana_kit/kana_kit.dart';
import 'package:kuromoji/kuromoji.dart';

typedef LyricReadings = Map<String, List<ParsedLyricRuby>>;

final _kanji = RegExp(r'[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\u3005\u3006]');
final _kana = RegExp(r'[\u3041-\u3096\u30a1-\u30fa]');
final _kanaReading = RegExp(r'^[\u3041-\u3096\u309d\u309e\u30fc]+$');
final _readingKanaRun =
    RegExp(r'[\u3041-\u3096\u309d-\u309e\u30a1-\u30fa\u30fd-\u30fe]'
        r'[\u3041-\u3096\u309d-\u309e\u30a1-\u30fa\u30fc-\u30fe]*');
const _romanizer = KanaKit(
  config:
      KanaKitConfig(passRomaji: true, passKanji: true, upcaseKatakana: false),
);

/// Converts only kana, preserving existing Latin readings and punctuation.
String lyricReadingRomaji(String reading) =>
    reading.replaceAllMapped(_readingKanaRun, (match) {
      final kana = match[0]!;
      // KanaKit expands the long-vowel mark after katakana, not hiragana.
      return _romanizer.toRomaji(_romanizer.toKatakana(kana));
    });

bool isJapaneseLyrics(Iterable<String> lines) {
  var kanaLines = 0;
  var hanLines = 0;
  var hasKanji = false;
  for (final line in lines) {
    final kanji = _kanji.hasMatch(line);
    hasKanji |= kanji;
    if (_kana.hasMatch(line)) {
      kanaLines++;
    } else if (kanji) {
      hanLines++;
    }
  }
  // A single quote in a mostly Chinese song is not a language signal.
  return hasKanji && kanaLines > 0 && kanaLines >= hanLines;
}

bool needsJapaneseReading(String line,
        {List<ParsedLyricRuby> covered = const []}) =>
    line.length <= 400 &&
    _kanji.allMatches(line).any((base) => !covered.any(
        (ruby) => ruby.textStart <= base.start && ruby.textEnd >= base.end));

/// Runs one bounded batch off the UI isolate, with no retained live tokenizer.
class JapaneseLyricReadingJob {
  JapaneseLyricReadingJob(Iterable<String> lines) {
    _events.listen((message) {
      _finish(message is LyricReadings ? message : const {});
    });
    final batch = lines.where(needsJapaneseReading).toSet().take(320).toList();
    unawaited(_spawn(batch));
  }

  final _events = ReceivePort();
  final _result = Completer<LyricReadings>();
  Isolate? _worker;

  Future<LyricReadings> get result => _result.future;

  Future<void> _spawn(List<String> batch) async {
    try {
      final worker = await Isolate.spawn(
        _read,
        (_events.sendPort, batch),
        onExit: _events.sendPort,
        onError: _events.sendPort,
        debugName: 'Japanese lyric readings',
      );
      if (_result.isCompleted) {
        worker.kill(priority: Isolate.immediate);
      } else {
        _worker = worker;
      }
    } catch (_) {
      _finish(const {});
    }
  }

  void cancel() => _finish(const {});

  void _finish(LyricReadings readings) {
    if (_result.isCompleted) return;
    _events.close();
    _worker?.kill(priority: Isolate.immediate);
    _worker = null;
    _result.complete(readings);
  }
}

void _read((SendPort, List<String>) request) async {
  final (port, lines) = request;
  final result = <String, List<ParsedLyricRuby>>{};
  final tokenizer = await TokenizerBuilder().build();
  for (final line in lines) {
    try {
      final readings = _readLine(line, tokenizer.tokenize(line));
      if (readings.isNotEmpty) result[line] = readings;
    } on RangeError {
      // A malformed or unsupported token must not skip the rest of the song.
    }
  }
  Isolate.exit(port, result);
}

List<ParsedLyricRuby> _readLine(
    String line, List<Map<String, dynamic>> tokens) {
  final result = <ParsedLyricRuby>[];
  var cursor = 0;
  for (final token in tokens) {
    final surface = token['surface_form'];
    if (surface is! String || surface.isEmpty) continue;
    // Match against the original UTF-16 string: the tokenizer can omit
    // sentence punctuation and does not report Dart text selection offsets.
    final start = line.indexOf(surface, cursor);
    if (start < 0) continue;
    cursor = start + surface.length;
    final reading = token['reading'];
    if (token['word_type'] != 'KNOWN' || reading is! String) continue;
    final bases = _kanji.allMatches(surface).toList();
    if (bases.isEmpty) continue;
    final first = bases.first.start;
    final last = bases.last.end;
    final head = _hiragana(surface.substring(0, first));
    final tail = _hiragana(surface.substring(last));
    final kana = _hiragana(reading);
    if (!_kanaReading.hasMatch(kana) ||
        !kana.startsWith(head) ||
        !kana.endsWith(tail) ||
        kana.length <= head.length + tail.length) {
      continue;
    }
    result.add(ParsedLyricRuby(
      textStart: start + first,
      textEnd: start + last,
      reading: kana.substring(head.length, kana.length - tail.length),
    ));
  }
  return result;
}

String _hiragana(String kana) => String.fromCharCodes(kana.runes
    .map((rune) => rune >= 0x30a1 && rune <= 0x30f6 ? rune - 0x60 : rune));
