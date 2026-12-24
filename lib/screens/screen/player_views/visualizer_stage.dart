import 'dart:async';
import 'dart:io';

import 'package:Bloomee/blocs/lyrics/lyrics_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/core/adapters/track_adapter.dart';
import 'package:Bloomee/core/constants/sentinel_values.dart';
import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/widgets/artwork_ambient_background.dart';
import 'package:Bloomee/screens/widgets/media_metadata_links.dart';
import 'package:Bloomee/screens/widgets/player_progress_bar.dart';
import 'package:Bloomee/screens/widgets/visualizer/music_visualizer.dart';
import 'package:Bloomee/screens/widgets/window_frame.dart';
import 'package:Bloomee/services/desktop_window.dart';
import 'package:Bloomee/services/keyboard_shortcuts_service.dart';
import 'package:Bloomee/services/visualizer_display.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:window_manager/window_manager.dart';

import 'plain_lyric_body.dart';
import 'synced_lyrics_view.dart';
import 'stage_arrival.dart';

part 'visualizer_stage_window.dart';

class VisualizerStage extends StatefulWidget {
  const VisualizerStage({
    super.key,
    required this.onSettings,
    this.arrival,
    @visibleForTesting bool? androidDisplay,
  }) : _androidDisplay = androidDisplay;

  final VoidCallback onSettings;
  final StageArrival? arrival;
  final bool? _androidDisplay;

  @override
  State<VisualizerStage> createState() => _VisualizerStageState();
}

class _VisualizerStageState extends State<VisualizerStage> {
  late final _window = _StageWindow(android: widget._androidDisplay);
  final _focus = PlaybackShortcutFocusNode();
  late final VisualizerCubit _visualizer;
  bool _controls = true;

  @override
  void initState() {
    super.initState();
    _visualizer = context.read<VisualizerCubit>();
    _window.addListener(_fullscreenChanged);
  }

  void _fullscreenChanged() => setState(() {});

  @override
  void dispose() {
    _window.removeListener(_fullscreenChanged);
    _window.dispose();
    _focus.dispose();
    unawaited(_visualizer.flush());
    super.dispose();
  }

