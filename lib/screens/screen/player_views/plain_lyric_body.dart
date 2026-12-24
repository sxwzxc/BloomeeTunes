import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:flutter/material.dart';

import 'lyric_ruby_layout.dart';
import 'lyrics_readings.dart';
import 'synced_lyric_text.dart';

class PlainLyricBody extends StatelessWidget {
  const PlainLyricBody(
      {super.key,
      required this.text,
      required this.lines,
      required this.style,
      required this.companionColor});

  final String text;
  final List<ParsedLyric> lines;
  final TextStyle style;
  final Color companionColor;

  static bool _hasNotes(ParsedLyric line) =>
      line.supplements.isNotEmpty || line.ruby.isNotEmpty;

  static String copyText(String text, List<ParsedLyric> lines) =>
      lines.any(_hasNotes) || text.trim().isEmpty
          ? lines.map((line) => line.textWithSupplements).join('\n').trim()
          : text;

  @override
  Widget build(BuildContext context) => LyricsReadings(
        lines: lines,
        plainText: text,
        cacheOwner: lines.isEmpty ? null : lines,
        builder: (context, display) {
          if (!display.any(_hasNotes)) {
            final visibleText = lines.any(_hasNotes)
                ? display.map((line) => line.text).join('\n').trim()
                : copyText(text, lines);
            return Text(visibleText, style: style);
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final line in display)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _original(line),
                      if (line.supplements.isNotEmpty)
                        LyricSupplementText(
                          supplements: line.supplements,
                          style: style,
                          color: companionColor,
                        ),
                    ],
                  ),
                ),
            ],
          );
        },
      );

  Widget _original(ParsedLyric line) {
    final strut = LyricRubyLayout.strutFor(line, style);
    final text = Text(line.text, style: style, strutStyle: strut);
    return strut == null
        ? text
        : LyricRubyLayout(
            line: line,
            style: style,
            strut: strut,
            child: text,
          );
  }
}
