import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/screens/widgets/player_lighting.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'interaction_motion.dart';
import 'scrub_preview.dart';

/// Defines the style of gradient generation
enum GradientStyle {
  /// Creates a lighter, airy start. Best for cool colors (Blue, Cyan, Green).
  /// Result: [Lighter/Brighter Version] -> [Base Color]
  lightAndBreezy,

  /// Creates a richer, deeper start. Best for warm colors (Pink, Red, Orange).
  /// Result: [Warmer/Vibrant Version] -> [Base Color]
  warmAndRich,
}

/// Utility class for generating aesthetic gradients from a single accent color
class GradientGenerator {
  GradientGenerator._();

  /// Generates a beautiful gradient pair [startColor, endColor] from a single accent color.
  ///
  /// [accentColor] - The base accent color to generate gradient from
  /// [style] - The generation style (lightAndBreezy or warmAndRich)
  static List<Color> fromAccentColor(
    Color accentColor, {
    GradientStyle style = GradientStyle.lightAndBreezy,
  }) {
    final HSLColor hsl = HSLColor.fromColor(accentColor);

    if (style == GradientStyle.warmAndRich) {
      // WARM & RICH MODE (Best for Pinks/Reds)
      // Instead of going lighter/whiter, we shift hue towards a warmer tone (orange/yellow direction)
      // and keep saturation high to avoid the "immature/pastel" look.

      double hueShift = 0.0;
      double lightnessAdjust = 0.0;
      double saturationAdjust = 0.0;

      if (hsl.hue >= 300 || hsl.hue <= 20) {
        // Pink/Red -> Shift towards Orange/Coral for that "Electric Watermelon" vibe
        // e.g. Pink (340) -> Orange-Red (10)
        hueShift = 25.0;
        lightnessAdjust = 0.05; // Only slightly lighter
        saturationAdjust = 0.1; // Boost saturation
      } else if (hsl.hue >= 20 && hsl.hue < 60) {
        // Orange/Yellow -> Shift towards Red
        hueShift = -15.0;
        lightnessAdjust = 0.05;
      } else {
        // Fallback for other colors in this mode
        hueShift = 10.0;
        lightnessAdjust = 0.1;
      }

      final double newHue = (hsl.hue + hueShift) % 360;
      final double newLightness =
          (hsl.lightness + lightnessAdjust).clamp(0.2, 0.85);
      final double newSaturation =
          (hsl.saturation + saturationAdjust).clamp(0.0, 1.0);

      final Color startColor = HSLColor.fromAHSL(
        1.0,
        newHue < 0 ? newHue + 360 : newHue,
        newSaturation,
        newLightness,
      ).toColor();

      // Make the end color slightly deeper for contrast
      final Color endColor = HSLColor.fromAHSL(
        1.0,
        hsl.hue,
        hsl.saturation,
        (hsl.lightness - 0.05).clamp(0.2, 0.8),
      ).toColor();

      return [startColor, endColor];
    } else {
      // LIGHT & BREEZY MODE (Best for Blues/Cyans)
      // Original logic: Lighter, more vibrant version for the left side

      const double lightnessBoost = 0.18;
      const double saturationBoost = 0.08;

      final double newLightness =
          (hsl.lightness + lightnessBoost).clamp(0.0, 0.85);
      final double newSaturation =
          (hsl.saturation + saturationBoost).clamp(0.0, 1.0);

      double hueShift = 0.0;
      if (hsl.hue >= 180 && hsl.hue < 240) {
        // Cyan to Blue - shift towards cyan for that beautiful sky effect
        hueShift = -10;
      } else if (hsl.hue >= 240 && hsl.hue < 300) {
        // Blue to Purple - shift towards lighter blue
        hueShift = -8;
      }

      final double newHue = (hsl.hue + hueShift) % 360;

      final Color startColor = HSLColor.fromAHSL(
        1.0,
        newHue < 0 ? newHue + 360 : newHue,
        newSaturation,
        newLightness,
      ).toColor();

      final Color endColor = HSLColor.fromAHSL(
        1.0,
        hsl.hue,
        (hsl.saturation + 0.05).clamp(0.0, 1.0),
        (hsl.lightness - 0.05).clamp(0.2, 0.8),
      ).toColor();

      return [startColor, endColor];
    }
  }

  /// Generates gradient with more control - produces a subtle, elegant gradient
  /// Perfect for music player progress bars
  static List<Color> elegantGradient(
    Color accentColor, {
    double intensity = 1.0, // 0.0 = subtle, 1.0 = normal, 2.0 = intense
  }) {
    final HSLColor hsl = HSLColor.fromColor(accentColor);

    // Calculate the light color - more white/bright mixed in
    final double lightLightness =
        (hsl.lightness + (0.25 * intensity)).clamp(0.0, 0.9);
    final double lightSaturation =
        (hsl.saturation - (0.1 * intensity)).clamp(0.3, 1.0);

    final Color lightColor = HSLColor.fromAHSL(
      1.0,
      hsl.hue,
      lightSaturation,
      lightLightness,
    ).toColor();

    return [lightColor, accentColor];
  }
}

