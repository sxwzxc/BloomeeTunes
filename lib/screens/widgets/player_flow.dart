import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/utils/artwork_glow_color.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

class PlayerFlow extends StatefulWidget {
  const PlayerFlow(
      {super.key,
      required this.theme,
      required this.imageUrl,
      this.fallbackUrl,
      required this.playing});

  final PlayerTheme theme;
  final String imageUrl;
  final String? fallbackUrl;
  final bool playing;

  @override
  State<PlayerFlow> createState() => _PlayerFlowState();
}

class _PlayerFlowState extends State<PlayerFlow>
    with SingleTickerProviderStateMixin {
  final _phase = ValueNotifier(0.0);
  late final Ticker _ticker = createTicker(_tick);
  late final AppLifecycleListener _lifecycle;
  Duration _last = Duration.zero;
  FlowColors? _art;
  int _request = 0;
  bool _visible = false;
  bool _reduced = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: (_) => _syncMotion());
    _sample();
  }

  void _sample() {
    final request = ++_request;
    if (widget.theme.source != PlayerBackgroundSource.artwork ||
        (widget.imageUrl.isEmpty && (widget.fallbackUrl ?? '').isEmpty)) {
      _art = null;
      return;
    }
    final cached = ArtworkGlowColor.cachedColors(widget.imageUrl);
    if (cached != null) {
      _art = cached.flow;
      return;
    }
    _load(request);
  }

  Future<void> _load(int request) async {
    final fallback = widget.fallbackUrl;
    var result = await ArtworkGlowColor.colors(widget.imageUrl);
    if (!mounted || request != _request) return;
    if (result == null && fallback != null && fallback != widget.imageUrl) {
      result = await ArtworkGlowColor.colors(fallback);
    }
    if (mounted && request == _request) setState(() => _art = result?.flow);
  }

  @override
  void didUpdateWidget(PlayerFlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.theme.source != oldWidget.theme.source ||
        widget.imageUrl != oldWidget.imageUrl ||
        widget.fallbackUrl != oldWidget.fallbackUrl) {
      _sample();
    }
    _syncMotion();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled &&
        PlayerViewActivity.isActive(context) &&
        (ModalRoute.isCurrentOf(context) ?? true);
    _reduced = MediaQuery.disableAnimationsOf(context);
    _syncMotion();
  }

  void _syncMotion() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final running = _visible &&
        !_reduced &&
        widget.playing &&
        widget.theme.animated &&
        widget.theme.source != PlayerBackgroundSource.wallpaper &&
        (lifecycle == null ||
            lifecycle == AppLifecycleState.resumed ||
            lifecycle == AppLifecycleState.inactive);
    if (running && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    } else if (!running && _ticker.isActive) {
      _ticker.stop();
    }
    if (_reduced || !widget.theme.animated) _phase.value = 0;
  }

  void _tick(Duration now) {
    final elapsed = (now - _last).inMicroseconds;
    if (elapsed < 32000) return;
    _last = now;
    _phase.value +=
        math.min(elapsed, 100000) / 1e6 * .22 * widget.theme.speed / 100;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _ticker.dispose();
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = PlayerColors.resolve(context, widget.theme.tone);
    final rgb = widget.theme.colors;
    Color custom(int i) => Color(0xff000000 | rgb[i]);
    final (a, b, c) = switch (widget.theme.source) {
      PlayerBackgroundSource.custom => (custom(0), custom(1), custom(2)),
      PlayerBackgroundSource.artwork => _art ?? colors.defaults,
      _ => colors.defaults,
    };
    final palette = (colors.fit(a), colors.fit(b), colors.fit(c));
    // Never fade through mid-grey while the foreground switches polarity.
    return TweenAnimationBuilder<FlowColors>(
      key: ValueKey(colors.light),
      duration: _reduced ||
              !widget.theme.animated ||
              widget.theme.source == PlayerBackgroundSource.custom
          ? Duration.zero
          : const Duration(milliseconds: 850),
      curve: Curves.easeInOutCubic,
      tween: _PaletteTween(palette),
      builder: (context, value, _) => CustomPaint(
        painter: _FlowPainter(value, colors.base, _phase),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _PaletteTween extends Tween<FlowColors> {
  _PaletteTween(FlowColors colors) : super(begin: colors, end: colors);

  @override
  FlowColors lerp(double t) => (
        Color.lerp(begin!.$1, end!.$1, t)!,
        Color.lerp(begin!.$2, end!.$2, t)!,
        Color.lerp(begin!.$3, end!.$3, t)!,
      );
}

/// A low-resolution color mesh, interpolated by the GPU in one draw. Warping
/// the sampling coordinates bends the highlights without a screen-sized blur.
class _FlowPainter extends CustomPainter {
  _FlowPainter(this.palette, this.base, this.phase) : super(repaint: phase);
  final FlowColors palette;
  final Color base;
  final ValueNotifier<double> phase;
  static const _n = 32;
  static const _side = _n + 1;
  static final _positions = Float32List.fromList([
    for (var y = 0; y <= _n; y++)
      for (var x = 0; x <= _n; x++) ...[x / _n, y / _n],
  ]);
  static final _indices = Uint16List.fromList([
    for (var i = 0; i < _side * _n; i++)
      if (i % _side != _n) ...[
        i,
        i + 1,
        i + _side,
        i + 1,
        i + _side + 1,
        i + _side
      ],
  ]);
  final _pixels = Int32List(_side * _side);

  @override
  void paint(Canvas canvas, Size size) {
    final t = phase.value;
    final (a, b, c) = palette;
    final ax = .22 + .18 * math.sin(t), ay = .26 + .16 * math.cos(.8 * t);
    final bx = .8 + .14 * math.cos(.85 * t), by = .29 + .22 * math.sin(t);
    final cx = .54 + .27 * math.sin(.68 * t),
        cy = .83 + .11 * math.cos(1.2 * t);
    for (var i = 0; i < _pixels.length; i++) {
      final u = _positions[i * 2], v = _positions[i * 2 + 1];
      final x = u + .13 * math.sin(5.6 * v + t + u * 2.4);
      final y = v + .12 * math.sin(6 * x - t * .82) - .08 * math.cos(v * 5 + t);
      final wa = math.exp(-6 * (x - ax) * (x - ax) - 9 * (y - ay) * (y - ay));
      final wb = math.exp(-9 * (x - bx) * (x - bx) - 6 * (y - by) * (y - by));
      final wc = math.exp(-5 * (x - cx) * (x - cx) - 12 * (y - cy) * (y - cy));
      final bed = .13 + .54 * (1 - math.max(wa, math.max(wb, wc)));
      final scale = 255 / (wa + wb + wc + bed);
      int mix(double a, double b, double c, double d) =>
          ((a * wa + b * wb + c * wc + d * bed) * scale).round();
      _pixels[i] = 0xff000000 |
          (mix(a.r, b.r, c.r, base.r) << 16) |
          (mix(a.g, b.g, c.g, base.g) << 8) |
          mix(a.b, b.b, c.b, base.b);
    }
    final mesh = ui.Vertices.raw(ui.VertexMode.triangles, _positions,
        colors: _pixels, indices: _indices);
    canvas.save();
    canvas.scale(size.width, size.height);
    canvas.drawVertices(mesh, BlendMode.src, Paint());
    canvas.restore();
    mesh.dispose();
  }

  @override
  bool shouldRepaint(_FlowPainter oldDelegate) =>
      palette != oldDelegate.palette ||
      base != oldDelegate.base ||
      phase != oldDelegate.phase;
}
