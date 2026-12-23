import 'dart:async';

import 'package:Bloomee/services/player/system_media_volume.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'scrub_preview.dart';

class SystemVolumeEdge extends StatefulWidget {
  const SystemVolumeEdge({super.key, required this.edgeWidth});

  final double edgeWidth;

  @override
  State<SystemVolumeEdge> createState() => _SystemVolumeEdgeState();
}

class _VolumeSwipe {
  double displacement = 0;
  double? baseline;
  double? sent;
  bool ended = false;
  double? get target =>
      baseline == null ? null : (baseline! + displacement).clamp(0.0, 1.0);

  void move(double delta) => displacement += delta;

  void initialize(double level) {
    // Keep fractional drag movement even when the output has discrete steps.
    sent = level;
    baseline = level;
  }
}

class _SystemVolumeEdgeState extends State<SystemVolumeEdge> {
  static const _meterInset = 4.0;

  _VolumeSwipe? _swipe;
  bool _sending = false;
  double? _volume;
  Timer? _hide;
  late final AppLifecycleListener _lifecycle;
  Size? _size;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onInactive: _cancel);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    if ((_size != null && _size != size) ||
        ModalRoute.isCurrentOf(context) == false) _cancel();
    _size = size;
  }

  void _start() {
    _hide?.cancel();
    _swipe = _VolumeSwipe();
    unawaited(_sendLatest());
  }

  void _move(double delta) {
    _swipe?.move(delta);
    unawaited(_sendLatest());
  }

  void _end() {
    _swipe?.ended = true;
    unawaited(_sendLatest());
  }

  void _cancel() {
    final hadAnchor = _swipe?.baseline != null;
    _swipe = null;
    if (hadAnchor && mounted) setState(() {});
    _hideSoon();
  }

  void _hideSoon() {
    _hide?.cancel();
    if (_volume != null) {
      _hide = Timer(const Duration(milliseconds: 850), () => _show(null));
    }
  }

  void _show(double? value) {
    if (_volume != value) setState(() => _volume = value);
  }

  Future<void> _sendLatest() async {
    // One in-flight native call; the next write uses the newest finger position.
    if (_sending) return;
    _sending = true;
    try {
      while (mounted && _swipe != null) {
        final swipe = _swipe!;
        if (swipe.target == null) {
          final level = await SystemMediaVolume.read();
          if (!mounted || _swipe != swipe) continue;
          if (level == null) {
            _swipe = null;
            _show(null);
            break;
          }
          swipe.initialize(level);
          setState(() => _volume = level);
        }
        if (swipe.target == swipe.sent) {
          if (swipe.ended) _cancel();
          break;
        }
        final target = swipe.sent = swipe.target!;
        final level = await SystemMediaVolume.set(target);
        if (!mounted || _swipe != swipe) continue;
        if (level == null) _swipe = null;
        _show(level);
      }
    } finally {
      _sending = false;
    }
  }

  @override
  void dispose() {
    _hide?.cancel();
    _swipe = null;
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) => Stack(
          fit: StackFit.expand,
          children: [
            Positioned(
              top: 0,
              bottom: 0,
              right: 0,
              width: widget.edgeWidth,
              child: RawGestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                gestures: {
                  VolumeEdgeDragRecognizer:
                      GestureRecognizerFactoryWithHandlers<
                          VolumeEdgeDragRecognizer>(
                    () => VolumeEdgeDragRecognizer(debugOwner: this),
                    (recognizer) {
                      recognizer
                        ..onlyAcceptDragOnThreshold = true
                        ..dragStartBehavior = DragStartBehavior.down
                        ..gestureSettings =
                            MediaQuery.gestureSettingsOf(context)
                        ..allowStart = ((point) =>
                            volumeGestureStartAllowed(context, point))
                        ..onStart = ((_) => _start())
                        ..onUpdate = ((details) => _move(-details.delta.dy /
                            constraints.maxHeight.clamp(180.0, 360.0)))
                        ..onEnd = ((_) => _end())
                        ..onCancel = _cancel;
                    },
                  ),
                },
              ),
            ),
            if (_volume case final volume?)
              Positioned(
                top: _meterInset,
                right: 12 + MediaQuery.paddingOf(context).right,
                bottom: _meterInset,
                child: IgnorePointer(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: _VolumeMeter(
                        baseline: _swipe?.baseline,
                        level: volume,
                        availableHeight:
                            constraints.maxHeight - 2 * _meterInset,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
}

bool volumeGestureStartAllowed(BuildContext context, Offset point) {
  final media = MediaQuery.of(context);
  final safe = media.viewPadding;
  final gesture = media.systemGestureInsets;
  return point.dx <
          media.size.width -
              (safe.right > gesture.right ? safe.right : gesture.right) &&
      point.dy >= (safe.top > gesture.top ? safe.top : gesture.top) &&
      point.dy <
          media.size.height -
              (safe.bottom > gesture.bottom ? safe.bottom : gesture.bottom);
}

class VolumeEdgeDragRecognizer extends VerticalDragGestureRecognizer {
  VolumeEdgeDragRecognizer({super.debugOwner, bool touchOnly = true})
      : super(
            supportedDevices:
                touchOnly ? const {PointerDeviceKind.touch} : null);

  bool Function(Offset)? allowStart;

  int? _pointer;
  Offset _origin = Offset.zero;
  Offset _travel = Offset.zero;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      _pointer == null &&
      (allowStart?.call(event.position) ?? true) &&
      super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _pointer = event.pointer;
    _origin = event.position;
    _travel = Offset.zero;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) _travel = event.position - _origin;
    if (event is PointerCancelEvent && event.pointer == _pointer)
      onCancel?.call();
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
          PointerDeviceKind pointerDeviceKind, double? deviceTouchSlop) =>
      // Do not treat a mostly horizontal or system-edge swipe as volume.
      _travel.dy.abs() >= _travel.dx.abs() * 1.35 &&
      super.hasSufficientGlobalDistanceToAccept(
          pointerDeviceKind, deviceTouchSlop);

  @override
  void didStopTrackingLastPointer(int pointer) {
    _pointer = null;
    super.didStopTrackingLastPointer(pointer);
  }
}

class _VolumeMeter extends StatelessWidget {
  const _VolumeMeter(
      {required this.level, required this.availableHeight, this.baseline});

  final double level;
  final double availableHeight;
  final double? baseline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final percent = NumberFormat.decimalPercentPattern(
            locale: Localizations.localeOf(context).toLanguageTag())
        .format(level);
    return Material(
      key: const Key('system-volume-meter'),
      color: colors.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: SizedBox(
        width: 64,
        // Shorten the track first; the outer FittedBox is only a fallback
        // when there is not enough room for even the compact meter.
        height: availableHeight.clamp(120.0, 216.0),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              Icon(
                level == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                color: colors.onSurface,
                size: 24,
              ),
              const SizedBox(height: 4),
              Expanded(
                child: SizedBox(
                  width: 8,
                  child: ExcludeSemantics(
                    child: Stack(fit: StackFit.expand, children: [
                      RotatedBox(
                        quarterTurns: -1,
                        child: LinearProgressIndicator(
                          value: level,
                          color: colors.primary,
                          backgroundColor: colors.outline,
                          borderRadius: BorderRadius.circular(4),
                          trackGap: 0,
                          stopIndicatorRadius: 0,
                        ),
                      ),
                      if (baseline case final start?
                          when availableHeight >= 132)
                        CustomPaint(
                            painter: ScrubPositionTick(
                                fraction: start,
                                vertical: true,
                                color: colors.onSurface,
                                inset: 1)),
                    ]),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              SizedBox(
                width: 56,
                height: 24,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    percent,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colors.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