/// A beautiful gradient progress bar widget for music players.
/// Features animated gradient transitions, custom thumb with inner colored circle,
/// and smooth, jank-free drag handling.
class GradientProgressBar extends StatefulWidget {
  /// Current progress position
  final Duration progress;

  /// Optional live position updates from the player. When provided, position
  /// ticks repaint the rail and re-render labels only when the shown second
  /// changes, instead of rebuilding the whole bar.
  final ValueListenable<Duration>? progressListenable;
  final ValueListenable<Duration>? bufferedListenable;
  final bool stableSideLabels;
  final bool windowsRail;

  /// Position just requested by the user, until playback reports it.
  final Duration? pendingPosition;

  /// Total duration
  final Duration total;

  /// Buffered position (optional)
  final Duration buffered;

  /// Callback when user seeks to a position
  final ValueChanged<Duration>? onSeek;

  /// Gradient colors for the active/playing state (left to right)
  final List<Color> activeGradientColors;

  /// Gradient colors for the inactive/paused state (left to right)
  final List<Color> inactiveGradientColors;

  /// Whether the player is currently playing
  final bool isPlaying;

  /// Height of the progress track
  final double trackHeight;

  /// Radius of the thumb
  final double thumbRadius;

  /// Whether to show time labels
  final bool showTimeLabels;

  /// Style for the time labels
  final TextStyle? timeLabelStyle;

  /// Optional control between the times in an above- or below-rail label row.
  final Widget? timeLabelCenter;

  /// Fraction of the label row that the center control may occupy.
  final double timeLabelCenterWidthFactor;

  /// Padding between time labels and the progress bar
  final double timeLabelPadding;

  /// Location of time labels
  final TimeLabelLocation timeLabelLocation;

  /// Color of the inactive/remaining track
  final Color? inactiveTrackColor;

  /// Color of the buffered track (will be derived from gradient if not set)
  final Color? bufferedTrackColor;

  /// Duration for the color transition animation
  final Duration animationDuration;

  /// Curve for the color transition animation
  final Curve animationCurve;
  final String? semanticLabel;
  final String? Function(Duration)? previewLyricAt;
  final bool understated;

  const GradientProgressBar({
    super.key,
    required this.progress,
    this.progressListenable,
    this.bufferedListenable,
    this.stableSideLabels = false,
    this.windowsRail = false,
    this.pendingPosition,
    required this.total,
    this.buffered = Duration.zero,
    this.onSeek,
    this.semanticLabel,
    this.previewLyricAt,
    this.understated = false,
    this.activeGradientColors = const [Color(0xFFFF6B8B), Color(0xFFFF2E63)],
    this.inactiveGradientColors = const [Colors.white, Color(0xFF0EA5E0)],
    this.isPlaying = true,
    this.trackHeight = 6.0,
    this.thumbRadius = 8.0,
    this.showTimeLabels = true,
    this.timeLabelStyle,
    this.timeLabelCenter,
    this.timeLabelCenterWidthFactor = .5,
    this.timeLabelPadding = 5.0,
    this.timeLabelLocation = TimeLabelLocation.above,
    this.inactiveTrackColor,
    this.bufferedTrackColor,
    this.animationDuration = const Duration(milliseconds: 300),
    this.animationCurve = Curves.easeInOut,
  });

  /// Factory constructor that auto-generates beautiful gradients from accent colors.
  /// Just pass your theme's accent colors and it will create aesthetic gradients automatically.
  ///
  /// [activeAccentColor] - The accent color for playing state (e.g., sky blue)
  /// [inactiveAccentColor] - The accent color for paused state (e.g., pink)
  /// [activeGradientStyle] - Style for active gradient (default: lightAndBreezy)
  /// [inactiveGradientStyle] - Style for inactive gradient (default: warmAndRich)
  factory GradientProgressBar.fromAccentColors({
    Key? key,
    required Duration progress,
    required Duration total,
    Duration buffered = Duration.zero,
    ValueChanged<Duration>? onSeek,
    required Color activeAccentColor,
    required Color inactiveAccentColor,
    GradientStyle activeGradientStyle = GradientStyle.lightAndBreezy,
    GradientStyle inactiveGradientStyle = GradientStyle.warmAndRich,
    bool isPlaying = true,
    double trackHeight = 6.0,
    double thumbRadius = 8.0,
    bool showTimeLabels = true,
    TextStyle? timeLabelStyle,
    double timeLabelPadding = 5.0,
    TimeLabelLocation timeLabelLocation = TimeLabelLocation.above,
    Color? inactiveTrackColor,
    Color? bufferedTrackColor,
    Duration animationDuration = const Duration(milliseconds: 300),
    Curve animationCurve = Curves.easeInOut,
  }) {
    return GradientProgressBar(
      key: key,
      progress: progress,
      total: total,
      buffered: buffered,
      onSeek: onSeek,
      activeGradientColors: GradientGenerator.fromAccentColor(activeAccentColor,
          style: activeGradientStyle),
      inactiveGradientColors: GradientGenerator.fromAccentColor(
          inactiveAccentColor,
          style: inactiveGradientStyle),
      isPlaying: isPlaying,
      trackHeight: trackHeight,
      thumbRadius: thumbRadius,
      showTimeLabels: showTimeLabels,
      timeLabelStyle: timeLabelStyle,
      timeLabelPadding: timeLabelPadding,
      timeLabelLocation: timeLabelLocation,
      inactiveTrackColor: inactiveTrackColor,
      bufferedTrackColor: bufferedTrackColor,
      animationDuration: animationDuration,
      animationCurve: animationCurve,
    );
  }

