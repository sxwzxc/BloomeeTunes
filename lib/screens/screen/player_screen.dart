import 'dart:async';
import 'dart:math' as math;

import 'package:Bloomee/blocs/add_to_playlist/cubit/add_to_playlist_cubit.dart';
import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/screens/screen/player_views/visualizer_settings_sheet.dart';
import 'package:Bloomee/screens/widgets/visualizer/music_visualizer.dart';
import 'package:Bloomee/core/adapters/track_adapter.dart';
import 'package:Bloomee/core/constants/route_paths.dart';
import 'package:Bloomee/core/constants/sentinel_values.dart';
import 'package:Bloomee/screens/screen/common_views/song_info_screen.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/audio_effects_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/player_setting.dart';
import 'package:Bloomee/screens/screen/home_views/timer_view.dart';
import 'package:Bloomee/screens/widgets/player_progress_bar.dart';
import 'package:Bloomee/screens/widgets/desktop_player_layout.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/screens/widgets/obsidian_glass.dart';
import 'package:Bloomee/screens/widgets/player_backdrop.dart';
import 'package:Bloomee/screens/widgets/player_flow.dart';
import 'package:Bloomee/screens/widgets/player_lighting.dart';
import 'package:Bloomee/screens/widgets/more_bottom_sheet.dart';
import 'package:Bloomee/screens/widgets/up_next_panel.dart';
import 'package:Bloomee/screens/widgets/volume_slider.dart';
import 'package:Bloomee/screens/widgets/system_volume_edge.dart';
import 'package:Bloomee/screens/widgets/media_metadata_links.dart';
import 'package:Bloomee/screens/screen/player_views/music_haptics_view.dart';
import 'package:Bloomee/screens/screen/player_views/stem_playback_control.dart';
import 'package:Bloomee/services/player/music_haptics.dart';
import 'package:Bloomee/services/player/player_engine.dart' show LoopMode;
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:Bloomee/screens/widgets/like_widget.dart';
import 'package:Bloomee/screens/widgets/play_pause_widget.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import '../../blocs/media_player/bloomee_player_cubit.dart';
import '../../blocs/mini_player/mini_player_cubit.dart';
import 'player_views/fullscreen_lyrics_view.dart';

const _playerSidePadding = 24.0;
const _portraitGutter = 20.0;
const _portraitCoverMaxWidth = 600.0;
const _portraitControlsMaxWidth = 460.0;
const _playButtonSize = 70.0;

void _openLyrics(BuildContext context) {
  if (ModalRoute.of(context)?.isCurrent == false) return;
  Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (context) => Theme(
      data: AppTheme.playbackThemeOf(context),
      child: const FullscreenLyricsView(),
    ),
  ));
}

class AudioPlayerView extends StatefulWidget {
  const AudioPlayerView({super.key});

  @override
  State<AudioPlayerView> createState() => _AudioPlayerViewState();
}

class _AudioPlayerViewState extends State<AudioPlayerView> {
  static const _queueEdgeHeight = 48.0;
  static const _transportBottomGap = 16.0;
  final UpNextPanelController _upNextPanelController = UpNextPanelController();
  bool _desktopQueueOpen = true;
  late final PlayerOverlayCubit _overlayCubit;

