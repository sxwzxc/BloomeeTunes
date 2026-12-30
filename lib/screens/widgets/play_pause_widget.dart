// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/screens/widgets/player_lighting.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:icons_plus/icons_plus.dart';

class PlayPauseButton extends StatefulWidget {
  final double size;
  final VoidCallback? onPlay;
  final VoidCallback? onPause;
  final bool isPlaying;
  final double glowIntensity;
  const PlayPauseButton({
    super.key,
    this.size = 60,
    this.onPlay,
    this.onPause,
    this.isPlaying = false,
    this.glowIntensity = 1,
  }) : assert(glowIntensity >= 0 && glowIntensity <= 1);
  @override
  State<PlayPauseButton> createState() => _PlayPauseButtonState();
}

class _PlayPauseButtonState extends State<PlayPauseButton>
    with SingleTickerProviderStateMixin {
  late AnimationController _colorController;

  @override
  void initState() {
    super.initState();
    _colorController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );

    // Set initial state
    if (widget.isPlaying) {
      _colorController.value = 1.0;
    }
  }

  @override
  void didUpdateWidget(covariant PlayPauseButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isPlaying != widget.isPlaying) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _colorController.value = widget.isPlaying ? 1 : 0;
      } else if (widget.isPlaying) {
        _colorController.forward();
      } else {
        _colorController.reverse();
      }
    }
  }

  @override
  void dispose() {
    _colorController.dispose();
    super.dispose();
  }

  void _togglePlayPause() {
    if (widget.isPlaying) {
      widget.onPause?.call();
    } else {
      widget.onPlay?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final colors = PlayerColors.of(context);
    final windows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    final glass = !windows &&
        PlayerLighting.modeOf(context) == PlayerFlowMode.obsidian;
    final playing = glass
        ? (colors.light ? colors.rose : const Color(0xffffe6f3))
        : (colors.light ? colors.accent : Default_Theme.accentColor1);
    final paused = colors.light
        ? colors.rose
        : glass
            ? const Color(0xfffba6cd)
            : Default_Theme.accentColor2;
    final glyph = colors.light
        ? Colors.white
        : glass
            ? const Color(0xff391632)
            : Default_Theme.primaryColor1;
    final buttonColor = ColorTween(begin: paused, end: playing)
        .chain(CurveTween(curve: Curves.easeOutCubic))
        .animate(_colorController);
    final lighting = windows ? null : PlayerLighting.maybeOf(context);
    final reduced = MediaQuery.disableAnimationsOf(context);

    final button = GestureDetector(
      onTap: _togglePlayPause,
      child: AnimatedBuilder(
        animation: buttonColor,
        builder: (context, child) {
          final color = buttonColor.value!;
          return Container(
            decoration: BoxDecoration(
              boxShadow: lighting == null
                  ? [
                      BoxShadow(
                        color: color.withValues(
                            alpha: (colors.light ? .25 : .6) *
                                widget.glowIntensity),
                        spreadRadius: 1,
                        blurRadius: 20,
                      )
                    ]
                  : null,
              shape: BoxShape.circle,
              color: color,
            ),
            width: size,
            height: size,
            child: Center(
              child: AnimatedSwitcher(
                duration:
                    reduced ? Duration.zero : const Duration(milliseconds: 200),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) {
                  return RotationTransition(
                    turns: Tween<double>(begin: 0.5, end: 1.0).animate(
                      CurvedAnimation(
                        parent: animation,
                        curve: Curves.easeOutCubic,
                      ),
                    ),
                    child: FadeTransition(
                      opacity: animation,
                      child: child,
                    ),
                  );
                },
                child: widget.isPlaying
                    ? Icon(
                        FontAwesome.pause_solid,
                        key: const ValueKey('pause'),
                        size: size * 0.5,
                        color: glyph,
                      )
                    : Icon(
                        MingCute.play_fill,
                        key: const ValueKey('play'),
                        size: size * 0.5,
                        color: glyph,
                      ),
              ),
            ),
          );
        },
      ),
    );
    final buttonLayer = RepaintBoundary(child: button);
    if (lighting == null) return buttonLayer;

    // The light can spill beyond the button without growing its hit target.
    final bleed = size * .48;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: -bleed,
          right: -bleed,
          top: -bleed,
          bottom: -bleed,
          child: PlayerControlHalo(
            lighting: lighting,
            buttonColor: buttonColor,
            light: colors.light,
            radius: size / 2,
            intensity: widget.glowIntensity,
          ),
        ),
        buttonLayer,
      ],
    );
  }
}

