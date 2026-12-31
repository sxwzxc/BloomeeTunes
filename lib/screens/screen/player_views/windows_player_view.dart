part of '../player_screen.dart';

class _WindowsPlayerContent extends StatelessWidget {
  const _WindowsPlayerContent(
      {required this.player,
      required this.stageAnchor,
      required this.lyricsOpen,
      required this.queueOpen,
      required this.queueTrigger,
      required this.onCloseQueue});

  final BloomeeMusicPlayer player;
  final GlobalKey stageAnchor;
  final bool lyricsOpen, queueOpen;
  final FocusNode queueTrigger;
  final VoidCallback onCloseQueue;

  @override
  Widget build(BuildContext context) {
    PerformanceProbe.build(PerfEvent.windowsPlayerContentBuild);
    final mode = context.select(
        (VisualizerCubit c) => c.state[VisualSurface.player].playerMode);
    final art = mode == PlayerVisualMode.visualizer
        ? Stack(fit: StackFit.expand, children: [
            if (PlayerLighting.modeOf(context) == PlayerFlowMode.bloom)
              const PlayerBloom(subdued: true),
            MusicVisualizer(
                key: stageAnchor,
                surface: VisualSurface.player,
                edgeToEdge: true),
          ])
        : const PlayerLiftPhase(
            anchor: PlayerLiftPart.fullCover,
            alpha: _windowsCoverAlpha,
            child: PlayerCoverFrame(child: PlayerCover()),
          );
    return WindowsPlayerStage(
      artwork: Stack(fit: StackFit.expand, children: [
        IgnorePointer(child: art),
        Material(
          type: MaterialType.transparency,
          child: Tooltip(
            message: AppLocalizations.of(context)!.lyricsTitle,
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => _openLyrics(context),
            ),
          ),
        ),
      ]),
      metadata: const Center(child: _SongInfoRow()),
      visualizer: mode == PlayerVisualMode.both
          ? IgnorePointer(
              child: MusicVisualizer(
              key: stageAnchor,
              surface: VisualSurface.player,
              edgeToEdge: true,
              includeCover: false,
            ))
          : null,
      lyrics: _WindowsInlineLyrics(
        key: ValueKey('windows-inline-lyrics'),
        player: player,
      ),
      queue: LayoutBuilder(
          builder: (context, constraints) => UpNextPanel(
                peekHeight: 60,
                parentHeight: constraints.maxHeight,
                isDesktopMode: true,
                adaptiveDesktopRows: true,
                desktopVisible: queueOpen,
                onDesktopCollapse: onCloseQueue,
              )),
      lyricsOpen: lyricsOpen,
      queueOpen: queueOpen,
      queueTrigger: queueTrigger,
      onCloseQueue: onCloseQueue,
    );
  }
}

double _windowsCoverAlpha(double _) => 0;

class _WindowsTransport extends StatelessWidget {
  const _WindowsTransport(
      {required this.player,
      required this.lyricsOpen,
      required this.queueOpen,
      required this.queueTrigger,
      required this.onLyrics,
      required this.onQueue});

  final BloomeeMusicPlayer player;
  final bool lyricsOpen, queueOpen;
  final FocusNode queueTrigger;
  final VoidCallback onLyrics, onQueue;

