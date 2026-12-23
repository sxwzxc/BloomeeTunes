import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../screens/widgets/interaction_motion.dart';

class DirectBackPage<T> extends Page<T> {
  const DirectBackPage({required this.child, super.key, super.name});
  final Widget child;

  @override
  Route<T> createRoute(BuildContext context) => DirectBackRoute<T>(
        builder: (_) => child,
        settings: this,
      );
}

/// Adds an interior touch return without replacing the platform's edge return.
class DirectBackRoute<T> extends MaterialPageRoute<T> {
  DirectBackRoute(
      {required super.builder,
      super.settings,
      super.allowSnapshotting,
      this.bodyGesture = true,
      this.backDirection,
      this.instantEntrance = false,
      this.decoratedEntrance = false});

  final bool bodyGesture;
  final double? backDirection;
  final bool instantEntrance;
  final bool decoratedEntrance;
  late final MotionPosition _position;
  bool _preview = false;
  bool _committing = false;
  double _direction = 1;
  double _width = 0;

  @override
  Duration get transitionDuration =>
      instantEntrance ? Duration.zero : super.transitionDuration;

  @override
  Duration get reverseTransitionDuration =>
      _committing ? Duration.zero : super.reverseTransitionDuration;

  @override
  void install() {
    super.install();
    _position = MotionPosition(navigator!);
  }

  bool get _eligible =>
      isCurrent &&
      !isFirst &&
      !willHandlePopInternally &&
      super.popDisposition == RoutePopDisposition.pop &&
      !popGestureInProgress &&
      animation?.isCompleted == true;

  @override
  RoutePopDisposition get popDisposition => _preview && !_committing
      ? RoutePopDisposition.doNotPop
      : super.popDisposition;

  double directionOf(BuildContext context) =>
      backDirection ??
      (Directionality.of(context) == TextDirection.ltr ? 1 : -1);

  MotionDrag? beginBack(BuildContext context, double direction) {
    if (!_eligible ||
        direction.sign != directionOf(context) ||
        MediaQuery.viewInsetsOf(context).bottom > 0) return null;
    _width = MediaQuery.sizeOf(context).width;
    if (_width <= 0) return null;
    _direction = direction.sign;
    if (!_preview) {
      _preview = true;
      overlayEntries.first.opaque = false;
    }
    return _position.drag(
        source: 0,
        target: _width,
        direction: _direction,
        rule: backDirection == null ? MotionRule.detail : MotionRule.lyrics,
        reduced: MediaQuery.disableAnimationsOf(context),
        valid: () => _eligible,
        restored: cancelPreview,
        commit: () {
          _committing = true;
          navigator!.pop<T>();
        });
  }

  void cancelPreview() {
    if (!_preview || _committing) return;
    _preview = false;
    _position.reset(0);
    if (animation?.isCompleted == true && overlayEntries.isNotEmpty) {
      overlayEntries.first.opaque = opaque;
    }
  }

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    super.didChangeNext(nextRoute);
    if (nextRoute != null) cancelPreview();
  }

  @override
  void onPopInvokedWithResult(bool didPop, T? result) {
    if (!didPop && _preview && !_committing) {
      cancelPreview();
      return;
    }
    super.onPopInvokedWithResult(didPop, result);
  }

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    final route = super.buildTransitions(
        context,
        decoratedEntrance ? _EntranceOnCanvas(animation) : animation,
        secondaryAnimation,
        child);
    return _DirectBackSurface(
        route: this,
        child: ClipRect(
            child: ListenableBuilder(
          listenable: _position,
          child: bodyGesture
              ? MotionRegion(
                  horizontal: true,
                  enabled: mobileMotionPlatform,
                  canStart: () => _eligible && !_preview,
                  direction: (_, delta) => delta.sign == directionOf(context),
                  start: (_, delta) => beginBack(context, delta),
                  child: route,
                )
              : route,
          builder: (context, content) => Stack(fit: StackFit.expand, children: [
            Transform.translate(
                offset: Offset(_direction * _position.value, 0),
                child: content),
            if (_preview && !_committing)
              Positioned.fill(
                  child: MotionRegion(
                horizontal: true,
                axisOnHold: Axis.horizontal,
                hold: () =>
                    _position.settling ? beginBack(context, _direction) : null,
                start: (_, __) => null,
                behavior: HitTestBehavior.opaque,
                child: const SizedBox.expand(),
              )),
          ]),
        )));
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }
}

class _EntranceOnCanvas extends Animation<double>
    with AnimationWithParentMixin<double> {
  const _EntranceOnCanvas(this.parent);
  @override
  final Animation<double> parent;
  @override
  double get value =>
      parent.status == AnimationStatus.forward ? 1 : parent.value;
}

class _DirectBackSurface extends StatefulWidget {
  const _DirectBackSurface({required this.route, required this.child});
  final DirectBackRoute<dynamic> route;
  final Widget child;

  @override
  State<_DirectBackSurface> createState() => _DirectBackSurfaceState();
}

class _DirectBackSurfaceState extends State<_DirectBackSurface> {
  late final AppLifecycleListener _lifecycle;
  Size? _size;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onInactive: widget.route.cancelPreview);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    if ((_size != null && _size != size) ||
        MediaQuery.viewInsetsOf(context).bottom > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.route.cancelPreview();
      });
    }
    _size = size;
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(bindings: {
        const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false):
            () {
          if (widget.route.isCurrent) widget.route.navigator?.maybePop();
        },
      }, child: widget.child);

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }
}
