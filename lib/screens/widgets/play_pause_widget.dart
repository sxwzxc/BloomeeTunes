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
    final glass = PlayerLighting.modeOf(context) == PlayerFlowMode.obsidian;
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
    final lighting = PlayerLighting.maybeOf(context);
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
    if (lighting == null) return button;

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
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _PlayHalo(lighting, buttonColor, colors.light,
                    size / 2, widget.glowIntensity),
              ),
            ),
          ),
        ),
        button,
      ],
    );
  }
}

class _PlayHalo extends CustomPainter {
  _PlayHalo(
      this.frame, this.buttonColor, this.isLight, this.radius, this.intensity)
      : super(repaint: Listenable.merge([frame, buttonColor]));

  final ValueListenable<PlayerLightFrame> frame;
  final Animation<Color?> buttonColor;
  final bool isLight;
  final double radius;
  final double intensity;

  @override
  void paint(Canvas canvas, Size size) {
    final t = frame.value.time;
    final color = frame.value.railAccent ?? buttonColor.value!;
    final tint = Color.lerp(color, Colors.white, isLight ? .26 : .55)!;
    final center = size.center(Offset.zero);
    final paint = Paint()
      ..blendMode = isLight ? BlendMode.srcOver : BlendMode.screen;

    // Broad feathered stops approximate a soft blur without an offscreen pass.
    void light(Offset origin, double extent, Color tint, double alpha) {
      final opacity = alpha * intensity;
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

    light(center, radius * 1.78, tint, isLight ? .27 : .36);
    for (final (shade, phase, x, y, pulse) in [
      (tint, 0.0, .52, .71, .39),
      (Color.lerp(tint, color, .25)!, 2.1, .68, .43, .57),
      (Color.lerp(tint, Colors.white, .16)!, 4.2, .37, .83, .48),
    ]) {
      final breath = math.sin(t * pulse + phase);
      final orbit = Offset(
          math.sin(t * x + phase) * .11, math.cos(t * y + phase * 1.3) * .095);
      light(center + orbit * radius, radius * 1.64 * (1 + .055 * breath), shade,
          (isLight ? .12 : .17) * (1 + .15 * breath));
    }
  }

  @override
  bool shouldRepaint(_PlayHalo oldDelegate) =>
      frame != oldDelegate.frame ||
      buttonColor != oldDelegate.buttonColor ||
      isLight != oldDelegate.isLight ||
      radius != oldDelegate.radius ||
      intensity != oldDelegate.intensity;
}
