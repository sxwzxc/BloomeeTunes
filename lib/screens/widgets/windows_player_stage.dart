import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import 'player_view_activity.dart';

/// The transport is outside this stage. Each slot stays mounted as the
/// presentation changes, so the queue and lyrics keep their scroll state.
class WindowsPlayerStage extends StatefulWidget {
  const WindowsPlayerStage({
    super.key,
    required this.artwork,
    required this.metadata,
    required this.lyrics,
    required this.queue,
    required this.lyricsOpen,
    required this.queueOpen,
    required this.onCloseQueue,
    required this.queueTrigger,
    this.visualizer,
  });

  final Widget artwork, metadata, lyrics, queue;
  final Widget? visualizer;
  final bool lyricsOpen, queueOpen;
  final VoidCallback onCloseQueue;
  final FocusNode queueTrigger;

  @override
  State<WindowsPlayerStage> createState() => _WindowsPlayerStageState();
}

class _WindowsPlayerStageState extends State<WindowsPlayerStage>
    with TickerProviderStateMixin {
  static const _duration = Duration(milliseconds: 380);
  final _queueFocus = FocusScopeNode(debugLabel: 'Windows player queue');
  late final _lyrics = _controller(widget.lyricsOpen);
  late final _queue = _controller(widget.queueOpen);
  late final _motion = Listenable.merge([_lyrics, _queue]);
  Size? _window;
  bool _active = true;
  bool _reduced = false;

  AnimationController _controller(bool shown) => AnimationController(
      vsync: this, duration: _duration, value: shown ? 1 : 0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    _active = PlayerViewActivity.canUpdate(context);
    _reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduced || !_active || (_window != null && _window != size)) {
      _lyrics.value = widget.lyricsOpen ? 1 : 0;
      _queue.value = widget.queueOpen ? 1 : 0;
    }
    _window = size;
  }

  @override
  void didUpdateWidget(covariant WindowsPlayerStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.lyricsOpen != oldWidget.lyricsOpen) {
      _settle(_lyrics, widget.lyricsOpen);
    }
    if (widget.queueOpen != oldWidget.queueOpen) {
      _settle(_queue, widget.queueOpen);
      if (!widget.queueOpen && _queueFocus.hasFocus) {
        widget.queueTrigger.requestFocus();
      }
    }
  }

  void _settle(AnimationController controller, bool shown) {
    final target = shown ? 1.0 : 0.0;
    if (_reduced || !_active) {
      controller.value = target;
    } else {
      controller.animateTo(target, curve: Curves.easeOutCubic);
    }
  }

  @override
  void dispose() {
    _lyrics.dispose();
    _queue.dispose();
    _queueFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = MediaQuery.textScalerOf(context);
    final infoHeight =
        math.max(56.0, (text.scale(22) + text.scale(15)) * 1.5 + 8);
    return LayoutBuilder(builder: (context, constraints) {
      final w = constraints.maxWidth;
      final h = constraints.maxHeight;
      final narrow = w < 820;
      final dock = w >= 1100;
      final gutter = narrow ? 16.0 : 24.0;
      const drawerInset = 20.0;
      final drawer = math.min(w * .92, (w * .28).clamp(280.0, 380.0));
      final overlay = !dock && widget.queueOpen;
      final lyricsActive = widget.lyricsOpen && !overlay;
      final docked = dock && widget.queueOpen;
      // Rewrap lyrics once at the destination width, not on every slide frame.
      final lyricsWidth = narrow
          ? w
          : w * (docked ? .70 : .58) -
              (docked ? drawer + drawerInset + 12 : 0) -
              8;
      final lyrics = RepaintBoundary(
        child: PlayerViewActivity(
            active: _active && lyricsActive, child: widget.lyrics),
      );
      final queue = RepaintBoundary(
        child: FocusScope(node: _queueFocus, child: widget.queue),
      );

      return ListenableBuilder(
        listenable: _motion,
        builder: (context, _) {
          final l = _lyrics.value;
          final q = _queue.value;
          final dockProgress = dock ? q : 0.0;
          final available = w - (drawer + drawerInset + 12) * dockProgress;
          final hasStrip = widget.visualizer != null;
          final base = math.min(360.0, math.min(w * .24, h * .44));
          final splitWidth = w * lerpDouble(.42, .30, dockProgress)!;
          final closed = _media(available, h, base * 1.2, infoHeight, gutter,
              centered: true, hasStrip: hasStrip);
          final open = narrow
              ? _compactMedia(w, h, infoHeight, hasStrip, gutter)
              : _media(splitWidth, h, base * lerpDouble(1, .83, dockProgress)!,
                  infoHeight, gutter,
                  centered: false, hasStrip: hasStrip);
          final art = Rect.lerp(closed.art, open.art, l)!;
          final info = Rect.lerp(closed.info, open.info, l)!;
          final strip = Rect.lerp(closed.strip, open.strip, l)!;
          final lyricsTop = math.min(h, narrow ? open.strip.bottom + 12 : 12.0);
          final lyricsStart = narrow ? 0.0 : splitWidth;
          final lyricsEnd = narrow ? w : available - 8;
          final lyricsHeight = math.max(0.0, h - lyricsTop - 12);
          final viewportTop = narrow ? lerpDouble(h, lyricsTop, l)! : lyricsTop;
          final viewportStart =
              narrow ? 0.0 : lerpDouble(lyricsEnd, lyricsStart, l)!;
          return Stack(fit: StackFit.expand, children: [
            _position('artwork', art, widget.artwork, blocked: overlay),
            _position('metadata', info, widget.metadata, blocked: overlay),
            if (hasStrip) _position('visualizer', strip, widget.visualizer!),
            PositionedDirectional(
              key: const ValueKey('windows-lyrics-slot'),
              start: viewportStart,
              end: w - lyricsEnd,
              top: viewportTop,
              bottom: 0,
              child: ClipRect(
                child: Offstage(
                  offstage: l == 0,
                  child: _gate(
                    blocked: !lyricsActive,
                    child: Opacity(
                      opacity: l,
                      child: OverflowBox(
                        alignment: AlignmentDirectional.topStart,
                        minWidth: lyricsWidth,
                        maxWidth: lyricsWidth,
                        minHeight: lyricsHeight,
                        maxHeight: lyricsHeight,
                        child: TickerMode(enabled: lyricsActive, child: lyrics),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (overlay)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTap: widget.onCloseQueue,
                ),
              ),
            PositionedDirectional(
              key: const ValueKey('windows-queue-slot'),
              end: drawerInset - (drawer + drawerInset) * (1 - q),
              top: math.min(8, h),
              bottom: math.min(12, math.max(0, h - 8)),
              width: drawer,
              child: Offstage(
                offstage: q == 0,
                child: _gate(
                  blocked: !widget.queueOpen,
                  child: TickerMode(enabled: widget.queueOpen, child: queue),
                ),
              ),
            ),
          ]);
        },
      );
    });
  }

  Widget _position(String slot, Rect rect, Widget child,
          {bool blocked = false}) =>
      PositionedDirectional(
        key: ValueKey(slot),
        start: rect.left,
        top: rect.top,
        width: rect.width,
        height: rect.height,
        child: _gate(blocked: blocked, child: child),
      );

  Widget _gate({required bool blocked, required Widget child}) => ExcludeFocus(
      excluding: blocked,
      child: ExcludeSemantics(
          excluding: blocked,
          child: IgnorePointer(ignoring: blocked, child: child)));
}

typedef _MediaRects = ({Rect art, Rect info, Rect strip});

_MediaRects _media(
    double zone, double height, double side, double infoHeight, double gutter,
    {required bool centered, required bool hasStrip}) {
  final width = math.max(0.0, zone - 2 * gutter);
  final infoGap = height >= 340 ? (centered ? 24.0 : 16.0) : 8.0;
  final stripGap = hasStrip ? (height >= 340 ? 16.0 : 6.0) : 0.0;
  final stripHeight = hasStrip ? math.min(60.0, height * .18) : 0.0;
  final size = math.min(
      math.min(side, width),
      math.max(
          0.0, height - infoHeight - infoGap - stripGap - stripHeight - 16));
  final metaWidth = math.min(width, math.max(size, 232.0));
  final stripWidth =
      centered ? math.min(width, (zone * .55).clamp(0.0, 720.0)) : size;
  final total = size + infoGap + infoHeight + stripGap + stripHeight;
  final top = math.max(0.0, (height - total) * .45);
  return (
    art: Rect.fromLTWH((zone - size) / 2, top, size, size),
    info: Rect.fromLTWH(
        (zone - metaWidth) / 2, top + size + infoGap, metaWidth, infoHeight),
    strip: Rect.fromLTWH((zone - stripWidth) / 2,
        top + size + infoGap + infoHeight + stripGap, stripWidth, stripHeight),
  );
}

_MediaRects _compactMedia(
    double w, double h, double infoHeight, bool hasStrip, double gutter) {
  final size = math.min(108.0, math.min(w * .24, h * .3));
  final stripHeight = hasStrip ? math.min(36.0, h * .15) : 0.0;
  final stripGap = hasStrip ? 4.0 : 0.0;
  final height = math.max(size, infoHeight + stripHeight + stripGap);
  final start = gutter + size + 16;
  final width = math.max(0.0, w - start - gutter);
  final infoTop = 12 + (height - infoHeight - stripGap - stripHeight) / 2;
  return (
    art: Rect.fromLTWH(gutter, 12 + (height - size) / 2, size, size),
    info: Rect.fromLTWH(start, infoTop, width, infoHeight),
    strip: Rect.fromLTWH(start, 12 + height - stripHeight, width, stripHeight),
  );
}
