import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/screens/widgets/player_lighting.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/utils/artwork_glow_color.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

part 'player_flow_mesh.dart';

class PlayerFlow extends StatefulWidget {
  const PlayerFlow({
    super.key,
    required this.theme,
    required this.imageUrl,
    this.fallbackUrl,
    required this.playing,
    this.overlays = const [],
    this.child,
  });

  final PlayerTheme theme;
  final String imageUrl;
  final String? fallbackUrl;
  final bool playing;
  final List<Widget> overlays;
  final Widget? child;

  @override
  State<PlayerFlow> createState() => _PlayerFlowState();
}

class _PlayerFlowState extends State<PlayerFlow>
    with SingleTickerProviderStateMixin {
  static const _fadeSeconds = 1.1;
  static const _rampSeconds = .65;
  late final Ticker _ticker = createTicker(_tick);
  late final AppLifecycleListener _lifecycle;
  late final ValueNotifier<PlayerLightFrame> _frame;
  late PlayerColors _colors;
  Duration _last = Duration.zero;
  FlowColors? _art;
  ({FlowColors palette, double artworkMix})? _target;
  PlayerLightFrame? _fadeFrom;
  double _fadeElapsed = 0;
  double _speed = 0;
  int _request = 0;
  bool _visible = false;
  bool _reduced = false;

  bool get _motionEnabled =>
      !_reduced &&
      widget.theme.animated &&
      widget.theme.source != PlayerBackgroundSource.wallpaper;

  bool get _canAnimate {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return _motionEnabled &&
        _visible &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
  }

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
    // Keep the displayed palette while the next cover decodes.
    _load(request, widget.imageUrl, widget.fallbackUrl);
  }

  Future<void> _load(int request, String url, String? fallback) async {
    var result = await ArtworkGlowColor.colors(url);
    if (!mounted || request != _request) return;
    if (result == null && fallback != null && fallback != url) {
      result = await ArtworkGlowColor.colors(fallback);
    }
    if (!mounted || request != _request) return;
    _art = result?.flow;
    _updatePalette();
    _syncMotion();
  }

  @override
  void didUpdateWidget(PlayerFlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.theme.source != oldWidget.theme.source ||
        widget.imageUrl != oldWidget.imageUrl ||
        widget.fallbackUrl != oldWidget.fallbackUrl) {
      _sample();
    }
    _updatePalette();
    _syncMotion();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled &&
        PlayerViewActivity.isActive(context) &&
        (ModalRoute.isCurrentOf(context) ?? true);
    _reduced = MediaQuery.disableAnimationsOf(context);
    _updatePalette();
    _syncMotion();
  }

  void _updatePalette() {
    final colors = PlayerColors.resolve(context, widget.theme.tone);
    final toneChanged = _target != null && colors.light != _colors.light;
    _colors = colors;
    Color custom(int i) => Color(0xff000000 | widget.theme.colors[i]);
    final (a, b, c, d) = switch (widget.theme.source) {
      PlayerBackgroundSource.custom => (
          custom(0),
          custom(1),
          custom(2),
          Color.lerp(custom(0), colors.base, .67)!,
        ),
      PlayerBackgroundSource.artwork => _art ?? colors.artworkFallback,
      _ => colors.defaults,
    };
    final hasArtwork =
        widget.theme.source == PlayerBackgroundSource.artwork && _art != null;
    final fit = hasArtwork ? colors.fitArtwork : colors.fit;
    final next = (
      palette: (fit(a), fit(b), fit(c), fit(d)),
      artworkMix: hasArtwork ? 1.0 : 0.0,
    );
    if (_target == null) {
      _frame = ValueNotifier(
          (time: 0.0, palette: next.palette, artworkMix: next.artworkMix));
    } else if (toneChanged || next != _target) {
      // Never blend light and dark palettes across a switch in text polarity.
      if (toneChanged ||
          !_canAnimate ||
          widget.theme.source == PlayerBackgroundSource.custom) {
        _fadeFrom = null;
        _frame.value = (
          time: _frame.value.time,
          palette: next.palette,
          artworkMix: next.artworkMix
        );
      } else {
        _fadeFrom = _frame.value;
        _fadeElapsed = 0;
      }
    }
    _target = next;
  }

  void _syncMotion() {
    if (!_motionEnabled) {
      _fadeFrom = null;
      final target = _target!;
      _frame.value =
          (time: 0, palette: target.palette, artworkMix: target.artworkMix);
    }
    final canAnimate = _canAnimate;
    if (!canAnimate) _speed = 0;
    final running =
        canAnimate && (widget.playing || _speed > 0 || _fadeFrom != null);
    if (running && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    } else if (!running && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _tick(Duration now) {
    final elapsed = (now - _last).inMicroseconds;
    if (elapsed < 32000) return;
    _last = now;
    final seconds = elapsed / Duration.microsecondsPerSecond;
    final dt = math.min(seconds, .1);

    final speed =
        (_speed + (widget.playing ? dt : -dt) / _rampSeconds).clamp(0.0, 1.0);
    final time = _frame.value.time +
        (_speed + speed) / 2 * dt * widget.theme.speed / 100;
    _speed = speed;

    var (:palette, :artworkMix) = _target!;
    if (_fadeFrom case final from?) {
      _fadeElapsed += seconds;
      final t = _fadeElapsed / _fadeSeconds;
      if (t >= 1) {
        _fadeFrom = null;
      } else {
        palette = (
          Color.lerp(from.palette.$1, palette.$1, t)!,
          Color.lerp(from.palette.$2, palette.$2, t)!,
          Color.lerp(from.palette.$3, palette.$3, t)!,
          Color.lerp(from.palette.$4, palette.$4, t)!,
        );
        artworkMix = ui.lerpDouble(from.artworkMix, artworkMix, t)!;
      }
    }
    _frame.value = (time: time, palette: palette, artworkMix: artworkMix);
    if (!widget.playing && _speed == 0 && _fadeFrom == null) _ticker.stop();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final backdrop = IgnorePointer(
      child: RepaintBoundary(
        child: Stack(
            alignment: Alignment.topLeft,
            fit: StackFit.expand,
            children: [
              CustomPaint(
                  painter: _FlowPainter(_frame, _colors.base,
                      MediaQuery.devicePixelRatioOf(context))),
              ...widget.overlays,
            ]),
      ),
    );
    final child = widget.child;
    if (child == null) return backdrop;
    return PlayerLighting(
      frame: _frame,
      child: Stack(
          alignment: Alignment.topLeft,
          fit: StackFit.expand,
          children: [backdrop, child]),
    );
  }
}
