import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/core/models/visualizer_frame.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/widgets/player_flow.dart';
import 'package:Bloomee/screens/widgets/player_lighting.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/screens/widgets/window_frame.dart';
import 'package:Bloomee/utils/artwork_glow_color.dart';
import 'package:Bloomee/utils/load_image.dart';
import 'package:Bloomee/utils/performance_probe.dart';
import 'package:flutter/material.dart';
import 'package:Bloomee/screens/widgets/player_lift_presentation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'visualizer_cover_aperture.dart';
import 'visualizer_labels.dart';
import 'visualizer_motion.dart';
import 'visualizer_painter.dart';

class PlayerCover extends StatelessWidget {
  const PlayerCover({super.key, this.fit = BoxFit.contain});
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    PerformanceProbe.build(PerfEvent.musicVisualizerBuild);
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    return StreamBuilder(
      stream: player.mediaItem,
      initialData: player.mediaItem.valueOrNull,
      builder: (context, snapshot) {
        final art = player.currentTrackInfo.thumbnail;
        return LoadImageCached(
          imageUrl: art.urlHigh ?? art.url,
          fallbackUrl: art.urlLow ??
              (art.url.isEmpty ? snapshot.data?.artUri?.toString() : art.url),
          fit: fit,
        );
      },
    );
  }
}

class PlayerCoverFrame extends StatelessWidget {
  const PlayerCoverFrame({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bloom = PlayerLighting.modeOf(context) == PlayerFlowMode.bloom;
    final radius = bloom ? 18.0 : 20.0;
    final sleeve = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: child,
    );
    return PlayerCoverShadow(
      radius: radius,
      child: bloom
          ? Stack(
              clipBehavior: Clip.none,
              fit: StackFit.expand,
              children: [PlayerBloom(rimRadius: radius), sleeve],
            )
          : sleeve,
    );
  }
}

class MusicVisualizer extends StatelessWidget {
  const MusicVisualizer({
    super.key,
    required this.surface,
    this.preview = false,
    this.edgeToEdge = false,
    this.includeCover = true,
  });

  final VisualSurface surface;
  final bool preview;
  final bool edgeToEdge;
  final bool includeCover;

  @override
  Widget build(BuildContext context) {
    final profile =
        context.select((VisualizerCubit c) => c.state.forDisplay(surface));
    final intensity = context.select((VisualizerCubit c) => c.state.intensity);
    final cubit = context.read<BloomeePlayerCubit>();
    final player = cubit.bloomeePlayer;
    return StreamBuilder(
      stream: player.mediaItem,
      initialData: player.mediaItem.valueOrNull,
      builder: (context, snapshot) {
        final thumbnail = player.currentTrackInfo.thumbnail;
        final art = snapshot.data?.artUri?.toString() ?? thumbnail.url;
        final blend = includeCover &&
            surface == VisualSurface.player &&
            profile.playerMode == PlayerVisualMode.both;
        final aperture =
            blend ? VisualizerCoverAperture.forStyle(profile.style) : null;
        final cover = aperture == null
            ? const PlayerCover()
            : const PlayerCover(fit: BoxFit.cover);
        return _LiveCanvas(
          profile: profile,
          intensity: intensity,
          preview: preview,
          edgeToEdge: edgeToEdge,
          transparentBackground: !preview,
          frames: cubit.visualizerFrames,
          artwork: profile.params.palette == VisualPalette.artwork ? art : '',
          cover: !blend
              ? null
              : !preview && edgeToEdge
                  ? PlayerLiftPhase(
                      anchor: PlayerLiftPart.fullCover,
                      alpha: (_) => 0,
                      child: cover)
                  : cover,
        );
      },
    );
  }
}

class _IntegratedCover extends StatelessWidget {
  const _IntegratedCover({super.key, required this.style, required this.cover});
  final VisualStyle style;
  final Widget cover;

  @override
  Widget build(BuildContext context) {
    final bottom = style == VisualStyle.retro || style == VisualStyle.ridges;
    final diameter = switch (style) {
      VisualStyle.stars => .58,
      VisualStyle.warp => .82,
      VisualStyle.retro => .84,
      VisualStyle.ridges => .67,
      VisualStyle.aurora || VisualStyle.plasma => .91,
      _ => .79,
    };
    return LayoutBuilder(builder: (context, constraints) {
      final size = constraints.biggest;
      final aperture = VisualizerCoverAperture.forStyle(style);
      if (aperture != null) {
        final bounds = aperture.boundsFor(Offset.zero & size);
        final verticalRoom = size.height - bounds.height;
        return Align(
          alignment: Alignment(
              0, verticalRoom > 0 ? 2 * bounds.top / verticalRoom - 1 : 0),
          child: SizedBox.square(
            dimension: bounds.width,
            child: RepaintBoundary(
              child: ClipPath(
                  clipper: _CoverApertureClipper(aperture), child: cover),
            ),
          ),
        );
      }
      final side = size.shortestSide * diameter;
      return Align(
        alignment: bottom ? const Alignment(0, -.66) : Alignment.center,
        child: SizedBox.square(
          dimension: side,
          child: PlayerCoverFrame(child: RepaintBoundary(child: cover)),
        ),
      );
    });
  }
}