  @override
  State<GradientProgressBar> createState() => _GradientProgressBarState();
}

enum TimeLabelLocation { above, below, sides, none }

class _GradientProgressBarState extends State<GradientProgressBar>
    with SingleTickerProviderStateMixin {
  bool _isDragging = false;
  double _dragValue = 0.0;
  late AnimationController _animationController;
  late Animation<double> _colorAnimation;
  late final AppLifecycleListener _lifecycle;
  late final ValueNotifier<double> _ratio;
  int? _pointer;
  Size? _window;
  (TextStyle, TextScaler, TextDirection, int)? _timeWidthKey;
  double _timeWidth = 0;

  Duration get _rawProgress =>
      widget.progressListenable?.value ?? widget.progress;

  Duration get _rawBuffered =>
      widget.bufferedListenable?.value ?? widget.buffered;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onInactive: _cancelDrag);
    _animationController = AnimationController(
      vsync: this,
      duration: widget.animationDuration,
    );
    _colorAnimation = CurvedAnimation(
      parent: _animationController,
      curve: widget.animationCurve,
    );
    if (widget.isPlaying) {
      _animationController.value = 1.0;
    }
    _ratio = ValueNotifier(_progressRatio);
    widget.progressListenable?.addListener(_onLiveProgress);
  }

  void _onLiveProgress() {
    if (!mounted) return;
    _ratio.value = _progressRatio;
  }

  @override
  void didUpdateWidget(covariant GradientProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.progressListenable != widget.progressListenable) {
      oldWidget.progressListenable?.removeListener(_onLiveProgress);
      widget.progressListenable?.addListener(_onLiveProgress);
    }
    if (oldWidget.total != widget.total || widget.onSeek == null)
      _isDragging = false;
    if (oldWidget.isPlaying != widget.isPlaying) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _animationController.value = widget.isPlaying ? 1 : 0;
      } else if (widget.isPlaying) {
        _animationController.forward();
      } else {
        _animationController.reverse();
      }
    }
    if (oldWidget.animationDuration != widget.animationDuration) {
      _animationController.duration = widget.animationDuration;
    }
    if (oldWidget.progress != widget.progress ||
        oldWidget.pendingPosition != widget.pendingPosition ||
        oldWidget.total != widget.total ||
        oldWidget.progressListenable != widget.progressListenable) {
      _ratio.value = _progressRatio;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    if ((_window != null && _window != size) ||
        ModalRoute.isCurrentOf(context) == false) {
      _isDragging = false;
    }
    _window = size;
  }

  void _cancelDrag() {
    _pointer = null;
    if (_isDragging) {
      setState(() => _isDragging = false);
      _ratio.value = _progressRatio;
    }
  }

  @override
  void dispose() {
    widget.progressListenable?.removeListener(_onLiveProgress);
    _ratio.dispose();
    _lifecycle.dispose();
    (_colorAnimation as CurvedAnimation).dispose();
    _animationController.dispose();
    super.dispose();
  }

  double get _progressRatio {
    if (widget.total.inMilliseconds == 0) return 0.0;
    if (_isDragging) return _dragValue.clamp(0.0, 1.0);
    return (_displayProgress.inMilliseconds / widget.total.inMilliseconds)
        .clamp(0.0, 1.0);
  }

  double get _bufferedRatio {
    if (widget.total.inMilliseconds == 0) return 0.0;
    return (_rawBuffered.inMilliseconds / widget.total.inMilliseconds)
        .clamp(0.0, 1.0);
  }

  String _formatDuration(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  Duration get _displayProgress {
    if (_isDragging) {
      final ms = (_dragValue.clamp(0.0, 1.0) * widget.total.inMilliseconds)
          .round()
          .clamp(0, widget.total.inMilliseconds);
      return Duration(milliseconds: ms);
    }
    return widget.pendingPosition ?? _rawProgress;
  }

  void _handleDragStart(DragStartDetails details, BoxConstraints constraints) {
    if (widget.onSeek == null ||
        widget.total <= Duration.zero ||
        constraints.maxWidth <= 0) return;
    final trackWidth = constraints.maxWidth;
    final localX = details.localPosition.dx;
    final newValue = (localX / trackWidth).clamp(0.0, 1.0);

    setState(() {
      _isDragging = true;
      _dragValue = newValue;
    });
    _ratio.value = _progressRatio;
  }

  void _handleDragUpdate(
      DragUpdateDetails details, BoxConstraints constraints) {
    if (!_isDragging) return;

    final trackWidth = constraints.maxWidth;
    final localX = details.localPosition.dx;
    final newValue = (localX / trackWidth).clamp(0.0, 1.0);

    setState(() {
      _dragValue = newValue;
    });
    _ratio.value = _progressRatio;
  }

  void _handleDragEnd(DragEndDetails details) {
    if (!_isDragging) return;

    final seekPosition = Duration(
      milliseconds: (_dragValue.clamp(0.0, 1.0) * widget.total.inMilliseconds)
          .round()
          .clamp(0, widget.total.inMilliseconds),
    );
    setState(() {
      _isDragging = false;
    });
    _ratio.value = _progressRatio;
    widget.onSeek?.call(seekPosition);
  }

  void _handleTap(TapUpDetails details, BoxConstraints constraints) {
    if (widget.onSeek == null ||
        widget.total <= Duration.zero ||
        constraints.maxWidth <= 0) return;
    final trackWidth = constraints.maxWidth;
    final localX = details.localPosition.dx;
    final tapValue = (localX / trackWidth).clamp(0.0, 1.0);

    final seekPosition = Duration(
      milliseconds: (tapValue * widget.total.inMilliseconds)
          .round()
          .clamp(0, widget.total.inMilliseconds),
    );
    widget.onSeek?.call(seekPosition);
  }

  List<Color> _lerpColorList(List<Color> a, List<Color> b, double t) {
    if (a.length != b.length) return t < 0.5 ? a : b;
    return List.generate(
      a.length,
      (i) => Color.lerp(a[i], b[i], t) ?? a[i],
    );
  }

  double _sideLabelWidth(BuildContext context, TextStyle style) {
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final digits = widget.total.inMinutes.toString().length + 2;
    final resolved = DefaultTextStyle.of(context).style.merge(style);
    final key = (resolved, scaler, direction, digits);
    if (_timeWidthKey == key) return _timeWidth;
    final painter = TextPainter(textScaler: scaler, textDirection: direction);
    double measure(String text) {
      painter.text = TextSpan(text: text, style: resolved);
      painter.layout();
      return painter.width;
    }

    var numeral = 0.0;
    for (var i = 0; i < 10; i++) {
      numeral = math.max(numeral, measure('$i'));
    }
    _timeWidth = (digits * numeral + measure(':')).ceilToDouble() + 2;
    _timeWidthKey = key;
    painter.dispose();
    return _timeWidth;
  }

  @override
  Widget build(BuildContext context) {
    final defaultLabelStyle = widget.timeLabelStyle ??
        TextStyle(
          fontSize: 12,
          color: Colors.white.withValues(alpha: 0.7),
          fontWeight: FontWeight.w500,
        );

    Widget progressBar = LayoutBuilder(
      builder: (context, constraints) {
        return _buildProgressBar(constraints, defaultLabelStyle);
      },
    );

    if (widget.showTimeLabels) {
      switch (widget.timeLabelLocation) {
          case TimeLabelLocation.above:
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildLiveTimeLabels(defaultLabelStyle),
              SizedBox(height: widget.timeLabelPadding),
              progressBar,
            ],
          );
        case TimeLabelLocation.below:
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              progressBar,
              SizedBox(height: widget.timeLabelPadding),
              _buildLiveTimeLabels(defaultLabelStyle),
            ],
          );
        case TimeLabelLocation.sides:
          if (widget.stableSideLabels) {
            final desired = _sideLabelWidth(context, defaultLabelStyle);
            return LayoutBuilder(builder: (context, box) {
              final width = math.min(desired, box.maxWidth * .26);
              Widget labels(Duration live) {
                Widget label(Duration duration, TextAlign align) => SizedBox(
                      width: width,
                      child: Text(_formatDuration(duration),
                          style: defaultLabelStyle,
                          textAlign: align,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                    );
                return Row(children: [
                  label(widget.pendingPosition ?? live, TextAlign.start),
                  SizedBox(width: widget.timeLabelPadding),
                  Expanded(child: progressBar),
                  SizedBox(width: widget.timeLabelPadding),
                  label(widget.total, TextAlign.end),
                ]);
              }

              return _buildLiveLabels(labels);
            });
          }
          return Row(
            children: [
              _buildLiveLabel(defaultLabelStyle),
              SizedBox(width: widget.timeLabelPadding),
              Expanded(child: progressBar),
              SizedBox(width: widget.timeLabelPadding),
              Text(_formatDuration(widget.total), style: defaultLabelStyle),
            ],
          );
        case TimeLabelLocation.none:
          return progressBar;
      }
    }

    return progressBar;
  }

  Widget _buildLiveLabels(Widget Function(Duration live) builder) {
    final listenable = widget.progressListenable;
    if (listenable == null) return builder(_rawProgress);
    return ValueListenableBuilder<Duration>(
      valueListenable: listenable,
      builder: (context, live, _) => builder(live),
    );
  }

  Widget _buildLiveLabel(TextStyle style) => _buildLiveLabels(
        (live) => Text(
          _formatDuration(widget.pendingPosition ?? live),
          style: style,
        ),
      );

  Widget _buildLiveTimeLabels(TextStyle style) => _buildLiveLabels(
        (_) => _buildTimeLabelsRow(style),
      );

  Widget _buildTimeLabelsRow(TextStyle style) {
    final center = widget.timeLabelCenter;
    final fitTimes = center != null && widget.timeLabelCenterWidthFactor > .5;
    Widget time(Duration value, TextAlign alignment) {
      final text = Text(_formatDuration(value),
          style: style,
          textAlign: alignment,
          maxLines: 1,
          overflow: TextOverflow.ellipsis);
      final start = alignment == TextAlign.start;
      return ExcludeSemantics(
        child: fitTimes
            ? Padding(
                padding: EdgeInsetsDirectional.only(
                    start: start ? 0 : 4, end: start ? 4 : 0),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: start
                      ? AlignmentDirectional.centerStart
                      : AlignmentDirectional.centerEnd,
                  child: text,
                ),
              )
            : text,
      );
    }

    final elapsed = time(_displayProgress, TextAlign.start);
    final total = time(widget.total, TextAlign.end);
    if (center == null) {
      return Row(children: [Expanded(child: elapsed), Expanded(child: total)]);
    }
    return LayoutBuilder(builder: (context, constraints) {
      return Row(children: [
        Expanded(child: elapsed),
        ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: constraints.maxWidth * widget.timeLabelCenterWidthFactor,
          ),
          child: Center(widthFactor: 1, heightFactor: 1, child: center),
        ),
        Expanded(child: total),
      ]);
    });
  }

  Widget _buildProgressBar(BoxConstraints constraints, TextStyle labelStyle) {
    // Windows transport is a fixed control surface. Its progress ticks should
    // repaint only the rail, without a moving lighting sheen or halo that can
    // make adjacent controls look like they are vibrating.
    final ValueListenable<PlayerLightFrame>? lighting =
        widget.windowsRail ||
                (widget.understated && MediaQuery.highContrastOf(context))
            ? null
            : PlayerLighting.maybeOf(context);
    final tone = PlayerColors.of(context);
    final enabled = widget.onSeek != null && widget.total > Duration.zero;
    Duration shift(int seconds) => Duration(
        milliseconds: (_displayProgress.inMilliseconds + seconds * 1000)
            .clamp(0, widget.total.inMilliseconds));
    void adjust(int seconds) => widget.onSeek?.call(shift(seconds));
    return MotionBoundary(
        horizontal: true,
        vertical: true,
        child: Semantics(
            slider: true,
            enabled: enabled,
            label: widget.semanticLabel,
            value:
                '${_formatDuration(_displayProgress)} / ${_formatDuration(widget.total)}',
            increasedValue: enabled ? _formatDuration(shift(5)) : null,
            decreasedValue: enabled ? _formatDuration(shift(-5)) : null,
            onIncrease: enabled ? () => adjust(5) : null,
            onDecrease: enabled ? () => adjust(-5) : null,
            child: CallbackShortcuts(
                bindings: enabled
                    ? {
                        const SingleActivator(LogicalKeyboardKey.arrowRight):
                            () => adjust(5),
                        const SingleActivator(LogicalKeyboardKey.arrowLeft):
                            () => adjust(-5),
                      }
                    : {},
                child: Focus(
                    canRequestFocus: enabled,
                    child: Listener(
                        onPointerDown: (event) => _pointer ??= event.pointer,
                        onPointerUp: (event) {
                          if (_pointer == event.pointer) _pointer = null;
                        },
                        onPointerCancel: (event) {
                          if (_pointer == event.pointer) _cancelDrag();
                        },
                        child: RawGestureDetector(
                            behavior: HitTestBehavior.opaque,
                            excludeFromSemantics: true,
                            gestures: enabled
                                ? {
                                    _SeekDragRecognizer:
                                        GestureRecognizerFactoryWithHandlers<
                                            _SeekDragRecognizer>(
                                      _SeekDragRecognizer.new,
                                      (r) => r
                                        ..gestureSettings =
                                            MediaQuery.gestureSettingsOf(
                                                context)
                                        ..dragStartBehavior =
                                            DragStartBehavior.down
                                        ..onStart = ((details) =>
                                            _handleDragStart(
                                                details, constraints))
                                        ..onUpdate = ((details) =>
                                            _handleDragUpdate(
                                                details, constraints))
                                        ..onEnd = _handleDragEnd
                                        ..onCancel = _cancelDrag,
                                    ),
                                  }
                                : {},
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              excludeFromSemantics: true,
                              onTapUp: enabled
                                  ? (details) =>
                                      _handleTap(details, constraints)
                                  : null,
                              child: Container(
                                height:
                                    math.max(48.0, widget.thumbRadius * 2 + 16),
                                width: double.infinity,
                                color: Colors.transparent,
                                alignment: Alignment.center,
                                child: ScrubPreviewBadge(
                                    position:
                                        _isDragging ? _progressRatio : null,
                                    time: _formatDuration(_displayProgress),
                                    lyric: _isDragging
                                        ? widget.previewLyricAt
                                            ?.call(_displayProgress)
                                        : null,
                                    child: AnimatedBuilder(
                                      animation: _colorAnimation,
                                      builder: (context, child) {
                                        final currentGradient = _lerpColorList(
                                          widget.inactiveGradientColors,
                                          widget.activeGradientColors,
                                          _colorAnimation.value,
                                        );
                                        final currentThumbColor = Color.lerp(
                                          widget.inactiveGradientColors.last,
                                          widget.activeGradientColors.last,
                                          _colorAnimation.value,
                                        )!;
                                        final currentColor = Color.lerp(
                                          widget.inactiveGradientColors.last,
                                          widget.activeGradientColors.last,
                                          _colorAnimation.value,
                                        )!;
                                        final currentBufferedColor = Color.lerp(
                                          Colors.white.withValues(alpha: 0.1),
                                          currentColor.withValues(alpha: 0.02),
                                          0.08, // Mostly white with subtle color hint
                                        );

                                        final painter =
                                            _GradientProgressBarPainter(
                                          progressRatio: _ratio,
                                          bufferedRatio: _bufferedRatio,
                                          bufferedPosition:
                                              widget.bufferedListenable,
                                          total: widget.total,
                                          devicePixelRatio: MediaQuery
                                                  .maybeDevicePixelRatioOf(
                                                      context) ??
                                              1.0,
                                          gradientColors: currentGradient,
                                          thumbInnerColor: currentThumbColor,
                                          trackHeight: widget.trackHeight,
                                          thumbRadius: widget.thumbRadius,
                                          inactiveTrackColor:
                                              widget.inactiveTrackColor ??
                                                  const Color(0xFF252525),
                                          bufferedTrackColor:
                                              widget.bufferedTrackColor ??
                                                  currentBufferedColor!,
                                          isDragging: _isDragging,
                                          lightweight: widget.stableSideLabels,
                                          actualRatio: _isDragging &&
                                                  widget.total > Duration.zero
                                              ? widget.progress.inMicroseconds /
                                                  widget.total.inMicroseconds
                                              : null,
                                          lighting: lighting,
                                          tone: tone,
                                          understated: widget.understated,
                                        );
                                        final railHeight =
                                            widget.thumbRadius * 2 + 16;
                                        final paintWidth =
                                            constraints.maxWidth +
                                                _railGlowBleed * 2;
                                        final paintHeight =
                                            math.max(48.0, railHeight);
                                        return SizedBox(
                                          width: constraints.maxWidth,
                                          height: railHeight,
                                          child: OverflowBox(
                                            minWidth: paintWidth,
                                            maxWidth: paintWidth,
                                            minHeight: paintHeight,
                                            maxHeight: paintHeight,
                                            child: RepaintBoundary(
                                              child:
                                                  CustomPaint(painter: painter),
                                            ),
                                          ),
                                        );
                                      },
                                    )),
                              ),
                            )))))));
  }
}

