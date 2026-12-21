import 'dart:async';

import 'package:Bloomee/blocs/add_to_playlist/cubit/add_to_playlist_cubit.dart';
import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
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
import 'package:Bloomee/screens/widgets/artwork_ambient_background.dart';
import 'package:Bloomee/screens/widgets/more_bottom_sheet.dart';
import 'package:Bloomee/screens/widgets/up_next_panel.dart';
import 'package:Bloomee/screens/widgets/volume_slider.dart';
import 'package:Bloomee/screens/widgets/media_metadata_links.dart';
import 'package:Bloomee/screens/screen/player_views/music_haptics_view.dart';
import 'package:Bloomee/screens/screen/player_views/haptic_monitor_view.dart';
import 'package:Bloomee/screens/screen/player_views/stem_playback_control.dart';
import 'package:Bloomee/services/player/music_haptics.dart';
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
import 'package:Bloomee/utils/load_image.dart';
import '../../blocs/media_player/bloomee_player_cubit.dart';
import '../../blocs/mini_player/mini_player_cubit.dart';
import 'player_views/fullscreen_lyrics_view.dart';

void _openLyrics(BuildContext context) {
  if (ModalRoute.of(context)?.isCurrent == false) return;
  Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => const FullscreenLyricsView(),
  ));
}

class AudioPlayerView extends StatefulWidget {
  const AudioPlayerView({super.key});

  @override
  State<AudioPlayerView> createState() => _AudioPlayerViewState();
}

class _AudioPlayerViewState extends State<AudioPlayerView> {
  static const _dismissSwipeDistance = 64.0;
  final UpNextPanelController _upNextPanelController = UpNextPanelController();
  bool _desktopQueueOpen = true;
  late final PlayerOverlayCubit _overlayCubit;
  Offset? _dismissSwipeOrigin;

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
    super.dispose();
  }

  void _collapseOrHidePlayer() {
    if (!_upNextPanelController.collapse()) _overlayCubit.hidePlayer();
  }

  void _onDismissSwipeEnd(DragEndDetails details) {
    final origin = _dismissSwipeOrigin;
    _dismissSwipeOrigin = null;
    if (origin == null) return;

    final offset = details.globalPosition - origin;
    if (offset.dy >= _dismissSwipeDistance && offset.dy > offset.dx.abs()) {
      _collapseOrHidePlayer();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final bloomeePlayerCubit = context.read<BloomeePlayerCubit>();
    final musicPlayer = bloomeePlayerCubit.bloomeePlayer;
    final isMobile = MediaQuery.sizeOf(context).width <= 800;
    final insets = MediaQuery.viewPaddingOf(context);
    final visualizerButtonStyle = IconButton.styleFrom(
        minimumSize: const Size.square(48),
        visualDensity: VisualDensity.standard);

    final player = Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: StreamBuilder<MediaItem?>(
            stream: musicPlayer.mediaItem,
            initialData: musicPlayer.mediaItem.valueOrNull,
            builder: (context, snapshot) {
              final track = snapshot.data == null
                  ? musicPlayer.currentTrackInfo
                  : mediaItemToTrack(snapshot.data!);
              return ArtworkAmbientBackground(
                imageUrl: track.thumbnail.urlHigh ?? track.thumbnail.url,
                fallbackUrl: track.thumbnail.urlLow ?? track.thumbnail.url,
              );
            },
          ),
        ),
        Scaffold(
          backgroundColor: Colors.transparent,
          resizeToAvoidBottomInset: false,
          extendBodyBehindAppBar: isMobile,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            foregroundColor: Default_Theme.primaryColor1,
            centerTitle: true,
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
              if (!isMobile)
                IconButton(
                  tooltip: l10n.upNextTitle,
                  onPressed: () =>
                      setState(() => _desktopQueueOpen = !_desktopQueueOpen),
                  icon: const Icon(Icons.queue_music_rounded,
                      size: 22, color: Default_Theme.primaryColor1),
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
                            color: active
                                ? Default_Theme.accentColor2
                                : Default_Theme.primaryColor1,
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
                icon: const Icon(MingCute.more_2_fill,
                    size: 25, color: Default_Theme.primaryColor1),
              )
            ],
            title: Column(
              children: [
                if (MediaQuery.textScalerOf(context).scale(12) <= 16)
                  Text(
                    l10n.playerEnjoyingFrom,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Default_Theme.primaryColor1,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ).merge(Default_Theme.secondoryTextStyle),
                  ),
                StreamBuilder<String>(
                  stream: musicPlayer.queueTitle,
                  builder: (context, snapshot) {
                    return Text(
                      snapshot.data ?? l10n.playerUnknownQueue,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Default_Theme.primaryColor2,
                        fontSize: 12,
                      ).merge(Default_Theme.secondoryTextStyle),
                    );
                  },
                ),
              ],
            ),
          ),
          body: isMobile
              ? LayoutBuilder(
                  builder: (context, constraints) {
                    const peekHeight = 60.0;
                    return Stack(
                      alignment: Alignment.bottomCenter,
                      children: [
                        Positioned.fill(
                          child: _PlayerUI(
                            musicPlayer: musicPlayer,
                          ),
                        ),
                        Positioned.fill(
                          top: insets.top + kToolbarHeight,
                          bottom: insets.bottom + peekHeight,
                          child: const PlayerVolumeEdge(),
                        ),
                        UpNextPanel(
                          peekHeight: peekHeight,
                          parentHeight: constraints.maxHeight,
                          controller: _upNextPanelController,
                        ),
                      ],
                    );
                  },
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
                                      musicPlayer: musicPlayer),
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
                                                () =>
                                                    _desktopQueueOpen = false),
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
        ),
        if (!isMobile)
          Positioned.fill(
            top: insets.top + kToolbarHeight,
            bottom: insets.bottom,
            child: const PlayerVolumeEdge(),
          ),
      ],
    );

    return Listener(
      // Flutter can end an accepted drag when the OS cancels its pointer.
      onPointerCancel: (_) => _dismissSwipeOrigin = null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        supportedDevices: const {PointerDeviceKind.touch},
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragStart: (details) {
          _dismissSwipeOrigin = details.globalPosition;
        },
        onVerticalDragEnd: _onDismissSwipeEnd,
        onVerticalDragCancel: () => _dismissSwipeOrigin = null,
        child: player,
      ),
    );
  }
}

