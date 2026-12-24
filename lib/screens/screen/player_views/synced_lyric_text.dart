import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

class SyncedLyricLine extends StatefulWidget {
  static const horizontalPadding = 14.0;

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
    this.wordByWord = true,
    required this.onSeek,
    required this.onCopy,
    required this.copyHint,
  });

  final ParsedLyric line;
  final TextStyle textStyle;
  final ValueListenable<double> clock;
  final Duration? nextStart;
  final bool active;
  final int distance;
  final bool following;
  final bool reducedMotion;
  final bool highContrast;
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
    final browse = !widget.following || _hovered || _focused;
    final depth = !browse && !widget.reducedMotion && !widget.highContrast;
    final emphasis = widget.active
        ? 1.0
        : depth
            ? (0.69 - widget.distance * 0.065).clamp(0.44, 0.69)
            : 0.82;
    final timed =
        widget.active && widget.wordByWord && widget.line.words.isNotEmpty;
    final colors = PlayerColors.of(context);
    final supplements = widget.line.supplements.isEmpty
        ? null
        : LyricSupplementText(
            supplements: widget.line.supplements,
            style: widget.textStyle,
            color: widget.highContrast
                ? colors.ink
                : colors.ink
                    .withValues(alpha: widget.active || browse ? .92 : .84),
          );
    return Padding(
      // Each row contributes 14 px per edge; the active row adds 8 px.
      padding: EdgeInsets.symmetric(vertical: widget.active ? 12 : 4),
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
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: SyncedLyricLine.horizontalPadding, vertical: 10),
              child: TweenAnimationBuilder<double>(
                duration: widget.reducedMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 270),
                curve: Curves.easeOutCubic,
                tween: Tween(end: emphasis),
                child: supplements,
                builder: (context, value, companions) {
                  final sigma = depth && !widget.active
                      ? ((0.68 - value) * 6.25).clamp(0.0, 1.5)
                      : 0.0;
                  final text = timed
                      ? _TimedLyricText(
                          line: widget.line,
                          clock: widget.clock,
                          nextStart: widget.nextStart,
                          style: widget.textStyle,
                          brightness: value,
                          reducedMotion: widget.reducedMotion,
                          highContrast: widget.highContrast,
                        )
                      : Text(widget.line.text,
                          style: widget.textStyle.copyWith(
                            color: colors.ink.withValues(alpha: value),
                          ));
                  final original = ImageFiltered(
                    enabled: sigma > 0,
                    imageFilter:
                        ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                    child: Transform.scale(
                      alignment: AlignmentDirectional.centerStart,
                      scale: widget.reducedMotion ? 1 : 0.94 + 0.09 * value,
                      child: text,
                    ),
                  );
                  return companions == null
                      ? original
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [original, companions],
                        );
                },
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
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              supplement.text,
              style: style.copyWith(
                color: color,
                fontSize: math.max(
                    14.0,
                    size *
                        (supplement.kind == LyricSupplementKind.pronunciation
                            ? .50
                            : .56)),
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
    required this.style,
    required this.brightness,
    required this.reducedMotion,
    required this.highContrast,
  });

  final ParsedLyric line;
  final ValueListenable<double> clock;
  final Duration? nextStart;
  final TextStyle style;
  final double brightness;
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
          bright: style.copyWith(
              color: PlayerColors.of(context)
                  .ink
                  .withValues(alpha: widget.brightness)),
          direction: direction,
          scaler: scaler,
          locale: locale,
          heightBehavior: heightBehavior,
          nextStart: widget.nextStart,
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

  void layout(double width, _TimedLyricPainter paint) {
    final span = TextSpan(text: paint.line.text, style: paint.bright);
    if (width == _width &&
        identical(paint.line, _line) &&
        painter.text == span &&
        painter.textScaler == paint.scaler &&
        painter.textDirection == paint.direction &&
        painter.locale == paint.locale &&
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
      ..textHeightBehavior = paint.heightBehavior
      ..layout(minWidth: width, maxWidth: width);
    wordBoxes = [
      for (final word in paint.line.words)
        painter.getBoxesForSelection(
          TextSelection(baseOffset: word.textStart, extentOffset: word.textEnd),
          boxHeightStyle: ui.BoxHeightStyle.max,
        ),
    ];
  }
}

class _TimedLyricPainter extends CustomPainter {
  _TimedLyricPainter({
    required this.geometry,
    required this.line,
    required this.clock,
    required this.bright,
    required this.direction,
    required this.scaler,
    required this.locale,
    required this.heightBehavior,
    required this.nextStart,
    required this.reducedMotion,
  }) : super(repaint: clock);

  final _LyricGeometry geometry;
  final ParsedLyric line;
  final ValueListenable<double> clock;
  final TextStyle bright;
  final TextDirection direction;
  final TextScaler scaler;
  final Locale? locale;
  final TextHeightBehavior? heightBehavior;
  final Duration? nextStart;
  final bool reducedMotion;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    geometry.layout(size.width, this);
    final time = clock.value;
    final sung = Path();
    var hasSung = false;
    for (var i = 0; i < line.words.length; i++) {
      final word = line.words[i];
      final start = word.start.inMilliseconds;
      if (time < start) break;
      final end = word.end?.inMilliseconds ??
          math.min(start + 650, nextStart?.inMilliseconds ?? start + 650);
      final progress = reducedMotion || end <= start
          ? 1.0
          : ((time - start) / (end - start)).clamp(0.0, 1.0);
      final boxes = geometry.wordBoxes[i];
      var remaining =
          boxes.fold(0.0, (width, box) => width + box.right - box.left) *
              progress;

      // Keep the paragraph shaped as a whole, including wrapped and bidi runs.
      for (final box in boxes) {
        final rect = box.toRect();
        if (rect.isEmpty) continue;
        if (progress == 1 || remaining >= rect.width) {
          sung.addRect(rect);
          hasSung = true;
        } else if (remaining > 0) {
          _paintWipe(canvas, rect, remaining / rect.width, box.direction);
        }
        remaining -= rect.width;
      }
    }
    if (hasSung) {
      canvas.save();
      canvas.clipPath(sung);
      geometry.painter.paint(canvas, Offset.zero);
      canvas.restore();
    }
  }

  void _paintWipe(
      Canvas canvas, Rect rect, double progress, TextDirection direction) {
    final rtl = direction == TextDirection.rtl;
    final sign = rtl ? -1 : 1;
    final feather = math.min(10.0, rect.width * 0.28);
    final edge = (rtl ? rect.right : rect.left) +
        sign * (rect.width + feather) * progress;
    canvas.save();
    canvas.clipRect(rect);
    canvas.saveLayer(rect, Paint());
    geometry.painter.paint(canvas, Offset.zero);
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
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TimedLyricPainter oldDelegate) => true;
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
