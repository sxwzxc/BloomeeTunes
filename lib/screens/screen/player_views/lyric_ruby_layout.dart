import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:flutter/material.dart';

/// Maps authored ruby ranges to the same shaped paragraph as the main lyric.
class LyricRubyLayout extends StatelessWidget {
  const LyricRubyLayout(
      {super.key,
      required this.line,
      required this.style,
      required this.strut,
      required this.child});

  final ParsedLyric line;
  final TextStyle style;
  final StrutStyle strut;
  final Widget child;

  static StrutStyle? strutFor(ParsedLyric line, TextStyle style) =>
      line.ruby.isEmpty ? null : StrutStyle.fromTextStyle(style, leading: .60);

  @override
  Widget build(BuildContext context) {
    final defaults = DefaultTextStyle.of(context);
    final baseStyle = defaults.style.merge(style).copyWith(inherit: false);
    final readingStyle = baseStyle.copyWith(
      fontSize: (baseStyle.fontSize ?? 30) * .40,
      fontWeight: FontWeight.w500,
      height: 1,
    );
    final direction = Directionality.of(context);
    final scale = MediaQuery.textScalerOf(context);
    final locale = Localizations.maybeLocaleOf(context);
    final heightBehavior = defaults.textHeightBehavior ??
        DefaultTextHeightBehavior.maybeOf(context);
    return LayoutBuilder(builder: (context, constraints) {
      if (!constraints.hasBoundedWidth || constraints.maxWidth <= 0) {
        return child;
      }
      final width = constraints.maxWidth;
      final paragraph = TextPainter(
        text: TextSpan(text: line.text, style: baseStyle),
        textDirection: direction,
        textScaler: scale,
        locale: locale,
        strutStyle: strut,
        textHeightBehavior: heightBehavior,
      )..layout(minWidth: width, maxWidth: width);
      final readingPainter = TextPainter(
        textDirection: direction,
        textScaler: scale,
        locale: locale,
      );
      final placements = <(Rect, String)>[];
      var topRoom = 0.0;
      for (final ruby in line.ruby) {
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: ruby.textStart, extentOffset: ruby.textEnd),
          boxHeightStyle: ui.BoxHeightStyle.tight,
        );
        if (boxes.isEmpty) continue;
        // Bidi fragments on the same visual line share one reading. If a
        // compound wraps, keep its reading with the beginning of the compound.
        var base = boxes.first.toRect();
        for (final box in boxes.skip(1)) {
          final next = box.toRect();
          if (next.top >= base.bottom || next.bottom <= base.top) break;
          base = base.expandToInclude(next);
        }
        final left = base.left.clamp(0.0, width);
        final right = base.right.clamp(left, width);
        if (right <= left) continue;
        readingPainter.text = TextSpan(text: ruby.reading, style: readingStyle);
        readingPainter.layout();
        final top = base.top - readingPainter.height - 1;
        topRoom = math.max(topRoom, -top);
        placements.add((
          Rect.fromLTWH(left, top, right - left, readingPainter.height),
          ruby.reading
        ));
      }
      paragraph.dispose();
      readingPainter.dispose();
      return Stack(
        children: [
          Padding(
            padding: EdgeInsets.only(top: topRoom),
            child: SizedBox(width: width, child: child),
          ),
          for (final (box, label) in placements)
            Positioned(
              left: box.left,
              width: box.width,
              top: box.top + topRoom,
              height: box.height,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.bottomCenter,
                child: Text(label,
                    style: readingStyle, maxLines: 1, softWrap: false),
              ),
            ),
        ],
      );
    });
  }
}