class _SeekDragRecognizer extends HorizontalDragGestureRecognizer {
  int? _pointer;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      _pointer == null && super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _pointer = event.pointer;
    super.addAllowedPointer(event);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _pointer = null;
    super.didStopTrackingLastPointer(pointer);
  }
}

// Let light fade beyond the rail while keeping it inside the repaint boundary.
const _railGlowBleed = 24.0;

class _GradientProgressBarPainter extends CustomPainter {
  final ValueListenable<double> progressRatio;
  final double bufferedRatio;
  final ValueListenable<Duration>? bufferedPosition;
  final Duration total;
  final double devicePixelRatio;
  final List<Color> gradientColors;
  final Color thumbInnerColor;
  final double trackHeight;
  final double thumbRadius;
  final Color inactiveTrackColor;
  final Color bufferedTrackColor;
  final bool isDragging;
  final double? actualRatio;
  final ValueListenable<PlayerLightFrame>? lighting;
  final PlayerColors tone;
  final bool understated;
  final bool lightweight;

  _GradientProgressBarPainter({
    required this.progressRatio,
    required this.bufferedRatio,
    required this.bufferedPosition,
    required this.total,
    required this.gradientColors,
    required this.thumbInnerColor,
    required this.trackHeight,
    required this.thumbRadius,
    required this.inactiveTrackColor,
    required this.bufferedTrackColor,
    required this.isDragging,
    required this.actualRatio,
    required this.lighting,
    required this.tone,
    required this.understated,
    required this.lightweight,
    required this.devicePixelRatio,
  }) : super(
          repaint: Listenable.merge([
            if (lighting != null) lighting,
            progressRatio,
            if (bufferedPosition != null) bufferedPosition,
          ]),
        );

