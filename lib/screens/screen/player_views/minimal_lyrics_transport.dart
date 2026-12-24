import 'dart:async';

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/widgets/interaction_motion.dart';
import 'package:Bloomee/screens/widgets/liquid_glass.dart';
import 'package:Bloomee/screens/widgets/play_pause_widget.dart';
import 'package:Bloomee/screens/widgets/player_lighting.dart';
import 'package:Bloomee/screens/widgets/player_progress_bar.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'lyrics_layout.dart';

/// A text-aligned scrubber and three controls without a shared material layer.
class MinimalLyricsTransport extends StatelessWidget {
  const MinimalLyricsTransport({super.key, required this.covered});

  final bool covered;

  @override
  Widget build(BuildContext context) {
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    final l10n = AppLocalizations.of(context)!;
    final active = !covered &&
        PlayerViewActivity.isActive(context) &&
        ModalRoute.isCurrentOf(context) != false;
    final colors = PlayerColors.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    Widget skip({required bool next}) => _TransportKey(
          size: 48,
          pressedScale: .88,
          label: next ? l10n.trayNext : l10n.trayPrevious,
          onTap: active
              ? (next ? player.skipToNext : player.skipToPrevious)
              : null,
          face: (pressed) => Icon(
            next ? Icons.skip_next_rounded : Icons.skip_previous_rounded,
            size: 24,
            color:
                colors.ink.withValues(alpha: pressed || highContrast ? 1 : .62),
          ),
        );

    return SafeArea(
      top: false,
      left: false,
      right: false,
      minimum: const EdgeInsets.only(bottom: 8),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints:
              const BoxConstraints(maxWidth: MinimalLyricsLayout.maxWidth),
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: MinimalLyricsLayout.gutter),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const PlayerProgressBar(minimalLyrics: true),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    skip(next: false),
                    const Flexible(child: SizedBox(width: 40)),
                    BlocSelector<MiniPlayerCubit, MiniPlayerState,
                        (bool, bool, bool)>(
                      selector: (state) => (
                        state.isPlaying,
                        state.isLoading || state.isResolving,
                        state.isCompleted,
                      ),
                      builder: (context, playback) {
                        final (playing, busy, completed) = playback;
                        return _TransportKey(
                          size: 54,
                          pressedScale: .92,
                          label: playing && !completed
                              ? l10n.trayPause
                              : l10n.trayPlay,
                          onTap: !active || busy
                              ? null
                              : () async {
                                  if (mobileMotionPlatform) {
                                    unawaited(HapticFeedback.lightImpact());
                                  }
                                  if (playing && !completed) {
                                    await player.pause();
                                  } else {
                                    if (completed) {
                                      await player.seek(Duration.zero);
                                    }
                                    await player.play();
                                  }
                                },
                          face: (_) => _PlayLens(
                            active: active,
                            child: Center(
                              child: busy
                                  ? SizedBox.square(
                                      dimension: 22,
                                      child: CircularProgressIndicator(
                                          color: colors.ink, strokeWidth: 2),
                                    )
                                  : Icon(
                                      playing && !completed
                                          ? Icons.pause_rounded
                                          : Icons.play_arrow_rounded,
                                      size: 24,
                                      color: colors.ink,
                                    ),
                            ),
                          ),
                        );
                      },
                    ),
                    const Flexible(child: SizedBox(width: 40)),
                    skip(next: true),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TransportKey extends StatefulWidget {
  const _TransportKey({
    required this.size,
    required this.pressedScale,
    required this.label,
    required this.onTap,
    required this.face,
  });

  final double size, pressedScale;
  final String label;
  final VoidCallback? onTap;
  final Widget Function(bool pressed) face;

  @override
  State<_TransportKey> createState() => _TransportKeyState();
}

class _TransportKeyState extends State<_TransportKey> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final pressed = _pressed && enabled;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final ink = PlayerColors.of(context).ink;
    return Tooltip(
      message: widget.label,
      child: Semantics(
        button: true,
        enabled: enabled,
        child: SizedBox.square(
          dimension: widget.size,
          child: Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              IgnorePointer(
                child: AnimatedScale(
                  scale: !reduced && pressed ? widget.pressedScale : 1,
                  duration: reduced
                      ? Duration.zero
                      : Duration(milliseconds: pressed ? 75 : 190),
                  curve: pressed ? Curves.easeOutCubic : Curves.easeOutBack,
                  child: widget.face(pressed),
                ),
              ),
              Material(
                type: MaterialType.transparency,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  splashFactory: NoSplash.splashFactory,
                  highlightColor: Colors.transparent,
                  focusColor: ink.withValues(alpha: .22),
                  hoverColor: ink.withValues(alpha: .07),
                  enableFeedback: false,
                  onTap: widget.onTap,
                  onHighlightChanged: (pressed) =>
                      setState(() => _pressed = pressed),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlayLens extends StatelessWidget {
  const _PlayLens({required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = PlayerColors.of(context);
    final lighting = PlayerLighting.maybeOf(context);
    final highContrast = MediaQuery.highContrastOf(context);
    if (highContrast) {
      return DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: colors.base,
          border: Border.all(color: colors.ink),
        ),
        child: child,
      );
    }

    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        if (lighting != null &&
            active &&
            !MediaQuery.disableAnimationsOf(context))
          Positioned.fill(
            left: -12,
            top: -12,
            right: -12,
            bottom: -12,
            child: PlayerControlHalo(
              lighting: lighting,
              light: colors.light,
              radius: 27,
              intensity: .42,
              compact: true,
            ),
          ),
        LiquidGlassSurface(
          borderRadius: 27,
          capsule: true,
          bezelWidth: 7,
          refraction: .68,
          blurSigma: .8,
          fallbackBlurSigma: 2,
          tintColor: Colors.transparent,
          brightness: colors.light ? Brightness.light : Brightness.dark,
          iosStyle: LiquidGlassIosStyle.clear,
          enabled: active,
          child: CustomPaint(
            foregroundPainter: const _LensRim(),
            child: child,
          ),
        ),
      ],
    );
  }
}

class _LensRim extends CustomPainter {
  const _LensRim();

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = .8;
    canvas.drawCircle(
      size.center(Offset.zero),
      (size.shortestSide - stroke) / 2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xB3FFFFFF), Color(0x13FFFFFF), Color(0x42FFFFFF)],
          stops: [0, .54, 1],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(_LensRim oldDelegate) => false;
}
