import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:Bloomee/utils/performance_probe.dart';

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
    PerformanceProbe.build(PerfEvent.windowsPlayerStageBuild);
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
      // The queue already owns a boundary; keep it inside the slot so the
      // rest of the player never joins its repaints.
      final queue = RepaintBoundary(
        child: FocusScope(node: _queueFocus, child: widget.queue),
      );
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final rtl = Directionality.of(context) == TextDirection.rtl;
      final hasStrip = widget.visualizer != null;
      final base = math.min(360.0, math.min(w * .24, h * .44));
      double availableAt(double q) => w - (drawer + drawerInset + 12) * q;
      double splitAt(double q) => w * lerpDouble(.42, .30, q)!;
      _MediaRects mediaAt(double l, double q) {
        final closed = _media(availableAt(q), h, base * 1.2, infoHeight, gutter,
            centered: true, hasStrip: hasStrip);
        final open = narrow
            ? _compactMedia(w, h, infoHeight, hasStrip, gutter)
            : _media(splitAt(q), h, base * lerpDouble(1, .83, q)!, infoHeight,
                gutter,
                centered: false, hasStrip: hasStrip);
        return (
          art: Rect.lerp(closed.art, open.art, l)!,
          info: Rect.lerp(closed.info, open.info, l)!,
          strip: Rect.lerp(closed.strip, open.strip, l)!,
        );
      }

      double snap(double value) => (value * dpr).round() / dpr;
      Rect snapRect(Rect rect) => Rect.fromLTRB(
          snap(rect.left), snap(rect.top), snap(rect.right), snap(rect.bottom));
      final target = mediaAt(widget.lyricsOpen ? 1 : 0, docked ? 1 : 0);
      final artLayout = snapRect(target.art);
      final stripLayout = snapRect(target.strip);
      final lyricsTop = math.min(
          h,
          narrow
              ? _compactMedia(w, h, infoHeight, hasStrip, gutter).strip.bottom +
                  12
              : 12.0);
      final contentWidth = snap(lyricsWidth);
      final contentHeight = snap(math.max(0.0, h - lyricsTop - 12));
      final lyricsBody = OverflowBox(
        alignment: AlignmentDirectional.topStart,
        minWidth: contentWidth,
        maxWidth: contentWidth,
        minHeight: contentHeight,
        maxHeight: contentHeight,
        child: TickerMode(enabled: lyricsActive, child: lyrics),
      );

      return ListenableBuilder(
        listenable: _motion,
        builder: (context, _) {
          final l = _lyrics.value;
          final q = _queue.value;
          // Snap to physical pixels only once the panels have settled, so the
          // slide animation stays smooth and the resting layout stays crisp.
          final settled = (l == 0.0 || l == 1.0) && (q == 0.0 || q == 1.0);
          double align(double value) =>
              settled ? (value * dpr).round() / dpr : value;
          Rect alignRect(Rect rect) => settled
              ? Rect.fromLTRB(align(rect.left), align(rect.top),
                  align(rect.right), align(rect.bottom))
              : rect;
          final dockProgress = dock ? q : 0.0;
          final media = mediaAt(l, dockProgress);
          final art = alignRect(media.art);
          final strip = alignRect(media.strip);
          final lyricsStart = narrow ? 0.0 : splitAt(dockProgress);
          final lyricsEnd = narrow ? w : availableAt(dockProgress) - 8;
          final viewportTop = narrow ? lerpDouble(h, lyricsTop, l)! : lyricsTop;
          final viewportStart =
              narrow ? 0.0 : lerpDouble(lyricsEnd, lyricsStart, l)!;
          final slotStart = align(viewportStart);
          final slotTop = align(viewportTop);
          final slotWidth = align(math.max(0.0, lyricsEnd - viewportStart));
          final slotHeight = align(math.max(0.0, h - viewportTop));
          final queueEnd =
              align(drawerInset - (drawer + drawerInset) * (1 - q));
          final queueTop = align(math.min(8.0, h));
          final queueBottom = math.min(12.0, math.max(0.0, h - 8));
          final queueHeight = align(math.max(0.0, h - queueTop - queueBottom));
          final info = alignRect(Rect.fromCenter(
              center: media.info.center,
              width: target.info.width,
              height: target.info.height));
          return Stack(fit: StackFit.expand, children: [
            _surface('artwork', art, artLayout, widget.artwork,
                blocked: overlay || art != artLayout, rtl: rtl),
            _position('metadata', info, widget.metadata, blocked: overlay),
            if (hasStrip)
              _surface('visualizer', strip, stripLayout, widget.visualizer!,
                  rtl: rtl),
            PositionedDirectional(
              key: const ValueKey('windows-lyrics-slot'),
              start: slotStart,
              top: slotTop,
              width: slotWidth,
              height: slotHeight,
              child: ClipRect(
                child: Offstage(
                  offstage: l == 0,
                  child: _gate(
                    blocked: !lyricsActive,
                    child: Opacity(opacity: l, child: lyricsBody),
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
              end: queueEnd,
              top: queueTop,
              width: snap(drawer),
              height: queueHeight,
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

  Widget _surface(String slot, Rect visual, Rect layout, Widget child,
      {required bool rtl, bool blocked = false}) {
    // Keep the content at its destination size. Only its composited transform
    // moves between ticks; in particular, the artwork never reflows per frame.
    final canScale = !layout.isEmpty && !visual.isEmpty;
    final width = canScale ? visual.width / layout.width : 1.0;
    final height = canScale ? visual.height / layout.height : 1.0;
    final dx = rtl ? layout.left - visual.left : visual.left - layout.left;
    return PositionedDirectional(
      key: ValueKey(slot),
      start: layout.left,
      top: layout.top,
      width: layout.width,
      height: layout.height,
      child: _gate(
        blocked: blocked,
        child: Transform(
          alignment: AlignmentDirectional.topStart,
          transform: Matrix4.diagonal3Values(width, height, 1)
            ..setTranslationRaw(dx, visual.top - layout.top, 0),
          child: RepaintBoundary(child: child),
        ),
      ),
    );
  }

  Widget _position(String slot, Rect rect, Widget child,
          {bool blocked = false}) =>
      PositionedDirectional(
        key: ValueKey(slot),
        start: rect.left,
        top: rect.top,
        width: rect.width,
        height: rect.height,
        child: _gate(
          blocked: blocked,
          // Keep the resting artwork and metadata out of the backdrop's,
          // visualizer's and halo's repaint layers.
          child: RepaintBoundary(child: child),
        ),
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
  // Keep the artwork anchored as in the previous Windows layout. The larger
  // visualizer may use the remaining room, but it must not push the cover
  // toward the top edge when the window is short.
  final placementStripHeight = hasStrip ? math.min(128.0, height * .22) : 0.0;
  final size = math.min(
      math.min(side, width),
      math.max(
          0.0,
          height -
              infoHeight -
              infoGap -
              stripGap -
              placementStripHeight -
              16));
  final placementTotal =
      size + infoGap + infoHeight + stripGap + placementStripHeight;
  final top = math.max(0.0, (height - placementTotal) * .45);
  final requestedStripHeight = hasStrip ? math.min(256.0, height * .44) : 0.0;
  final stripRoom =
      math.max(0.0, height - top - size - infoGap - infoHeight - stripGap);
  final stripHeight = math.min(requestedStripHeight, stripRoom);
  final metaWidth = math.min(width, math.max(size, 232.0));
  final stripWidth =
      centered ? math.min(width, (zone * .55).clamp(0.0, 720.0)) : size;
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
  // The compact Windows layout still needs a visible canvas beside the
  // metadata. It remains bounded so narrow windows do not push the stage
  // content below the fold.
  final stripHeight = hasStrip ? math.min(128.0, h * .4) : 0.0;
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