class _CoverApertureClipper extends CustomClipper<Path> {
  const _CoverApertureClipper(this.aperture);

  final VisualizerCoverAperture aperture;

  @override
  Path getClip(Size size) =>
      aperture.outline(size.center(Offset.zero), size.shortestSide / 2);

  @override
  bool shouldReclip(_CoverApertureClipper oldClipper) =>
      oldClipper.aperture != aperture;
}

class _LiveCanvas extends StatefulWidget {
  const _LiveCanvas(
      {required this.profile,
      required this.intensity,
      required this.cover,
      required this.preview,
      required this.edgeToEdge,
      required this.transparentBackground,
      required this.frames,
      required this.artwork});
  final VisualizerProfile profile;
  final int intensity;
  final Widget? cover;
  final bool preview;
  final bool edgeToEdge;
  final bool transparentBackground;
  final Stream<VisualizerFrame> frames;
  final String artwork;

  @override
  State<_LiveCanvas> createState() => _LiveCanvasState();
}

class _LiveCanvasState extends State<_LiveCanvas>
    with SingleTickerProviderStateMixin {
  final _motion = VisualizerMotion();
  late final Ticker _ticker;
  late final AppLifecycleListener _lifecycle;
  late final VoidCallback _windowFocusListener;
  StreamSubscription<VisualizerFrame>? _subscription;
  Duration _last = Duration.zero;
  final _sampleClock = Stopwatch();
  bool _visible = false;
  bool _reduced = false;
  Color? _art;
  static Future<ui.FragmentProgram?>? _plasmaProgram;
  ui.FragmentShader? _plasmaShader;
  SignalState _signal = SignalState.acquiring;

  static Future<ui.FragmentProgram?> _loadPlasma() async {
    try {
      return await ui.FragmentProgram.fromAsset('shaders/liquid_plasma.frag');
    } on Exception catch (error) {
      debugPrint('Plasma shader unavailable: $error');
      return null;
    }
  }

  Future<void> _preparePlasma() async {
    if (widget.profile.style != VisualStyle.plasma || _plasmaShader != null) {
      return;
    }
    final program = await (_plasmaProgram ??= _loadPlasma());
    if (mounted && program != null && _plasmaShader == null) {
      setState(() => _plasmaShader = program.fragmentShader());
    }
  }

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    _motion.intensity = widget.intensity;
    _preparePlasma();
    _lifecycle = AppLifecycleListener(onStateChange: (_) => _listen());
    _windowFocusListener = _listen;
    WindowFrame.windowFocus.addListener(_windowFocusListener);
    _loadColor();
  }

  void _loadColor() {
    final url = widget.artwork;
    _art = ArtworkGlowColor.cached(url);
    if (url.isEmpty || _art != null) return;
    ArtworkGlowColor.resolve(url).then((color) {
      if (mounted && url == widget.artwork) setState(() => _art = color);
    });
  }

  @override
  void didUpdateWidget(_LiveCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.artwork != oldWidget.artwork) _loadColor();
    final newStream = widget.frames != oldWidget.frames;
    if (newStream) _disconnect();
    final before = oldWidget.profile;
    final after = widget.profile;
    _motion.intensity = widget.intensity;
    if (before.style != after.style) _preparePlasma();
    if (before.style != after.style ||
        before.params.bands != after.params.bands ||
        widget.intensity != oldWidget.intensity ||
        (_reduced && before.params.sensitivity != after.params.sensitivity)) {
      _motion.reconfigure(after, reduced: _reduced);
    }
    if (newStream) _listen();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = PlayerViewActivity.canAnimate(context) &&
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduced != reduced) {
      _disconnect();
      _reduced = reduced;
    }
    _listen();
  }

  void _listen() {
    final state = WidgetsBinding.instance.lifecycleState;
    final desktop = Platform.isLinux || Platform.isMacOS || Platform.isWindows;
    if (!_visible || !WindowFrame.isWindowFocused) {
      _pauseDecorativeMotion();
      return;
    }
    if (!(state == null ||
        state == AppLifecycleState.resumed ||
        (desktop && state == AppLifecycleState.inactive))) {
      _disconnect();
      return;
    }
    _subscription ??= widget.frames.listen(_accept, onDone: () {
      _accept(const VisualizerFrame(SignalState.idle));
    });
  }

  void _pauseDecorativeMotion() {
    _subscription?.cancel();
    _subscription = null;
    _ticker.stop();
    _sampleClock.stop();
  }

  void _disconnect() {
    _pauseDecorativeMotion();
    _motion.clear();
    _signal = SignalState.acquiring;
  }

  void _accept(VisualizerFrame frame) {
    if (_reduced &&
        frame.state == SignalState.live &&
        _sampleClock.isRunning &&
        _sampleClock.elapsedMilliseconds < 250) {
      return;
    }
    if (_reduced && frame.state == SignalState.live) {
      _sampleClock
        ..reset()
        ..start();
    } else if (_reduced) {
      _sampleClock.stop();
    }
    if (_signal != frame.state) setState(() => _signal = frame.state);
    _motion.accept(frame, widget.profile, reduced: _reduced);
    if (!_reduced && _motion.moving && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  void _tick(Duration elapsed) {
    final dt = elapsed - _last;
    // The Windows Impeller OpenGL backend is sensitive to two large animated
    // surfaces competing in the same frame. Keep the visualizer at a stable
    // 30 Hz there. Mobile and desktop GPU backends keep the original cadence.
    final frameBudget = Platform.isWindows ? 32000 : 15500;
    if (dt.inMicroseconds < frameBudget) return;
    _last = elapsed;
    _motion.advance(dt.inMicroseconds / 1e6, widget.profile);
    if (!_motion.moving) _ticker.stop();
  }

  Widget _buildStatus(BuildContext context, String status) {
    final colors =
        widget.transparentBackground ? PlayerColors.of(context) : null;
    final label = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: Text(status,
          textAlign: TextAlign.center,
          style: AppTheme.secondoryTextStyleMedium.copyWith(
              color: colors?.ink ?? Colors.white,
              fontSize: 13,
              shadows: colors == null
                  ? null
                  : [Shadow(color: colors.base, blurRadius: 5)])),
    );
    if (colors != null) return label;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: .72),
        borderRadius: BorderRadius.circular(12),
      ),
      child: label,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final status = switch (_signal) {
      SignalState.unavailable => l.visualizerUnavailable,
      SignalState.idle => l.visualizerPlayHint,
      SignalState.quiet => l.visualizerNoSignal,
      _ => null,
    };
    final style = widget.profile.style;
    final cover = widget.cover;
    final shapedCover =
        cover != null && VisualizerCoverAperture.forStyle(style) != null;
    final coverLayer = cover == null
        ? null
        : _IntegratedCover(
            key: const ValueKey('visualizer-cover'),
            style: style,
            cover: cover);
    final effect = CustomPaint(
      key: ValueKey(style),
      painter: VisualizerPainter(_motion, widget.profile, _art, _reduced,
          edgeToEdge: widget.edgeToEdge,
          transparentBackground: widget.transparentBackground || cover != null,
          plasmaShader: _plasmaShader),
      willChange: _signal == SignalState.live && !_reduced,
    );
    // Cross-fade only effects. Keep fitted artwork above outgoing painters so
    // their previous opening cannot briefly wash across the new cover.
    Widget effects = _reduced
        ? effect
        : AnimatedSwitcher(
            key: ValueKey(cover != null),
            duration: const Duration(milliseconds: 320),
            switchInCurve: Curves.easeInOut,
            switchOutCurve: Curves.easeInOut,
            layoutBuilder: (current, previous) => Stack(
              fit: StackFit.expand,
              children: [...previous, if (current != null) current],
            ),
            child: effect,
          );
    // ShaderMask forces an offscreen full-surface pass on every visualizer
    // frame. That pass is the main source of frame pacing spikes on Windows
    // OpenGL. The stage already clips its visualizer slot, so keep the effect
    // unmasked on Windows and retain the soft edge on other platforms.
    if (widget.edgeToEdge && !Platform.isWindows) {
      effects = ShaderMask(
        key: const ValueKey('edge-to-edge-effects'),
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.transparent,
            Colors.white,
            Colors.white,
            Colors.transparent
          ],
          stops: [0, .095, .905, 1],
        ).createShader(bounds),
        child: effects,
      );
    }
    return RepaintBoundary(
      child: Semantics(
        image: true,
        label: style.label(l),
        value: status,
        child: Stack(fit: StackFit.expand, children: [
          Stack(fit: StackFit.expand, children: [
            if (!widget.transparentBackground)
              const ColoredBox(color: Color(0xFF030612)),
            if (coverLayer != null && !shapedCover) coverLayer,
            effects,
            if (coverLayer != null && shapedCover) coverLayer,
          ]),
          if (status != null &&
              (_signal == SignalState.unavailable ||
                  _signal == SignalState.idle ||
                  widget.preview))
            SafeArea(
              left: widget.edgeToEdge,
              right: widget.edgeToEdge,
              top: false,
              bottom: false,
              child: Align(
                alignment: widget.cover == null
                    ? Alignment.center
                    : const Alignment(0, .78),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: _buildStatus(context, status),
                ),
              ),
            ),
        ]),
      ),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    WindowFrame.windowFocus.removeListener(_windowFocusListener);
    _disconnect();
    _ticker.dispose();
    _plasmaShader?.dispose();
    _motion.dispose();
    super.dispose();
  }
}
