import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

enum MotionRule {
  detail(.35, 144),
  tab(.30, 120),
  panel(.28, 96),
  lyrics(.30, 80),
  track(.27, 80),
  remove(.50, double.infinity);

  const MotionRule(this.fraction, this.limit);
  final double fraction, limit;
  double threshold(double extent) => math.min(extent * fraction, limit);
}

class MotionDecision {
  MotionDecision(this.threshold, [this.distance = 0]);
  final double threshold;
  double distance;
  double? _retreatOrigin, _advanceOrigin;
  bool _reversed = false;

  void update(double next) {
    if (next < distance) {
      _advanceOrigin = null;
      _retreatOrigin ??= distance;
      _reversed |= _retreatOrigin! - next >=
          math.max(threshold * .35, _retreatOrigin! * .20);
    } else if (next > distance && _retreatOrigin != null) {
      _advanceOrigin ??= distance;
      if (next - _advanceOrigin! >= 12) {
        _retreatOrigin = _advanceOrigin = null;
        _reversed = false;
      }
    }
    distance = next;
  }

  bool completes(double velocity, {bool fling = true}) {
    if (threshold <= 0 || distance <= 0 || _reversed) return false;
    if (velocity <= -500 && (_retreatOrigin ?? distance) - distance >= 12) {
      return false;
    }
    if (distance >= threshold) return true;
    return fling &&
        velocity >= 500 &&
        distance >= threshold * .30 &&
        distance + math.min(velocity * .14, threshold * .70) >= threshold;
  }
}

class MotionDrag {
  const MotionDrag(this.move, this.release, this.cancel);
  final ValueChanged<double> move;
  final ValueChanged<double> release;
  final VoidCallback cancel;
}

class ReorderSnapshot<T> {
  List<T>? _order;
  int? _index;

  void begin(int index, Iterable<T> order) {
    _index = index;
    _order = order.toList(growable: false);
  }

  bool matches(Iterable<T> order) =>
      _order == null || listEquals(_order, order.toList());

  bool accept(int index, Iterable<T> order) {
    final valid = _index == index && matches(order);
    cancel();
    return valid;
  }

  void cancel() {
    _index = null;
    _order = null;
  }
}

/// The composited position can change without changing the confirmed endpoint.
class MotionPosition extends ChangeNotifier {
  MotionPosition(TickerProvider vsync, {double initial = 0})
      : _animation =
            AnimationController.unbounded(vsync: vsync, value: initial) {
    _animation.addListener(notifyListeners);
  }

  final AnimationController _animation;
  int _generation = 0;
  double get value => _animation.value;
  bool get settling => _animation.isAnimating;

  void reset(double position) {
    _generation++;
    _animation.value = position;
  }

  MotionDrag drag(
      {required double source,
      required double target,
      required double direction,
      required MotionRule rule,
      required bool reduced,
      required VoidCallback commit,
      bool Function()? valid,
      VoidCallback? restored}) {
    _animation.stop();
    final generation = ++_generation;
    final span = target - source;
    final extent = span.abs();
    var distance = span == 0 ? 0.0 : ((value - source) / span) * extent;
    final decision = MotionDecision(rule.threshold(extent), distance);
    void finish(bool complete, double velocity) {
      if (generation != _generation) return;
      settle(complete ? target : source,
          reduced: reduced,
          velocity: span.sign * direction * velocity,
          onDone: complete
              ? () {
                  if (valid?.call() ?? true) {
                    commit();
                  } else {
                    reset(source);
                    restored?.call();
                  }
                }
              : restored);
    }

    return MotionDrag((delta) {
      if (generation != _generation) return;
      distance = (distance + direction * delta).clamp(0.0, extent);
      decision.update(distance);
      _animation.value = source + span.sign * distance;
    },
        (velocity) => finish(
            (valid?.call() ?? true) &&
                decision.completes(velocity * direction,
                    fling: rule != MotionRule.remove),
            velocity),
        () => finish(false, 0));
  }