  @override
  void paint(Canvas canvas, Size paintSize) {
    final size = Size(paintSize.width - _railGlowBleed * 2, paintSize.height);
    if (size.isEmpty) return;
    canvas.save();
    canvas.translate(_railGlowBleed, 0);
    final double centerY = size.height / 2;
    final double trackTop = centerY - trackHeight / 2;
    final double trackBottom = centerY + trackHeight / 2;

    // Track spans the full width for visual alignment with other UI elements
    const double trackStartX = 0;
    final double trackEndX = size.width;
    final double trackWidth = trackEndX - trackStartX;

    // Thumb is constrained within bounds so it doesn't overflow
    final double thumbMinX = math.min(thumbRadius, size.width / 2);
    final double thumbMaxX = size.width - thumbMinX;
    final double thumbRange = thumbMaxX - thumbMinX;

    // Thumb position is constrained to stay within visible bounds and
    // snapped to a physical pixel so fractional display scales don't crawl.
    final double ratio = progressRatio.value.clamp(0.0, 1.0);
    final double thumbX =
        (((thumbMinX + thumbRange * ratio) * devicePixelRatio).round() /
                devicePixelRatio)
            .clamp(thumbMinX, thumbMaxX);
    final thumbCenter = Offset(thumbX, centerY);
    // Buffered position spans the full track width. Read the live value in
    // paint so buffer events repaint only this canvas, never the layout.
    final liveBuffered = bufferedPosition?.value ??
        (total > Duration.zero
            ? Duration(
                microseconds: (bufferedRatio * total.inMicroseconds).round())
            : Duration.zero);
    final liveBufferedRatio = total <= Duration.zero
        ? 0.0
        : (liveBuffered.inMicroseconds / total.inMicroseconds).clamp(0.0, 1.0);
    final double bufferedX = trackStartX + (trackWidth * liveBufferedRatio);
    final frame = lighting?.value;
    final thumb = frame?.rail.tip ?? thumbInnerColor;

    // 1. Draw inactive (background) track - full width
    final inactivePaint = Paint()
      ..color = inactiveTrackColor
      ..style = PaintingStyle.fill;

    final inactiveRect = RRect.fromRectAndRadius(
      Rect.fromLTRB(trackStartX, trackTop, trackEndX, trackBottom),
      Radius.circular(trackHeight / 2),
    );
    canvas.drawRRect(inactiveRect, inactivePaint);

    // 2. Draw buffered track
    if (liveBufferedRatio > 0 && bufferedX > trackStartX) {
      final bufferedPaint = Paint()
        ..color = bufferedTrackColor
        ..style = PaintingStyle.fill;

      final bufferedRect = RRect.fromRectAndRadius(
        Rect.fromLTRB(trackStartX, trackTop, bufferedX, trackBottom),
        Radius.circular(trackHeight / 2),
      );
      canvas.drawRRect(bufferedRect, bufferedPaint);
    }

    // 3. Draw active (progress) track with gradient
    if (ratio > 0) {
      // Active track ends at thumb center for smooth visual connection
      final extra = isDragging ? 1.0 : 0.0;
      final activeRect = Rect.fromLTRB(
          trackStartX, trackTop - extra, thumbX, trackBottom + extra);

      final played =
          RRect.fromRectAndRadius(activeRect, Radius.circular(trackHeight / 2));
      if (frame == null) {
        canvas.drawRRect(
          played,
          Paint()
            ..shader = LinearGradient(colors: gradientColors)
                .createShader(inactiveRect.outerRect),
        );
      } else {
        _paintLiquid(canvas, played, trackWidth, thumbCenter, frame);
      }
    }

    // 4. Feather the track light around the thumb without painting over labels.
    if (frame != null && ratio > 0) {
      final radius =
          math.min(centerY, thumbRadius * (isDragging ? 1.95 : 1.82));
      final intensity = (tone.light ? .36 : .48) *
          (isDragging ? 1.2 : 1.0) *
          _lightGain(frame);
      canvas.drawCircle(
        thumbCenter,
        radius,
        Paint()
          ..shader = ui.Gradient.radial(thumbCenter, radius, [
            thumb.withValues(alpha: intensity),
            thumb.withValues(alpha: intensity * .64),
            thumb.withValues(alpha: 0),
          ], const [
            0,
            .56,
            1
          ]),
      );
    } else if (isDragging && frame == null && !lightweight) {
      final glowPaint = Paint()
        ..color = thumbInnerColor.withValues(alpha: 0.15)
        ..style = PaintingStyle.fill
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
      canvas.drawCircle(thumbCenter, thumbRadius * 2, glowPaint);
    }

    // 5. Draw thumb shadow
    if (actualRatio case final actual?) {
      ScrubPositionTick(
              fraction: actual,
              color: tone.ink.withValues(alpha: .60),
              inset: thumbRadius)
          .paint(canvas, size);
    }
    if (!understated && !lightweight) {
      final shadowPaint = Paint()
        ..color = Colors.black.withValues(alpha: 0.3)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
      canvas.drawCircle(
          thumbCenter + const Offset(0, 1), thumbRadius, shadowPaint);
    }

    // 6. Draw white outer thumb
    final thumbOuterPaint = Paint()
      ..color = understated ? tone.ink : Colors.white
      ..style = PaintingStyle.fill;
    canvas.drawCircle(thumbCenter, thumbRadius, thumbOuterPaint);

    // 7. Draw colored inner thumb
    final thumbInnerPaint = Paint()
      ..color = thumb
      ..style = PaintingStyle.fill;
    canvas.drawCircle(
      thumbCenter,
      thumbRadius * 0.5,
      thumbInnerPaint,
    );
    canvas.restore();
  }