  @override
  void initState() {
    super.initState();
    _overlayCubit = context.read<PlayerOverlayCubit>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _overlayCubit.registerUpNextPanelCollapse(
          () => _upNextPanelController.collapse(),
        );
      }
    });
  }

  @override
  void dispose() {
    _overlayCubit.unregisterUpNextPanelCollapse();
    _upNextPanelController.dispose();
    super.dispose();
  }

  void _collapseOrHidePlayer() {
    if (!_upNextPanelController.collapse()) _overlayCubit.hidePlayer();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final bloomeePlayerCubit = context.read<BloomeePlayerCubit>();
    final musicPlayer = bloomeePlayerCubit.bloomeePlayer;
    final supportsAppVolume = musicPlayer.engine.supportsAppVolume;
    final isMobile = MediaQuery.sizeOf(context).width <= 800;
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final insets = MediaQuery.viewPaddingOf(context);
    final visualizerButtonStyle = IconButton.styleFrom(
        minimumSize: const Size.square(48),
        visualDensity: VisualDensity.standard);

    final colors = PlayerColors.resolve(
        context, context.select((SettingsCubit c) => c.state.playerTheme.tone));
    final scaffold = Scaffold(
      backgroundColor: Colors.transparent,
      resizeToAvoidBottomInset: false,
      extendBodyBehindAppBar: isMobile,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        foregroundColor: colors.ink,
        iconTheme: IconThemeData(color: colors.ink),
        actionsIconTheme: IconThemeData(color: colors.ink),
        systemOverlayStyle: colors.overlay,
        leading: IconButton(
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32),
          onPressed: _collapseOrHidePlayer,
        ),
        actions: [
          if (!isMobile)
            IconButton(
              style: visualizerButtonStyle,
              tooltip: l10n.visualizerOpenStage,
              onPressed: () => openVisualizerStage(context),
              icon: const Icon(Icons.open_in_full_rounded, size: 22),
            ),
          IconButton(
            style: visualizerButtonStyle,
            tooltip: l10n.visualizerTitle,
            onPressed: () =>
                showVisualizerSettings(context, VisualSurface.player),
            icon: const Icon(Icons.equalizer_rounded),
          ),
          if (MusicHaptics.isMobile)
            FutureBuilder<bool>(
              future: MusicHaptics.available,
              builder: (context, availability) {
                if (availability.data != true) {
                  return const SizedBox.shrink();
                }
                return StreamBuilder<MusicHapticsConfig>(
                  stream: bloomeePlayerCubit.musicHapticsConfigStream,
                  initialData: bloomeePlayerCubit.musicHapticsConfig,
                  builder: (context, snapshot) {
                    final active = snapshot.data?.enabled == true;
                    return IconButton(
                      tooltip: l10n.hapticsTitle,
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const MusicHapticsView(),
                        ),
                      ),
                      icon: Icon(
                        active
                            ? MingCute.cellphone_vibration_fill
                            : MingCute.cellphone_vibration_line,
                        size: 22,
                        color: active ? colors.rose : colors.ink,
                      ),
                    );
                  },
                );
              },
            ),
          IconButton(
            tooltip: MaterialLocalizations.of(context).moreButtonTooltip,
            onPressed: () => showMoreBottomSheet(
              context,
              musicPlayer.currentMedia,
              edgeToEdgeGlass: true,
              showPlayNext: false,
              showAddToQueue: false,
              showAddToFavorites: false,
              showStemActions: true,
              onPlayerSettings: () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => const PlayerSettings()),
              ),
              onSleepTimer: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const TimerView()),
              ),
            ),
            icon: Icon(MingCute.more_2_fill, size: 25, color: colors.ink),
          )
        ],
      ),
      body: isMobile
          ? Stack(
              alignment: Alignment.bottomCenter,
              children: [
                // The edge shortcut can share space with the controls;
                // the foreground buttons and scroll view win hit tests.
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: insets.bottom,
                  height: _queueEdgeHeight,
                  child: _PlayerVerticalSwipe(
                    onUp: _upNextPanelController.expand,
                    onDown: _collapseOrHidePlayer,
                    onTap: _upNextPanelController.expand,
                    child: const SizedBox.expand(),
                  ),
                ),
                Positioned.fill(
                  bottom: insets.bottom + _transportBottomGap,
                  child: _PlayerUI(
                    musicPlayer: musicPlayer,
                    landscape: isLandscape,
                    onArtworkSwipeUp: _upNextPanelController.expand,
                    onArtworkSwipeDown: _collapseOrHidePlayer,
                    onQueuePressed: _upNextPanelController.toggle,
                  ),
                ),
                if (isLandscape)
                  Positioned.fill(
                    top: insets.top + kToolbarHeight,
                    bottom: insets.bottom + _queueEdgeHeight,
                    child: _volumeEdge(
                      supportsAppVolume,
                      _playerSidePadding + insets.right,
                    ),
                  ),
              ],
            )
          : SafeArea(
              top: false,
              child: Stack(
                children: [
                  LayoutBuilder(builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 1240;
                    final queueWidth = wide
                        ? 420.0
                        : constraints.maxWidth >= 1100
                            ? 370.0
                            : 320.0;
                    return Padding(
                      padding: EdgeInsets.fromLTRB(
                          wide ? 48 : 28, 8, wide ? 28 : 20, 24),
                      child: Row(
                        children: [
                          Expanded(
                            child: DesktopPlayerLayout(
                              artwork: const PlayerArtwork(),
                              controls: PlayerCtrlWidgets(
                                musicPlayer: musicPlayer,
                                onQueuePressed: () => setState(() =>
                                    _desktopQueueOpen = !_desktopQueueOpen),
                              ),
                            ),
                          ),
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 280),
                            curve: Curves.easeInOutCubic,
                            width: _desktopQueueOpen ? (wide ? 36 : 24) : 0,
                          ),
                          ClipRect(
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 280),
                              curve: Curves.easeInOutCubic,
                              width: _desktopQueueOpen ? queueWidth : 0,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Visibility(
                                    visible: _desktopQueueOpen,
                                    maintainState: true,
                                    child: OverflowBox(
                                      alignment: Alignment.centerRight,
                                      minWidth: queueWidth,
                                      maxWidth: queueWidth,
                                      child: UpNextPanel(
                                        peekHeight: 60,
                                        parentHeight:
                                            constraints.maxHeight - 32,
                                        isDesktopMode: true,
                                        onDesktopCollapse: () => setState(
                                            () => _desktopQueueOpen = false),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
    );
    final player = Stack(
      fit: StackFit.expand,
      children: [
        if (isMobile) ...[
          ListenableBuilder(
            listenable: _upNextPanelController,
            child: scaffold,
            builder: (context, child) {
              final covered = _upNextPanelController.isExpanded;
              return ExcludeFocus(
                excluding: covered,
                child: ExcludeSemantics(
                  excluding: covered,
                  child: IgnorePointer(ignoring: covered, child: child),
                ),
              );
            },
          ),
          // The sheet lives above the Scaffold, which paints the app bar last.
          SafeArea(
            left: false,
            right: false,
            bottom: false,
            child: LayoutBuilder(
              builder: (context, constraints) => UpNextPanel(
                peekHeight: 60,
                parentHeight: constraints.maxHeight,
                canBeHidden: true,
                fillAvailableHeight: true,
                controller: _upNextPanelController,
              ),
            ),
          ),
        ] else ...[
          scaffold,
          Positioned.fill(
            top: insets.top + kToolbarHeight,
            bottom: insets.bottom,
            child: _volumeEdge(supportsAppVolume, 20),
          ),
        ],
      ],
    );

    return _PlayerVerticalSwipe(
      onDown: _collapseOrHidePlayer,
      child: PlayerColorScope(
        colors: colors,
        child: PlayerBackdrop(bloomAtCover: true, child: player),
      ),
    );
  }
}

Widget _volumeEdge(bool appVolume, double edgeWidth,
        {bool interactiveSlider = true}) =>
    appVolume
        ? PlayerVolumeEdge(
            edgeWidth: edgeWidth, interactiveSlider: interactiveSlider)
        : SystemVolumeEdge(edgeWidth: edgeWidth);

class _PlayerVerticalSwipe extends StatefulWidget {
  const _PlayerVerticalSwipe(
      {this.onUp, this.onDown, this.onTap, required this.child});

  final VoidCallback? onUp;
  final VoidCallback? onDown;
  final VoidCallback? onTap;
  final Widget child;

  @override
  State<_PlayerVerticalSwipe> createState() => _PlayerVerticalSwipeState();
}

class _PlayerVerticalSwipeState extends State<_PlayerVerticalSwipe> {
  Offset? _origin;

  void _finish(DragEndDetails details) {
    final origin = _origin;
    _origin = null;
    if (origin == null) return;

    final offset = details.globalPosition - origin;
    if (offset.dy.abs() < 64 || offset.dy.abs() <= offset.dx.abs()) return;
    if (offset.dy < 0) {
      widget.onUp?.call();
    } else {
      widget.onDown?.call();
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
        // A system-cancelled pointer can still end an accepted Flutter drag.
        onPointerCancel: (_) => _origin = null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          supportedDevices: const {PointerDeviceKind.touch},
          dragStartBehavior: DragStartBehavior.down,
          onTap: widget.onTap,
          onVerticalDragStart: (details) => _origin = details.globalPosition,
          onVerticalDragEnd: _finish,
          onVerticalDragCancel: () => _origin = null,
          child: widget.child,
        ),
      );
}

class _PlayerUI extends StatelessWidget {
  final BloomeeMusicPlayer musicPlayer;
  final bool landscape;
  final VoidCallback onArtworkSwipeUp;
  final VoidCallback onArtworkSwipeDown;
  final VoidCallback onQueuePressed;

  const _PlayerUI({
    required this.musicPlayer,
    required this.landscape,
    required this.onArtworkSwipeUp,
    required this.onArtworkSwipeDown,
    required this.onQueuePressed,
  });

  @override
  Widget build(BuildContext context) {
    final artwork = PlayerArtwork(
      onSwipeUp: onArtworkSwipeUp,
      onSwipeDown: onArtworkSwipeDown,
      volumeGutter: !landscape,
    );
    if (landscape) {
      return SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              _playerSidePadding, 8, _playerSidePadding, 0),
          child: DesktopPlayerLayout(
            compactLandscape: true,
            artwork: artwork,
            controls: PlayerCtrlWidgets(
              musicPlayer: musicPlayer,
              onQueuePressed: onQueuePressed,
              compact: true,
            ),
          ),
        ),
      );
    }

    return SafeArea(
      left: false,
      right: false,
      bottom: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final height = constraints.maxHeight;
          final compact = height < 560;
          final topGap = compact ? 8.0 : 12.0;
          final artworkGap = compact ? 12.0 : 16.0;
          final minArtworkHeight = math.min(120.0, height * .22);
          return Column(
            children: [
              // SafeArea already clears the measured toolbar on this route.
              SizedBox(height: topGap),
              Expanded(child: artwork),
              SizedBox(height: artworkGap),
              SafeArea(
                top: false,
                bottom: false,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: _portraitGutter),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: _portraitControlsMaxWidth,
                      maxHeight: math.max(
                          0.0, height - topGap - artworkGap - minArtworkHeight),
                    ),
                    child: SingleChildScrollView(
                      primary: false,
                      reverse: true,
                      child: PlayerCtrlWidgets(
                        musicPlayer: musicPlayer,
                        onQueuePressed: onQueuePressed,
                        compact: compact,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class PlayerArtwork extends StatefulWidget {
  const PlayerArtwork({
    super.key,
    this.onSwipeUp,
    this.onSwipeDown,
    this.volumeGutter = false,
  });

  final VoidCallback? onSwipeUp;
  final VoidCallback? onSwipeDown;
  final bool volumeGutter;

  @override
  State<PlayerArtwork> createState() => _PlayerArtworkState();
}

class _PlayerArtworkState extends State<PlayerArtwork> {
  static const _lyricsSwipeDistance = 36.0;
  double _horizontalDistance = 0;

  @override
  Widget build(BuildContext context) {
    final composition = context.select(
        (VisualizerCubit c) => c.state[VisualSurface.player].playerMode);
    final enabled = composition != PlayerVisualMode.cover;
    final bloom = PlayerLighting.modeOf(context) == PlayerFlowMode.bloom;
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    final artwork = enabled ? const SizedBox.expand() : const PlayerCover();
    Widget cover = Semantics(
      button: true,
      label: AppLocalizations.of(context)!.lyricsTitle,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onTap: () => _openLyrics(context),
          onHorizontalDragStart: (_) => _horizontalDistance = 0,
          onHorizontalDragUpdate: (details) =>
              _horizontalDistance += details.delta.dx,
          onHorizontalDragEnd: (_) {
            if (_horizontalDistance.abs() >= _lyricsSwipeDistance) {
              _openLyrics(context);
            }
          },
          child: artwork,
        ),
      ),
    );
    if (widget.onSwipeUp != null || widget.onSwipeDown != null) {
      cover = _PlayerVerticalSwipe(
        onUp: widget.onSwipeUp,
        onDown: widget.onSwipeDown,
        child: cover,
      );
    }
    final radius = bloom ? 18.0 : 20.0;
    final sleeve = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: cover,
    );
    final squareCover = AspectRatio(
      aspectRatio: 1,
      child: enabled
          ? sleeve
          : PlayerCoverShadow(
              radius: radius,
              child: bloom
                  ? Stack(
                      clipBehavior: Clip.none,
                      fit: StackFit.expand,
                      children: [
                          PlayerBloom(rimRadius: radius),
                          sleeve,
                        ])
                  : sleeve,
            ),
    );
    final lightBehindVisualizer =
        bloom && composition == PlayerVisualMode.visualizer;
    const visualizer = IgnorePointer(
      child: MusicVisualizer(surface: VisualSurface.player, edgeToEdge: true),
    );
    if (!widget.volumeGutter) {
      final centeredCover = Center(child: squareCover);
      return enabled
          ? Stack(fit: StackFit.expand, children: [
              if (lightBehindVisualizer) const PlayerBloom(subdued: true),
              visualizer,
              centeredCover
            ])
          : centeredCover;
    }

    final insets = MediaQuery.paddingOf(context);
    return LayoutBuilder(builder: (context, constraints) {
      final safeWidth = constraints.maxWidth - insets.horizontal;
      final width =
          math.min(_portraitCoverMaxWidth, safeWidth - 2 * _portraitGutter);
      final side = math.max(0.0, math.min(width, constraints.maxHeight));
      final gutter = (safeWidth - side) / 2;
      final slack = constraints.maxHeight - side;
      final top = slack * .4;
      final bottom = slack - top;
      return Stack(
        fit: StackFit.expand,
        children: [
          if (lightBehindVisualizer)
            Positioned(
                top: top,
                left: insets.left + gutter,
                width: side,
                height: side,
                child: const PlayerBloom(subdued: true)),
          // The plot follows the sleeve vertically but can paint into both gutters.
          if (enabled)
            Positioned.fill(
              top: math.max(0.0, top - 8),
              bottom: math.max(0.0, bottom - 8),
              child: visualizer,
            ),
          Positioned(
            top: top,
            left: insets.left + gutter,
            width: side,
            height: side,
            child: squareCover,
          ),
          if (side > 0)
            Positioned.fill(
              top: top,
              bottom: bottom,
              left: insets.left,
              right: insets.right,
              child: _volumeEdge(player.engine.supportsAppVolume, gutter,
                  interactiveSlider: false),
            ),
        ],
      );
    });
  }
}

class PlayerCtrlWidgets extends StatelessWidget {
  final BloomeeMusicPlayer musicPlayer;
  final VoidCallback onQueuePressed;
  final bool compact;
  const PlayerCtrlWidgets(
      {super.key,
      required this.musicPlayer,
      required this.onQueuePressed,
      this.compact = false});

  @override
  Widget build(BuildContext context) {
    final controls = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _SongInfoRow(),
        SizedBox(height: compact ? 8 : 16),
        PlayerProgressBar(compact: compact),
        SizedBox(height: compact ? 4 : 12),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 450),
          child: _PlayerControlsRow(
            musicPlayer: musicPlayer,
            onQueuePressed: onQueuePressed,
            rowGap: compact ? 4 : 8,
            playSize: compact ? 60 : _playButtonSize,
          ),
        ),
      ],
    );
    if (PlayerLighting.modeOf(context) != PlayerFlowMode.obsidian) {
      return controls;
    }
    return LayoutBuilder(builder: (context, constraints) {
      final inset = ((constraints.maxWidth - 272) / 2).clamp(0.0, 20.0);
      return ObsidianGlass(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
              inset, compact ? 8 : 16, inset, compact ? 4 : 8),
          child: controls,
        ),
      );
    });
  }
}

