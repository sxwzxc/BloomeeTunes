import 'dart:async';
import 'dart:io';

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/core/models/visualizer_frame.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/utils/artwork_glow_color.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'visualizer_labels.dart';
import 'visualizer_motion.dart';
import 'visualizer_painter.dart';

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
    final profile = context.select((VisualizerCubit c) => c.state[surface]);
    final cubit = context.read<BloomeePlayerCubit>();
    final player = cubit.bloomeePlayer;
    return StreamBuilder(
      stream: player.mediaItem,
      initialData: player.mediaItem.valueOrNull,
      builder: (context, snapshot) {
        final art = snapshot.data?.artUri?.toString() ??
            player.currentTrackInfo.thumbnail.url;
        return _LiveCanvas(
          profile: profile,
          preview: preview,
          edgeToEdge: edgeToEdge,
          frames: cubit.visualizerFrames,
          artwork: profile.params.palette == VisualPalette.artwork ? art : '',
        );
      },
    );
  }
}

class _LiveCanvas extends StatefulWidget {
  const _LiveCanvas(
      {required this.profile,
      required this.preview,
      required this.edgeToEdge,
      required this.frames,
      required this.artwork});
  final VisualizerProfile profile;
  final bool preview;
  final bool edgeToEdge;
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
  SignalState _signal = SignalState.acquiring;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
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
    if (before.style != after.style ||
        before.params.bands != after.params.bands ||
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
    final playerColors = widget.edgeToEdge ? PlayerColors.of(context) : null;
    return RepaintBoundary(
      child: Semantics(
        image: true,
        label: style.label(l),
        value: status,
        child: Stack(fit: StackFit.expand, children: [
          if (!widget.edgeToEdge &&
              (style == VisualStyle.retro || style == VisualStyle.scope))
            const ColoredBox(color: Color(0xCC08090F)),
          CustomPaint(
            painter: VisualizerPainter(_motion, widget.profile, _art, _reduced,
                edgeToEdge: widget.edgeToEdge),
            willChange: _signal == SignalState.live && !_reduced,
          ),
          if (status != null &&
              (_signal == SignalState.unavailable ||
                  _signal == SignalState.idle ||
                  widget.preview))
            SafeArea(
              left: widget.edgeToEdge,
              right: widget.edgeToEdge,
              top: false,
              bottom: false,
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(status,
                      textAlign: TextAlign.center,
                      style: AppTheme.secondoryTextStyleMedium.copyWith(
                          color: playerColors?.ink ?? AppTheme.primaryColor2,
                          fontSize: 13,
                          shadows: [
                            Shadow(
                                color: playerColors?.base ?? Colors.black,
                                blurRadius: 5),
                          ])),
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
    _motion.dispose();
    super.dispose();
  }
}
