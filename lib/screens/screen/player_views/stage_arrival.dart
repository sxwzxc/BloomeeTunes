import 'package:flutter/material.dart';

/// Coordinates of the still-live origin. It is not a second canvas or a frame
/// capture, and it never owns playback or visualizer settings.
typedef StageArrival = ({Rect bounds, Size window, String trackId});

class StageArrivalCanvas extends StatefulWidget {
  const StageArrivalCanvas(
      {super.key, required this.arrival, required this.child});
  final StageArrival? arrival;
  final Widget child;

  @override
  State<StageArrivalCanvas> createState() => _StageArrivalCanvasState();
}

class _StageArrivalCanvasState extends State<StageArrivalCanvas> {
  final _viewport = GlobalKey();
  Rect? _target;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_target != null || widget.arrival == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _target != null) return;
      final render = _viewport.currentContext?.findRenderObject();
      if (render is RenderBox && render.hasSize && !render.size.isEmpty) {
        setState(
            () => _target = render.localToGlobal(Offset.zero) & render.size);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    final animation = route?.animation ?? const AlwaysStoppedAnimation(1.0);
    final arrival = widget.arrival;
    final eligible = arrival != null &&
        arrival.window == MediaQuery.sizeOf(context) &&
        !MediaQuery.disableAnimationsOf(context);
    return SizedBox.expand(
        key: _viewport,
        child: AnimatedBuilder(
          animation: animation,
          child: widget.child,
          builder: (context, child) {
            final target = _target;
            final moving = eligible &&
                animation.status == AnimationStatus.forward &&
                animation.value < 1;
            final rect = moving && target != null
                ? Rect.lerp(arrival.bounds, target,
                    Curves.easeOutCubic.transform(animation.value))!
                : target;
            return IgnorePointer(
                ignoring: moving,
                child: Transform.translate(
                  offset: rect == null || target == null
                      ? Offset.zero
                      : rect.topLeft - target.topLeft,
                  child: Transform.scale(
                      alignment: Alignment.topLeft,
                      scaleX: rect == null || target == null
                          ? 1
                          : rect.width / target.width,
                      scaleY: rect == null || target == null
                          ? 1
                          : rect.height / target.height,
                      child: child),
                ));
          },
        ));
  }
}

class StageArrivalControls extends StatelessWidget {
  const StageArrivalControls(
      {super.key, required this.enabled, required this.child});
  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final animation = ModalRoute.of(context)?.animation;
    if (!enabled ||
        animation == null ||
        MediaQuery.disableAnimationsOf(context)) return child;
    return AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (context, child) {
          final alpha = animation.status == AnimationStatus.forward
              ? ((animation.value - .70) / .30).clamp(0.0, 1.0)
              : 1.0;
          return IgnorePointer(
              ignoring: alpha < 1,
              child: ExcludeFocus(
                  excluding: alpha < 1,
                  child: ExcludeSemantics(
                      excluding: alpha < 1,
                      child: Opacity(opacity: alpha, child: child))));
        });
  }
}
