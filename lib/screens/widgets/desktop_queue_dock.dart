import 'package:flutter/material.dart';

/// Only the reveal window gets narrower. The queue's own layout always uses
/// the final width, so rows and their scroll offset survive the closing motion.
class DesktopQueueDock extends StatefulWidget {
  const DesktopQueueDock(
      {super.key,
      required this.open,
      required this.width,
      required this.primary,
      required this.queue,
      this.gap = 0,
      this.overlay = false,
      this.returnFocus});

  final bool open, overlay;
  final double width, gap;
  final Widget primary, queue;
  final FocusNode? returnFocus;

  @override
  State<DesktopQueueDock> createState() => _DesktopQueueDockState();
}

class _DesktopQueueDockState extends State<DesktopQueueDock>
    with SingleTickerProviderStateMixin {
  final _queueFocus = FocusScopeNode(debugLabel: 'Desktop queue');
  late final AnimationController _reveal;
  Size? _window;

  @override
  void initState() {
    super.initState();
    _reveal = AnimationController(
        vsync: this,
        value: widget.open ? 1 : 0,
        duration: const Duration(milliseconds: 255));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    if ((_window != null && _window != size) ||
        MediaQuery.disableAnimationsOf(context)) {
      _reveal.value = widget.open ? 1 : 0;
    }
    _window = size;
  }

  @override
  void didUpdateWidget(covariant DesktopQueueDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.open && !widget.open && _queueFocus.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !widget.open && widget.returnFocus?.context != null)
          widget.returnFocus?.requestFocus();
      });
    }
    if (oldWidget.width != widget.width ||
        oldWidget.overlay != widget.overlay ||
        widget.overlay ||
        MediaQuery.disableAnimationsOf(context)) {
      _reveal.value = widget.open ? 1 : 0;
    } else if (oldWidget.open != widget.open) {
      if (widget.open) {
        _reveal.forward();
      } else {
        _reveal.reverse();
      }
    }
  }

  @override
  void dispose() {
    _reveal.dispose();
    _queueFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _reveal,
        child: RepaintBoundary(
            child: FocusScope(node: _queueFocus, child: widget.queue)),
        builder: (context, queue) {
          final t = Curves.easeInOutCubic.transform(_reveal.value);
          return Stack(fit: StackFit.expand, children: [
            Padding(
                padding: EdgeInsetsDirectional.only(
                    end: widget.overlay ? 0 : (widget.width + widget.gap) * t),
                child: widget.primary),
            PositionedDirectional(
              end: 0,
              top: 0,
              bottom: 0,
              width: widget.width * t,
              child: ClipRect(
                  child: Offstage(
                offstage: t == 0,
                child: ExcludeSemantics(
                    excluding: !widget.open,
                    child: ExcludeFocus(
                      excluding: !widget.open,
                      child: IgnorePointer(
                          ignoring: !widget.open,
                          child: OverflowBox(
                            alignment: AlignmentDirectional.centerEnd,
                            minWidth: widget.width,
                            maxWidth: widget.width,
                            child: TickerMode(enabled: t > 0, child: queue!),
                          )),
                    )),
              )),
            ),
          ]);
        },
      );
}
