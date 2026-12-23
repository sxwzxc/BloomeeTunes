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
import 'package:Bloomee/utils/artwork_glow_color.dart';
import 'package:Bloomee/utils/load_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'visualizer_labels.dart';
import 'visualizer_motion.dart';
import 'visualizer_painter.dart';

class PlayerCover extends StatelessWidget {
  const PlayerCover({super.key, this.fit = BoxFit.contain});
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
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

class MusicVisualizer extends StatelessWidget {
  const MusicVisualizer({
    super.key,
    required this.surface,
    this.preview = false,
    this.edgeToEdge = false,
  });

  final VisualSurface surface;
  final bool preview;
  final bool edgeToEdge;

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
        final blend = surface == VisualSurface.player &&
            profile.playerMode == PlayerVisualMode.both;
        return _LiveCanvas(
          profile: profile,
          intensity: intensity,
          preview: preview,
          edgeToEdge: edgeToEdge,
          transparentBackground: !preview,
          frames: cubit.visualizerFrames,
          artwork: profile.params.palette == VisualPalette.artwork ? art : '',
          cover: blend ? const PlayerCover(fit: BoxFit.cover) : null,
        );
      },
    );
  }
}

class _IntegratedCover extends StatelessWidget {
  const _IntegratedCover({required this.style, required this.cover});
  final VisualStyle style;
  final Widget cover;

  @override
  Widget build(BuildContext context) {
    final bottom = style == VisualStyle.retro || style == VisualStyle.ridges;
    final (diameter, discCore) = switch (style) {
      VisualStyle.halo => (.56, .90),
      VisualStyle.blackHole => (.42, .84),
      VisualStyle.kaleidoscope => (.60, .82),
      VisualStyle.tunnel => (.51, .68),
      VisualStyle.stars => (.58, null),
      VisualStyle.warp => (.82, null),
      VisualStyle.retro => (.84, null),
      VisualStyle.ridges => (.67, null),
      VisualStyle.aurora || VisualStyle.plasma => (.91, null),
      _ => (.79, null),
    };
    Widget feather(Widget child, Gradient mask) => ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) => mask.createShader(bounds),
          child: child,
        );
    // The inner disc fits the photon ring. Open scenes instead keep the sleeve's
    // corners and let stars and filaments show through a softer lower edge.
    final image = discCore != null
        ? feather(
            cover,
            RadialGradient(
              colors: const [
                Colors.white,
                Color(0xF2FFFFFF),
                Colors.transparent
              ],
              stops: [0, discCore, 1],
            ))
        : feather(
            feather(
                cover,
                const LinearGradient(
                  colors: [
                    Colors.transparent,
                    Color(0xCAFFFFFF),
                    Colors.white,
                    Color(0xCAFFFFFF),
                    Colors.transparent
                  ],
                  stops: [0, .085, .5, .915, 1],
                )),
            LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: const [
                Colors.transparent,
                Color(0xE5FFFFFF),
                Color(0xEDFFFFFF),
                Colors.transparent
              ],
              stops: [0, .09, bottom ? .58 : .69, 1],
            ));
    return LayoutBuilder(builder: (context, constraints) {
      final side = constraints.biggest.shortestSide * diameter;
      return Align(
        alignment: bottom ? const Alignment(0, -.66) : Alignment.center,
        child: SizedBox.square(
          dimension: side,
          child: PlayerLighting.modeOf(context) == PlayerFlowMode.bloom
              ? Stack(clipBehavior: Clip.none, fit: StackFit.expand, children: [
                  const PlayerBloom(),
                  RepaintBoundary(child: image),
                ])
              : PlayerCoverShadow(
                  feathered: true,
                  disc: discCore != null,
                  child: RepaintBoundary(child: image),
                ),
        ),
      );
    });
  }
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
    _visible = PlayerViewActivity.isActive(context) &&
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
    if (!_visible ||
        !(state == null ||
            state == AppLifecycleState.resumed ||
            (desktop && state == AppLifecycleState.inactive))) {
      _disconnect();
      return;
    }
    _subscription ??= widget.frames.listen(_accept, onDone: () {
      _accept(const VisualizerFrame(SignalState.idle));
    });
  }

  void _disconnect() {
    _subscription?.cancel();
    _subscription = null;
    _ticker.stop();
    _sampleClock.stop();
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
    if (dt.inMicroseconds < 15500) return;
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
    final effect = CustomPaint(
      key: ValueKey(style),
      painter: VisualizerPainter(_motion, widget.profile, _art, _reduced,
          edgeToEdge: widget.edgeToEdge,
          transparentBackground: widget.transparentBackground || cover != null,
          plasmaShader: _plasmaShader),
      willChange: _signal == SignalState.live && !_reduced,
    );
    // Cross-fade only effects. A single cover stays below both painters, and
    // switching composition modes must not retain an outgoing opaque scene.
    Widget visual = Stack(fit: StackFit.expand, children: [
      if (!widget.transparentBackground)
        const ColoredBox(color: Color(0xFF030612)),
      if (cover != null) _IntegratedCover(style: style, cover: cover),
      if (_reduced)
        effect
      else
        AnimatedSwitcher(
          key: ValueKey(cover != null),
          duration: const Duration(milliseconds: 320),
          switchInCurve: Curves.easeInOut,
          switchOutCurve: Curves.easeInOut,
          layoutBuilder: (current, previous) => Stack(
            fit: StackFit.expand,
            children: [...previous, if (current != null) current],
          ),
          child: effect,
        ),
    ]);
    if (widget.edgeToEdge) {
      visual = ShaderMask(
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
        child: visual,
      );
    }
    return RepaintBoundary(
      child: Semantics(
        image: true,
        label: style.label(l),
        value: status,
        child: Stack(fit: StackFit.expand, children: [
          visual,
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
    _disconnect();
    _ticker.dispose();
    _plasmaShader?.dispose();
    _motion.dispose();
    super.dispose();
  }
}