class PlayerControlHalo extends StatelessWidget {
  const PlayerControlHalo({
    super.key,
    required this.lighting,
    required this.light,
    required this.radius,
    required this.intensity,
    this.buttonColor,
    this.compact = false,
  });

  final ValueListenable<PlayerLightFrame> lighting;
  final Animation<Color?>? buttonColor;
  final bool light;
  final double radius, intensity;
  final bool compact;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _PlayHalo(
                lighting, buttonColor, light, radius, intensity, compact),
          ),
        ),
      );
}

class _PlayHalo extends CustomPainter {
  _PlayHalo(this.frame, this.buttonColor, this.isLight, this.radius,
      this.intensity, this.compact)
      // The halo owns the lighting repaint. The button geometry and glyph stay
      // in their separate RepaintBoundary.
      : super(repaint: Listenable.merge([frame, buttonColor]));

  final ValueListenable<PlayerLightFrame> frame;
  final Animation<Color?>? buttonColor;
  final bool isLight;
  final double radius;
  final double intensity;
  final bool compact;

  @override
  void paint(Canvas canvas, Size size) {
    final lighting = frame.value;
    final t = lighting.time;
    final color = buttonColor?.value ?? lighting.rail.tip;
    // Reduce reach and settle intensity on the same ramp as the progress rail.
    final radius = this.radius * (compact ? .75 : 1);
    final gain = intensity * (compact ? .55 + .45 * lighting.motion : 1);
    final tint = Color.lerp(color, Colors.white, isLight ? .26 : .55)!;
    final center = size.center(Offset.zero);
    final paint = Paint()
      ..blendMode = isLight ? BlendMode.srcOver : BlendMode.screen;

    // Broad feathered stops approximate a soft blur without an offscreen pass.
    void light(Offset origin, double extent, Color tint, double alpha) {
      final opacity = alpha * gain;
      paint.shader = ui.Gradient.radial(origin, extent, [
        tint.withValues(alpha: opacity),
        tint.withValues(alpha: opacity * .92),
        tint.withValues(alpha: opacity * .39),
        tint.withValues(alpha: 0),
      ], const [
        0,
        .52,
        .73,
        1
      ]);
      canvas.drawCircle(origin, extent, paint);
    }

    final breath = .68 * math.sin(t * 1.16 + .25) + .32 * math.sin(t * .53);
    light(center, radius * (1.78 + .075 * breath), tint,
        (isLight ? .25 : .31) * (1 + .14 * breath));

    // Offset the lobes toward the rim so the solid button doesn't hide the
    // motion. Different speeds, sway and breathing keep them out of sync.
    for (final (shade, phase, drift, pulse, gain) in [
      (tint, 2.85, .68, 1.03, 1.0),
      (Color.lerp(tint, color, .23)!, -.92, -.49, 1.43, .78),
    ]) {
      final swell = math.sin(t * pulse + phase);
      final sway = math.sin(t * (pulse * .61) - phase);
      final angle = phase + t * drift + .46 * sway;
      final reach = radius * (.68 + .13 * swell);
      final origin = center + Offset(math.cos(angle), math.sin(angle)) * reach;
      canvas.save();
      canvas.translate(origin.dx, origin.dy);
      canvas.rotate(angle + math.pi / 2 + .32 * sway);
      canvas.scale(radius * (.95 + .13 * swell), radius * (.83 + .1 * sway));
      light(Offset.zero, 1, shade,
          (isLight ? .26 : .33) * gain * (1 + .24 * swell));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_PlayHalo oldDelegate) =>
      frame != oldDelegate.frame ||
      buttonColor != oldDelegate.buttonColor ||
      isLight != oldDelegate.isLight ||
      radius != oldDelegate.radius ||
      intensity != oldDelegate.intensity ||
      compact != oldDelegate.compact;
}
