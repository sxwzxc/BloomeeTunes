import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:Bloomee/utils/lyrics_timing.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import 'lyric_ruby_layout.dart';

const _depthStops = <(double sigma, double opacity)>[
  (0, 1),
  (1, .79),
  (1.9, .64),
  (3.0, .49),
  (4.2, .35),
  (5.0, .24),
  (5.6, .18),
];

class SyncedLyricLine extends StatefulWidget {
  static const horizontalPadding = 14.0;
  static const rowGap = 34.0;
  static const translatedRowGap = 42.0;
  static const activeScale = 1.08;
  static const _innerVerticalPadding = 10.0;

  const SyncedLyricLine({
    super.key,
    required this.line,
    required this.textStyle,
    required this.clock,
    required this.nextStart,
    required this.active,
    required this.distance,
    required this.following,
    required this.reducedMotion,
    required this.highContrast,
    this.depthEffects = true,
    this.inactiveScale = 1,
    this.gapBefore = rowGap,
    this.gapAfter = rowGap,
    this.trailingPadding = horizontalPadding,
    this.wordByWord = true,
    this.trackEnd,
    required this.onSeek,
    required this.onCopy,
    required this.copyHint,
  });

  final ParsedLyric line;
  final TextStyle textStyle;
  final ValueListenable<double> clock;
  final Duration? nextStart;
  final Duration? trackEnd;
  final bool active;
  final int distance;
  final bool following;
  final bool reducedMotion;
  final bool highContrast;
  final bool depthEffects;
  final double inactiveScale;
  final double gapBefore;
  final double gapAfter;
  final double trailingPadding;
  final bool wordByWord;
  final VoidCallback onSeek;
  final VoidCallback onCopy;
  final String copyHint;

  @override
  State<SyncedLyricLine> createState() => _SyncedLyricLineState();
}

