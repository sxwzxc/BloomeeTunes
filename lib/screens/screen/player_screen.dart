import 'dart:async';
import 'dart:math' as math;

import 'package:Bloomee/blocs/add_to_playlist/cubit/add_to_playlist_cubit.dart';
import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/lyrics/lyrics_cubit.dart';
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
import 'package:Bloomee/screens/widgets/interaction_motion.dart';
import 'package:Bloomee/screens/widgets/player_overlay_wrapper.dart';
import 'package:Bloomee/screens/widgets/player_lift_presentation.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/routes/direct_back_route.dart';
import 'package:Bloomee/screens/widgets/desktop_player_layout.dart';
import 'package:Bloomee/screens/widgets/desktop_queue_dock.dart';
import 'package:Bloomee/screens/widgets/windows_player_stage.dart';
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
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/desktop_labels.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:Bloomee/screens/widgets/like_widget.dart';
import 'package:Bloomee/screens/widgets/play_pause_widget.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/utils/performance_probe.dart';
import '../../blocs/media_player/bloomee_player_cubit.dart';
import '../../blocs/mini_player/mini_player_cubit.dart';
import 'player_views/fullscreen_lyrics_view.dart';

part 'player_views/windows_player_view.dart';

const _playerSidePadding = 24.0;
const _portraitGutter = 20.0;
const _portraitCoverMaxWidth = 600.0;
const _portraitControlsMaxWidth = 460.0;
const _playButtonSize = 70.0;
const _windowsTransportHeight = 96.0;
const _windowsRailHeight = 48.0;
double _windowsStemModeExtraHeightFor(
        BuildContext context, BloomeeMusicPlayer player) =>
    player.stemService == null
        ? 0
        : InlineStemModeSelector.rowHeightOf(context) + windowsStemModeTopGap;

double _windowsProgressHeightFor(
        BuildContext context, BloomeeMusicPlayer player) =>
    _windowsRailHeight + _windowsStemModeExtraHeightFor(context, player);

double _windowsTransportHeightFor(
        BuildContext context, BloomeeMusicPlayer player) =>
    _windowsTransportHeight + _windowsStemModeExtraHeightFor(context, player);

bool get _windowsPlayer =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

void _openLyrics(BuildContext context) {
  if (ModalRoute.of(context)?.isCurrent == false) return;
  final motion = _LyricsEntry.of(context);
  if (motion != null) {
    motion.open();
    return;
  }
  Navigator.of(context).push(DirectBackRoute<void>(
    bodyGesture: false,
    builder: (context) => Theme(
      data: AppTheme.playbackThemeOf(context),
      child: const FullscreenLyricsView(),
    ),
  ));
}

class _LyricsEntry extends InheritedWidget {
  const _LyricsEntry(
      {required this.open,
      required this.drag,
      required this.handoff,
      required super.child});
  final VoidCallback open;
  final MotionDrag? Function(double) drag;
  final Animation<double>? handoff;

  static _LyricsEntry? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_LyricsEntry>();

  @override
  bool updateShouldNotify(_LyricsEntry oldWidget) =>
      handoff != oldWidget.handoff;
}

class AudioPlayerView extends StatefulWidget {
  const AudioPlayerView({super.key});

  @override
  State<AudioPlayerView> createState() => _AudioPlayerViewState();
}

