import 'dart:math';
import 'dart:ui';

import 'package:Bloomee/blocs/add_to_playlist/cubit/add_to_playlist_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/constants/route_paths.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/theme/astertune_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/widgets/astertune_surface.dart';
import 'package:Bloomee/screens/widgets/liquid_glass.dart';
import 'package:Bloomee/screens/widgets/media_metadata_links.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/utils/load_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:icons_plus/icons_plus.dart';

void _openPlayer(BuildContext context) {
  HapticFeedback.selectionClick();
  context.read<PlayerOverlayCubit>().showPlayer();
}

class MiniPlayerWidget extends StatelessWidget {
  const MiniPlayerWidget({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<MiniPlayerCubit, MiniPlayerState>(
      builder: (context, state) {
        // The shell extends the song list behind this slot. Keep its tap
        // target stationary even while the card itself slides into place.
        return IgnorePointer(
          ignoring: !state.isVisible,
          child: ExcludeSemantics(
            excluding: !state.isVisible,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: () => _openPlayer(context),
              child: ClipRect(
                child: AnimatedSwitcher(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 350),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) {
                    return SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 1.5),
                        end: Offset.zero,
                      ).animate(CurvedAnimation(
                        parent: animation,
                        curve: Curves.easeOutCubic,
                      )),
                      child: child,
                    );
                  },
                  child: state.isVisible
                      ? MiniPlayerCard(
                          key: const ValueKey('mini_player'), state: state)
                      : const SizedBox.shrink(key: ValueKey('empty')),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class MiniPlayerCard extends StatefulWidget {
  final MiniPlayerState state;
  const MiniPlayerCard({super.key, required this.state});

  @override
  State<MiniPlayerCard> createState() => _MiniPlayerCardState();
}

class _MiniPlayerCardState extends State<MiniPlayerCard>
    with TickerProviderStateMixin {
  double _dragOffset = 0;
  double _snapStartOffset = 0;
  late final AnimationController _snapController;
  late final AnimationController _waveController;

  static const double _swipeThreshold = 80;

  @override
  void initState() {
    super.initState();
    _snapController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    )..addListener(_onSnapTick);

    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimations();
  }

  @override
  void didUpdateWidget(covariant MiniPlayerCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.isPlaying != widget.state.isPlaying) {
      _syncAnimations();
    }
  }

  void _syncAnimations() {
    if (widget.state.isPlaying &&
        !MediaQuery.disableAnimationsOf(context) &&
        PlayerViewActivity.isActive(context)) {
      if (!_waveController.isAnimating) _waveController.repeat();
    } else {
      _waveController.stop();
    }
  }

  void _onSnapTick() {
    setState(() {
      _dragOffset = lerpDouble(
        _snapStartOffset,
        0,
        Curves.easeOutCubic.transform(_snapController.value),
      )!;
    });
  }

  @override
  void dispose() {
    _snapController
      ..removeListener(_onSnapTick)
      ..dispose();
    _waveController.dispose();
    super.dispose();
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    if (_snapController.isAnimating) _snapController.stop();
    setState(() {
      _dragOffset += details.delta.dx * 0.85;
    });
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;

    if (_dragOffset < -_swipeThreshold || velocity < -600) {
      HapticFeedback.mediumImpact();
      player.skipToNext();
    } else if (_dragOffset > _swipeThreshold || velocity > 600) {
      HapticFeedback.mediumImpact();
      player.skipToPrevious();
    }

    _snapBack();
  }

  void _snapBack() {
    if (MediaQuery.disableAnimationsOf(context)) {
      setState(() => _dragOffset = 0);
    } else {
      _snapStartOffset = _dragOffset;
      _snapController.forward(from: 0);
    }
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if ((details.primaryVelocity ?? 0) < -200) {
      HapticFeedback.lightImpact();
      context.read<PlayerOverlayCubit>().showPlayer();
    }
  }

  @override
  Widget build(BuildContext context) {
    final song = widget.state.track!;
    final labels = AppLocalizations.of(context)!;
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;

    return RepaintBoundary(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onHorizontalDragUpdate: _onHorizontalDragUpdate,
        onHorizontalDragEnd: _onHorizontalDragEnd,
        onHorizontalDragCancel: _snapBack,
        onVerticalDragEnd: _onVerticalDragEnd,
        child: Transform.translate(
          offset: Offset(_dragOffset, 0),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
            child: _MiniPlayerMaterial(
              key: const ValueKey('mini-player-glass'),
              playing: widget.state.isPlaying,
              child: Stack(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 7, 6, 12),
                    child: LayoutBuilder(builder: (context, constraints) {
                      final desktop = MediaQuery.sizeOf(context).width > 800 &&
                          constraints.maxWidth >= 420;
                      final compact = constraints.maxWidth < 290;
                      return Row(
                        children: [
                          Expanded(
                            child: Tooltip(
                              message: labels.visualizerPlayer,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () => _openPlayer(context),
                                child: ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(minHeight: 48),
                                  child: Row(children: [
                                    if (constraints.maxWidth >= 222) ...[
                                      _Artwork(
                                        imageUrl: song.thumbnail.urlLow ??
                                            song.thumbnail.url,
                                        fallbackUrl: song.thumbnail.url,
                                        size: compact ? 38 : 46,
                                      ),
                                      SizedBox(width: compact ? 8 : 12),
                                    ],
                                    Expanded(
                                        child: _TrackInfo(
                                      song: song,
                                      waveController: _waveController,
                                      isPlaying: widget.state.isPlaying,
                                      showWave: !compact,
                                    )),
                                  ]),
                                ),
                              ),
                            ),
                          ),
                          if (desktop)
                            _ControlButton(
                              icon: FontAwesome.backward_step_solid,
                              label: labels.trayPrevious,
                              size: 20,
                              onPressed: player.skipToPrevious,
                            ),
                          _PlayPauseButton(state: widget.state),
                          _ControlButton(
                            icon: FontAwesome.forward_step_solid,
                            label: labels.trayNext,
                            size: 20,
                            onPressed: player.skipToNext,
                          ),
                          _ControlButton(
                            icon: FontAwesome.plus_solid,
                            label: labels.menuAddToPlaylist,
                            size: 18,
                            onPressed: () {
                              context.read<AddToPlaylistCubit>().setTrack(song);
                              context.pushNamed(RoutePaths.addToPlaylistScreen);
                            },
                          ),
                        ],
                      );
                    }),
                  ),
                  if (!widget.state.isCompleted) const _GlowingProgressBar(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniPlayerMaterial extends StatelessWidget {
  const _MiniPlayerMaterial(
      {super.key, required this.playing, required this.child});

  final bool playing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = AsterTuneTheme.of(context);
    final glass = theme.miniPlayer;
    final liquidEnabled = context.select((SettingsCubit? settings) =>
        settings?.state.playerTheme.miniPlayerLiquidGlass ?? true);
    if (!liquidEnabled || MediaQuery.highContrastOf(context)) {
      return AsterTuneGlassPanel(
        glass: glass,
        radius: AsterTuneTheme.miniRadius,
        shadow: theme.floatingShadow,
        edge: playing && theme.isDark ? theme.selectionEdge : glass.edge,
        solid: true,
        child: child,
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AsterTuneTheme.miniRadius),
        boxShadow: [theme.floatingShadow],
      ),
      child: LiquidGlassSurface(
        borderRadius: AsterTuneTheme.miniRadius,
        blurSigma: glass.sigma,
        fallbackBlurSigma: glass.sigma,
        tintColor: glass.tint,
        fallbackTintColor: glass.tint,
        iosTintColor: glass.tint.withValues(alpha: theme.isDark ? .52 : .64),
        enabled: PlayerViewActivity.isActive(context),
        repaintBoundary: false,
        child: Material(type: MaterialType.transparency, child: child),
      ),
    );
  }
}

class _Artwork extends StatelessWidget {
  final String imageUrl;
  final String fallbackUrl;
  final double size;

  const _Artwork({
    required this.imageUrl,
    required this.fallbackUrl,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: LoadImageCached(
        imageUrl: imageUrl,
        fallbackUrl: fallbackUrl,
        fit: BoxFit.cover,
        width: size,
        height: size,
      ),
    );
  }
}

class _TrackInfo extends StatelessWidget {
  final Track song;
  final AnimationController waveController;
  final bool isPlaying;
  final bool showWave;

  const _TrackInfo({
    required this.song,
    required this.waveController,
    required this.isPlaying,
    required this.showWave,
  });

  @override
  Widget build(BuildContext context) {
    final theme = AsterTuneTheme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (isPlaying && showWave) ...[
              _NowPlayingWave(controller: waveController),
              const SizedBox(width: 7),
            ],
            Expanded(
              child: Text(
                song.title,
                style: TextStyle(
                  fontFamily: 'Unageo',
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  height: 1.16,
                  color: isPlaying ? theme.miniTitle : theme.colors.onSurface,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        TrackMetadataLinks(
          track: song,
          style: TextStyle(
            fontFamily: 'Unageo',
            fontWeight: FontWeight.w600,
            fontSize: 12,
            height: 1.16,
            color: theme.miniSubtitle,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

class _NowPlayingWave extends StatelessWidget {
  final AnimationController controller;
  const _NowPlayingWave({required this.controller});

  @override
  Widget build(BuildContext context) {
    final theme = AsterTuneTheme.of(context);
    return RepaintBoundary(
      child: CustomPaint(
        size: const Size(18, 14),
        painter: _WavePainter(
          animation: controller,
          color: theme.isDark
              ? theme.colors.onSecondaryContainer
              : theme.colors.secondary,
        ),
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  final Animation<double> animation;
  final Color color;

  _WavePainter({required this.animation, required this.color})
      : super(repaint: animation);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    const barCount = 4;
    final spacing = size.width / barCount;
    for (int i = 0; i < barCount; i++) {
      final phase = i * 0.8;
      final amplitude = size.height * 0.4;
      final wave = sin((animation.value * 2 * pi) + phase);
      final barHeight = (amplitude * (wave + 1) / 2) + (size.height * 0.15);
      final x = (i * spacing) + spacing / 2;
      canvas.drawLine(Offset(x, (size.height - barHeight) / 2),
          Offset(x, (size.height + barHeight) / 2), paint);
    }
  }

  @override
  bool shouldRepaint(_WavePainter oldDelegate) =>
      oldDelegate.animation != animation || oldDelegate.color != color;
}

class _PlayPauseButton extends StatelessWidget {
  final MiniPlayerState state;
  const _PlayPauseButton({required this.state});

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context)!;
    final theme = AsterTuneTheme.of(context);
    if (state.isLoading || state.isResolving) {
      return Semantics(
        button: true,
        enabled: false,
        label: labels.trayPlay,
        child: SizedBox.square(
          dimension: 48,
          child: Center(
            child: MediaQuery.disableAnimationsOf(context)
                ? Icon(Icons.hourglass_top_rounded,
                    size: 20, color: theme.miniTitle)
                : SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: theme.miniTitle,
                    ),
                  ),
          ),
        ),
      );
    }

    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    return _ControlButton(
      icon: state.isCompleted
          ? FontAwesome.rotate_right_solid
          : state.isPlaying
              ? FontAwesome.pause_solid
              : FontAwesome.play_solid,
      label: state.isPlaying && !state.isCompleted
          ? labels.trayPause
          : labels.trayPlay,
      size: 17,
      primary: true,
      onPressed: state.isCompleted
          ? player.rewind
          : state.isPlaying
              ? player.pause
              : player.play,
    );
  }
}

class _ControlButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final double size;
  final bool primary;
  final VoidCallback onPressed;

  const _ControlButton({
    required this.icon,
    required this.label,
    required this.size,
    required this.onPressed,
    this.primary = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = AsterTuneTheme.of(context);
    final colors = theme.colors;
    final highContrast = MediaQuery.highContrastOf(context);
    final glyph = Icon(
      icon,
      size: size,
      color: primary ? colors.onPrimary : colors.onSurface,
    );
    final button = IconButton(
      tooltip: label,
      style: IconButton.styleFrom(
        minimumSize: const Size.square(48),
        padding: EdgeInsets.zero,
        visualDensity: VisualDensity.standard,
      ),
      onPressed: () {
        HapticFeedback.lightImpact();
        onPressed();
      },
      icon: primary
          ? Ink(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: theme.isDark && !highContrast ? null : colors.primary,
                gradient: theme.isDark && !highContrast ? theme.accent : null,
              ),
              child: Center(child: glyph),
            )
          : glyph,
    );
    return SizedBox.square(
      dimension: 48,
      child: primary && !highContrast
          ? Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  left: -4,
                  top: -4,
                  right: -4,
                  bottom: -4,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      key: const ValueKey('mini-player-control-halo'),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            theme.accentGlow.color,
                            theme.accentGlow.color.withValues(alpha: 0),
                          ],
                          stops: const [.60, 1],
                        ),
                      ),
                    ),
                  ),
                ),
                button,
              ],
            )
          : button,
    );
  }
}