class _SyncedLyricLineState extends State<SyncedLyricLine> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final browse =
        !widget.following || (!widget.active && (_hovered || _focused));
    final depth = widget.depthEffects &&
        !browse &&
        !widget.reducedMotion &&
        !widget.highContrast;
    final distance = widget.active
        ? 0.0
        : widget.distance.clamp(1, _depthStops.length - 1).toDouble();
    final sweepEnd =
        lyricSweepEnd(widget.line, widget.nextStart, trackEnd: widget.trackEnd);
    final timed = widget.active &&
        widget.wordByWord &&
        (widget.line.words.isNotEmpty ||
            (!widget.reducedMotion && sweepEnd != null));
    final colors = PlayerColors.of(context);
    final style = DefaultTextStyle.of(context)
        .style
        .merge(widget.textStyle)
        .copyWith(inherit: false, color: colors.ink);
    final strut = LyricRubyLayout.strutFor(widget.line, style);
    Widget group(double opacity) {
      Color fade(Color color) => color.withValues(alpha: color.a * opacity);
      final lineStyle = style.copyWith(color: fade(style.color!));
      final text = timed
          ? _TimedLyricText(
              line: widget.line,
              clock: widget.clock,
              nextStart: widget.line.end ?? widget.nextStart,
              sweepEnd: sweepEnd,
              style: lineStyle,
              strut: strut,
              reducedMotion: widget.reducedMotion,
              highContrast: widget.highContrast,
            )
          : Text(widget.line.text, style: lineStyle, strutStyle: strut);
      final original = strut == null
          ? text
          : LyricRubyLayout(
              line: widget.line, style: lineStyle, strut: strut, child: text);
      if (widget.line.supplements.isEmpty) return original;
      final supplement = widget.highContrast ? colors.ink : colors.secondary;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          original,
          LyricSupplementText(
            supplements: widget.line.supplements,
            style: style,
            color: widget.highContrast ? colors.ink : fade(supplement),
          ),
        ],
      );
    }

    return Padding(
      padding: EdgeInsets.only(
        top: widget.gapBefore / 2 - SyncedLyricLine._innerVerticalPadding,
        bottom: widget.gapAfter / 2 - SyncedLyricLine._innerVerticalPadding,
      ),
      child: Semantics(
        selected: widget.active,
        onLongPressHint: widget.copyHint,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: widget.onSeek,
            onLongPress: widget.onCopy,
            onHover: (hovered) => setState(() => _hovered = hovered),
            onFocusChange: (focused) => setState(() => _focused = focused),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: EdgeInsetsDirectional.fromSTEB(
                  SyncedLyricLine.horizontalPadding,
                  SyncedLyricLine._innerVerticalPadding,
                  widget.trailingPadding,
                  SyncedLyricLine._innerVerticalPadding,
                ),
                child: TweenAnimationBuilder<double>(
                  duration:
                      depth ? const Duration(milliseconds: 250) : Duration.zero,
                  curve: Curves.easeOutCubic,
                  tween: Tween(end: distance),
                  builder: (context, value, _) {
                    final step = value.floor();
                    final from = _depthStops[step];
                    final to =
                        _depthStops[math.min(step + 1, _depthStops.length - 1)];
                    final fraction = value - step;
                    final opacity = widget.active
                        ? 1.0
                        : depth
                            ? ui.lerpDouble(from.$2, to.$2, fraction)!
                            : widget.highContrast
                                ? 1.0
                                : .86;
                    final content = group(opacity);
                    if (widget.active) {
                      final scaled = Transform.scale(
                        alignment: AlignmentDirectional.centerStart,
                        scale: depth
                            ? ui.lerpDouble(SyncedLyricLine.activeScale, 1,
                                value.clamp(0.0, 1.0))!
                            : 1,
                        child: content,
                      );
                      // Isolate the word clock outside the scale so the
                      // glyphs paint at their final size on fractional DPI.
                      return timed ? RepaintBoundary(child: scaled) : scaled;
                    }
                    final sigma =
                        depth ? ui.lerpDouble(from.$1, to.$1, fraction)! : 0.0;
                    final scale = depth
                        ? ui.lerpDouble(1, widget.inactiveScale,
                            (value / (_depthStops.length - 1)).clamp(0.0, 1.0))!
                        : 1.0;
                    Widget faded = content;
                    if (sigma > .01) {
                      faded = ImageFiltered(
                        imageFilter:
                            ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                        child: faded,
                      );
                    }
                    return scale == 1
                        ? faded
                        : Transform.scale(
                            alignment: AlignmentDirectional.centerStart,
                            scale: scale,
                            child: faded,
                          );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class LyricSupplementText extends StatelessWidget {
  const LyricSupplementText(
      {super.key,
      required this.supplements,
      required this.style,
      required this.color});

  final List<LyricSupplement> supplements;
  final TextStyle style;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final tag = locale.toLanguageTag().toLowerCase();
    final base = locale.languageCode.toLowerCase();
    final selected = <LyricSupplementKind, (int, LyricSupplement)>{};
    for (final supplement in supplements) {
      final language = supplement.language?.toLowerCase();
      if (language == null || language.isEmpty) continue;
      final score =
          language == tag ? 2 : (language.split('-').first == base ? 1 : 0);
      if (score > (selected[supplement.kind]?.$1 ?? -1)) {
        selected[supplement.kind] = (score, supplement);
      }
    }
    final displayed = [
      for (final kind in LyricSupplementKind.values)
        if (selected[kind] case (_, final supplement))
          supplement
        else
          ...supplements.where((s) => s.kind == kind),
    ];
    final size = style.fontSize ?? 30;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final supplement in displayed)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              supplement.text,
              style: style.copyWith(
                color: color,
                fontSize: supplement.kind == LyricSupplementKind.pronunciation
                    ? (size * .46).clamp(12.0, 18.0)
                    : (size >= 36 ? 19.0 : 16.0),
                height: 1.3,
                fontWeight: supplement.kind == LyricSupplementKind.pronunciation
                    ? FontWeight.w400
                    : FontWeight.w500,
              ),
            ),
          ),
      ],
    );
  }
}

class _TimedLyricText extends StatefulWidget {
  const _TimedLyricText({
    required this.line,
    required this.clock,
    required this.nextStart,
    required this.sweepEnd,
    required this.style,
    required this.strut,
    required this.reducedMotion,
    required this.highContrast,
  });

  final ParsedLyric line;
  final ValueListenable<double> clock;
  final Duration? nextStart;
  final Duration? sweepEnd;
  final TextStyle style;
  final StrutStyle? strut;
  final bool reducedMotion;
  final bool highContrast;

  @override
  State<_TimedLyricText> createState() => _TimedLyricTextState();
}

class _TimedLyricTextState extends State<_TimedLyricText> {
  final _geometry = _LyricGeometry();

  @override
  void dispose() {
    _geometry.painter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final locale = Localizations.maybeLocaleOf(context);
    final textDefaults = DefaultTextStyle.of(context);
    final heightBehavior = textDefaults.textHeightBehavior ??
        DefaultTextHeightBehavior.maybeOf(context);
    final style =
        textDefaults.style.merge(widget.style).copyWith(inherit: false);
    return SizedBox(
      width: double.infinity,
      child: CustomPaint(
        foregroundPainter: _TimedLyricPainter(
          geometry: _geometry,
          line: widget.line,
          clock: widget.clock,
          bright: style,
          strut: widget.strut,
          direction: direction,
          scaler: scaler,
          locale: locale,
          heightBehavior: heightBehavior,
          nextStart: widget.nextStart,
          sweepEnd: widget.sweepEnd,
          reducedMotion: widget.reducedMotion,
        ),
        child: Text(
          widget.line.text,
          style: style.copyWith(
            color: PlayerColors.of(context)
                .ink
                .withValues(alpha: widget.highContrast ? 0.76 : 0.52),
          ),
          textDirection: direction,
          textAlign: TextAlign.start,
          textScaler: scaler,
          locale: locale,
          textHeightBehavior: heightBehavior,
          textWidthBasis: TextWidthBasis.parent,
          strutStyle: widget.strut,
        ),
      ),
    );
  }
}