class _AudioPlayerViewState extends State<AudioPlayerView>
    with SingleTickerProviderStateMixin {
  static const _queueEdgeHeight = 48.0;
  static const _transportBottomGap = 16.0;
  final UpNextPanelController _upNextPanelController = UpNextPanelController();
  bool _desktopQueueOpen = true;
  bool _compactDesktopQueueOpen = false;
  bool _windowsQueueOpen = false;
  bool _windowsLyricsOpen = true;
  final _desktopQueueTrigger = FocusNode(debugLabel: 'Player queue button');
  final _stageAnchor = GlobalKey();
  late final PlayerOverlayCubit _overlayCubit;
  late final MotionPosition _lyricsPosition;
  late final AppLifecycleListener _lifecycle;
  double? _lyricsDirection;
  Size? _window;
  bool _wasOverlayVisible = false;
  String? _lyricsTrack;

  @override
  void initState() {
    super.initState();
    _overlayCubit = context.read<PlayerOverlayCubit>();
    _wasOverlayVisible = _overlayCubit.state;
    _lyricsPosition = MotionPosition(this);
    _lifecycle = AppLifecycleListener(onInactive: _cancelLyrics);
    _overlayCubit.cancelPlayerContentPreview = _cancelLyrics;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _overlayCubit.registerUpNextPanelCollapse(
          _collapseQueue,
        );
      }
    });
  }

  @override
  void dispose() {
    _overlayCubit.cancelPlayerContentPreview = null;
    _overlayCubit.unregisterUpNextPanelCollapse();
    _upNextPanelController.dispose();
    _desktopQueueTrigger.dispose();
    _lifecycle.dispose();
    _lyricsPosition.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final window = MediaQuery.sizeOf(context);
    if ((_window != null && _window != window) ||
        ModalRoute.isCurrentOf(context) == false ||
        !PlayerViewActivity.isActive(context)) {
      if (_lyricsDirection != null) {
        _lyricsDirection = null;
        _lyricsPosition.reset(0);
      }
    }
    _window = window;
  }

  bool get _canOpenLyrics =>
      mounted &&
      ModalRoute.isCurrentOf(context) != false &&
      (!_wasOverlayVisible || _overlayCubit.state) &&
      !_upNextPanelController.isCovering &&
      PlayerLiftPresentation.of(context)?.progress.value == null;

  bool _cancelLyrics() {
    if (_lyricsDirection == null) return false;
    setState(() {
      _lyricsDirection = null;
      _lyricsTrack = null;
    });
    _lyricsPosition.reset(0);
    return true;
  }

  void _pushLyrics(double direction) {
    final canOpen = _canOpenLyrics;
    _cancelLyrics();
    if (!canOpen) return;
    Navigator.of(context).push(DirectBackRoute<void>(
      bodyGesture: false,
      backDirection: -direction,
      instantEntrance: true,
      builder: (context) => Theme(
          data: AppTheme.playbackThemeOf(context),
          child: const FullscreenLyricsView()),
    ));
  }

  void _openLyricsByTap() {
    if (!_canOpenLyrics || _lyricsDirection != null) return;
    final direction =
        Directionality.of(context) == TextDirection.ltr ? -1.0 : 1.0;
    if (_windowsPlayer) {
      // Do not slide two full players (with separate live backdrops) through
      // each other on desktop. The lyrics route already owns its presentation.
      _pushLyrics(direction);
      return;
    }
    _beginLyricsHandoff(direction);
    _lyricsPosition.settle(_window!.width,
        reduced: MediaQuery.disableAnimationsOf(context),
        onDone: () => _pushLyrics(direction));
  }

  MotionDrag? _dragLyrics(double direction) {
    if (!_canOpenLyrics ||
        _window == null ||
        _window!.width <= 0 ||
        (_lyricsDirection != null && _lyricsDirection != direction))
      return null;
    if (_lyricsDirection == null) _beginLyricsHandoff(direction);
    return _lyricsPosition.drag(
        source: 0,
        target: _window!.width,
        direction: direction,
        rule: MotionRule.lyrics,
        reduced: MediaQuery.disableAnimationsOf(context),
        valid: () => _canOpenLyrics,
        commit: () => _pushLyrics(direction),
        restored: _cancelLyrics);
  }

  void _beginLyricsHandoff(double direction) => setState(() {
        _lyricsDirection = direction;
        _lyricsTrack = context
            .read<BloomeePlayerCubit>()
            .bloomeePlayer
            .currentTrackInfo
            .id;
      });

  bool _collapseQueue() {
    if (!_windowsPlayer) return _upNextPanelController.collapse();
    if (!_windowsQueueOpen) return false;
    setState(() => _windowsQueueOpen = false);
    return true;
  }

  void _collapseOrHidePlayer() {
    if (!_collapseQueue()) _overlayCubit.hidePlayer();
  }

  @override
  Widget build(BuildContext context) {
    PerformanceProbe.build(PerfEvent.audioPlayerViewBuild);
    final l10n = AppLocalizations.of(context)!;
    final bloomeePlayerCubit = context.read<BloomeePlayerCubit>();
    final musicPlayer = bloomeePlayerCubit.bloomeePlayer;
    final supportsAppVolume = musicPlayer.engine.supportsAppVolume;
    final windows = _windowsPlayer;
    final isMobile =
        !desktopMotionPlatform && MediaQuery.sizeOf(context).width <= 800;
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
        toolbarHeight: windows ? 48 : null,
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
          if (windows)
            Builder(
                builder: (context) => IconButton(
                      style: visualizerButtonStyle,
                      tooltip: l10n.lyricsEnterFullscreen,
                      onPressed: () => _openLyrics(context),
                      icon: const Icon(Icons.lyrics_outlined, size: 22),
                    )),
          if (!isMobile)
            IconButton(
              style: visualizerButtonStyle,
              tooltip: l10n.visualizerOpenStage,
              onPressed: () => openVisualizerStage(context,
                  arrival: captureStageArrival(
                      context, _stageAnchor, VisualSurface.player)),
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
                        DirectBackRoute(
                          builder: (_) => const MusicHapticsView(),
                        ),
                      ),
                      icon: Icon(
                        active
                            ? MingCute.cellphone_vibration_fill
                            : MingCute.cellphone_vibration_line,
                        size: 22,
                        color: active ? colors.accent : colors.ink,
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
                DirectBackRoute(builder: (_) => const PlayerSettings()),
              ),
              onSleepTimer: () => Navigator.of(context).push(
                DirectBackRoute<void>(builder: (_) => const TimerView()),
              ),
            ),
            icon: Icon(MingCute.more_2_fill, size: 25, color: colors.ink),
          )
        ],
      ),
      body: windows
          ? SafeArea(
              top: false,
              child: Column(
                children: [
                  Expanded(
                    child: _WindowsPlayerContent(
                      player: musicPlayer,
                      stageAnchor: _stageAnchor,
                      lyricsOpen: _windowsLyricsOpen,
                      queueOpen: _windowsQueueOpen,
                      queueTrigger: _desktopQueueTrigger,
                      onCloseQueue: _collapseQueue,
                    ),
                  ),
                  _WindowsTransport(
                    player: musicPlayer,
                    lyricsOpen: _windowsLyricsOpen,
                    queueOpen: _windowsQueueOpen,
                    queueTrigger: _desktopQueueTrigger,
                    onLyrics: () => setState(
                        () => _windowsLyricsOpen = !_windowsLyricsOpen),
                    onQueue: () =>
                        setState(() => _windowsQueueOpen = !_windowsQueueOpen),
                  ),
                ],
              ),
            )
          : isMobile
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
                        openQueue: _upNextPanelController.beginOpening,
                        canClosePlayer: true,
                        onTap: _upNextPanelController.expand,
                        child: const SizedBox.expand(),
                      ),
                    ),
                    Positioned.fill(
                      bottom: insets.bottom + _transportBottomGap,
                      child: _PlayerUI(
                        musicPlayer: musicPlayer,
                        landscape: isLandscape,
                        openQueue: _upNextPanelController.beginOpening,
                        canClosePlayer: true,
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
                        final compactDock = constraints.maxWidth < 800;
                        final queueOpen = compactDock
                            ? _compactDesktopQueueOpen
                            : _desktopQueueOpen;
                        final queueWidth = compactDock
                            ? math.min(constraints.maxWidth * .66, 320.0)
                            : wide
                                ? 420.0
                                : constraints.maxWidth >= 1100
                                    ? 370.0
                                    : 320.0;
                        void toggleQueue() => setState(() {
                              if (compactDock) {
                                _compactDesktopQueueOpen =
                                    !_compactDesktopQueueOpen;
                              } else {
                                _desktopQueueOpen = !_desktopQueueOpen;
                              }
                            });
                        return Padding(
                          padding: EdgeInsets.fromLTRB(
                              wide ? 48 : 28, 8, wide ? 28 : 20, 24),
                          child: DesktopQueueDock(
                            open: queueOpen,
                            width: queueWidth,
                            gap: wide ? 36 : 24,
                            overlay: compactDock,
                            returnFocus: _desktopQueueTrigger,
                            primary: DesktopPlayerLayout(
                              artwork: PlayerArtwork(
                                  canClosePlayer: mobileMotionPlatform,
                                  visualizerAnchor: _stageAnchor),
                              controls: PlayerCtrlWidgets(
                                  musicPlayer: musicPlayer,
                                  onQueuePressed: toggleQueue,
                                  queueFocus: _desktopQueueTrigger),
                            ),
                            queue: UpNextPanel(
                                peekHeight: 60,
                                parentHeight: constraints.maxHeight - 32,
                                isDesktopMode: true,
                                desktopVisible: queueOpen,
                                onDesktopCollapse: toggleQueue),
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
              final covered = _upNextPanelController.isCovering;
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
            top: insets.top + (windows ? 48 : kToolbarHeight),
            bottom: insets.bottom +
                (windows
                    ? _windowsTransportHeightFor(context, musicPlayer)
                    : 0),
            child: _volumeEdge(supportsAppVolume, 20),
          ),
        ],
      ],
    );

    final direction = _lyricsDirection;
    final lyrics = windows && direction == null
        ? null
        : context.watch<LyricsCubit?>()?.state;
    final emphasized = direction != null &&
        !_window!.isEmpty &&
        !MediaQuery.disableAnimationsOf(context) &&
        lyrics is LyricsLoaded &&
        lyrics.track.id == _lyricsTrack &&
        lyrics.track.id == musicPlayer.currentTrackInfo.id &&
        (lyrics.lyrics.hasSyncedContent ||
            lyrics.lyrics.lyricsPlain.trim().isNotEmpty);
    final emphasis = emphasized
        ? _LyricsIdentityAnimation(_lyricsPosition, _window!.width)
        : null;
    final playback = _LyricsEntry(
        open: _openLyricsByTap,
        drag: _dragLyrics,
        handoff: emphasis,
        child: _PlayerVerticalSwipe(
          canClosePlayer: mobileMotionPlatform,
          canStart: () => !_upNextPanelController.isCovering,
          child: PlayerColorScope(
            colors: colors,
            child: PlayerBackdrop(bloomAtCover: true, child: player),
          ),
        ));
    if (_overlayCubit.state) _wasOverlayVisible = true;
    return Stack(fit: StackFit.expand, children: [
      ListenableBuilder(
          listenable: _lyricsPosition,
          child: playback,
          builder: (context, child) => Transform.translate(
              offset: Offset((direction ?? 0) * _lyricsPosition.value, 0),
              child: child)),
      if (direction != null) ...[
        ListenableBuilder(
            listenable: _lyricsPosition,
            child: IgnorePointer(
                child: ExcludeSemantics(
                    child: ExcludeFocus(
              child: TickerMode(
                  enabled: false,
                  child: PlayerViewActivity(
                    active: false,
                    child: Theme(
                        data: AppTheme.playbackThemeOf(context),
                        child: FullscreenLyricsView(
                            preview: true, handoff: emphasis)),
                  )),
            ))),
            builder: (context, child) => Transform.translate(
                offset: Offset(
                    direction * (_lyricsPosition.value - _window!.width), 0),
                child: child)),
        Positioned.fill(
            child: MotionRegion(
                horizontal: true,
                axisOnHold: Axis.horizontal,
                hold: () =>
                    _lyricsPosition.settling ? _dragLyrics(direction) : null,
                start: (_, __) => null,
                behavior: HitTestBehavior.opaque,
                child: const SizedBox.expand())),
      ],
    ]);
  }
}