  @override
  Widget build(BuildContext context) {
    PerformanceProbe.build(PerfEvent.windowsTransportBuild);
    final l10n = AppLocalizations.of(context)!;
    final colors = PlayerColors.of(context);
    final modeButtons = [
      _LoopControl(musicPlayer: player),
      const _ShuffleControl(labelled: true),
      if (player.stemService != null) StemPlaybackButton(player: player),
      _AddToPlaylistControl(musicPlayer: player),
      IconButton(
        tooltip: l10n.audioSettingsTitle,
        color: colors.ink,
        icon: const Icon(Icons.graphic_eq_rounded),
        onPressed: () => Navigator.of(context).push<void>(DirectBackRoute(
          builder: (_) => AudioEffectsSettings(player: player),
        )),
      ),
    ];
    Widget row(List<Widget> children) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final child in children)
              SizedBox.square(dimension: 48, child: child)
          ],
        );
    return RepaintBoundary(
      child: SizedBox(
        height: _windowsTransportHeightFor(context, player),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color:
                MediaQuery.highContrastOf(context) ? colors.base : colors.panel,
            border: Border(
                top: BorderSide(color: colors.ink.withValues(alpha: .13))),
          ),
          child: LayoutBuilder(builder: (context, constraints) {
            final width = constraints.maxWidth;
            final wide = width >= 720;
            final padding = width >= 820
                ? 32.0
                : width >= 370
                    ? 12.0
                    : 4.0;
            final volume =
                player.engine.supportsAppVolume ? const _WindowsVolume() : null;
            return Padding(
              padding: EdgeInsets.symmetric(horizontal: padding),
              child: Column(
                children: [
                  SizedBox(
                    height: _windowsProgressHeightFor(context, player),
                    child: const PlayerProgressBar(
                      windowsRail: true,
                      compact: true,
                      liftAnchor: false,
                      stemMode: true,
                    ),
                  ),
                  // The Windows player is already moved as one composited
                  // surface by PlayerOverlayWrapper. Do not put the bottom
                  // transport in the mini/full-player lift phase as well. That
                  // second opacity layer can invalidate the row while playback
                  // progress is repainting the rail and makes the previous/next
                  // controls appear to jump by a pixel after restore.
                  SizedBox(
                    height: 48,
                    child: RepaintBoundary(
                        child: Row(children: [
                      Expanded(
                          child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: row([
                          if (wide)
                            ...modeButtons
                          else
                            MenuAnchor(
                              style: MenuStyle(
                                backgroundColor:
                                    WidgetStatePropertyAll(colors.base),
                              ),
                              menuChildren: [row(modeButtons)],
                              builder: (context, controller, _) => IconButton(
                                tooltip: MaterialLocalizations.of(context)
                                    .moreButtonTooltip,
                                icon: const Icon(Icons.tune_rounded),
                                color: colors.ink,
                                onPressed: () => controller.isOpen
                                    ? controller.close()
                                    : controller.open(),
                              ),
                            ),
                          if (!wide && volume != null) volume,
                        ]),
                      )),
                      row([
                        IconButton(
                          tooltip: l10n.trayPrevious,
                          color: colors.ink,
                          onPressed: player.skipToPrevious,
                          icon:
                              const Icon(MingCute.skip_previous_fill, size: 30),
                        ),
                        const _PlayPauseButton(size: 48),
                        IconButton(
                          tooltip: l10n.trayNext,
                          color: colors.ink,
                          onPressed: player.skipToNext,
                          icon:
                              const Icon(MingCute.skip_forward_fill, size: 30),
                        ),
                      ]),
                      Expanded(
                          child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: row([
                          if (wide && volume != null) volume,
                          IconButton(
                            tooltip: lyricsOpen
                                ? l10n.visualizerHideLyrics
                                : l10n.visualizerShowLyrics,
                            isSelected: lyricsOpen,
                            color: lyricsOpen ? colors.accent : colors.ink,
                            icon: const Icon(Icons.lyrics_outlined),
                            selectedIcon: const Icon(Icons.lyrics_rounded),
                            onPressed: onLyrics,
                          ),
                          IconButton(
                            tooltip: l10n.playerPlaybackQueue,
                            isSelected: queueOpen,
                            color: queueOpen ? colors.accent : colors.ink,
                            focusNode: queueTrigger,
                            icon: const Icon(Icons.queue_music_rounded),
                            onPressed: onQueue,
                          ),
                        ]),
                      )),
                    ])),
                  ),
                ],
              ),
            );
          }),
        ),
      ),
    );
  }
}

class _WindowsVolume extends StatefulWidget {
  const _WindowsVolume();

  @override
  State<_WindowsVolume> createState() => _WindowsVolumeState();
}

class _WindowsVolumeState extends State<_WindowsVolume> {
  late final _player = context.read<BloomeePlayerCubit>();
  late double _value;
  late final StreamSubscription<double> _subscription;
  double? _pending;
  bool _writing = false;

  @override
  void initState() {
    super.initState();
    _value = _player.volume;
    _subscription = _player.volumeStream.listen((value) {
      if (mounted && !_writing && _value != value) {
        setState(() => _value = value);
      }
    });
  }

  void _setVolume(double value) {
    setState(() => _value = value);
    _pending = value;
    if (!_writing) unawaited(_applyVolume());
  }

