import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/core/models/visualizer_frame.dart';
import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/screens/widgets/player_lighting.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/screens/widgets/window_frame.dart';
import 'package:Bloomee/utils/artwork_glow_color.dart';
import 'package:Bloomee/utils/performance_probe.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

part 'player_flow_mesh.dart';
part 'player_flow_effects.dart';
part 'player_bloom.dart';

class PlayerFlow extends StatefulWidget {
  const PlayerFlow({
    super.key,
    required this.theme,
    required this.imageUrl,
    this.fallbackUrl,
    required this.playing,
    this.frames,
    this.bloomAtCover = false,
    this.overlays = const [],
    this.child,
  });

  final PlayerTheme theme;
  final String imageUrl;
  final String? fallbackUrl;
  final bool playing;
  final Stream<VisualizerFrame>? frames;
  final bool bloomAtCover;
  final List<Widget> overlays;
  final Widget? child;

  @override
  State<PlayerFlow> createState() => _PlayerFlowState();
}

class _PlayerFlowState extends State<PlayerFlow>
    with SingleTickerProviderStateMixin {
  static const _rampSeconds = .65;
  late final Ticker _ticker = createTicker(_tick);
  late final AppLifecycleListener _lifecycle;
  late final VoidCallback _windowFocusListener;
  late final ValueNotifier<PlayerLightFrame> _frame;
  late PlayerColors _colors;
  Duration _last = Duration.zero;
  ArtworkColors? _art;
  ({
    PlayerFlowMode mode,
    FlowColors palette,
    double artworkMix,
    ByteData? pixels
  })? _target;
  late ProgressRailColors _targetRail;
  PlayerLightFrame? _fadeFrom;
  ui.Image? _bloom, _previousBloom;
  StreamSubscription<VisualizerFrame>? _subscription;
  double _bass = 0, _input = 0, _inputAge = 0;
  double _fadeElapsed = 0;
  double _speed = 0;
  int _request = 0;
  bool _sampling = false;
  bool _sampled = false;
  bool _visible = false;
  bool _reduced = false;

  PlayerFlowMode get _mode => widget.theme.activeMode;

  bool get _motionEnabled =>
      defaultTargetPlatform != TargetPlatform.windows &&
      !_reduced &&
      widget.theme.animated &&
      widget.theme.source != PlayerBackgroundSource.wallpaper;

  bool get _canAnimate {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return _motionEnabled &&
        _visible &&
        WindowFrame.isWindowFocused &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
  }

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: (_) {
      _sample();
      if (_target != null && _visible && PlayerViewActivity.windowVisible) {
        _updatePalette();
      }
      _syncMotion();
    });
    _windowFocusListener = () {
      _sample();
      _syncMotion();
    };
    WindowFrame.windowFocus.addListener(_windowFocusListener);
  }

  void _sample() {
    if (!_visible ||
        !PlayerViewActivity.windowVisible ||
        !WindowFrame.isWindowFocused) {
      if (_sampling) {
        _request++;
        _sampling = false;
      }
      return;
    }
    if (_sampled || _sampling) return;
    final request = ++_request;
    if (widget.theme.source != PlayerBackgroundSource.artwork ||
        (widget.imageUrl.isEmpty && (widget.fallbackUrl ?? '').isEmpty)) {
      _art = null;
      _sampled = true;
      return;
    }
    final cached = ArtworkGlowColor.cachedColors(widget.imageUrl);
    if (cached != null) {
      _art = cached;
      _sampled = true;
      return;
    }
    // Keep the displayed palette while the next cover decodes.
    _sampling = true;
    _load(request, widget.imageUrl, widget.fallbackUrl);
  }

  Future<void> _load(int request, String url, String? fallback) async {
    var result = await ArtworkGlowColor.colors(url);
    if (!mounted || request != _request) return;
    if (result == null && fallback != null && fallback != url) {
      result = await ArtworkGlowColor.colors(fallback);
    }
    if (!mounted || request != _request) return;
    _sampling = false;
    _sampled = true;
    _art = result;
    _updatePalette();
    _syncMotion();
  }

  @override
  void didUpdateWidget(PlayerFlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.theme.source != oldWidget.theme.source ||
        widget.imageUrl != oldWidget.imageUrl ||
        widget.fallbackUrl != oldWidget.fallbackUrl) {
      _request++;
      _sampled = _sampling = false;
      _sample();
    }
    if (widget.frames != oldWidget.frames) _disconnect();
    _updatePalette();
    _syncMotion();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled &&
        PlayerViewActivity.canAnimate(context) &&
        (ModalRoute.isCurrentOf(context) ?? true);
    _reduced = MediaQuery.disableAnimationsOf(context);
    _sample();
    _updatePalette();
    _syncMotion();
  }

  void _updatePalette() {
    final colors = PlayerColors.resolve(context, widget.theme.tone);
    final toneChanged = _target != null && colors.light != _colors.light;
    _colors = colors;
    final art = _art?.flow;
    final next = (
      mode: _mode,
      palette: _flowPalette(widget.theme, colors, art),
      artworkMix: art != null ? 1.0 : 0.0,
      pixels:
          _mode == PlayerFlowMode.bloom && art != null ? _art?.pixels : null,
    );
    if (!toneChanged && next == _target) return;
    // Never interpolate across changes of foreground polarity or composition.
    final fade = _target?.mode == _mode &&
        !toneChanged &&
        _canAnimate &&
        widget.theme.source != PlayerBackgroundSource.custom;
    _fadeFrom = fade ? _frame.value : null;
    _fadeElapsed = 0;
    if (_bloom != null || _mode == PlayerFlowMode.bloom) {
      final interrupted = fade && _previousBloom != null;
      final outgoing =
          interrupted ? _BloomTexture.snapshot(_frame.value) : _bloom;
      _previousBloom?.dispose();
      if (interrupted || !fade) _bloom?.dispose();
      _previousBloom = fade ? outgoing : null;
      _bloom = _mode == PlayerFlowMode.bloom
          ? _BloomTexture.bake(next.pixels, next.palette)
          : null;
    }
    final initial = _target == null;
    _target = next;
    _targetRail = progressRailColors(next.palette, colors,
        signatureAccent: _mode == PlayerFlowMode.obsidian
            ? (colors.light ? colors.rose : const Color(0xfff472b6))
            : null);
    if (initial) {
      _frame = ValueNotifier(_light(0));
    } else {
      _frame.value = _light(_frame.value.time);
    }
  }

  PlayerLightFrame _light(double time) {
    final target = _target!;
    var palette = target.palette;
    var rail = _targetRail;
    var artworkMix = target.artworkMix;
    var blend = 1.0;
    if (_fadeFrom case final from?) {
      final classic = _mode == PlayerFlowMode.classic;
      final progress = _fadeElapsed / (classic ? 1.1 : .8);
      if (progress >= 1) {
        _finishFade();
      } else {
        blend = classic ? progress : Curves.easeOutCubic.transform(progress);
        palette = (
          Color.lerp(from.palette.$1, palette.$1, blend)!,
          Color.lerp(from.palette.$2, palette.$2, blend)!,
          Color.lerp(from.palette.$3, palette.$3, blend)!,
          Color.lerp(from.palette.$4, palette.$4, blend)!,
        );
        rail = (
          start: Color.lerp(from.rail.start, rail.start, blend)!,
          middle: Color.lerp(from.rail.middle, rail.middle, blend)!,
          tip: Color.lerp(from.rail.tip, rail.tip, blend)!,
        );
        artworkMix = ui.lerpDouble(from.artworkMix, artworkMix, blend)!;
      }
    }
    return PlayerLightFrame(
        time: time,
        motion: _speed,
        palette: palette,
        artworkMix: artworkMix,
        rail: rail,
        bass: _bass,
        bloom: _bloom,
        previousBloom: _previousBloom,
        blend: blend);
  }

  void _finishFade() {
    _fadeFrom = null;
    _previousBloom?.dispose();
    _previousBloom = null;
  }

  void _accept(VisualizerFrame frame) {
    _inputAge = 0;
    _input = 0;
    if (frame.state != SignalState.live) return;
    for (var i = 0; i < VisualizerFrame.bands ~/ 5; i++) {
      _input = math.max(_input, frame.levels[i].clamp(0.0, 1.0));
    }
  }

  void _disconnect() {
    _subscription?.cancel();
    _subscription = null;
    _input = 0;
  }

  void _syncMotion() {
    final canAnimate = _canAnimate;
    if (canAnimate && widget.playing && _mode == PlayerFlowMode.obsidian) {
      _subscription ??= widget.frames?.listen(_accept,
          onError: (Object _) => _input = 0, onDone: () => _input = 0);
    } else {
      _disconnect();
      if (!canAnimate || _mode != PlayerFlowMode.obsidian) _bass = 0;
    }
    if (!_motionEnabled) {
      _finishFade();
      _frame.value = _light(0);
    }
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
    if (_mode == PlayerFlowMode.obsidian) {
      _inputAge += seconds;
      if (_inputAge > .18) _input = 0;
      _bass += (_input - _bass) *
          (1 - math.exp(-dt / (_input > _bass ? .065 : .28)));
      if (_speed == 0) _bass = 0;
    }
    if (_fadeFrom != null) _fadeElapsed += seconds;
    _frame.value = _light(time);
    if (!widget.playing && _speed == 0 && _fadeFrom == null) _ticker.stop();
  }

  @override
  void dispose() {
    _disconnect();
    _lifecycle.dispose();
    WindowFrame.windowFocus.removeListener(_windowFocusListener);
    _ticker.dispose();
    _frame.dispose();
    _finishFade();
    _bloom?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    PerformanceProbe.build(PerfEvent.playerFlowBuild);
    final background = switch (_mode) {
      PlayerFlowMode.classic => CustomPaint(
          painter: _FlowPainter(
              _frame, _colors.base, MediaQuery.devicePixelRatioOf(context))),
      PlayerFlowMode.aurora =>
        CustomPaint(painter: _AuroraPainter(_frame, _colors.light)),
      PlayerFlowMode.obsidian => CustomPaint(
          painter: _HorizonPainter(_frame, _colors.light, widget.bloomAtCover)),
      PlayerFlowMode.bloom => ColoredBox(
          color: _target!.palette.$4,
          child: widget.bloomAtCover
              ? null
              : ClipRect(
                  child: CustomPaint(
                      painter: _BloomPainter(_frame, _colors.light,
                          lyrics: true, subdued: true))),
        ),
    };
    final backdrop = IgnorePointer(
      child: RepaintBoundary(
        child: Stack(
            alignment: Alignment.topLeft,
            fit: StackFit.expand,
            children: [background, ...widget.overlays]),
      ),
    );
    final child = widget.child;
    if (child == null) return backdrop;
    return PlayerLighting(
      frame: _frame,
      mode: _mode,
      // Isolate the foreground from the ~30 Hz backdrop repaint and the
      // backdrop from foreground state changes.
      child: Stack(
          alignment: Alignment.topLeft,
          fit: StackFit.expand,
          children: [backdrop, RepaintBoundary(child: child)]),
    );
  }
}
