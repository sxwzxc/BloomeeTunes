import 'dart:async';

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:icons_plus/icons_plus.dart';

import 'system_volume_edge.dart';
import 'scrub_preview.dart';

class PlayerVolumeEdge extends StatefulWidget {
  const PlayerVolumeEdge({
    super.key,
    required this.edgeWidth,
    this.interactiveSlider = true,
  });

  final double edgeWidth;
  final bool interactiveSlider;

  @override
  State<PlayerVolumeEdge> createState() => _PlayerVolumeEdgeState();
}

class _PlayerVolumeEdgeState extends State<PlayerVolumeEdge> {
  late final BloomeePlayerCubit _player;
  late final StreamSubscription<double> _volumeSubscription;
  late double _volume;
  bool _visible = false;
  Timer? _hideTimer;
  late final AppLifecycleListener _lifecycle;
  double? _dragBaseline, _pending;
  double _dragDisplacement = 0;
  bool _writing = false;
  Size? _size;

  @override
  void initState() {
    super.initState();
    _player = context.read<BloomeePlayerCubit>();
    _volume = _player.volume;
    _volumeSubscription = _player.volumeStream.listen((volume) {
      if (!_writing && _volume != volume) setState(() => _volume = volume);
    });
    _lifecycle = AppLifecycleListener(onInactive: _endDrag);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    if ((_size != null && _size != size) ||
        ModalRoute.isCurrentOf(context) == false) _endDrag();
    _size = size;
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _volumeSubscription.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  void _setVolume(double volume) {
    if (_volume == volume) return;
    setState(() => _volume = volume);
    _pending = volume;
    if (!_writing) unawaited(_writeVolume());
  }

  Future<void> _writeVolume() async {
    _writing = true;
    try {
      while (mounted && _pending != null) {
        final value = _pending!;
        _pending = null;
        try {
          await _player.setVolume(value);
        } catch (error) {
          debugPrint('Set player volume: $error');
        }
      }
    } finally {
      _writing = false;
      if (mounted && _volume != _player.volume)
        setState(() => _volume = _player.volume);
    }
  }

  void _startDrag() {
    _dragBaseline = _volume;
    _dragDisplacement = 0;
    _keepVisible();
  }

  void _dragBy(double dy) {
    if (_dragBaseline case final baseline?) {
      _dragDisplacement -= dy / 200;
      _setVolume((baseline + _dragDisplacement).clamp(0.0, 1.0));
    }
  }

  void _endDrag() {
    final hadBaseline = _dragBaseline != null;
    _dragBaseline = null;
    if (hadBaseline && mounted) setState(() {});
    _scheduleHide();
  }

  void _keepVisible() {
    _hideTimer?.cancel();
    if (!_visible) setState(() => _visible = true);
  }

  void _scheduleHide() {
    if (!_visible) return;
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      setState(() => _visible = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colorsOf(context);
    // The portrait gutter may be narrower than the full slider. Keep the
    // meter visible, but don't let it take gestures from the cover.
    final interactive = _visible && widget.interactiveSlider;
    return Stack(
      children: [
        Positioned(
          top: 0,
          bottom: 0,
          right: 0,
          width: widget.edgeWidth,
          child: RawGestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            gestures: {
              VolumeEdgeDragRecognizer: GestureRecognizerFactoryWithHandlers<
                  VolumeEdgeDragRecognizer>(
                () => VolumeEdgeDragRecognizer(
                    debugOwner: this, touchOnly: false),
                (recognizer) {
                  recognizer
                    // An uncontested recognizer can win before the first move.
                    ..onlyAcceptDragOnThreshold = true
                    ..dragStartBehavior = DragStartBehavior.down
                    ..gestureSettings = MediaQuery.gestureSettingsOf(context)
                    ..allowStart =
                        ((point) => volumeGestureStartAllowed(context, point))
                    ..onStart = ((_) => _startDrag())
                    ..onUpdate = ((details) => _dragBy(details.delta.dy))
                    ..onEnd = ((_) => _endDrag())
                    ..onCancel = _endDrag;
                },
              ),
            },
          ),
        ),
        Positioned(
          top: 8,
          bottom: 8,
          right: widget.interactiveSlider
              ? widget.edgeWidth + MediaQuery.viewPaddingOf(context).right
              : 8,
          child: IgnorePointer(
            ignoring: !interactive,
            child: ExcludeSemantics(
              excluding: !interactive,
              child: ExcludeFocus(
                excluding: !interactive,
                child: AnimatedOpacity(
                  opacity: _visible ? 1.0 : 0.0,
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 300),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Material(
                      color: colors.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(20),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _volume == 0
                                  ? MingCute.volume_off_fill
                                  : MingCute.volume_fill,
                              color: colors.onSurface,
                            ),
                            RotatedBox(
                              quarterTurns: -1,
                              child: SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  inactiveTrackColor: colors.outline,
                                  thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 6,
                                  ),
                                  overlayShape: const RoundSliderOverlayShape(
                                    overlayRadius: 16,
                                  ),
                                  trackShape:
                                      const RoundedRectSliderTrackShape(),
                                  trackHeight: 10,
                                ),
                                child: Stack(
                                    fit: StackFit.passthrough,
                                    alignment: Alignment.center,
                                    children: [
                                      Slider(
                                        value: _volume,
                                        onChangeStart: (_) => _startDrag(),
                                        onChanged: _setVolume,
                                        onChangeEnd: (_) => _endDrag(),
                                      ),
                                      if (_dragBaseline case final start?)
                                        Positioned.fill(
                                            child: IgnorePointer(
                                                child: CustomPaint(
                                          painter: ScrubPositionTick(
                                              fraction: start,
                                              inset: 14,
                                              color: colors.onSurface),
                                        ))),
                                    ]),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