class _PlayerUI extends StatelessWidget {
  final BloomeeMusicPlayer musicPlayer;

  const _PlayerUI({
    required this.musicPlayer,
  });

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.orientationOf(context) == Orientation.landscape) {
      return SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 68),
          child: DesktopPlayerLayout(
            compactLandscape: true,
            artwork: const PlayerArtwork(),
            controls:
                PlayerCtrlWidgets(musicPlayer: musicPlayer, compact: true),
          ),
        ),
      );
    }

    return Stack(
      alignment: Alignment.center,
      children: [
        SafeArea(
          bottom: false,
          child: LayoutBuilder(
              builder: (context, constraints) => Column(
                    mainAxisSize: MainAxisSize.max,
                    children: [
                      const SizedBox(height: 60),
                      const Expanded(
                        child: Padding(
                          padding:
                              EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                          child: PlayerArtwork(),
                        ),
                      ),
                      const SizedBox(height: 15),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                              maxHeight: (constraints.maxHeight - 207)
                                  .clamp(0.0, constraints.maxHeight)),
                          child: SingleChildScrollView(
                            primary: false,
                            reverse: true,
                            child: PlayerCtrlWidgets(musicPlayer: musicPlayer),
                          ),
                        ),
                      ),
                      const SizedBox(height: 80),
                    ],
                  )),
        ),
      ],
    );
  }
}

class PlayerArtwork extends StatefulWidget {
  const PlayerArtwork({super.key});

  @override
  State<PlayerArtwork> createState() => _PlayerArtworkState();
}

class _PlayerArtworkState extends State<PlayerArtwork> {
  static const _lyricsSwipeDistance = 36.0;
  double _horizontalDistance = 0;