  double _lightGain(PlayerLightFrame frame) =>
      understated ? .20 + .45 * frame.motion : 1;

  void _paintLiquid(Canvas canvas, RRect played, double width,
      Offset thumbCenter, PlayerLightFrame frame) {
    final (:start, :middle, :tip) = frame.rail;
    final boost = isDragging ? 1.3 : 1.0;
    final lightGain = _lightGain(frame);
    final paint = Paint();
    final rect = played.outerRect;

    if (!lightweight) {
      canvas.drawRRect(
        played,
        paint
          ..color = start.withValues(
              alpha: (tone.light ? .46 : .58) * boost * lightGain)
          ..maskFilter =
              MaskFilter.blur(BlurStyle.normal, isDragging ? 5 : 4.6),
      );
    }
    // Keep the color ramp anchored to the rail when the played clip grows.
    canvas.drawRRect(
      played,
      paint
        ..maskFilter = null
        ..color = Colors.white
        ..shader = ui.Gradient.linear(
          rect.centerLeft,
          rect.centerLeft + Offset(width * .56, 0),
          [start, middle, tip],
          const [0, .53, 1],
        ),
    );

    // One broad, tinted highlight drifts on the shared player clock.
    final period = math.max(100.0, width * .54);
    final x = rect.left + (frame.railTime * 24 + period * .9) % period;
    final sheen = Color.lerp(middle, Colors.white, tone.light ? .12 : .52)!;
    final clear = sheen.withValues(alpha: 0);
    final alpha = (tone.light ? .38 : .49) * lightGain;
    paint.shader = ui.Gradient.linear(
        Offset(x, thumbCenter.dy),
        Offset(x + period, thumbCenter.dy),
        [
          clear,
          sheen.withValues(alpha: alpha * .36),
          sheen.withValues(alpha: alpha),
          sheen.withValues(alpha: alpha * .54),
          clear,
        ],
        const [0, .19, .43, .67, 1],
        TileMode.repeated);
    canvas.drawRRect(played, paint);

    // Keep the tip light concentric with the thumb glow, outside the fill clip.
    final radius = trackHeight * 3 * boost;
    paint
      ..shader = ui.Gradient.radial(thumbCenter, radius, [
        Color.lerp(tip, sheen, .48)!
            .withValues(alpha: (tone.light ? .34 : .46) * boost * lightGain),
        tip.withValues(alpha: .24 * boost * lightGain),
        tip.withValues(alpha: 0),
      ], const [
        0,
        .43,
        1
      ]);
    canvas.drawCircle(thumbCenter, radius, paint);
  }