  Future<void> _toggleLyrics() async {
    const surface = VisualSurface.stage;
    final profile = _visualizer.state[surface];
    _visualizer.update(
        surface, profile.copyWith(showLyrics: !profile.showLyrics));
    await _visualizer.flush();
    if (!mounted ||
        !_visualizer.state.saveFailed ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(AppLocalizations.of(context)!.visualizerSaveFailed)));
  }

  void _toggleControls() {
    // Keep shortcuts active after the focused button disappears.
    _focus.requestFocus();
    setState(() => _controls = !_controls);
  }

  void _close({bool explicit = false}) {
    if (ModalRoute.isCurrentOf(context) == false) return;
    final navigator = Navigator.of(context);
    if (explicit) {
      // Closing this window is distinct from stepping back through its modes.
      // The window session restores its original state even during native entry.
      navigator.pop();
    } else {
      navigator.maybePop();
    }
  }

  void _escape() {
    if (!_controls) {
      _toggleControls();
    } else if (_window.enteredHere) {
      _window.exitFullscreen();
    } else {
      _close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    final showLyrics = context
        .select((VisualizerCubit c) => c.state[VisualSurface.stage].showLyrics);
    // A popup can opt not to take focus. Never run the covered stage's
    // shortcuts in that case, even while its focus node is still primary.
    final current = ModalRoute.isCurrentOf(context) ?? true;
    return CallbackShortcuts(
      bindings: current
          ? {
              const SingleActivator(LogicalKeyboardKey.escape,
                  includeRepeats: false): _escape,
              const SingleActivator(LogicalKeyboardKey.backspace,
                  includeRepeats: false): _escape,
              const SingleActivator(LogicalKeyboardKey.f11,
                  includeRepeats: false): _window.toggle,
              const SingleActivator(LogicalKeyboardKey.keyH,
                  includeRepeats: false): _toggleControls,
              if (!_controls) ...{
                const SingleActivator(LogicalKeyboardKey.enter):
                    _toggleControls,
                const SingleActivator(LogicalKeyboardKey.tab): _toggleControls,
                const SingleActivator(LogicalKeyboardKey.tab, shift: true):
                    _toggleControls,
              },
            }
          : const {},
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        child: PopScope<void>(
          canPop: _controls && !_window.enteredHere,
          onPopInvokedWithResult: (popped, _) {
            if (popped) {
              _window.release();
            } else if (current && (!_controls || _window.enteredHere)) {
              _escape();
            }
          },
          child: ImmersiveCaption(
            child: Semantics(
              namesRoute: true,
              label: AppLocalizations.of(context)!.visualizerStage,
              explicitChildNodes: true,
              child: StreamBuilder(
                stream: player.mediaItem,
                initialData: player.mediaItem.valueOrNull,
                builder: (context, snapshot) {
                  final item = snapshot.data;
                  final current = player.currentTrackInfo;
                  final track = item == null
                      ? trackNull
                      : current.id == item.id
                          ? current
                          : mediaItemToTrack(item);
                  return _stage(track, showLyrics);
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _stage(Track track, bool showLyrics) {
    final l = AppLocalizations.of(context)!;
    final highContrast = MediaQuery.highContrastOf(context);
    final safe = _controls || showLyrics;
    final launch = widget.arrival;
    final arrival = launch != null &&
            launch.trackId == track.id &&
            launch.window == MediaQuery.sizeOf(context)
        ? launch
        : null;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ArtworkAmbientBackground(
            imageUrl: track.thumbnail.urlHigh ?? track.thumbnail.url,
            fallbackUrl: track.thumbnail.urlLow ?? track.thumbnail.url,
          ),
          ColoredBox(
              color: Colors.black.withValues(alpha: highContrast ? .55 : .24)),
          Scaffold(
            backgroundColor: Colors.transparent,
            body: SafeArea(
              // Only the canvas can extend underneath system bars or cutouts.
              top: safe,
              bottom: safe,
              left: safe,
              right: safe,
              child: IconButtonTheme(
                data: IconButtonThemeData(
                  style: IconButton.styleFrom(
                    visualDensity: VisualDensity.standard,
                    minimumSize: const Size.square(48),
                    foregroundColor: AppTheme.primaryColor1,
                    focusColor: AppTheme.primaryColor1.withValues(alpha: .26),
                    animationDuration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : null,
                  ),
                ),
                child: LayoutBuilder(builder: (context, size) {
                  final compact = size.maxHeight < 460;
                  final inset = size.maxWidth >= 800 ? 24.0 : 8.0;
                  return Column(
                    children: [
                      if (_controls)
                        Padding(
                          padding: EdgeInsets.symmetric(
                              horizontal: inset, vertical: compact ? 0 : 8),
                          child: StageArrivalControls(
                              enabled: arrival != null,
                              child: _toolbar(l, showLyrics)),
                        ),
                      Expanded(
                        key: const ValueKey('stage'),
                        child: _Performance(
                          track: track,
                          showLyrics: showLyrics,
                          controls: _controls,
                          toggleControls: _toggleControls,
                          arrival: arrival,
                        ),
                      ),
                      if (_controls)
                        ConstrainedBox(
                          constraints:
                              BoxConstraints(maxHeight: size.maxHeight * .4),
                          child: SingleChildScrollView(
                            primary: false,
                            reverse: true,
                            padding: EdgeInsets.symmetric(
                                horizontal: inset + 12,
                                vertical: compact ? 0 : 16),
                            child: StageArrivalControls(
                                enabled: arrival != null,
                                child: _NowPlaying(
                                    track: track, size: size.biggest)),
                          ),
                        ),
                    ],
                  );
                }),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _toolbar(AppLocalizations l, bool showLyrics) {
    return Row(
      children: [
        IconButton(
          tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
          onPressed: () => _close(explicit: true),
          icon: const Icon(Icons.close_rounded),
        ),
        const Spacer(),
        IconButton(
          tooltip: showLyrics ? l.visualizerHideLyrics : l.visualizerShowLyrics,
          onPressed: _toggleLyrics,
          isSelected: showLyrics,
          icon: const Icon(Icons.lyrics_outlined),
          selectedIcon:
              const Icon(Icons.lyrics_rounded, color: AppTheme.accentColor2),
        ),
        IconButton(
          tooltip: l.settingsTitle,
          onPressed: widget.onSettings,
          icon: const Icon(Icons.tune_rounded),
        ),
        IconButton(
          tooltip: l.visualizerHideControls,
          onPressed: _toggleControls,
          icon: const Icon(Icons.visibility_off_outlined),
        ),
        ValueListenableBuilder<bool?>(
          valueListenable: _window,
          builder: (context, fullscreen, _) {
            if (fullscreen == null) return const SizedBox.shrink();
            return IconButton(
              tooltip:
                  fullscreen ? l.lyricsExitFullscreen : l.visualizerFullscreen,
              onPressed: _window.toggle,
              icon: Icon(fullscreen
                  ? Icons.fullscreen_exit_rounded
                  : Icons.fullscreen_rounded),
            );
          },
        ),
      ],
    );
  }
}

class _Performance extends StatelessWidget {
  const _Performance({
    required this.track,
    required this.showLyrics,
    required this.controls,
    required this.toggleControls,
    this.arrival,
  });

  final Track track;
  final bool showLyrics;
  final bool controls;
  final VoidCallback toggleControls;
  final StageArrival? arrival;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final state = showLyrics && !isTrackNull(track)
        ? context.watch<LyricsCubit>().state
        : null;
    // Track and lyrics arrive on separate streams. Never offer a seek into
    // the new track using the previous document's timestamps.
    final matching = state != null &&
        state.track.id == track.id &&
        (state.lyrics.mediaID == null || state.lyrics.mediaID == track.id);
    final loaded = matching && state is LyricsLoaded && state.lyrics.hasContent;
    final loading = state != null &&
        (!matching || state is LyricsInitial || state is LyricsLoading);
    return LayoutBuilder(builder: (context, size) {
      // Keep the pane on the same side while the controls hide and reveal.
      final window = MediaQuery.sizeOf(context);
      final sideBySide = loaded &&
          size.maxWidth >= 480 &&
          (window.width > window.height || size.maxWidth >= 960);
      return Flex(
        direction: sideBySide ? Axis.horizontal : Axis.vertical,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: sideBySide ? 56 : 54,
            child: Semantics(
              button: true,
              label: controls
                  ? l.visualizerHideControls
                  : l.visualizerShowControls,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: toggleControls,
                  child: StageArrivalCanvas(
                      arrival: arrival,
                      child:
                          const MusicVisualizer(surface: VisualSurface.stage)),
                ),
              ),
            ),
          ),
          if (loaded)
            Expanded(
              flex: sideBySide ? 44 : 46,
              child: _lyrics(state),
            )
          else if (showLyrics && controls)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: size.maxHeight * .3),
              child: SingleChildScrollView(
                primary: false,
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                      loading ? l.searchSearching : l.playerNoLyricsFound,
                      textAlign: TextAlign.center,
                      style: AppTheme.secondoryTextStyle.copyWith(
                          fontSize: 16, color: AppTheme.primaryColor2)),
                ),
              ),
            ),
        ],
      );
    });
  }

  Widget _lyrics(LyricsLoaded state) {
    final doc = state.lyrics;
    final key =
        ValueKey((track.id, doc.id, doc.lyricsSynced ?? doc.lyricsPlain));
    return LayoutBuilder(builder: (context, pane) {
      final large = pane.maxWidth >= 540 && pane.maxHeight >= 400;
      if (doc.hasSyncedContent) {
        // The shared view anchors the active row 32% down the pane, with
        // 36px of vertical padding. Leave room for two wrapped lines at 1.2
        // line height, with a minimum of 16px on very short screens.
        final lineHeight = ((pane.maxHeight * .68 - 36) / 2).floor();
        final maxFontSize = (lineHeight / 1.2).clamp(16.0, double.infinity);
        return MediaQuery.withClampedTextScaling(
          maxScaleFactor: maxFontSize / (large ? 40 : 30),
          child: FullscreenSyncedLyrics(
            key: key,
            state: state,
            lyricOffset: Duration(milliseconds: doc.offset ?? 0),
            isDesktop: large,
            showFollowButton: controls,
            wordByWord: context.select((SettingsCubit? c) =>
                c?.state.playerTheme.lyricsWordByWord ?? true),
          ),
        );
      }
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: SingleChildScrollView(
            key: key,
            primary: false,
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
            child: SelectionArea(
              child: PlainLyricBody(
                text: doc.lyricsPlain,
                lines: doc.parsedLyrics?.lyrics ?? const [],
                style: AppTheme.secondoryTextStyle.copyWith(
                    fontSize: large ? 26 : 20,
                    height: 1.6,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.primaryColor1),
                companionColor: AppTheme.primaryColor1,
              ),
            ),
          ),
        ),
      );
    });
  }
}