class _GlowingProgressBar extends StatelessWidget {
  const _GlowingProgressBar();

  @override
  Widget build(BuildContext context) {
    final theme = AsterTuneTheme.of(context);
    final stream = PlayerViewActivity.isActive(context)
        ? context.read<BloomeePlayerCubit>().progressStreams
        : null;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final highContrast = MediaQuery.highContrastOf(context);
    return PositionedDirectional(
      bottom: 3,
      start: 18,
      end: 18,
      height: 8,
      child: IgnorePointer(
          child: StreamBuilder<ProgressBarStreams>(
        stream: stream,
        initialData: stream?.valueOrNull,
        builder: (context, snapshot) {
          final data = snapshot.data;
          final duration = data?.duration.inMicroseconds ?? 0;
          if (duration <= 0) return const SizedBox.shrink();
          final fraction =
              (data!.position.inMicroseconds / duration).clamp(0.0, 1.0);
          return RepaintBoundary(
            child: CustomPaint(
              key: const ValueKey('mini-player-progress'),
              painter: _ProgressPainter(
                fraction: fraction,
                track: theme.miniSubtitle
                    .withValues(alpha: highContrast ? .45 : .18),
                accent: highContrast
                    ? LinearGradient(
                        colors: [theme.colors.primary, theme.colors.primary])
                    : theme.accent,
                glow: theme.isDark && !highContrast,
                rtl: rtl,
              ),
            ),
          );
        },
      )),
    );
  }
}

