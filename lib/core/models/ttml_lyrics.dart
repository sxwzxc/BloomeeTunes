part of 'lyrics_models.dart';

const _ttmlNamespace = 'http://www.w3.org/ns/ttml';
const _ttmlMetadata = '$_ttmlNamespace#metadata';
const _ttmlStyling = '$_ttmlNamespace#styling';
const _itunes = 'http://music.apple.com/lyric-ttml-internal';
final _xmlWhitespace = RegExp(r'[ \t\r\n]+');
final _ttmlClock = RegExp(r'^(?:(\d+):)?(\d+):(\d{2}(?:\.\d+)?)$');
final _ttmlOffset = RegExp(r'^(\d+(?:\.\d+)?)(ms|s|m|h)?$');

(bool, List<ParsedLyric>) _parseTtmlLyrics(String source) {
  late final XmlElement root;
  try {
    root = XmlDocument.parse(source.trim()).rootElement;
  } on XmlException {
    return (false, const []);
  } on StateError {
    return (false, const []);
  }
  if (root.name.local != 'tt') return (false, const []);
  final body =
      root.childElements.where((e) => e.name.local == 'body').firstOrNull;
  if (body == null) return (false, const []);
  final metadata = root.childElements
      .where((e) => e.name.local == 'head')
      .expand((e) => e.descendants.whereType<XmlElement>())
      .where((e) => e.name.local == 'iTunesMetadata')
      .firstOrNull;
  final sidecar = _ttmlSidecar(metadata);
  final appleTiming = metadata != null ||
      root.getAttribute('timing', namespace: _itunes) != null;
  final cues = <(int, ParsedLyric)>[];
  var hasTiming = true;
  for (final element in body.descendants.whereType<XmlElement>()) {
    if (element.name.local != 'p') continue;
    final absolute =
        appleTiming || element.getAttribute('key', namespace: _itunes) != null;
    final ancestors = <XmlElement>[];
    for (var parent = element.parent;
        parent is XmlElement;
        parent = parent.parent) {
      ancestors.add(parent);
    }
    var base = Duration.zero;
    for (final ancestor in ancestors.reversed) {
      base = _ttmlBoundary(ancestor, 'begin', base, absolute) ?? base;
    }
    final begin = _ttmlBoundary(element, 'begin', base, absolute);
    final end = _ttmlBoundary(element, 'end', base, absolute) ??
        _ttmlDurationEnd(element, begin ?? base);
    final lineKey = element.getAttribute('key', namespace: _itunes) ??
        element.getAttribute('xml:id');
    final line = _TtmlLine(absolute);
    for (final node in element.children) {
      line.read(node, begin ?? base, 0);
    }
    final original = line.original.toString().trimRight();
    if (original.isEmpty) continue;
    hasTiming &= begin != null || end != null || line.words.isNotEmpty;
    final start = begin ?? line.words.firstOrNull?.start ?? base;
    final seen = <(LyricSupplementKind, String)>{};
    final supplements = [
      ...line.supplements,
      ...?sidecar[lineKey],
    ].where((value) =>
        value.text.isNotEmpty &&
        value.text != original &&
        seen.add((value.kind, value.text)));
    cues.add((
      cues.length,
      ParsedLyric(
        text: original,
        start: start,
        end: end != null && end > start ? end : null,
        words: List.unmodifiable(line.trimmedWords(original)),
        supplements: List.unmodifiable(supplements),
        ruby: List.unmodifiable(line.ruby),
      )
    ));
  }
  // Stable even for concurrent voices in the source.
  if (hasTiming) {
    cues.sort((a, b) {
      final byTime = a.$2.start.compareTo(b.$2.start);
      return byTime == 0 ? a.$1.compareTo(b.$1) : byTime;
    });
  }
  return (hasTiming && cues.isNotEmpty, [for (final cue in cues) cue.$2]);
}

Map<String, List<LyricSupplement>> _ttmlSidecar(XmlElement? metadata) {
  final byKey = <String, List<LyricSupplement>>{};
  if (metadata == null) return byKey;
  for (final group in metadata.childElements) {
    for (final variant in group.childElements) {
      final kind = switch (variant.name.local) {
        'translation' => LyricSupplementKind.translation,
        'transliteration' => LyricSupplementKind.pronunciation,
        _ => null,
      };
      if (kind == null) continue;
      for (final entry in variant.childElements) {
        final key = entry.getAttribute('for');
        if (entry.name.local != 'text' || key == null) continue;
        (byKey[key] ??= []).add(LyricSupplement(kind, _ttmlText(entry),
            language: _ttmlLanguage(entry)));
      }
    }
  }
  return byKey;
}

String? _ttmlLanguage(XmlElement element) {
  for (XmlNode? node = element; node is XmlElement; node = node.parent) {
    final language = node.getAttribute('xml:lang');
    if (language != null) return language;
  }
  return null;
}

String _ttmlText(XmlElement element) =>
    element.innerText.replaceAll(_xmlWhitespace, ' ').trim();