  void settle(double end,
      {required bool reduced, double velocity = 0, VoidCallback? onDone}) {
    final generation = ++_generation;
    _animation.stop();
    final remaining = end - value;
    if (reduced || remaining.abs() < .5) {
      _animation.value = end;
      onDone?.call();
      return;
    }
    final speed = math.max(0.0, velocity * remaining.sign);
    final time = ((.065 + .29 * (1 - math.exp(-remaining.abs() / 220))) /
            (1 + speed / 1050))
        .clamp(.060, .350);
    final slope = (speed * time / remaining.abs()).clamp(0.0, 3.0);
    _animation
        .animateTo(end,
            duration: Duration(microseconds: (time * 1000000).round()),
            curve: _SettleCurve(slope))
        .whenCompleteOrCancel(() {
      if (generation == _generation && _animation.value == end) onDone?.call();
    });
  }

  @override
  void dispose() {
    _generation++;
    _animation.dispose();
    super.dispose();
  }
}

class _SettleCurve extends Curve {
  const _SettleCurve(this.slope);
  final double slope;

  @override
  double transformInternal(double t) =>
      t * t * (3 - 2 * t) + slope * t * (1 - t) * (1 - t);
}

bool get mobileMotionPlatform =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

bool get desktopMotionPlatform =>
    !kIsWeb &&
    switch (defaultTargetPlatform) {
      TargetPlatform.windows ||
      TargetPlatform.linux ||
      TargetPlatform.macOS =>
        true,
      _ => false,
    };

bool motionStartAllowed(BuildContext context, Offset position) {
  final media = MediaQuery.of(context);
  final insets = media.systemGestureInsets;
  final safe = media.viewPadding;
  return position.dx >= math.max(24.0, math.max(insets.left, safe.left)) &&
      position.dx <
          media.size.width -
              math.max(24.0, math.max(insets.right, safe.right)) &&
      position.dy >= math.max(insets.top, safe.top) &&
      position.dy < media.size.height - math.max(insets.bottom, safe.bottom);
}

typedef MotionStart = MotionDrag? Function(Axis axis, double delta);

class MotionBoundary extends StatelessWidget {
  const MotionBoundary(
      {super.key,
      required this.child,
      this.horizontal = false,
      this.vertical = false,
      this.enabled = true});
  final Widget child;
  final bool horizontal, vertical, enabled;

  @override
  Widget build(BuildContext context) => MotionRegion(
        horizontal: horizontal,
        vertical: vertical,
        enabled: enabled && mobileMotionPlatform,
        behavior: HitTestBehavior.translucent,
        start: (_, __) => null,
        child: child,
      );
}

/// Child controls enter Flutter's arena before the enclosing surface.
class MotionRegion extends StatelessWidget {
  const MotionRegion(
      {super.key,
      required this.child,
      required this.start,
      this.horizontal = false,
      this.vertical = false,
      this.enabled = true,
      this.axisOnHold,
      this.hold,
      this.canStart,
      this.positionAllowed,
      this.direction,
      this.behavior = HitTestBehavior.deferToChild});

  final Widget child;
  final MotionStart start;
  final bool horizontal, vertical, enabled;
  final Axis? axisOnHold;
  final MotionDrag? Function()? hold;
  final bool Function()? canStart;
  final bool Function(Offset)? positionAllowed;
  final bool Function(Axis, double)? direction;
  final HitTestBehavior behavior;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return RawGestureDetector(
      behavior: behavior,
      excludeFromSemantics: true,
      gestures: {
        _MotionRecognizer:
            GestureRecognizerFactoryWithHandlers<_MotionRecognizer>(
          _MotionRecognizer.new,
          (r) => r
            ..gestureSettings = MediaQuery.gestureSettingsOf(context)
            ..allow = ((position) =>
                motionStartAllowed(context, position) &&
                (canStart?.call() ?? true) &&
                (positionAllowed?.call(position) ?? true))
            ..horizontal = horizontal
            ..vertical = vertical
            ..axisOnHold = axisOnHold
            ..hold = hold
            ..direction = direction
            ..start = start,
        ),
      },
      child: child,
    );
  }
}

