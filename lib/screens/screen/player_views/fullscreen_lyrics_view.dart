import 'package:Bloomee/blocs/lyrics/lyrics_cubit.dart';
import 'package:Bloomee/screens/widgets/interaction_sheet.dart';
import 'package:Bloomee/screens/widgets/more_bottom_sheet.dart'
    show ContextActionSheetHeader, ContextActionSheetSurface;
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/screens/widgets/visualizer/music_visualizer.dart';
import 'package:Bloomee/core/adapters/track_adapter.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/lyrics_labels.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/screens/widgets/liquid_glass.dart';
import 'package:Bloomee/screens/widgets/obsidian_glass.dart';
import 'package:Bloomee/screens/widgets/player_backdrop.dart';
import 'package:Bloomee/screens/widgets/player_lighting.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/screens/widgets/player_progress_bar.dart';
import 'package:Bloomee/screens/widgets/media_metadata_links.dart';
import 'package:Bloomee/screens/widgets/play_pause_widget.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/screens/widgets/song_tile.dart';
import 'package:Bloomee/screens/widgets/up_next_panel.dart';
import 'package:Bloomee/screens/widgets/desktop_queue_dock.dart';
import 'package:Bloomee/screens/widgets/window_frame.dart';
import 'package:Bloomee/screens/widgets/interaction_motion.dart';
import 'package:Bloomee/routes/direct_back_route.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:Bloomee/screens/widgets/scroll_edge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:Bloomee/src/rust/api/plugin/models.dart' show Track;

import 'lyrics_layout.dart';
import 'minimal_lyrics_transport.dart';
import 'plain_lyric_body.dart';
import 'synced_lyrics_view.dart';
import 'visualizer_settings_sheet.dart';

export 'synced_lyrics_view.dart' show FullscreenSyncedLyrics;

class FullscreenLyricsView extends StatefulWidget {
  const FullscreenLyricsView({super.key, this.preview = false, this.handoff});
  final bool preview;
  final Animation<double>? handoff;

  @override
  State<FullscreenLyricsView> createState() => _FullscreenLyricsViewState();
}

class _FullscreenLyricsViewState extends State<FullscreenLyricsView> {
  final _queueController = UpNextPanelController();
  final _desktopQueueTrigger = FocusNode(debugLabel: 'Lyrics queue button');
  bool _queueOpen = false;
  bool _lyricsOnly = false;
  bool _editingTiming = false;
  bool _saving = false;
  bool _timingSaveFailed = false;
  bool _settingsSheetOpen = false;
  Duration _offset = Duration.zero;
  String? _trackId;
  Object? _document;

  @override
  void initState() {
    super.initState();
    _queueController.addListener(_queueChanged);
    _trackId =
        context.read<BloomeePlayerCubit>().bloomeePlayer.currentTrackInfo.id;
    final state = context.read<LyricsCubit>().state;
    if (state is LyricsLoaded && state.track.id == _trackId) {
      _offset = Duration(milliseconds: state.lyrics.offset ?? 0);
      _document = (
        state.track.id,
        state.lyrics.id,
        state.lyrics.lyricsSynced ?? state.lyrics.lyricsPlain
      );
    }
  }

  void _queueChanged() => setState(() {});

  @override
  void dispose() {
    _queueController.dispose();
    _desktopQueueTrigger.dispose();
    super.dispose();
  }

  void _onLyricsChanged(LyricsState state) {
    final changedTrack = state.track.id != _trackId;
    final document = state is LyricsLoaded
        ? (
            state.track.id,
            state.lyrics.id,
            state.lyrics.lyricsSynced ?? state.lyrics.lyricsPlain
          )
        : null;
    final changedDocument =
        document != null && _document != null && document != _document;
    setState(() {
      if (changedTrack || changedDocument) {
        _trackId = state.track.id;
        _editingTiming = false;
        _timingSaveFailed = false;
        _offset = Duration.zero;
        _document = null;
      }
      if (document != null) _document = document;
      if (state is LyricsLoaded && (!_editingTiming || changedTrack)) {
        _offset = Duration(milliseconds: state.lyrics.offset ?? 0);
      }
    });
  }

  void _cancelTiming() {
    final state = context.read<LyricsCubit>().state;
    setState(() {
      _editingTiming = false;
      _timingSaveFailed = false;
      _offset = Duration(milliseconds: state.lyrics.offset ?? 0);
    });
  }

