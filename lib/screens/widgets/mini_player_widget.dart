import 'dart:async';
import 'dart:math';

import 'package:Bloomee/blocs/add_to_playlist/cubit/add_to_playlist_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/constants/route_paths.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/theme/astertune_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:Bloomee/screens/widgets/astertune_surface.dart';
import 'package:Bloomee/screens/widgets/liquid_glass.dart';
import 'package:Bloomee/screens/widgets/media_metadata_links.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/screens/widgets/player_overlay_wrapper.dart';
import 'package:Bloomee/screens/widgets/player_lift_presentation.dart';
import 'package:Bloomee/screens/widgets/interaction_motion.dart';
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
    with SingleTickerProviderStateMixin {
  late final MotionPosition _trackPosition;
  late final AppLifecycleListener _lifecycle;
  Track? _candidate;
  double _direction = 0;
  int _gesture = 0;
  bool _commandPending = false;
  bool _commandSentForPreview = false;
  Size? _size;

  @override
  void initState() {
    super.initState();
    _trackPosition = MotionPosition(this);
    _lifecycle = AppLifecycleListener(onInactive: _resetTrack);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    if ((_size != null && size != _size) ||
        ModalRoute.isCurrentOf(context) == false ||
        !PlayerViewActivity.isActive(context)) {
      _invalidateTrack();
    }
    _size = size;
  }

  @override
  void didUpdateWidget(covariant MiniPlayerCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.track?.id != widget.state.track?.id ||
        !widget.state.isVisible) {
      _invalidateTrack();
    }
  }

  void _invalidateTrack() {
    _gesture++;
    _candidate = null;
    _direction = 0;
    _commandSentForPreview = false;
    if (_trackPosition.value != 0 || _trackPosition.settling)
      _trackPosition.reset(0);
  }

  void _resetTrack() => setState(_invalidateTrack);

  @override
  void dispose() {
    _lifecycle.dispose();
    _trackPosition.dispose();
    super.dispose();
  }

  MotionDrag? _beginTrackDrag(
      double direction, double width, BloomeeMusicPlayer player) {
    if (width <= 0 || direction == 0 || _commandPending) return null;
    final epoch = ++_gesture;
    final next = direction < 0;
    final candidate =
        _commandPending ? null : player.adjacentTransportTrack(next: next);
    final track = player.currentTrackInfo;
    final media = player.mediaItem.valueOrNull;
    final queue = player.queue.valueOrNull;
    final decision = MotionDecision(MotionRule.track.threshold(width),
        max(0.0, _trackPosition.value * direction));
    _trackPosition.reset(_trackPosition.value);
    setState(() {
      _candidate = candidate;
      _direction = direction;
    });
    void finish(double velocity, {required bool commit}) {
      if (!mounted || epoch != _gesture) return;
      final reduced = MediaQuery.disableAnimationsOf(context);
      void restore() {
        if (!mounted || epoch != _gesture) return;
        _trackPosition.settle(0, velocity: velocity, reduced: reduced,
            onDone: () {
          if (mounted && epoch == _gesture) setState(_invalidateTrack);
        });
      }

      if (commit &&
          candidate != null &&
          !_commandPending &&
          !_commandSentForPreview &&
          track.id == player.currentTrackInfo.id &&
          identical(media, player.mediaItem.valueOrNull) &&
          identical(queue, player.queue.valueOrNull) &&
          candidate.id == player.adjacentTransportTrack(next: next)?.id &&
          widget.state.isVisible &&
          ModalRoute.isCurrentOf(context) != false &&
          decision.completes(velocity * direction)) {
        _commandPending = true;
        _commandSentForPreview = true;
        unawaited(_sendTrackCommand(next, player).whenComplete(restore));
        return;
      }
      restore();
    }

    return MotionDrag((delta) {
      if (epoch != _gesture) return;
      decision
          .update((decision.distance + delta * direction).clamp(0.0, width));
      _trackPosition.reset(direction *
          (candidate == null
              ? min(16.0, decision.distance / 4)
              : decision.distance));
    }, (velocity) => finish(velocity, commit: true),
        () => finish(0, commit: false));
  }

  Future<void> _sendTrackCommand(bool next, BloomeeMusicPlayer player) async {
    try {
      await (next ? player.skipToNext() : player.skipToPrevious());
    } catch (error) {
      debugPrint('Mini player transport: $error');
    } finally {
      _commandPending = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final song = widget.state.track!;
    final labels = AppLocalizations.of(context)!;
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    final lift = PlayerLift.of(context);
    final scene = PlayerLiftPresentation.of(context);

    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
        child: SizedBox(
            key: scene?.anchor(PlayerLiftPart.miniSurface),
            child: _MiniPlayerMaterial(
              key: const ValueKey('mini-player-glass'),
              playing: widget.state.isPlaying,
              child: Stack(
                children: [
                  PlayerLiftPhase(
                      alpha: (t) => 1 - motionInterval(t, .04, .32),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(10, 7, 6, 12),
                        child: LayoutBuilder(builder: (context, constraints) {
                          final desktop =
                              MediaQuery.sizeOf(context).width > 800 &&
                                  constraints.maxWidth >= 420;
                          final compact = constraints.maxWidth < 290;
                          return Row(
                            children: [
                              Expanded(
                                child:
                                    LayoutBuilder(builder: (context, infoBox) {
                                  final width = infoBox.maxWidth;
                                  return MotionRegion(
                                      enabled: mobileMotionPlatform,
                                      horizontal: true,
                                      vertical: lift != null,
                                      axisOnHold: Axis.horizontal,
                                      hold: () => _trackPosition.settling &&
                                              !_commandSentForPreview
                                          ? _beginTrackDrag(
                                              _direction, width, player)
                                          : null,
                                      direction: (axis, delta) =>
                                          axis == Axis.horizontal || delta < 0,
                                      canStart: () =>
                                          widget.state.isVisible &&
                                          ModalRoute.isCurrentOf(context) !=
                                              false,
                                      start: (axis, delta) =>
                                          axis == Axis.vertical
                                              ? lift?.start(true)
                                              : _beginTrackDrag(
                                                  delta.sign, width, player),
                                      child: Tooltip(
                                        message: labels.visualizerPlayer,
                                        child: InkWell(
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          onTap: () => _openPlayer(context),
                                          child: ConstrainedBox(
                                            constraints: const BoxConstraints(
                                                minHeight: 48),
                                            child: ClipRect(
                                                child: ListenableBuilder(
                                                    listenable: _trackPosition,
                                                    child: Row(children: [
                                                      if (constraints
                                                              .maxWidth >=
                                                          222) ...[
                                                        PlayerLiftPhase(
                                                            anchor:
                                                                PlayerLiftPart
                                                                    .miniCover,
                                                            alpha: (_) => 0,
                                                            child: _Artwork(
                                                              imageUrl: song
                                                                      .thumbnail
                                                                      .urlLow ??
                                                                  song.thumbnail
                                                                      .url,
                                                              fallbackUrl: song
                                                                  .thumbnail
                                                                  .url,
                                                              size: compact
                                                                  ? 38
                                                                  : 46,
                                                            )),
                                                        SizedBox(
                                                            width: compact
                                                                ? 8
                                                                : 12),
                                                      ],
                                                      Expanded(
                                                          child: _TrackInfo(
                                                        song: song,
                                                        isPlaying: widget
                                                            .state.isPlaying,
                                                        showWave: !compact,
                                                      )),
                                                    ]),
                                                    builder:
                                                        (context, child) =>
                                                            Stack(
                                                              alignment:
                                                                  Alignment
                                                                      .center,
                                                              children: [
                                                                Transform.translate(
                                                                    offset: Offset(
                                                                        _trackPosition
                                                                            .value,
                                                                        0),
                                                                    transformHitTests:
                                                                        false,
                                                                    child:
                                                                        child),
                                                                if (_candidate
                                                                    case final candidate?
                                                                    when candidate
                                                                            .id !=
                                                                        song.id)
                                                                  if (_trackPosition
                                                                          .value !=
                                                                      0)
                                                                    Positioned.fill(
                                                                        child: IgnorePointer(
                                                                            child: ExcludeSemantics(
                                                                      child: Transform
                                                                          .translate(
                                                                        offset: Offset(
                                                                            _trackPosition.value -
                                                                                _direction * (width + 8),
                                                                            0),
                                                                        child: Row(
                                                                            children: [
                                                                              if (constraints.maxWidth >= 222) ...[
                                                                                _Artwork(imageUrl: candidate.thumbnail.urlLow ?? candidate.thumbnail.url, fallbackUrl: candidate.thumbnail.url, size: compact ? 38 : 46),
                                                                                SizedBox(width: compact ? 8 : 12),
                                                                              ],
                                                                              Expanded(child: _TrackInfo(song: candidate, isPlaying: false, previewStrength: motionInterval(_trackPosition.value.abs() / width, .35, .9), showWave: false)),
                                                                            ]),
                                                                      ),
                                                                    ))),
                                                                if (_trackPosition
                                                                            .value !=
                                                                        0 &&
                                                                    (_candidate ==
                                                                            null ||
                                                                        _candidate?.id ==
                                                                            song.id))
                                                                  Positioned.fill(
                                                                      child: IgnorePointer(
                                                                          child: ExcludeSemantics(
                                                                              child: Align(
                                                                    alignment: _direction <
                                                                            0
                                                                        ? Alignment
                                                                            .centerRight
                                                                        : Alignment
                                                                            .centerLeft,
                                                                    child: Icon(
                                                                        _direction < 0
                                                                            ? Icons
                                                                                .chevron_right_rounded
                                                                            : Icons
                                                                                .chevron_left_rounded,
                                                                        size:
                                                                            16,
                                                                        color: AsterTuneTheme.of(context)
                                                                            .miniSubtitle),
                                                                  )))),
                                                              ],
                                                            ))),
                                          ),
                                        ),
                                      ));
                                }),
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
                                  context
                                      .read<AddToPlaylistCubit>()
                                      .setTrack(song);
                                  context.pushNamed(
                                      RoutePaths.addToPlaylistScreen);
                                },
                              ),
                            ],
                          );
                        }),
                      )),
                  if (!widget.state.isCompleted) const _GlowingProgressBar(),
                ],
              ),
            )),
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
    // The UIKit container can still forward the active touch to Flutter.
    // Detaching it mid-drag cancels the swipe, even for pass-through glass.
    final keepNativeGlass = LiquidGlassSurface.useNativeIosGlass &&
        PlayerLift.of(context)?.openingPreview == true;
    return LiquidGlassSurface(
      borderRadius: AsterTuneTheme.miniRadius,
      blurSigma: glass.sigma,
      fallbackBlurSigma: glass.sigma,
      tintColor: Colors.transparent,
      iosStyle: LiquidGlassIosStyle.clear,
      enabled: keepNativeGlass || PlayerViewActivity.isActive(context),
      repaintBoundary: false,
      child: Material(type: MaterialType.transparency, child: child),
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
  final bool isPlaying;
  final bool showWave;
  final double? previewStrength;

  const _TrackInfo({
    required this.song,
    required this.isPlaying,
    required this.showWave,
    this.previewStrength,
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
              const _NowPlayingWave(),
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
                  color: previewStrength == null
                      ? isPlaying
                          ? theme.miniTitle
                          : theme.colors.onSurface
                      : Color.lerp(theme.colors.onSurfaceVariant,
                          theme.miniTitle, previewStrength!),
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

class _NowPlayingWave extends StatefulWidget {
  const _NowPlayingWave();

  @override
  State<_NowPlayingWave> createState() => _NowPlayingWaveState();
}

class _NowPlayingWaveState extends State<_NowPlayingWave>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this, duration: const Duration(seconds: 2),
  );
  late final AppLifecycleListener _lifecycle;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: (_) => _sync());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = PlayerViewActivity.canUpdate(context) &&
        !MediaQuery.disableAnimationsOf(context);
    _sync();
  }

  void _sync() {
    if (_visible && PlayerViewActivity.windowVisible) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AsterTuneTheme.of(context);
    return RepaintBoundary(
      child: CustomPaint(
        size: const Size(18, 14),
        painter: _WavePainter(
          animation: _controller,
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
    final player = context.read<BloomeePlayerCubit>();
    final stream = PlayerViewActivity.canUpdate(context)
        ? player.progressStreams
        : null;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final highContrast = MediaQuery.highContrastOf(context);
    return PositionedDirectional(
      bottom: 3,
      start: 18,
      end: 18,
      height: 8,
      child: PlayerLiftPhase(
          anchor: PlayerLiftPart.miniTime,
          alpha: (_) => 0,
          child: IgnorePointer(
              child: StreamBuilder<ProgressBarStreams>(
            stream: stream,
            initialData: player.progressSnapshot,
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
                        ? LinearGradient(colors: [
                            theme.colors.primary,
                            theme.colors.primary
                          ])
                        : theme.accent,
                    glow: theme.isDark && !highContrast,
                    rtl: rtl,
                  ),
                ),
              );
            },
          ))),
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