  @override
  Widget build(BuildContext context) {
    final enabled = context
        .select((VisualizerCubit c) => c.state[VisualSurface.player].enabled);
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    return SizedBox.expand(
      child: Center(
        child: AspectRatio(
          aspectRatio: 1.0,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Semantics(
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
                  child: enabled
                      ? const MusicVisualizer(surface: VisualSurface.player)
                      : StreamBuilder<MediaItem?>(
                          stream: player.mediaItem,
                          builder: (context, snapshot) {
                            final art = player.currentTrackInfo.thumbnail;
                            return LoadImageCached(
                              imageUrl: art.urlHigh ?? art.url,
                              fallbackUrl: art.urlLow ?? art.url,
                              fit: BoxFit.contain,
                            );
                          },
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class PlayerCtrlWidgets extends StatelessWidget {
  final BloomeeMusicPlayer musicPlayer;
  final bool compact;
  const PlayerCtrlWidgets(
      {super.key, required this.musicPlayer, this.compact = false});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _SongInfoRow(),
        SizedBox(height: compact ? 4 : 15),
        const PlayerProgressBar(),
        SizedBox(height: compact ? 8 : 25),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 450),
          child: _PlayerControlsRow(musicPlayer: musicPlayer),
        ),
      ],
    );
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
                        const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: Default_Theme.primaryColor1,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  TrackMetadataLinks(
                    track: currentTrack,
                    showAlbum: currentTrack.album != null,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Default_Theme.secondoryTextStyle.merge(TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: Default_Theme.primaryColor1.withValues(alpha: 0.7),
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
                color: Default_Theme.primaryColor1,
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
      await context.read<LibraryItemsCubit>().setTrackLiked(mediaItemToTrack(media), liked);
      if (mounted) SnackbarService.showMessage(
          liked ? labels.playerLiked(media.title) : labels.playerUnliked(media.title));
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
  const _PlayerControlsRow({required this.musicPlayer});

  Widget _buildControlColumn({required Widget top, required Widget bottom}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(height: 70, alignment: Alignment.center, child: top),
        SizedBox(height: 48, child: bottom),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildControlColumn(
          top: _LoopControl(musicPlayer: musicPlayer),
          bottom: StemPlaybackButton(player: musicPlayer),
        ),
        _buildControlColumn(
          top: IconButton(
            icon: const Icon(MingCute.skip_previous_fill,
                color: Default_Theme.primaryColor1, size: 35),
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
                  color: Default_Theme.primaryColor1.withValues(alpha: 0.9),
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
          top: const _PlayPauseButton(),
          bottom: _AddToPlaylistControl(musicPlayer: musicPlayer),
        ),
        _buildControlColumn(
          top: IconButton(
            icon: const Icon(MingCute.skip_forward_fill,
                color: Default_Theme.primaryColor1, size: 35),
            onPressed: musicPlayer.skipToNext,
          ),
          bottom: IconButton(
            tooltip: l10n.audioSettingsTitle,
            constraints: const BoxConstraints.tightFor(width: 48, height: 48),
            icon: const Icon(Icons.graphic_eq_rounded,
                color: Default_Theme.primaryColor1, size: 24),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => AudioEffectsSettings(player: musicPlayer),
              ),
            ),
          ),
        ),
        _buildControlColumn(
          top: const _ShuffleControl(),
          bottom: const _HapticMonitorControl(),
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
                ? Default_Theme.primaryColor1
                : Default_Theme.accentColor1,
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
        color: Default_Theme.primaryColor1,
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
                ? Default_Theme.accentColor1
                : Default_Theme.primaryColor1,
            size: 28,
          ),
          onPressed: () => player.shuffle(!isShuffle),
        );
      },
    );
  }
}

class _HapticMonitorControl extends StatelessWidget {
  const _HapticMonitorControl();

  @override
  Widget build(BuildContext context) {
    final player = context.read<BloomeePlayerCubit>();
    return IconButton(
      tooltip: AppLocalizations.of(context)!.hapticsMonitorTitle,
      icon: const Icon(MingCute.heartbeat_2_line,
          color: Default_Theme.primaryColor1, size: 24),
      onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => HapticMonitorView(
          readFrame: (known) => MusicHaptics.readMonitor(
              player.position,
              knownTimeline: known),
        ),
      )),
    );
  }
}

class _PlayPauseButton extends StatelessWidget {
  const _PlayPauseButton();

  @override
  Widget build(BuildContext context) {
    final musicPlayer = context.read<BloomeePlayerCubit>().bloomeePlayer;
    return BlocBuilder<MiniPlayerCubit, MiniPlayerState>(
      builder: (context, state) {
        Widget child;
        Color buttonColor = Default_Theme.accentColor2;

        if (state.isLoading || state.isResolving) {
          child = const CircularProgressIndicator(
              strokeWidth: 3, color: Default_Theme.primaryColor1);
          buttonColor = state.isPlaying
              ? Default_Theme.accentColor1
              : Default_Theme.accentColor2;
        } else if (state.isCompleted) {
          child = const Icon(FontAwesome.rotate_right_solid,
              color: Default_Theme.primaryColor1, size: 32);
          buttonColor = Default_Theme.accentColor1;
        } else if (state.hasError) {
          child = const Icon(MingCute.warning_line,
              color: Default_Theme.primaryColor1, size: 32);
        } else if (state.isVisible) {
          return PlayPauseButton(
            size: 70,
            onPause: musicPlayer.pause,
            onPlay: musicPlayer.play,
            isPlaying: state.isPlaying,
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
            width: 70,
            height: 70,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: buttonColor,
              boxShadow: [
                BoxShadow(color: buttonColor, spreadRadius: 1, blurRadius: 15)
              ],
            ),
            child: Center(child: SizedBox(width: 32, height: 32, child: child)),
          ),
        );
      },
    );
  }
}