class _SongInfoRow extends StatelessWidget {
  const _SongInfoRow();

  @override
  Widget build(BuildContext context) {
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    return StreamBuilder<MediaItem?>(
      stream: player.mediaItem,
      initialData: player.mediaItem.valueOrNull,
      builder: (context, _) {
        final currentTrack = player.currentTrackInfo;
        return Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  InkWell(
                    onLongPress: isTrackNull(currentTrack)
                        ? null
                        : () => SnackbarService.copyText(
                            context, currentTrack.title),
                    child: Text(
                      currentTrack.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Default_Theme.secondoryTextStyle.merge(
                        TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: PlayerColors.of(context).ink,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  TrackMetadataLinks(
                    track: currentTrack,
                    showAlbum: currentTrack.album != null,
                    onCopy: isTrackNull(currentTrack)
                        ? null
                        : (text) => SnackbarService.copyText(context, text),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Default_Theme.secondoryTextStyle.merge(TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: PlayerColors.of(context).secondary,
                    )),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (!isTrackNull(currentTrack))
              IconButton(
                tooltip: AppLocalizations.of(context)!.tooltipSongInfo,
                icon: const Icon(MingCute.information_line),
                color: PlayerColors.of(context).ink,
                style: IconButton.styleFrom(
                  minimumSize: const Size.square(48),
                  visualDensity: VisualDensity.standard,
                ),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SongInfoScreen(
                      song: currentTrack,
                      localPlayback: true,
                    ),
                  ),
                ),
              )
            else
              const SizedBox.shrink(),
            const _LikeButton(),
          ],
        );
      },
    );
  }
}