class _LyricGeometry {
  final painter = TextPainter(textAlign: TextAlign.start);
  double? _width;
  ParsedLyric? _line;
  List<List<ui.TextBox>> wordBoxes = const [];
  List<List<Rect>> wordRects = const [];
  List<double> wordWidths = const [];

  void layout(double width, _TimedLyricPainter paint) {
    final span = TextSpan(text: paint.line.text, style: paint.bright);
    if (width == _width &&
        identical(paint.line, _line) &&
        painter.text == span &&
        painter.textScaler == paint.scaler &&
        painter.textDirection == paint.direction &&
        painter.locale == paint.locale &&
        painter.strutStyle == paint.strut &&
        painter.textHeightBehavior == paint.heightBehavior) {
      return;
    }
    _width = width;
    _line = paint.line;
    painter
      ..text = span
      ..textScaler = paint.scaler
      ..textDirection = paint.direction
      ..locale = paint.locale
      ..strutStyle = paint.strut
      ..textHeightBehavior = paint.heightBehavior
      ..layout(minWidth: width, maxWidth: width);
    wordBoxes = [
      if (paint.line.words.isEmpty)
        painter.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: paint.line.text.length),
          boxHeightStyle: ui.BoxHeightStyle.max,
        ),
      for (final word in paint.line.words)
        painter.getBoxesForSelection(
          TextSelection(baseOffset: word.textStart, extentOffset: word.textEnd),
          boxHeightStyle: ui.BoxHeightStyle.max,
        ),
    ];
    wordRects = [
      for (final boxes in wordBoxes) [
        for (final box in boxes) box.toRect(),
      ],
    ];
    wordWidths = [
      for (final boxes in wordBoxes)
        boxes.fold(0.0, (width, box) => width + box.right - box.left),
    ];
  }
}

class _TimedLyricPainter extends CustomPainter {
  _TimedLyricPainter({
    required this.geometry,
    required this.line,
    required this.clock,
    required this.bright,
    required this.strut,
    required this.direction,
    required this.scaler,
    required this.locale,
    required this.heightBehavior,
    required this.nextStart,
    required this.sweepEnd,
    required this.reducedMotion,
  }) : super(repaint: clock);

  final _LyricGeometry geometry;
  final ParsedLyric line;
  final ValueListenable<double> clock;
  final TextStyle bright;
  final StrutStyle? strut;
  final TextDirection direction;
  final TextScaler scaler;
  final Locale? locale;
  final TextHeightBehavior? heightBehavior;
  final Duration? nextStart;
  final Duration? sweepEnd;
  final bool reducedMotion;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    geometry.layout(size.width, this);
    final time = clock.value;
    final sung = Path();
    var hasSung = false;
    final partials = <_LyricPartialWipe>[];
    final lineOnly = line.words.isEmpty;
    for (var i = 0; i < geometry.wordRects.length; i++) {
      final word = lineOnly ? null : line.words[i];
      final start = (word?.start ?? line.start).inMicroseconds / 1000;
      if (time < start) break;
      final explicitEnd = lineOnly ? sweepEnd : word!.end;
      final limit = nextStart;
      final end = explicitEnd != null
          ? explicitEnd.inMicroseconds / 1000
          : math.min(start + 650,
              limit == null ? start + 650 : limit.inMicroseconds / 1000);
      final progress = reducedMotion || end <= start
          ? 1.0
          : ((time - start) / (end - start)).clamp(0.0, 1.0);
      var remaining = geometry.wordWidths[i] * progress;

      // Keep the paragraph shaped as a whole, including wrapped and bidi runs.
      for (var boxIndex = 0;
          boxIndex < geometry.wordRects[i].length;
          boxIndex++) {
        final rect = geometry.wordRects[i][boxIndex];
        if (rect.isEmpty) continue;
        final box = geometry.wordBoxes[i][boxIndex];
        if (progress == 1 || remaining >= rect.width) {
          sung.addRect(rect);
          hasSung = true;
        } else if (remaining > 0) {
          partials.add(_LyricPartialWipe(
            rect: rect,
            progress: remaining / rect.width,
            direction: box.direction,
          ));
        }
        remaining -= rect.width;
      }
    }
    if (!hasSung && partials.isEmpty) return;