class _LyricsIdentityAnimation extends Animation<double> {
  const _LyricsIdentityAnimation(this.position, this.width);
  final MotionPosition position;
  final double width;
  @override
  double get value => motionInterval(position.value / width, .45, .92);
  @override
  AnimationStatus get status =>
      value == 1 ? AnimationStatus.completed : AnimationStatus.forward;
  @override
  void addListener(VoidCallback listener) => position.addListener(listener);
  @override
  void removeListener(VoidCallback listener) =>
      position.removeListener(listener);
  @override
  void addStatusListener(AnimationStatusListener listener) {}
  @override
  void removeStatusListener(AnimationStatusListener listener) {}
}

Widget _volumeEdge(bool appVolume, double edgeWidth,
        {bool interactiveSlider = true}) =>
    appVolume
        ? PlayerVolumeEdge(
            edgeWidth: edgeWidth, interactiveSlider: interactiveSlider)
        : SystemVolumeEdge(edgeWidth: edgeWidth);

class _PlayerVerticalSwipe extends StatelessWidget {
  const _PlayerVerticalSwipe(
      {this.openQueue,
      this.canClosePlayer = false,
      this.canStart,
      this.onTap,
      required this.child});

  final MotionDrag? Function()? openQueue;
  final bool canClosePlayer;
  final bool Function()? canStart;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final lift = PlayerLift.of(context);
    return MotionRegion(
      enabled: mobileMotionPlatform,
      vertical: true,
      behavior: HitTestBehavior.opaque,
      canStart: () =>
          ModalRoute.isCurrentOf(context) != false &&
          (canStart?.call() ?? true),
      direction: (_, delta) =>
          delta > 0 ? canClosePlayer && lift != null : openQueue != null,
      start: (_, delta) => delta > 0 ? lift?.start(false) : openQueue?.call(),
      child: onTap == null
          ? child
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: child,
            ),
    );
  }
}