  @override
  bool shouldRepaint(covariant _GradientProgressBarPainter oldDelegate) {
    return oldDelegate.progressRatio != progressRatio ||
        oldDelegate.bufferedRatio != bufferedRatio ||
        oldDelegate.bufferedPosition != bufferedPosition ||
        oldDelegate.total != total ||
        oldDelegate.devicePixelRatio != devicePixelRatio ||
        oldDelegate.isDragging != isDragging ||
        oldDelegate.actualRatio != actualRatio ||
        !listEquals(oldDelegate.gradientColors, gradientColors) ||
        oldDelegate.thumbInnerColor != thumbInnerColor ||
        oldDelegate.inactiveTrackColor != inactiveTrackColor ||
        oldDelegate.bufferedTrackColor != bufferedTrackColor ||
        oldDelegate.trackHeight != trackHeight ||
        oldDelegate.thumbRadius != thumbRadius ||
        oldDelegate.lighting != lighting ||
        oldDelegate.tone.light != tone.light ||
        oldDelegate.lightweight != lightweight ||
        oldDelegate.understated != understated;
  }
}

/// Pre-defined gradient presets for quick use
class ProgressBarGradients {
  ProgressBarGradients._();

  /// Iconic Play Pink - Hot pink gradient (for playing state)
  static const iconicPlayPink = [Color(0xFFFF6B8B), Color(0xFFFF2E63)];