class _ProgressPainter extends CustomPainter {
  const _ProgressPainter({
    required this.fraction,
    required this.track,
    required this.accent,
    required this.glow,
    required this.rtl,
  });

  final double fraction;
  final Color track;
  final LinearGradient accent;
  final bool glow;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 6) return;
    final y = size.height / 2;
    final paint = Paint()
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    if (rtl) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    const start = 3.0;
    final end = size.width - start;
    canvas.drawLine(Offset(start, y), Offset(end, y), paint..color = track);
    if (fraction == 0) return;

    final x = start + (end - start) * fraction;
    final tip = Offset(x, y);
    canvas.drawLine(
        Offset(start, y),
        tip,
        paint
          ..shader =
              accent.createShader(Rect.fromLTRB(start, 0, x, size.height)));
    final endpoint = accent.colors.last;
    if (glow) {
      canvas.drawCircle(
          tip,
          3.5,
          Paint()
            ..color = endpoint.withValues(alpha: .65)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2));
    }
    canvas.drawCircle(tip, 2.5, Paint()..color = endpoint);
  }

  @override
  bool shouldRepaint(_ProgressPainter oldDelegate) =>
      fraction != oldDelegate.fraction ||
      track != oldDelegate.track ||
      accent != oldDelegate.accent ||
      glow != oldDelegate.glow ||
      rtl != oldDelegate.rtl;
}