  Future<void> _saveTiming(LyricsLoaded state) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _timingSaveFailed = false;
    });
    final l10n = AppLocalizations.of(context)!;
    try {
      await context.read<LyricsCubit>().setLyricsToDB(
            state.lyrics,
            state.track.id,
            offset: _offset.inMilliseconds,
          );
      if (!mounted) return;
      if (state.track.id == _trackId) {
        setState(() => _editingTiming = false);
      }
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.lyricsSaved)));
    } catch (_) {
      if (mounted && _editingTiming && state.track.id == _trackId) {
        setState(() => _timingSaveFailed = true);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openSettings() async {
    if (_settingsSheetOpen) return;
    final cubit = context.read<LyricsCubit>();
    final state = cubit.state;
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    final track = player.currentTrackInfo;
    final loaded = state is LyricsLoaded && state.track.id == track.id;
    final action = await _showSettingsSheet(
        track, loaded && state.lyrics.hasSyncedContent);
    if (!mounted || action == null) return;
    switch (action) {
      case _LyricsAction.visualizer:
        await showVisualizerSettings(context, VisualSurface.lyrics);
      case _LyricsAction.timing:
        if (loaded && player.currentTrackInfo.id == track.id) {
          setState(() {
            _offset = Duration(milliseconds: state.lyrics.offset ?? 0);
            _editingTiming = true;
            _timingSaveFailed = false;
          });
        }
    }
  }

  Future<_LyricsAction?> _showSettingsSheet(Track track, bool synced) async {
    final settings = context.read<SettingsCubit>();
    final player = context.read<BloomeePlayerCubit>();
    Future<_LyricsAction?>? dismissal;
    setState(() => _settingsSheetOpen = true);
    try {
      final action = await showInteractionSheet<_LyricsAction>(
        context: context,
        showDragHandle: false,
        isScrollControlled: true,
        constraints: const BoxConstraints(maxWidth: double.infinity),
        backgroundColor: Colors.transparent,
        barrierColor: Colors.black.withValues(alpha: .30),
        elevation: 0,
        sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : null,
        builder: (sheetContext) {
          dismissal ??= ModalRoute.of<_LyricsAction>(sheetContext)?.completed;
          return BlocProvider.value(
            value: player,
            child: _LyricsSettingsMenu(
                track: track, synced: synced, settings: settings),
          );
        },
      );
      // The pop result arrives before the closing sheet leaves the overlay.
      await dismissal;
      return action;
    } finally {
      if (mounted) {
        setState(() => _settingsSheetOpen = false);
      }
    }
  }

  void _back() {
    if (_lyricsOnly) {
      setState(() => _lyricsOnly = false);
      return;
    }
    if (_saving) return;
    if (_queueController.collapse()) return;
    if (_queueOpen) {
      setState(() => _queueOpen = false);
    } else if (_editingTiming) {
      _cancelTiming();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = PlayerColors.resolve(
        context, context.select((SettingsCubit c) => c.state.playerTheme.tone));
    final transport = context
        .select((SettingsCubit c) => c.state.playerTheme.lyricsTransportStyle);
    final textScale = context
        .select((SettingsCubit c) => c.state.playerTheme.lyricsTextScale);
    final hasTransport = !_lyricsOnly && transport != LyricsTransportStyle.none;
    final minimal = hasTransport && transport == LyricsTransportStyle.minimal;
    final desktop =
        desktopMotionPlatform || MediaQuery.sizeOf(context).width > 800;
    final dockWidth = (MediaQuery.sizeOf(context).width * .5).clamp(0.0, 360.0);
    final mobileQueue = !desktop && !_lyricsOnly;
    final queueCovers = mobileQueue && _queueController.isCovering;
    final route = ModalRoute.of(context);
    final backRoute = route is DirectBackRoute<void> ? route : null;
    final canDragBack = !widget.preview &&
        mobileMotionPlatform &&
        !_settingsSheetOpen &&
        !_saving &&
        !_editingTiming &&
        !_lyricsOnly &&
        !_queueOpen &&
        !queueCovers &&
        backRoute != null;
    final showStrip = context.select(
            (VisualizerCubit c) => c.state[VisualSurface.lyrics].enabled) &&
        !_lyricsOnly &&
        !_editingTiming;
    final page = CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _back},
        child: Focus(
            autofocus: !widget.preview,
            child: PopScope(
              canPop: !_saving &&
                  !_lyricsOnly &&
                  !_editingTiming &&
                  !_queueOpen &&
                  !queueCovers,
              onPopInvokedWithResult: widget.preview
                  ? null
                  : (didPop, result) {
                      if (!didPop) _back();
                    },
              child: ImmersiveCaption(
                enabled: !widget.preview,
                child: PlayerBackdrop(
                  child: Stack(fit: StackFit.expand, children: [
                    ExcludeSemantics(
                        excluding: queueCovers,
                        child: ExcludeFocus(
                            excluding: queueCovers,
                            child: IgnorePointer(
                                ignoring: queueCovers,
                                child: Scaffold(
                                  backgroundColor: Colors.transparent,
                                  extendBodyBehindAppBar: true,
                                  appBar: _lyricsOnly
                                      ? null
                                      : ScrollEdgeAppBar(
                                          context,
                                          foregroundColor: colors.ink,
                                          iconTheme:
                                              IconThemeData(color: colors.ink),
                                          actionsIconTheme:
                                              IconThemeData(color: colors.ink),
                                          overlayStyle: colors.overlay,
                                          leading: IconButton(
                                            tooltip: MaterialLocalizations.of(
                                                    context)
                                                .backButtonTooltip,
                                            onPressed: _saving ? null : _back,
                                            icon: const BackButtonIcon(),
                                          ),
                                          title: _LyricsTrackHeader(
                                            title: l10n.lyricsTitle,
                                            backRoute:
                                                canDragBack ? backRoute : null,
                                            handoff: widget.handoff,
                                          ),
                                          actions: [
                                            IconButton(
                                              tooltip:
                                                  l10n.lyricsEnterFullscreen,
                                              icon: const Icon(
                                                  Icons.fullscreen_rounded),
                                              onPressed: () {
                                                _queueController.collapse();
                                                setState(() {
                                                  _lyricsOnly = true;
                                                  _queueOpen = false;
                                                });
                                              },
                                            ),
                                            IconButton(
                                              tooltip: l10n.upNextTitle,
                                              focusNode: desktop
                                                  ? _desktopQueueTrigger
                                                  : null,
                                              icon: const Icon(
                                                  Icons.queue_music_rounded),
                                              onPressed: () {
                                                if (desktop) {
                                                  setState(() =>
                                                      _queueOpen = !_queueOpen);
                                                } else {
                                                  _queueController.toggle();
                                                }
                                              },
                                            ),
                                            IconButton(
                                              tooltip: l10n.tooltipMoreOptions,
                                              onPressed:
                                                  _saving || _settingsSheetOpen
                                                      ? null
                                                      : _openSettings,
                                              icon: const Icon(
                                                  MingCute.more_2_fill),
                                            ),
                                            const SizedBox(width: 8),
                                          ],
                                        ),
                                  body: BlocListener<LyricsCubit, LyricsState>(
                                    listener: (context, state) =>
                                        _onLyricsChanged(state),
                                    child: LayoutBuilder(
                                        builder: (context, viewport) {
                                      final insets =
                                          MediaQuery.paddingOf(context);
                                      final safeHeight = (viewport.maxHeight -
                                              insets.top -
                                              insets.bottom)
                                          .clamp(0.0, double.infinity);
                                      final timingControls = _editingTiming &&
                                              !_lyricsOnly
                                          ? ConstrainedBox(
                                              constraints: BoxConstraints(
                                                  maxHeight: safeHeight * .45),
                                              child: SingleChildScrollView(
                                                child: SafeArea(
                                                    top: false,
                                                    bottom: !hasTransport,
                                                    child:
                                                        _buildTimingControls()),
                                              ),
                                            )
                                          : null;
                                      final lyricsPane = _lyricsPane(
                                        desktop,
                                        showStrip,
                                        hasTransport: hasTransport,
                                        minimal: minimal,
                                        textScale: textScale,
                                        timingControls:
                                            minimal ? timingControls : null,
                                      );
                                      return Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          ScrollEdgeBody(
                                            overlayStyle: colors.overlay
                                                .copyWith(
                                                    statusBarColor:
                                                        Colors.transparent),
                                            builder: (_) => Column(
                                              children: [
                                                Expanded(
                                                  child: SafeArea(
                                                    top: false,
                                                    bottom: !hasTransport &&
                                                        timingControls == null,
                                                    child: desktop
                                                        ? DesktopQueueDock(
                                                            open: _queueOpen &&
                                                                !_lyricsOnly,
                                                            width: dockWidth,
                                                            returnFocus:
                                                                _desktopQueueTrigger,
                                                            primary: lyricsPane,
                                                            queue: Padding(
                                                              padding: EdgeInsets
                                                                  .fromLTRB(
                                                                      0,
                                                                      12 +
                                                                          insets
                                                                              .top,
                                                                      16,
                                                                      12),
                                                              child:
                                                                  UpNextPanel(
                                                                peekHeight: 60,
                                                                parentHeight:
                                                                    safeHeight,
                                                                isDesktopMode:
                                                                    true,
                                                                desktopVisible:
                                                                    _queueOpen,
                                                                onDesktopCollapse: () =>
                                                                    setState(() =>
                                                                        _queueOpen =
                                                                            false),
                                                              ),
                                                            ),
                                                          )
                                                        : lyricsPane,
                                                  ),
                                                ),
                                                if (!minimal &&
                                                    timingControls != null)
                                                  timingControls,
                                                if (hasTransport && !minimal)
                                                  _LyricsTransport(
                                                    suspendNativeGlass:
                                                        _settingsSheetOpen &&
                                                            LiquidGlassSurface
                                                                .useNativeIosGlass,
                                                  ),
                                              ],
                                            ),
                                          ),
                                          if (_lyricsOnly)
                                            Positioned(
                                              top: insets.top + 8,
                                              right: insets.right + 16,
                                              child: IconButton(
                                                color: colors.ink,
                                                tooltip:
                                                    l10n.lyricsExitFullscreen,
                                                onPressed: () => setState(
                                                    () => _lyricsOnly = false),
                                                icon: const Icon(Icons
                                                    .fullscreen_exit_rounded),
                                              ),
                                            ),
                                        ],
                                      );
                                    }),
                                  ),
                                )))),
                    if (mobileQueue)
                      SafeArea(
                          bottom: false,
                          child: LayoutBuilder(
                            builder: (context, constraints) => UpNextPanel(
                              controller: _queueController,
                              peekHeight: 60,
                              parentHeight: constraints.maxHeight,
                              canBeHidden: true,
                              fillAvailableHeight: true,
                            ),
                          )),
                  ]),
                ),
              ),
            )));
    return PlayerColorScope(
      colors: colors,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: colors.overlay,
        child: page,
      ),
    );
  }

  Widget _lyricsPane(
    bool desktop,
    bool showStrip, {
    required bool hasTransport,
    required bool minimal,
    required double textScale,
    Widget? timingControls,
  }) {
    return Column(children: [
      Expanded(
        child: LayoutBuilder(builder: (context, box) {
          const radius = BorderRadius.all(Radius.circular(14));
          const minStripHeight = 48.0;
          final fontSize = MediaQuery.textScalerOf(context)
              .scale((desktop ? 40 : 30) * textScale);
          final roomForStrip = box.maxHeight - fontSize * 1.2 * 3;
          final readableRoom =
              roomForStrip - ScrollEdgeBody.topInsetOf(context);
          // The minimal footer is measured by the outer column first, so this
          // budget already excludes its controls, spacing, and safe area.
          final stripHeight = minimal
              ? readableRoom.clamp(
                  0.0, (box.maxHeight * .12).clamp(minStripHeight, 64.0))
              : hasTransport
                  ? (box.maxHeight * .2).clamp(minStripHeight, 148.0)
                  : readableRoom.clamp(0.0, 112.0);
          final fits =
              stripHeight >= minStripHeight && stripHeight <= roomForStrip;
          return Column(children: [
            Expanded(
                child: _buildLyrics(desktop,
                    minimal: minimal, textScale: textScale)),
            if (showStrip && fits)
              Padding(
                padding: EdgeInsets.symmetric(
                    horizontal: minimal
                        ? MinimalLyricsLayout.textInset(box.maxWidth)
                        : 16),
                child: SizedBox(
                  height: stripHeight,
                  child: Semantics(
                    button: true,
                    label: AppLocalizations.of(context)!.visualizerTitle,
                    child: InkWell(
                      onTap: () =>
                          showVisualizerSettings(context, VisualSurface.lyrics),
                      borderRadius: radius,
                      child: const ClipRRect(
                        borderRadius: radius,
                        child: MusicVisualizer(surface: VisualSurface.lyrics),
                      ),
                    ),
                  ),
                ),
              ),
          ]);
        }),
      ),
      if (minimal) ...[
        if (timingControls != null) timingControls,
        const SizedBox(height: 16),
        MinimalLyricsTransport(covered: _settingsSheetOpen || widget.preview),
      ],
    ]);
  }

  Widget _buildLyrics(bool desktop,
      {required bool minimal, required double textScale}) {
    final l10n = AppLocalizations.of(context)!;
    return BlocBuilder<LyricsCubit, LyricsState>(
      builder: (context, state) {
        if (state is LyricsInitial || state is LyricsLoading) {
          return const Center(child: CircularProgressIndicator(strokeWidth: 2));
        }
        if (state is LyricsLoaded) {
          final key = ValueKey((
            state.track.id,
            state.lyrics.id,
            state.lyrics.lyricsSynced ?? state.lyrics.lyricsPlain
          ));
          if (state.lyrics.hasSyncedContent) {
            return FullscreenSyncedLyrics(
              key: key,
              state: state,
              lyricOffset: _offset,
              isDesktop: desktop,
              showFollowButton: !_lyricsOnly,
              minimalTransport: minimal,
              textScale: textScale,
              wordByWord: context.select(
                  (SettingsCubit c) => c.state.playerTheme.lyricsWordByWord),
            );
          }
          if (state.lyrics.hasContent) {
            final lines =
                state.lyrics.parsedLyrics?.lyrics ?? const <ParsedLyric>[];
            return PlainLyrics(
                key: key,
                text: state.lyrics.lyricsPlain,
                lines: lines,
                desktop: desktop,
                minimalTransport: minimal,
                textScale: textScale);
          }
        }
        return Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
                32, 16 + ScrollEdgeBody.topInsetOf(context), 32, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(MingCute.music_2_line,
                    size: 32, color: PlayerColors.of(context).secondary),
                const SizedBox(height: 16),
                Text(l10n.playerNoLyricsFound,
                    textAlign: TextAlign.center,
                    style: Default_Theme.secondoryTextStyle.copyWith(
                        fontSize: 18,
                        color: PlayerColors.of(context).secondary)),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildTimingControls() {
    final l10n = AppLocalizations.of(context)!;
    final colors = AppTheme.colorsOf(context);
    final seconds = _offset.inMilliseconds / 1000;
    return Material(
      color: colors.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Center(
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              if (_timingSaveFailed)
                SizedBox(
                  width: double.infinity,
                  child: Semantics(
                    liveRegion: true,
                    child: Text(l10n.lyricsSaveFailed,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: colors.error)),
                  ),
                ),
              OutlinedButton.icon(
                onPressed: _saving
                    ? null
                    : () => setState(
                        () => _offset += const Duration(milliseconds: 50)),
                icon: const Icon(Icons.remove_rounded, size: 18),
                label: Text(l10n.lyricsTimingEarlier),
              ),
              TextButton(
                onPressed: _saving
                    ? null
                    : () => setState(() => _offset = Duration.zero),
                child: Tooltip(
                  message: l10n.lyricsSyncTapToReset,
                  child: Text(
                      '${seconds >= 0 ? '+' : ''}${seconds.toStringAsFixed(2)} s',
                      style: const TextStyle(
                          fontFeatures: [FontFeature.tabularFigures()])),
                ),
              ),
              OutlinedButton.icon(
                onPressed: _saving
                    ? null
                    : () => setState(
                        () => _offset -= const Duration(milliseconds: 50)),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(l10n.lyricsTimingLater),
              ),
              TextButton(
                  onPressed: _saving ? null : _cancelTiming,
                  child: Text(l10n.buttonCancel)),
              FilledButton(
                onPressed: _saving
                    ? null
                    : () {
                        final state = context.read<LyricsCubit>().state;
                        if (state is LyricsLoaded) _saveTiming(state);
                      },
                child: Text(l10n.lyricsTimingSave),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LyricsTrackHeader extends StatelessWidget {
  final String title;
  final DirectBackRoute<void>? backRoute;
  final Animation<double>? handoff;
  const _LyricsTrackHeader({required this.title, this.backRoute, this.handoff});

  @override
  Widget build(BuildContext context) {
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    return StreamBuilder<MediaItem?>(
      stream: player.mediaItem,
      initialData: player.mediaItem.valueOrNull,
      builder: (context, snapshot) {
        final track = snapshot.data == null
            ? player.currentTrackInfo
            : mediaItemToTrack(snapshot.data!);
        final metadata = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onLongPress: track.id == 'Null'
                  ? null
                  : () => SnackbarService.copyText(context, track.title),
              child: Text(track.id == 'Null' ? title : track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Default_Theme.secondoryTextStyle.copyWith(
                      fontSize: 17,
                      color: PlayerColors.of(context).ink,
                      fontWeight: FontWeight.w600)),
            ),
            IgnorePointer(
              child: TrackMetadataLinks(
                track: track,
                maxLines: 1,
                style: Default_Theme.secondoryTextStyle.copyWith(
                    fontSize: 12, color: PlayerColors.of(context).secondary),
              ),
            ),
          ],
        );
        final route = backRoute;
        final animation = handoff;
        final content = animation == null
            ? metadata
            : FadeTransition(
                opacity: Tween(begin: .64, end: 1.0).animate(animation),
                child: metadata);
        if (route == null) return content;
        // The song title still owns its long press. The quiet area around it
        // returns along the route's recorded entry direction.
        return Stack(
          alignment: AlignmentDirectional.centerStart,
          children: [
            MotionRegion(
              key: const ValueKey('lyrics-back-swipe'),
              horizontal: true,
              direction: (_, delta) => delta.sign == route.directionOf(context),
              start: (_, delta) => route.beginBack(context, delta),
              behavior: HitTestBehavior.opaque,
              child: const SizedBox(width: double.infinity, height: 48),
            ),
            content,
          ],
        );
      },
    );
  }
}

class _LyricsTransport extends StatelessWidget {
  const _LyricsTransport({required this.suspendNativeGlass});

  final bool suspendNativeGlass;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<BloomeePlayerCubit>();
    final player = cubit.bloomeePlayer;
    final colors = PlayerColors.of(context);
    final brightness = colors.light ? Brightness.light : Brightness.dark;
    final obsidian = PlayerLighting.modeOf(context) == PlayerFlowMode.obsidian;
    final controls = Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const PlayerProgressBar(),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                  color: colors.ink,
                  onPressed: player.skipToPrevious,
                  icon: const Icon(MingCute.skip_previous_fill),
                  iconSize: 28),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: BlocBuilder<MiniPlayerCubit, MiniPlayerState>(
                  builder: (context, state) {
                    if (state.isLoading || state.isResolving) {
                      return const SizedBox.square(
                          dimension: 48,
                          child: Center(
                              child: SizedBox.square(
                                  dimension: 22,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2))));
                    }
                    return PlayPauseButton(
                      size: 48,
                      isPlaying: state.isPlaying,
                      onPause: player.pause,
                      onPlay: () async {
                        if (state.isCompleted) {
                          await player.seek(Duration.zero);
                        }
                        await player.play();
                      },
                    );
                  },
                ),
              ),
              IconButton(
                  color: colors.ink,
                  onPressed: player.skipToNext,
                  icon: const Icon(MingCute.skip_forward_fill),
                  iconSize: 28),
            ],
          ),
        ],
      ),
    );
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: obsidian
                ? ObsidianGlass(child: controls)
                : LiquidGlassSurface(
                    borderRadius: 28,
                    bezelWidth: 22,
                    refraction: 1.25,
                    blurSigma: 9,
                    fallbackBlurSigma: 14,
                    brightness: brightness,
                    tintColor: (colors.light
                            ? const Color(0xFFFFFFFF)
                            : const Color(0xFF0A0D18))
                        .withValues(alpha: colors.light ? 0.42 : 0.36),
                    iosStyle: LiquidGlassIosStyle.regular,
                    enabled: !suspendNativeGlass &&
                        PlayerViewActivity.isActive(context),
                    child: LiquidGlassSurface.useNativeIosGlass
                        ? DecoratedBox(
                            decoration: BoxDecoration(
                              color: suspendNativeGlass
                                  ? Color.alphaBlend(colors.panel, colors.base)
                                  : null,
                            ),
                            child: controls,
                          )
                        : controls,
                  ),
          ),
        ),
      ),
    );
  }
}