class _NowPlaying extends StatelessWidget {
  const _NowPlaying({required this.track, required this.size});

  final Track track;
  final Size size;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final narrow = size.width < 480;
    final align = narrow ? TextAlign.center : TextAlign.start;
    final title = isTrackNull(track) ? l.trayNothingPlaying : track.title;
    final metadata = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          narrow ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Tooltip(
          message: title,
          excludeFromSemantics: true,
          child: Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: align,
              style: AppTheme.secondoryTextStyleMedium.copyWith(
                  fontSize: size.height < 460 ? 17 : 21,
                  height: 1.2,
                  color: AppTheme.primaryColor1)),
        ),
        if (track.artists.isNotEmpty || track.album != null)
          TrackMetadataLinks(
            track: track,
            textAlign: align,
            showAlbum: true,
            emptyText: l.playerUnknownQueue,
            style: AppTheme.secondoryTextStyle.copyWith(
              fontSize: 14,
              height: 1.3,
              color: AppTheme.primaryColor1.withValues(alpha: .78),
            ),
          ),
      ],
    );
    final transport = _Transport(compact: size.height < 460);
    // Leave the full centre for the show. Only add a scrubber when there is
    // enough room beside the transport or below the title on a tall phone.
    final labelSpace = MediaQuery.textScalerOf(context).scale(15) * 12;
    final canSeek = !isTrackNull(track) && labelSpace <= 520;
    if (narrow) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          metadata,
          if (canSeek && size.height >= 680 && size.width - 40 >= labelSpace)
            const PlayerProgressBar(stage: true)
          else
            const SizedBox(height: 12),
          transport,
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: metadata),
        const SizedBox(width: 16),
        transport,
        if (canSeek &&
            size.width >= 760 &&
            (size.width - 320) / 2 >= labelSpace) ...[
          const SizedBox(width: 16),
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: const PlayerProgressBar(stage: true),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _Transport extends StatelessWidget {
  const _Transport({required this.compact});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    final l = AppLocalizations.of(context)!;
    final state = context.watch<MiniPlayerCubit>().state;
    final busy = state.isLoading || state.isResolving;
    final playing = state.isPlaying && !state.isCompleted && !state.hasError;
    final (label, icon) = switch (state) {
      _ when busy => (l.chartResolving, Icons.hourglass_empty_rounded),
      _ when state.hasError => (
          l.pluginRepositoryActionRetry,
          Icons.refresh_rounded
        ),
      _ when state.isCompleted => (l.trayPlay, Icons.replay_rounded),
      _ when playing => (l.trayPause, Icons.pause_rounded),
      _ => (l.trayPlay, Icons.play_arrow_rounded),
    };
    Future<void> play() async {
      if (state.isCompleted) await player.seek(Duration.zero);
      await player.play();
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: l.trayPrevious,
          onPressed: state.isVisible ? player.skipToPrevious : null,
          icon: const Icon(Icons.skip_previous_rounded, size: 32),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 16),
          child: IconButton.filled(
            tooltip: label,
            onPressed: !state.isVisible || busy
                ? null
                : playing
                    ? player.pause
                    : play,
            style: IconButton.styleFrom(
              fixedSize: Size.square(compact ? 48 : 56),
              backgroundColor:
                  playing ? AppTheme.accentColor1 : AppTheme.accentColor2,
              foregroundColor: AppTheme.themeColor,
            ),
            icon: Icon(icon, size: 32),
          ),
        ),
        IconButton(
          tooltip: l.trayNext,
          onPressed: state.isVisible ? player.skipToNext : null,
          icon: const Icon(Icons.skip_next_rounded, size: 32),
        ),
      ],
    );
  }
}