class _PlayerUI extends StatelessWidget {
  final BloomeeMusicPlayer musicPlayer;
  final bool landscape;
  final MotionDrag? Function() openQueue;
  final bool canClosePlayer;
  final VoidCallback onQueuePressed;

  const _PlayerUI({
    required this.musicPlayer,
    required this.landscape,
    required this.openQueue,
    required this.canClosePlayer,
    required this.onQueuePressed,
  });

  @override
  Widget build(BuildContext context) {
    final artwork = PlayerArtwork(
      openQueue: openQueue,
      canClosePlayer: canClosePlayer,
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

class PlayerArtwork extends StatelessWidget {
  const PlayerArtwork({
    super.key,
    this.openQueue,
    this.canClosePlayer = false,
    this.volumeGutter = false,
    this.visualizerAnchor,
  });

  final MotionDrag? Function()? openQueue;
  final bool canClosePlayer;
  final bool volumeGutter;
  final GlobalKey? visualizerAnchor;

  @override
  Widget build(BuildContext context) {
    final composition = context.select(
        (VisualizerCubit c) => c.state[VisualSurface.player].playerMode);
    final enabled = composition != PlayerVisualMode.cover;
    final bloom = PlayerLighting.modeOf(context) == PlayerFlowMode.bloom;
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    final lyricsEntry = _LyricsEntry.of(context);
    final identity = lyricsEntry?.handoff;
    final artwork = enabled
        ? const SizedBox.expand()
        : identity == null
            ? const PlayerCover()
            : FadeTransition(
                opacity: Tween(begin: 1.0, end: .72).animate(identity),
                child: const PlayerCover());
    Widget cover = Semantics(
      button: true,
      label: AppLocalizations.of(context)!.lyricsTitle,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: MotionRegion(
            enabled: mobileMotionPlatform && lyricsEntry != null,
            horizontal: true,
            start: (_, delta) => lyricsEntry?.drag(delta.sign),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _openLyrics(context),
              child: artwork,
            )),
      ),
    );
    if (openQueue != null || canClosePlayer) {
      cover = _PlayerVerticalSwipe(
        openQueue: openQueue,
        canClosePlayer: canClosePlayer,
        child: cover,
      );
    }
    final squareCover = AspectRatio(
      aspectRatio: 1,
      child: enabled
          ? ClipRRect(
              borderRadius: BorderRadius.circular(bloom ? 18 : 20),
              child: cover,
            )
          : PlayerLiftPhase(
              anchor: PlayerLiftPart.fullCover,
              alpha: (_) => 0,
              child: PlayerCoverFrame(child: cover)),
    );
    final lightBehindVisualizer =
        bloom && composition == PlayerVisualMode.visualizer;
    final visualizer = IgnorePointer(
      child: MusicVisualizer(
          key: visualizerAnchor,
          surface: VisualSurface.player,
          edgeToEdge: true),
    );
    if (!volumeGutter) {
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
  final FocusNode? queueFocus;
  const PlayerCtrlWidgets(
      {super.key,
      required this.musicPlayer,
      required this.onQueuePressed,
      this.queueFocus,
      this.compact = false});

  @override
  Widget build(BuildContext context) {
    final controls = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        PlayerLiftPhase(
            alpha: (t) => motionInterval(t, .55, .83),
            child: const _SongInfoRow()),
        SizedBox(height: compact ? 8 : 16),
        PlayerProgressBar(compact: compact, liftAnchor: true, stemMode: true),
        SizedBox(height: compact ? 4 : 12),
        PlayerLiftPhase(
            alpha: (t) => motionInterval(t, .72, .98),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 450),
              child: _PlayerControlsRow(
                musicPlayer: musicPlayer,
                onQueuePressed: onQueuePressed,
                queueFocus: queueFocus,
                rowGap: compact ? 4 : 8,
                playSize: compact ? 60 : _playButtonSize,
              ),
            )),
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
                  DirectBackRoute<void>(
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
  int _confirmation = 0;
  final _pendingLikes = <String>{};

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
    if (_lastTrackId != media.id || !_pendingLikes.add(media.id)) return;
    setState(() {});
    final labels = AppLocalizations.of(context)!;
    try {
      await context
          .read<LibraryItemsCubit>()
          .setTrackLiked(mediaItemToTrack(media), liked);
      if (mounted && _lastTrackId == media.id) {
        setState(() {
          _isLiked = liked;
          if (liked) _confirmation++;
        });
        SnackbarService.showMessage(liked
            ? labels.playerLiked(media.title)
            : labels.playerUnliked(media.title));
      }
    } catch (error) {
      debugPrint('Could not update like: $error');
      if (mounted && _lastTrackId == media.id)
        unawaited(_queryLikedState(media));
    } finally {
      _pendingLikes.remove(media.id);
      if (mounted && _lastTrackId == media.id) setState(() {});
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
          key: ValueKey(currentMedia.id),
          isPlaying: isPlaying,
          isLiked: _isLiked,
          iconSize: 25,
          pending: _pendingLikes.contains(currentMedia.id),
          confirmation: _confirmation,
          tooltip: AppLocalizations.of(context)?.playerAddToFavorites,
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
  final FocusNode? queueFocus;
  const _PlayerControlsRow(
      {required this.musicPlayer,
      required this.onQueuePressed,
      this.queueFocus,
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
              DirectBackRoute(
                builder: (_) => AudioEffectsSettings(player: musicPlayer),
              ),
            ),
          ),
        ),
        _buildControlColumn(
          top: const _ShuffleControl(),
          bottom: IconButton(
            tooltip: l10n.playerPlaybackQueue,
            focusNode: queueFocus,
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
          LoopMode.off => (MingCute.repeat_fill, l10n.shortcutRepeatOff),
          LoopMode.all => (MingCute.repeat_fill, l10n.playerLoopAll),
          LoopMode.one => (MingCute.repeat_one_fill, l10n.playerLoopOne),
        };
        return IconButton(
          tooltip: label,
          isSelected: loopMode != LoopMode.off,
          style: IconButton.styleFrom(backgroundColor: Colors.transparent),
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
  const _ShuffleControl({this.labelled = false});

  final bool labelled;

  @override
  Widget build(BuildContext context) {
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    return StreamBuilder<bool>(
      stream: player.shuffleMode,
      builder: (context, snapshot) {
        final isShuffle = snapshot.data ?? false;
        final l10n = labelled ? AppLocalizations.of(context) : null;
        return IconButton(
          tooltip:
              isShuffle ? l10n?.shortcutShuffleOn : l10n?.shortcutShuffleOff,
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
    PerformanceProbe.build(PerfEvent.playPauseBuild);
    final musicPlayer = context.read<BloomeePlayerCubit>().bloomeePlayer;
    return BlocSelector<MiniPlayerCubit, MiniPlayerState, _TransportView>(
      selector: (state) => _TransportView(
        visible: state.isVisible,
        playing: state.isPlaying,
        busy: state.isLoading || state.isResolving,
        completed: state.isCompleted,
        error: state.hasError,
      ),
      builder: (context, view) {
        final colors = PlayerColors.of(context);
        final glowIntensity = colors.light ? 1.0 : .45;
        final showOverlay = view.busy || view.completed || view.error;
        return SizedBox(
          width: size,
          height: size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              IgnorePointer(
                ignoring:
                    !view.visible || view.busy || view.completed || view.error,
                child: Opacity(
                  opacity: view.visible ? 1 : 0,
                  child: PlayPauseButton(
                    size: size,
                    onPause: musicPlayer.pause,
                    onPlay: musicPlayer.play,
                    isPlaying: view.playing,
                    glowIntensity: glowIntensity,
                  ),
                ),
              ),
              if (showOverlay)
                GestureDetector(
                  onTap: view.busy
                      ? null
                      : () {
                          if (view.completed) {
                            musicPlayer.seek(Duration.zero);
                          }
                          musicPlayer.play();
                        },
                  child: SizedBox(
                    width: size,
                    height: size,
                    child: Center(
                      child: view.busy
                          ? const CircularProgressIndicator(
                              strokeWidth: 3,
                              color: Default_Theme.primaryColor1,
                            )
                          : Icon(
                              view.completed
                                  ? FontAwesome.rotate_right_solid
                                  : MingCute.warning_line,
                              color: Default_Theme.primaryColor1,
                              size: size * .46,
                            ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _TransportView {
  final bool visible;
  final bool playing;
  final bool busy;
  final bool completed;
  final bool error;

  const _TransportView({
    required this.visible,
    required this.playing,
    required this.busy,
    required this.completed,
    required this.error,
  });

  @override
  bool operator ==(Object other) =>
      other is _TransportView &&
      visible == other.visible &&
      playing == other.playing &&
      busy == other.busy &&
      completed == other.completed &&
      error == other.error;

  @override
  int get hashCode => Object.hash(visible, playing, busy, completed, error);
}
