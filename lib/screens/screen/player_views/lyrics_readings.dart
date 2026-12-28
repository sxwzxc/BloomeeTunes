import 'dart:async';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/services/lyrics/japanese_lyric_readings.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

typedef ReadingsBuilder = Widget Function(
    BuildContext context, List<ParsedLyric> lines);

/// A display-only projection. It never modifies the document, timing, or cache
/// on disk, and only asks for automatic readings while the lyrics are visible.
class LyricsReadings extends StatelessWidget {
  const LyricsReadings(
      {super.key,
      required this.lines,
      this.plainText = '',
      this.cacheOwner,
      required this.builder});

  final List<ParsedLyric> lines;
  final String plainText;
  final Object? cacheOwner;
  final ReadingsBuilder builder;

  @override
  Widget build(BuildContext context) => _ReadingView(
        lines: lines,
        plainText: plainText,
        cacheOwner: cacheOwner,
        enabled: context.select((SettingsCubit? settings) =>
            settings?.state.playerTheme.lyricsShowPronunciation ?? true),
        visible: PlayerViewActivity.canUpdate(context),
        builder: builder,
      );
}

class _ReadingView extends StatefulWidget {
  const _ReadingView(
      {required this.lines,
      required this.plainText,
      required this.cacheOwner,
      required this.enabled,
      required this.visible,
      required this.builder});

  final List<ParsedLyric> lines;
  final String plainText;
  final Object? cacheOwner;
  final bool enabled;
  final bool visible;
  final ReadingsBuilder builder;

  @override
  State<_ReadingView> createState() => _ReadingViewState();
}

class _ReadingViewState extends State<_ReadingView> {
  static final _cache = Expando<LyricReadings>();
  late final AppLifecycleListener _lifecycle;
  late List<ParsedLyric> _source;
  late List<ParsedLyric> _hidden;
  late List<ParsedLyric> _authored;
  late List<ParsedLyric> _shown;
  late List<String> _candidates;
  var _complete = false;
  JapaneseLyricReadingJob? _job;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: (_) => setState(_sync));
    _loadDocument();
    _sync();
  }

  @override
  void didUpdateWidget(_ReadingView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.lines, widget.lines) ||
        oldWidget.plainText != widget.plainText ||
        !identical(oldWidget.cacheOwner, widget.cacheOwner)) {
      _cancel();
      _loadDocument();
    }
    _sync();
  }

  void _loadDocument() {
    _source = widget.lines;
    if (_source.isEmpty && widget.plainText.isNotEmpty) {
      final lines = widget.plainText.split('\n');
      if (lines.any(hasJapaneseKana)) {
        _source = [
          for (final line in lines)
            ParsedLyric(text: line, start: Duration.zero),
        ];
      }
    }
    _hidden =
        _source.any((line) => line.ruby.isNotEmpty || _hasLineReading(line))
            ? [for (final line in _source) _withoutReadings(line)]
            : _source;
    _authored = identical(_hidden, _source)
        ? _source
        : [for (final line in _source) _romanizeAuthoredReadings(line)];
    _shown = _authored;
    final japanese = isJapaneseLyrics(_source.map((line) => line.text));
    _candidates = [
      for (final line in _source)
        if ((japanese || hasJapaneseKana(line.text)) &&
            !_hasLineReading(line) &&
            needsJapaneseReading(line.text, covered: line.ruby))
          line.text,
    ];
    _complete = false;
  }

  void _sync() {
    if (!widget.enabled ||
        !widget.visible ||
        !PlayerViewActivity.windowVisible) {
      _cancel();
      return;
    }
    if (_complete || _job != null) return;
    final owner = widget.cacheOwner;
    final cached = owner == null ? null : _cache[owner];
    if (cached != null || _candidates.isEmpty) {
      _complete = true;
      _apply(cached ?? const {});
      return;
    }
    // Show readable kana immediately while the contextual kanji job runs.
    if (identical(_shown, _authored)) _apply(const {});
    final job = _job = JapaneseLyricReadingJob(_candidates);
    unawaited(job.result.then((readings) {
      if (!mounted || !identical(_job, job)) return;
      if (owner != null) _cache[owner] = readings;
      setState(() {
        _job = null;
        _complete = true;
        _apply(readings);
      });
    }));
  }

  void _apply(LyricReadings readings) {
    var hasGenerated = false;
    final shown = _authored.map((line) {
      if (_hasLineReading(line)) return line;
      final next = _withReadings(line, readings[line.text] ?? const []);
      hasGenerated |= !identical(line, next);
      return next;
    }).toList();
    _shown = hasGenerated ? shown : _authored;
  }

  void _cancel() {
    final job = _job;
    _job = null;
    job?.cancel();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, widget.enabled ? _shown : _hidden);
}

bool _hasLineReading(ParsedLyric line) => line.supplements
    .any((entry) => entry.kind == LyricSupplementKind.pronunciation);

ParsedLyricRuby _romanizeRuby(ParsedLyricRuby ruby) {
  final reading = lyricReadingRomaji(ruby.reading);
  if (reading == ruby.reading) return ruby;
  return ParsedLyricRuby(
      textStart: ruby.textStart, textEnd: ruby.textEnd, reading: reading);
}

LyricSupplement _romanizeSupplement(LyricSupplement supplement) {
  if (supplement.kind != LyricSupplementKind.pronunciation) return supplement;
  final reading = lyricReadingRomaji(supplement.text);
  if (reading == supplement.text) return supplement;
  return LyricSupplement(supplement.kind, reading,
      language: supplement.language);
}

ParsedLyric _romanizeAuthoredReadings(ParsedLyric line) {
  if (line.ruby.isEmpty && !_hasLineReading(line)) return line;
  return ParsedLyric(
    text: line.text,
    start: line.start,
    end: line.end,
    words: line.words,
    supplements: line.supplements.map(_romanizeSupplement).toList(),
    ruby: line.ruby.map(_romanizeRuby).toList(),
  );
}

ParsedLyric _withoutReadings(ParsedLyric line) {
  if (line.ruby.isEmpty && !_hasLineReading(line)) return line;
  return ParsedLyric(
    text: line.text,
    start: line.start,
    end: line.end,
    words: line.words,
    supplements: [
      for (final entry in line.supplements)
        if (entry.kind != LyricSupplementKind.pronunciation) entry,
    ],
  );
}

ParsedLyric _withReadings(ParsedLyric line, List<ParsedLyricRuby> generated) {
  if (generated.isEmpty && !hasJapaneseKana(line.text)) return line;
  final combined = [
    ...line.ruby,
    for (final reading in generated)
      if (!line.ruby.any((authored) =>
          authored.textStart < reading.textEnd &&
          reading.textStart < authored.textEnd))
        _romanizeRuby(reading),
  ];
  combined.sort((a, b) => a.textStart.compareTo(b.textStart));
  final kana = kanaLyricReadings(line.text, covered: combined);
  if (kana.isNotEmpty) {
    combined.addAll(kana);
    combined.sort((a, b) => a.textStart.compareTo(b.textStart));
  }
  if (combined.length == line.ruby.length) return line;
  return ParsedLyric(
    text: line.text,
    start: line.start,
    end: line.end,
    words: line.words,
    supplements: line.supplements,
    ruby: List.unmodifiable(combined),
  );
}
