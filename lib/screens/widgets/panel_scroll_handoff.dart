import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import 'interaction_motion.dart';

/// Transfers only active touch displacement past the top, never a fling.
class PanelScrollController extends ScrollController {
  PanelScrollController(
      {required this.startPanelDrag, required this.panelOffset});

  final MotionDrag? Function() startPanelDrag;
  final double Function() panelOffset;

  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics,
          ScrollContext context, ScrollPosition? oldPosition) =>
      _PanelPosition(
          physics: physics,
          context: context,
          oldPosition: oldPosition,
          controller: this,
          initialPixels: initialScrollOffset);
}

class _PanelPosition extends ScrollPositionWithSingleContext {
  _PanelPosition(
      {required super.physics,
      required super.context,
      super.oldPosition,
      super.initialPixels,
      required this.controller});

  final PanelScrollController controller;
  _PanelListDrag? _active;

  @override
  Drag drag(DragStartDetails details, VoidCallback dragCancelCallback) {
    final delegate = super.drag(details, () {
      _active?.abort();
      _active = null;
      dragCancelCallback();
    });
    if (details.kind != PointerDeviceKind.touch) return delegate;
    return _active = _PanelListDrag(this, delegate);
  }

  @override
  void applyUserOffset(double delta) {
    final active = _active;
    if (active == null) return super.applyUserOffset(delta);
    if (delta > 0) {
      final scroll = math.min(delta, math.max(0.0, pixels - minScrollExtent));
      if (scroll > 0) super.applyUserOffset(scroll);
      delta -= scroll;
      if (delta > 0 && active.movePanel(delta)) return;
    } else if (delta < 0 && active.panel != null) {
      final restore = math.min(-delta, controller.panelOffset());
      if (restore > 0) active.movePanel(-restore);
      delta += restore;
    }
    if (delta != 0) super.applyUserOffset(delta);
  }
}

class _PanelListDrag implements Drag {
  _PanelListDrag(this.position, this.delegate);
  final _PanelPosition position;
  final Drag delegate;
  MotionDrag? panel;
  VelocityTracker? _velocity;
  Duration? _time;
  double _moved = 0;

  bool movePanel(double delta) {
    final motion = panel ??= position.controller.startPanelDrag();
    if (motion == null) return false;
    _moved += delta;
    if (_time case final time?) {
      (_velocity ??= VelocityTracker.withKind(PointerDeviceKind.touch))
          .addPosition(time, Offset(0, _moved));
    }
    motion.move(delta);
    return true;
  }

  @override
  void update(DragUpdateDetails details) {
    _time = details.sourceTimeStamp;
    delegate.update(details);
  }

  @override
  void end(DragEndDetails details) {
    final drag = panel;
    final movedPanel = drag != null && position.controller.panelOffset() > 0;
    panel = null;
    position._active = null;
    final nativeVelocity = details.primaryVelocity ?? 0;
    final measured = _velocity?.getVelocity().pixelsPerSecond.dy ?? 0;
    // Flutter's release tracker also knows when the finger stopped moving.
    final velocity = nativeVelocity.sign == measured.sign
        ? measured.sign * math.min(nativeVelocity.abs(), measured.abs())
        : 0.0;
    drag?.release(velocity);
    delegate.end(movedPanel ? DragEndDetails(primaryVelocity: 0) : details);
  }

  void abort() {
    panel?.cancel();
    panel = null;
  }

  @override
  void cancel() {
    abort();
    position._active = null;
    delegate.cancel();
  }
}