/// FIX M-05: Replaced nested FutureBuilder+StreamBuilder+BlocBuilder with a
/// StatefulWidget that caches liked state and only re-queries when track ID changes.
class _LikeButton extends StatefulWidget {
  const _LikeButton();

  @override
  State<_LikeButton> createState() => _LikeButtonState();
}

class _LikeButtonState extends State<_LikeButton> {
  String? _lastTrackId;
  bool _isLiked = false;
  StreamSubscription? _mediaSub;
  StreamSubscription<LibraryItemsState>? _likeSub;
  int _likeQuery = 0;

  @override
  void initState() {
    super.initState();
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    _lastTrackId = player.mediaItem.valueOrNull?.id;
    _likeSub = context.read<LibraryItemsCubit>().stream.listen((state) {
      final change = state.likeChange;
      if (!mounted || change == null || change.mediaId != _lastTrackId) return;
      ++_likeQuery;
      setState(() => _isLiked = change.liked);
    });
    _mediaSub = player.mediaItem.listen((mi) {
      if (mi?.id != _lastTrackId) {
        _lastTrackId = mi?.id;
        _queryLikedState(mi);
      }
    });
    _queryLikedState(player.mediaItem.valueOrNull);
  }

  Future<void> _queryLikedState(MediaItem? mi) async {
    final request = ++_likeQuery;
    if (mi == null) {
      if (mounted) setState(() => _isLiked = false);
      return;
    }
    try {
      final liked = await context
          .read<LibraryItemsCubit>()
          .isTrackLiked(mediaItemToTrack(mi));
      if (mounted && _lastTrackId == mi.id && request == _likeQuery) {
        setState(() => _isLiked = liked);
      }
    } catch (_) {
      if (mounted && _lastTrackId == mi.id && request == _likeQuery) {
        setState(() => _isLiked = false);
      }
    }
  }