  Future<void> _applyVolume() async {
    _writing = true;
    try {
      // Pointer updates are immediate in the UI. Only the newest value waits
      // behind an in-flight write to the two native playback decks.
      while (mounted && _pending != null) {
        final value = _pending!;
        _pending = null;
        try {
          await _player.setVolume(value);
        } catch (error) {
          debugPrint('Set player volume: $error');
        }
      }
    } finally {
      _writing = false;
      if (mounted && _value != _player.volume) {
        setState(() => _value = _player.volume);
      }
    }
  }

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final label = AppLocalizations.of(context)!.playerVolume;
    return MenuAnchor(
      menuChildren: [
        SizedBox(
          width: 180,
          child: Semantics(
            label: label,
            child: Slider(
              value: _value,
              onChanged: _setVolume,
            ),
          ),
        ),
      ],
      builder: (context, controller, _) => IconButton(
        tooltip: label,
        icon: Icon(
            _value == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded),
        color: PlayerColors.of(context).ink,
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }
}

class _WindowsInlineLyrics extends StatefulWidget {
  const _WindowsInlineLyrics({super.key, required this.player});

  final BloomeeMusicPlayer player;

  @override
  State<_WindowsInlineLyrics> createState() => _WindowsInlineLyricsState();
}

class _WindowsInlineLyricsState extends State<_WindowsInlineLyrics> {
  StreamSubscription<MediaItem?>? _mediaSubscription;
  String? _trackId;

  @override
  void initState() {
    super.initState();
    _trackId = widget.player.currentTrackInfo.id;
    _subscribeToMedia();
  }

  void _subscribeToMedia() {
    // Keep one long-lived, low-frequency track subscription. A StreamBuilder
    // whose stream is switched on/off with panel activity can reset its
    // snapshot while the lyrics slot is merely being hidden, which replaces
    // the scrolling state and is visible as a playback-page jump.
    _mediaSubscription = widget.player.mediaItem.listen(_onMediaItem);
  }

  @override
  void didUpdateWidget(covariant _WindowsInlineLyrics oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.player == widget.player) return;
    unawaited(_mediaSubscription?.cancel());
    _trackId = widget.player.currentTrackInfo.id;
    _subscribeToMedia();
  }

  void _onMediaItem(MediaItem? item) {
    final next = item?.id;
    if (next == null || next == _trackId || !mounted) return;
    setState(() => _trackId = next);
  }

  @override
  void dispose() {
    unawaited(_mediaSubscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<LyricsCubit?>()?.state;
    final l10n = AppLocalizations.of(context)!;
    final track = widget.player.currentTrackInfo;
    // The cached id only drives the rebuild. Read the player's synchronous
    // track record for rendering so a media event cannot leave one stale frame
    // behind while the track object is being swapped.
    final trackId = track.id;
    if (state is LyricsLoaded && state.track.id == trackId) {
      final doc = state.lyrics;
      final key =
          ValueKey((trackId, doc.id, doc.lyricsSynced ?? doc.lyricsPlain));
      if (doc.hasSyncedContent) {
        return FullscreenSyncedLyrics(
          key: key,
          state: state,
          lyricOffset: Duration(milliseconds: doc.offset ?? 0),
          isDesktop: true,
          inline: true,
          windowsStyle: true,
          wordByWord: context.select(
              (SettingsCubit c) => c.state.playerTheme.lyricsWordByWord),
          textScale: context
              .select((SettingsCubit c) => c.state.playerTheme.lyricsTextScale),
        );
      }
      if (doc.hasContent) {
        return PlainLyrics(
          key: key,
          text: doc.lyricsPlain,
          lines: doc.parsedLyrics?.lyrics ?? const [],
          desktop: true,
          minimalTransport: false,
          windowsInline: true,
          textScale: context
              .select((SettingsCubit c) => c.state.playerTheme.lyricsTextScale),
        );
      }
    }
    final loading = !isTrackNull(track) &&
        state != null &&
        (state is LyricsInitial ||
            state is LyricsLoading ||
            state.track.id != trackId);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Text(
          loading ? l10n.searchSearching : l10n.playerNoLyricsFound,
          textAlign: TextAlign.center,
          style: AppTheme.secondoryTextStyle
              .copyWith(color: PlayerColors.of(context).secondary),
        ),
      ),
    );
  }
}