class _MotionRecognizer extends OneSequenceGestureRecognizer {
  _MotionRecognizer()
      : super(supportedDevices: const {PointerDeviceKind.touch});

  late bool Function(Offset) allow;
  late MotionStart start;
  bool horizontal = false, vertical = false;
  Axis? axisOnHold;
  MotionDrag? Function()? hold;
  bool Function(Axis, double)? direction;
  int? _pointer;
  bool _won = false;
  Axis? _axis;
  MotionDrag? _drag;
  Offset _distance = Offset.zero;
  VelocityTracker? _tracker;
  Duration? _lastMove;

  @override
  String get debugDescription => 'interaction motion';

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      _pointer == null &&
      allow(event.position) &&
      super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _pointer = event.pointer;
    _tracker = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
    _drag = hold?.call();
    if (_drag != null) {
      _axis = axisOnHold;
      resolve(GestureDisposition.accepted);
    }
  }

  double _onAxis(Offset delta) =>
      _axis == Axis.horizontal ? delta.dx : delta.dy;

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _pointer) return;
    if (event is PointerMoveEvent) {
      _tracker?.addPosition(event.timeStamp, event.position);
      _lastMove = event.timeStamp;
      if (_axis != null) {
        if (_won) _drag?.move(_onAxis(event.delta));
        return;
      }
      _distance += event.delta;
      final x = _distance.dx.abs(), y = _distance.dy.abs();
      if (math.max(x, y) <= computeHitSlop(event.kind, gestureSettings)) return;
      final axis = x >= y * 1.35
          ? Axis.horizontal
          : y >= x * 1.35
              ? Axis.vertical
              : null;
      if (axis == null) return;
      final delta = axis == Axis.horizontal ? _distance.dx : _distance.dy;
      if (!(axis == Axis.horizontal ? horizontal : vertical) ||
          direction?.call(axis, delta) == false) {
        resolve(GestureDisposition.rejected);
        _finish(event.pointer, cancel: true);
        return;
      }
      _axis = axis;
      if (_won) {
        _begin();
      } else {
        resolve(GestureDisposition.accepted);
      }
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      final stale = _lastMove == null ||
          event.timeStamp - _lastMove! >= const Duration(milliseconds: 100);
      final velocity =
          stale ? 0.0 : _onAxis(_tracker!.getVelocity().pixelsPerSecond);
      final cancel = event is PointerCancelEvent || !_won;
      if (cancel || _axis == null) resolve(GestureDisposition.rejected);
      _finish(event.pointer, cancel: cancel, velocity: velocity);
    }
  }

  void _begin() {
    if (_axis == null || _drag != null) return;
    final delta = _onAxis(_distance);
    _drag = start(_axis!, delta);
    _drag?.move(delta);
    _distance = Offset.zero;
  }

  @override
  void acceptGesture(int pointer) {
    if (_pointer != pointer) return;
    _won = true;
    _begin();
  }

  @override
  void rejectGesture(int pointer) => _finish(pointer, cancel: true);

  void _finish(int pointer, {required bool cancel, double velocity = 0}) {
    if (_pointer != pointer) return;
    final drag = _drag;
    _drag = null;
    _pointer = null;
    _won = false;
    _axis = null;
    _distance = Offset.zero;
    _lastMove = null;
    _tracker = null;
    stopTrackingPointer(pointer);
    if (cancel) {
      drag?.cancel();
    } else {
      drag?.release(velocity);
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void dispose() {
    _drag = null;
    _pointer = null;
    super.dispose();
  }
}