  /// Sky Blue to White - For paused state
  static const skyBlueWhite = [Colors.white, Color(0xFF0EA5E0)];

  /// Electric Watermelon - Warm pink/red gradient
  static const electricWatermelon = [Color(0xFFFF512F), Color(0xFFDD2476)];

  /// Hot Magenta Glow - Deep magenta gradient
  static const hotMagentaGlow = [Color(0xFFFF4081), Color(0xFFF50057)];

  /// Vaporwave Sunset - Cyan to magenta aesthetic
  static const vaporwaveSunset = [Color(0xFF00C6FF), Color(0xFFFF00CC)];

  /// Cotton Candy Skies - Soft blue to pink
  static const cottonCandySkies = [Color(0xFF89F7FE), Color(0xFFF68084)];

  /// Cyber Twilight - Deep blue to neon red
  static const cyberTwilight = [Color(0xFF0072FF), Color(0xFFFF2E63)];

  /// Electric Bubblegum - Turquoise to shocking pink
  static const electricBubblegum = [Color(0xFF00DBDE), Color(0xFFFC00FF)];

  /// Malibu Drive - Light blue to salmon pink
  static const malibuDrive = [Color(0xFF43CBFF), Color(0xFFFF96F9)];

  /// Cyber Blue - Electric blue gradient
  static const cyberBlue = [Color(0xFF00F2FF), Color(0xFF007BFF)];

  /// Neon Lime - Green gradient (popular media-app style)
  static const neonLime = [Color(0xFF81FF8A), Color(0xFF1DB954)];

  /// Solar Flare - Yellow to orange gradient
  static const solarFlare = [Color(0xFFFFD200), Color(0xFFFF7B00)];
}