  @override
  void dispose() {
    _mediaSub?.cancel();
    _likeSub?.cancel();
    super.dispose();
  }

  Future<void> _setLiked(MediaItem media, bool liked) async {
    final labels = AppLocalizations.of(context)!;
    try {
      await context
          .read<LibraryItemsCubit>()
          .setTrackLiked(mediaItemToTrack(media), liked);
      if (mounted)
        SnackbarService.showMessage(liked
            ? labels.playerLiked(media.title)
            : labels.playerUnliked(media.title));
    } catch (error) {
      debugPrint('Could not update like: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<BloomeePlayerCubit>();
    final player = cubit.bloomeePlayer;
    return StreamBuilder<bool>(
      stream: cubit.playingStream,
      builder: (context, playingSnapshot) {
        final isPlaying = playingSnapshot.data ?? false;
        final currentMedia = player.mediaItem.valueOrNull;
        if (currentMedia == null) return const SizedBox.shrink();

        return LikeBtnWidget(
          isPlaying: isPlaying,
          isLiked: _isLiked,
          iconSize: 25,
          onLiked: () => _setLiked(currentMedia, true),
          onDisliked: () => _setLiked(currentMedia, false),
        );
      },
    );
  }
}

class _PlayerControlsRow extends StatelessWidget {
  final BloomeeMusicPlayer musicPlayer;
  final VoidCallback onQueuePressed;
  final double rowGap;
  final double playSize;
  const _PlayerControlsRow(
      {required this.musicPlayer,
      required this.onQueuePressed,
      required this.rowGap,
      required this.playSize});

  Widget _buildControlColumn({
    required Widget top,
    required Widget bottom,
    bool playback = false,
  }) {
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(height: playSize, child: Center(child: top)),
        SizedBox(height: rowGap),
        SizedBox(height: 48, child: bottom),
      ],
    );
    return playback
        ? SizedBox(width: playSize, child: column)
        : Expanded(child: column);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildControlColumn(
          top: _LoopControl(musicPlayer: musicPlayer),
          bottom: StemPlaybackButton(player: musicPlayer),
        ),
        _buildControlColumn(
          top: IconButton(
            icon: Icon(MingCute.skip_previous_fill,
                color: PlayerColors.of(context).ink, size: 35),
            onPressed: musicPlayer.skipToPrevious,
          ),
          bottom: IconButton(
            tooltip: l10n.lyricsTitle,
            constraints: const BoxConstraints.tightFor(width: 48, height: 48),
            icon: ExcludeSemantics(
              child: Text(
                '\u8bcd',
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  color: PlayerColors.of(context).ink,
                  fontSize: 20,
                  fontWeight: FontWeight.w500,
                  height: 1,
                  letterSpacing: 0,
                ),
              ),
            ),
            onPressed: () => _openLyrics(context),
          ),
        ),
        _buildControlColumn(
          playback: true,
          top: _PlayPauseButton(size: playSize),
          bottom: _AddToPlaylistControl(musicPlayer: musicPlayer),
        ),
        _buildControlColumn(
          top: IconButton(
            icon: Icon(MingCute.skip_forward_fill,
                color: PlayerColors.of(context).ink, size: 35),
            onPressed: musicPlayer.skipToNext,
          ),
          bottom: IconButton(
            tooltip: l10n.audioSettingsTitle,
            constraints: const BoxConstraints.tightFor(width: 48, height: 48),
            icon: Icon(Icons.graphic_eq_rounded,
                color: PlayerColors.of(context).ink, size: 24),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => AudioEffectsSettings(player: musicPlayer),
              ),
            ),
          ),
        ),
        _buildControlColumn(
          top: const _ShuffleControl(),
          bottom: IconButton(
            tooltip: l10n.playerPlaybackQueue,
            constraints: const BoxConstraints.tightFor(width: 48, height: 48),
            icon: Icon(Icons.queue_music_rounded,
                color: PlayerColors.of(context).ink, size: 24),
            onPressed: onQueuePressed,
          ),
        ),
      ],
    );
  }
}