Duration? _ttmlTime(String? value) {
  if (value == null) return null;
  final text = value.trim();
  final clock = _ttmlClock.firstMatch(text);
  final double milliseconds;
  if (clock != null) {
    final hours = double.parse(clock[1] ?? '0');
    final minutes = double.parse(clock[2]!);
    final seconds = double.parse(clock[3]!);
    if (seconds >= 60 || (clock[1] != null && minutes >= 60)) return null;
    milliseconds = ((hours * 60 + minutes) * 60 + seconds) * 1000;
  } else {
    final offset = _ttmlOffset.firstMatch(text);
    if (offset == null) return null;
    milliseconds = double.parse(offset[1]!) *
        switch (offset[2]) {
          'h' => 3600000,
          'm' => 60000,
          'ms' => 1,
          _ => 1000,
        };
  }
  if (!milliseconds.isFinite || milliseconds > 86400000) return null;
  return Duration(milliseconds: milliseconds.round());
}

Duration? _ttmlBoundary(
    XmlElement element, String attribute, Duration base, bool absolute) {
  final time = _ttmlTime(element.getAttribute(attribute));
  return time == null || absolute ? time : base + time;
}

Duration? _ttmlDurationEnd(XmlElement element, Duration begin) {
  final duration = _ttmlTime(element.getAttribute('dur'));
  return duration == null ? null : begin + duration;
}

class _TtmlLine {
  _TtmlLine(this.absolute);

  final bool absolute;
  final original = StringBuffer();
  final words = <ParsedLyricWord>[];
  final supplements = <LyricSupplement>[];
  final ruby = <ParsedLyricRuby>[];
  bool _endsInSpace = false;
  int _characterCount = 0;

  void _append(String raw) {
    // Indentation between XML elements is not part of a sung lyric.
    if (raw.contains('\n') && raw.trim().isEmpty) return;
    var text = raw.replaceAll(_xmlWhitespace, ' ');
    if (original.isEmpty || _endsInSpace) text = text.trimLeft();
    if (text.isEmpty) return;
    original.write(text);
    _endsInSpace = text.endsWith(' ');
    _characterCount += text.trim().length;
  }

  void _appendRuby(String text, String reading) {
    final start = original.length;
    _append(text);
    if (original.length > start && reading.isNotEmpty && reading != text) {
      ruby.add(ParsedLyricRuby(
          textStart: start, textEnd: original.length, reading: reading));
    }
  }

  void read(XmlNode node, Duration base, int depth) {
    if (depth >= 64) return;
    if (node is XmlText || node is XmlCDATA) {
      _append(node.value ?? '');
      return;
    }
    if (node is! XmlElement) return;
    final role = node.getAttribute('role', namespace: _ttmlMetadata);
    final kind = switch (role) {
      'x-translation' => LyricSupplementKind.translation,
      'x-roman' => LyricSupplementKind.pronunciation,
      _ => null,
    };
    if (kind != null) {
      supplements.add(LyricSupplement(kind, _ttmlText(node),
          language: _ttmlLanguage(node)));
      return;
    }
    if (role == 'x-bg') return;
    if (node.name.local == 'br') {
      _append(' ');
      return;
    }

    var begin = _ttmlBoundary(node, 'begin', base, absolute);
    var end = _ttmlBoundary(node, 'end', base, absolute) ??
        _ttmlDurationEnd(node, begin ?? base);
    final startIndex = original.length;
    final previousCharacters = _characterCount;
    final previousWordCount = words.length;
    if (_rubyRole(node) == 'container') {
      final elements = node.descendants.whereType<XmlElement>();
      final bases =
          elements.where((element) => _rubyRole(element) == 'base').toList();
      final phonetics =
          elements.where((element) => _rubyRole(element) == 'text').toList();
      if (bases.length > 1 && bases.length == phonetics.length) {
        for (var i = 0; i < bases.length; i++) {
          _appendRuby(_ttmlText(bases[i]), _ttmlText(phonetics[i]));
        }
      } else {
        _appendRuby(
            bases.map(_ttmlText).join(), phonetics.map(_ttmlText).join());
      }
      for (final span in [...bases, ...phonetics]) {
        begin ??= _ttmlBoundary(span, 'begin', base, absolute);
        if (node.getAttribute('end') == null &&
            node.getAttribute('dur') == null) {
          final spanEnd = _ttmlBoundary(span, 'end', base, absolute);
          if (spanEnd != null && (end == null || spanEnd > end)) end = spanEnd;
        }
      }
    } else {
      for (final child in node.children) {
        read(child, begin ?? base, depth + 1);
      }
    }
    if (begin == null ||
        words.length != previousWordCount ||
        previousCharacters == _characterCount ||
        (end != null && end < begin)) {
      return;
    }
    words.add(ParsedLyricWord(
      textStart: startIndex,
      textEnd: original.length,
      start: begin,
      end: end,
    ));
  }

  Iterable<ParsedLyricWord> trimmedWords(String text) sync* {
    for (final word in words) {
      final end = word.textEnd <= text.length ? word.textEnd : text.length;
      if (word.textStart >= end) continue;
      final run = text.substring(word.textStart, end);
      if (run.trim().isEmpty) continue;
      yield ParsedLyricWord(
        textStart: word.textStart + run.length - run.trimLeft().length,
        textEnd: word.textStart + run.trimRight().length,
        start: word.start,
        end: word.end,
      );
    }
  }

  static String? _rubyRole(XmlElement element) =>
      element.getAttribute('ruby', namespace: _ttmlStyling);
}