class PlainLyrics extends StatelessWidget {
  final String text;
  final List<ParsedLyric> lines;
  final bool desktop;
  final bool minimalTransport;
  final bool windowsInline;
  final double textScale;
  const PlainLyrics(
      {super.key,
      required this.text,
      required this.lines,
      required this.desktop,
      required this.minimalTransport,
      this.windowsInline = false,
      this.textScale = 1});

  @override
  Widget build(BuildContext context) {
    final inset = minimalTransport
        ? MinimalLyricsLayout.gutter
        : windowsInline
            ? 24.0
            : 32.0;
    final colors = PlayerColors.of(context);
    final style = Default_Theme.secondoryTextStyle.copyWith(
        fontSize: (windowsInline
                ? 25
                : desktop
                    ? 25
                    : 21) *
            textScale,
        height: windowsInline ? 1.55 : 1.75,
        fontWeight: windowsInline ? FontWeight.w600 : FontWeight.w500,
        color: colors.ink);
    final scroll = Scrollbar(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
            inset, 36 + ScrollEdgeBody.topInsetOf(context), inset, 36),
        child: SelectionArea(
          child: InkWell(
            onLongPress: () => SnackbarService.copyText(
                context, PlainLyricBody.copyText(text, lines).trim()),
            child: PlainLyricBody(
              text: text,
              lines: lines,
              style: style,
              companionColor: MediaQuery.highContrastOf(context)
                  ? colors.ink
                  : colors.secondary,
            ),
          ),
        ),
      ),
    );
    if (minimalTransport) {
      return Center(
        child: SizedBox(
          width: MinimalLyricsLayout.maxWidth,
          child: MediaQuery.highContrastOf(context)
              ? scroll
              : ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (bounds) => LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: const [Colors.white, Colors.transparent],
                    stops: [MinimalLyricsLayout.fadeStart(bounds.height), 1],
                  ).createShader(bounds),
                  child: scroll,
                ),
        ),
      );
    }
    final content = Center(
        child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: windowsInline ? 720 : 880),
            child: scroll));
    if (!windowsInline || MediaQuery.highContrastOf(context)) return content;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.transparent,
          Colors.white,
          Colors.white,
          Colors.transparent
        ],
        stops: [.0, .10, .86, 1],
      ).createShader(bounds),
      child: content,
    );
  }
}