    if (partials.isEmpty) {
      canvas.save();
      canvas.clipPath(sung);
      geometry.painter.paint(canvas, Offset.zero);
      canvas.restore();
      return;
    }

    // A normal line has one current partial word. Keep that common case to one
    // paragraph layer; overlapping timings use a separate combined mask layer.
    final visible = Path()..addPath(sung, Offset.zero);
    for (final partial in partials) {
      visible.addRect(partial.rect);
    }
    canvas.save();
    canvas.clipPath(visible);
    canvas.saveLayer(Offset.zero & size, Paint());
    geometry.painter.paint(canvas, Offset.zero);
    if (partials.length == 1) {
      final partial = partials.single;
      final rect = partial.rect;
      final rtl = partial.direction == TextDirection.rtl;
      final sign = rtl ? -1 : 1;
      final feather = math.min(10.0, rect.width * 0.28);
      final edge = (rtl ? rect.right : rect.left) +
          sign * (rect.width + feather) * partial.progress;
      canvas.save();
      canvas.clipRect(rect);
      canvas.drawRect(
        rect,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = ui.Gradient.linear(
            Offset(edge - sign * feather, rect.top),
            Offset(edge, rect.top),
            [Colors.white, Colors.transparent],
          ),
      );
      canvas.restore();
    } else {
      canvas.saveLayer(
        Offset.zero & size,
        Paint()..blendMode = BlendMode.dstIn,
      );
      if (hasSung) {
        canvas.drawPath(sung, Paint()..color = Colors.white);
      }
      for (final partial in partials) {
        final rect = partial.rect;
        final rtl = partial.direction == TextDirection.rtl;
        final sign = rtl ? -1 : 1;
        final feather = math.min(10.0, rect.width * 0.28);
        final edge = (rtl ? rect.right : rect.left) +
            sign * (rect.width + feather) * partial.progress;
        canvas.drawRect(
          rect,
          Paint()
            ..shader = ui.Gradient.linear(
              Offset(edge - sign * feather, rect.top),
              Offset(edge, rect.top),
              [Colors.white, Colors.transparent],
            ),
        );
      }
      canvas.restore();
    }
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TimedLyricPainter oldDelegate) => true;
}

class _LyricPartialWipe {
  const _LyricPartialWipe({
    required this.rect,
    required this.progress,
    required this.direction,
  });

  final Rect rect;
  final double progress;
  final TextDirection direction;
}

class LyricInterludeDots extends StatelessWidget {
  const LyricInterludeDots({
    super.key,
    required this.clock,
    required this.start,
    required this.end,
    required this.reducedMotion,
  });

  final ValueListenable<double> clock;
  final Duration start;
  final Duration end;
  final bool reducedMotion;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: CustomPaint(
          painter: _InterludePainter(clock, start, end, reducedMotion,
              Directionality.of(context), PlayerColors.of(context).ink),
          child: const SizedBox.expand(),
        ),
      );
}

class _InterludePainter extends CustomPainter {
  _InterludePainter(this.clock, this.start, this.end, this.reducedMotion,
      this.direction, this.ink)
      : super(repaint: clock);

  final ValueListenable<double> clock;
  final Duration start;
  final Duration end;
  final bool reducedMotion;
  final TextDirection direction;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final duration = (end - start).inMilliseconds;
    final elapsed =
        (clock.value - start.inMilliseconds).clamp(0.0, duration.toDouble());
    final fade = reducedMotion
        ? 1.0
        : (elapsed / 240).clamp(0.0, 1.0) *
            ((duration - elapsed) / 300).clamp(0.0, 1.0);
    final brush = Paint();
    for (var i = 0; i < 3; i++) {
      final progress = (elapsed * 3 / duration - i).clamp(0.0, 1.0);
      final pulse = reducedMotion
          ? 0.0
          : math.sin((elapsed - i * 190) * 2 * math.pi / 2100);
      final alpha = reducedMotion ? 0.85 : fade * (0.56 + progress * 0.36);
      final inset = 20.0 + i * 19;
      final x = direction == TextDirection.ltr ? inset : size.width - inset;
      canvas.drawCircle(Offset(x, size.height / 2), 5.5 + 0.8 * pulse,
          brush..color = ink.withValues(alpha: alpha));
    }
  }

  @override
  bool shouldRepaint(_InterludePainter oldDelegate) =>
      oldDelegate.start != start ||
      oldDelegate.end != end ||
      oldDelegate.reducedMotion != reducedMotion ||
      oldDelegate.direction != direction ||
      oldDelegate.ink != ink;
}