class _LoopControl extends StatelessWidget {
  const _LoopControl({required this.musicPlayer});

  final BloomeeMusicPlayer musicPlayer;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<LoopMode>(
      stream: musicPlayer.loopMode,
      initialData: musicPlayer.loopMode.value,
      builder: (context, snapshot) {
        final loopMode = snapshot.requireData;
        final l10n = AppLocalizations.of(context)!;
        final (icon, label) = switch (loopMode) {
          LoopMode.off => (Icons.repeat_rounded, l10n.shortcutRepeatOff),
          LoopMode.all => (Icons.repeat_on_rounded, l10n.playerLoopAll),
          LoopMode.one => (Icons.repeat_one_rounded, l10n.playerLoopOne),
        };
        return IconButton(
          tooltip: label,
          icon: Icon(
            icon,
            color: loopMode == LoopMode.off
                ? PlayerColors.of(context).ink
                : PlayerColors.of(context).accent,
            size: 28,
          ),
          onPressed: () =>
              musicPlayer.setLoopMode(musicPlayer.loopMode.value.next),
        );
      },
    );
  }
}

class _AddToPlaylistControl extends StatelessWidget {
  const _AddToPlaylistControl({required this.musicPlayer});

  final BloomeeMusicPlayer musicPlayer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return StreamBuilder<MediaItem?>(
      stream: musicPlayer.mediaItem,
      initialData: musicPlayer.mediaItem.valueOrNull,
      builder: (context, _) => IconButton(
        tooltip: l10n.menuAddToPlaylist,
        color: PlayerColors.of(context).ink,
        icon: const Icon(MingCute.add_line, size: 24),
        onPressed: isTrackNull(musicPlayer.currentTrackInfo)
            ? null
            : () {
                final track = musicPlayer.currentTrackInfo;
                if (isTrackNull(track)) return;
                context.read<AddToPlaylistCubit>().setTrack(track);
                context.pushNamed(RoutePaths.addToPlaylistScreen);
              },
      ),
    );
  }
}