enum _LyricsAction { timing, visualizer }

class _LyricsSettingsMenu extends StatelessWidget {
  final Track track;
  final bool synced;
  final SettingsCubit settings;
  const _LyricsSettingsMenu(
      {required this.track, required this.synced, required this.settings});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final highContrast = MediaQuery.highContrastOf(context);
    final iconColor = highContrast
        ? cs.onSurface
        : cs.onSurface.withValues(alpha: .74);
    Widget item(
            _LyricsAction action, IconData icon, String title, String subtitle,
            {bool enabled = true}) =>
        ListTile(
          enabled: enabled,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          leading: DecoratedBox(
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(8),
            ),
            child: SizedBox.square(
              dimension: 34,
              child: Icon(icon,
                  size: 18, color: enabled ? iconColor : theme.disabledColor),
            ),
          ),
          trailing: const Icon(Icons.chevron_right_rounded, size: 18),
          title: Text(title,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(fontWeight: FontWeight.w600)),
          subtitle: Text(subtitle),
          onTap: enabled ? () => Navigator.pop(context, action) : null,
        );
    final options = ConstrainedBox(
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85),
      child: ContextActionSheetSurface(
        surfaceKey: const ValueKey('lyrics-menu-surface'),
        edgeToEdgeGlass: !highContrast,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ContextActionSheetHeader(onClose: () => Navigator.pop(context)),
            Flexible(
              child: SingleChildScrollView(
                primary: interactionSheetPrimary(context),
                physics: interactionSheetPhysics(context,
                    fallback: const ScrollPhysics()),
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
                child: Column(
                  children: [
                    if (track.id != 'Null')
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                        child: SheetHeaderArrival(
                          child: SongCardWidget(
                            song: track,
                            showOptions: false,
                            growToFitText: true,
                            isCurrentTrack: false,
                          ),
                        ),
                      ),
                    item(
                        _LyricsAction.timing,
                        MingCute.time_line,
                        l10n.lyricsSettingsSyncTitle,
                        l10n.lyricsSettingsSyncSubtitle,
                        enabled: synced),
                    item(_LyricsAction.visualizer, Icons.equalizer_rounded,
                        l10n.visualizerTitle, l10n.visualizerPlayerSubtitle),
                    const Divider(indent: 16, endIndent: 16),
                    _LyricsDisplayOptions(settings: settings),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return highContrast ? SafeArea(top: false, child: options) : options;
  }
}

class _LyricsDisplayOptions extends StatefulWidget {
  const _LyricsDisplayOptions({required this.settings});
  final SettingsCubit settings;

  @override
  State<_LyricsDisplayOptions> createState() => _LyricsDisplayOptionsState();
}

class _LyricsDisplayOptionsState extends State<_LyricsDisplayOptions> {
  bool _pending = false;
  bool _failed = false;
  int? _draftTextSize;

  Future<void> _save(
      {LyricsTransportStyle? style,
      bool? wordByWord,
      bool? showPronunciation,
      int? textSize}) async {
    if (_pending) return;
    final current = widget.settings.state.playerTheme;
    final next = current.copyWith(
        lyricsTransportStyle: style,
        lyricsWordByWord: wordByWord,
        lyricsShowPronunciation: showPronunciation,
        lyricsTextSize: textSize);
    if (next == current) {
      if (textSize != null) setState(() => _draftTextSize = null);
      return;
    }
    setState(() {
      _pending = true;
      _failed = false;
    });
    try {
      await widget.settings.setPlayerTheme(next);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) {
        setState(() {
          _pending = false;
          if (textSize != null) _draftTextSize = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final labels = {
      LyricsTransportStyle.none: l10n.lyricsTransportNone,
      LyricsTransportStyle.liquidGlass: l10n.lyricsTransportGlass,
      LyricsTransportStyle.minimal: l10n.lyricsTransportMinimal,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BlocSelector<SettingsCubit, SettingsState, bool>(
            bloc: widget.settings,
            selector: (state) => state.playerTheme.lyricsWordByWord,
            builder: (context, value) => SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.closed_caption_outlined, size: 22),
              title: Text(l10n.lyricsWordByWord,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              value: value,
              onChanged: _pending ? null : (value) => _save(wordByWord: value),
            ),
          ),
          BlocSelector<SettingsCubit, SettingsState, bool>(
            bloc: widget.settings,
            selector: (state) => state.playerTheme.lyricsShowPronunciation,
            builder: (context, value) => SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.record_voice_over_outlined, size: 22),
              title: Text(l10n.lyricsShowPronunciation,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              value: value,
              onChanged:
                  _pending ? null : (value) => _save(showPronunciation: value),
            ),
          ),
          const Divider(),
          Semantics(
            header: true,
            child: Text(l10n.lyricsTransportStyle,
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600)),
          ),
          const SizedBox(height: 8),
          BlocSelector<SettingsCubit, SettingsState, LyricsTransportStyle>(
            bloc: widget.settings,
            selector: (state) => state.playerTheme.lyricsTransportStyle,
            builder: (context, selected) => LayoutBuilder(
              builder: (context, bounds) {
                final measure = TextPainter(
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                );
                // Reserve padding per segment, plus the selected checkmark.
                var width = 32.0;
                for (final label in labels.values) {
                  measure.text =
                      TextSpan(text: label, style: theme.textTheme.labelLarge);
                  measure.layout();
                  width += measure.width + 24;
                }
                measure.dispose();
                return SegmentedButton<LyricsTransportStyle>(
                  direction:
                      width > bounds.maxWidth ? Axis.vertical : Axis.horizontal,
                  style: SegmentedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    visualDensity: VisualDensity.standard,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  segments: [
                    for (final entry in labels.entries)
                      ButtonSegment(
                          value: entry.key,
                          label:
                              Text(entry.value, textAlign: TextAlign.center)),
                  ],
                  selected: {selected},
                  onSelectionChanged:
                      _pending ? null : (next) => _save(style: next.single),
                );
              },
            ),
          ),
          const SizedBox(height: 16),
          BlocSelector<SettingsCubit, SettingsState, int>(
            bloc: widget.settings,
            selector: (state) => state.playerTheme.lyricsTextSize,
            builder: (context, saved) {
              final size = _draftTextSize ?? saved;
              final percentage = MaterialLocalizations.of(context)
                  .formatDecimal(size);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(l10n.lyricsTextSize,
                            style: theme.textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w600)),
                      ),
                      const SizedBox(width: 8),
                      ExcludeSemantics(child: Text('$percentage%')),
                    ],
                  ),
                  Semantics(
                    label: l10n.lyricsTextSize,
                    child: Slider(
                      key: const ValueKey('lyrics-text-size'),
                      value: size.toDouble(),
                      min: PlayerTheme.minLyricsTextSize.toDouble(),
                      max: PlayerTheme.maxLyricsTextSize.toDouble(),
                      divisions: (PlayerTheme.maxLyricsTextSize -
                              PlayerTheme.minLyricsTextSize) ~/
                          5,
                      label: '$percentage%',
                      semanticFormatterCallback: (value) =>
                          '${MaterialLocalizations.of(context).formatDecimal(value.round())}%',
                      onChanged: _pending
                          ? null
                          : (next) =>
                              setState(() => _draftTextSize = next.round()),
                      onChangeEnd: (next) => _save(textSize: next.round()),
                    ),
                  ),
                ],
              );
            },
          ),
          if (_failed)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(l10n.playerThemeSaveError,
                  style: TextStyle(color: theme.colorScheme.error)),
            ),
        ],
      ),
    );
  }
}
