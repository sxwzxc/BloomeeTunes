import 'dart:async';

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:icons_plus/icons_plus.dart';

class PlayerVolumeEdge extends StatefulWidget {
  const PlayerVolumeEdge({super.key});

  @override
  State<PlayerVolumeEdge> createState() => _PlayerVolumeEdgeState();
}

class _PlayerVolumeEdgeState extends State<PlayerVolumeEdge> {
  static const _edgeWidth = 20.0;
  late final PlayerEngine _engine;
  late final StreamSubscription<double> _volumeSubscription;
  late double _volume;
  bool _visible = false;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _engine = context.read<BloomeePlayerCubit>().bloomeePlayer.engine;
    _volume = _engine.volume;
    _volumeSubscription = _engine.volumeStream.listen((volume) {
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
    unawaited(_engine.setVolume(volume));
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
    return Stack(
      children: [
        Positioned(
          top: 0,
          bottom: 0,
          right: 0,
          width: _edgeWidth,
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
          right: _edgeWidth + MediaQuery.viewPaddingOf(context).right,
          child: IgnorePointer(
            ignoring: !_visible,
            child: ExcludeSemantics(
              excluding: !_visible,
              child: ExcludeFocus(
                excluding: !_visible,
                child: AnimatedOpacity(
                  opacity: _visible ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 300),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Material(
                      color: Colors.black.withValues(alpha: 0.5),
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
                              color: Default_Theme.primaryColor2,
                            ),
                            RotatedBox(
                              quarterTurns: -1,
                              child: SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  inactiveTrackColor: Default_Theme
                                      .primaryColor2
                                      .withValues(alpha: 0.3),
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