class _ShuffleControl extends StatelessWidget {
  const _ShuffleControl();

  @override
  Widget build(BuildContext context) {
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    return StreamBuilder<bool>(
      stream: player.shuffleMode,
      builder: (context, snapshot) {
        final isShuffle = snapshot.data ?? false;
        return IconButton(
          icon: Icon(
            MingCute.shuffle_2_fill,
            color: isShuffle
                ? PlayerColors.of(context).accent
                : PlayerColors.of(context).ink,
            size: 28,
          ),
          onPressed: () => player.shuffle(!isShuffle),
        );
      },
    );
  }
}

class _PlayPauseButton extends StatelessWidget {
  const _PlayPauseButton({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final musicPlayer = context.read<BloomeePlayerCubit>().bloomeePlayer;
    return BlocBuilder<MiniPlayerCubit, MiniPlayerState>(
      builder: (context, state) {
        Widget child;
        final colors = PlayerColors.of(context);
        final glowIntensity = colors.light ? 1.0 : .45;
        final playing =
            colors.light ? colors.accent : Default_Theme.accentColor1;
        final paused = colors.light ? colors.rose : Default_Theme.accentColor2;
        Color buttonColor = paused;

        if (state.isLoading || state.isResolving) {
          child = const CircularProgressIndicator(
              strokeWidth: 3, color: Default_Theme.primaryColor1);
          buttonColor = state.isPlaying ? playing : paused;
        } else if (state.isCompleted) {
          child = const Icon(FontAwesome.rotate_right_solid,
              color: Default_Theme.primaryColor1, size: 32);
          buttonColor = playing;
        } else if (state.hasError) {
          child = const Icon(MingCute.warning_line,
              color: Default_Theme.primaryColor1, size: 32);
        } else if (state.isVisible) {
          return PlayPauseButton(
            size: size,
            onPause: musicPlayer.pause,
            onPlay: musicPlayer.play,
            isPlaying: state.isPlaying,
            glowIntensity: glowIntensity,
          );
        } else {
          child = const SizedBox();
        }

        return GestureDetector(
          onTap: () {
            if (state.isCompleted) {
              musicPlayer.seek(Duration.zero);
              musicPlayer.play();
            } else if (state.hasError) {
              musicPlayer.play();
            }
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: buttonColor,
              boxShadow: [
                BoxShadow(
                  color: buttonColor.withValues(alpha: glowIntensity),
                  spreadRadius: 1,
                  blurRadius: 15,
                ),
              ],
            ),
            child: Center(child: SizedBox(width: 32, height: 32, child: child)),
          ),
        );
      },
    );
  }
}
