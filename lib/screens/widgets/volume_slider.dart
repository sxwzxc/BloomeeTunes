import 'dart:async';

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:icons_plus/icons_plus.dart';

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

  @override
  void initState() {
    super.initState();
    _player = context.read<BloomeePlayerCubit>();
    _volume = _player.volume;
    _volumeSubscription = _player.volumeStream.listen((volume) {
      if (_volume != volume) setState(() => _volume = volume);
    });
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _volumeSubscription.cancel();
    super.dispose();
  }

  void _setVolume(double volume) {
    if (_volume == volume) return;
    setState(() => _volume = volume);
    unawaited(_player.setVolume(volume));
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
              VerticalDragGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<
                      VerticalDragGestureRecognizer>(
                () => VerticalDragGestureRecognizer(debugOwner: this),
                (recognizer) {
                  recognizer
                    // An uncontested recognizer can win before the first move.
                    ..onlyAcceptDragOnThreshold = true
                    ..dragStartBehavior = DragStartBehavior.down
                    ..gestureSettings = MediaQuery.gestureSettingsOf(context)
                    ..onStart = ((_) => _keepVisible())
                    ..onUpdate = ((details) => _setVolume(
                        (_volume - details.delta.dy / 200).clamp(0.0, 1.0)))
                    ..onEnd = ((_) => _scheduleHide())
                    ..onCancel = _scheduleHide;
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
                  duration: const Duration(milliseconds: 300),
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
                                child: Slider(
                                  value: _volume,
                                  onChangeStart: (_) => _keepVisible(),
                                  onChanged: _setVolume,
                                  onChangeEnd: (_) => _scheduleHide(),
                                ),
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
