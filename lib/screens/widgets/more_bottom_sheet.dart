import 'package:file_picker/file_picker.dart';
import 'package:Bloomee/screens/widgets/interaction_sheet.dart';
import 'package:Bloomee/screens/widgets/interaction_motion.dart';
import 'package:Bloomee/routes/direct_back_route.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:rxdart/rxdart.dart';

import 'package:Bloomee/blocs/add_to_playlist/cubit/add_to_playlist_cubit.dart';
import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/local_music/cubit/local_music_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/constants/route_paths.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/astertune_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/desktop_labels.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/screens/screen/player_views/stem_queue_view.dart';
import 'package:Bloomee/screens/screen/library_views/file_tools.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/widgets/liquid_glass.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/screens/widgets/song_tile.dart';
import 'package:Bloomee/screens/widgets/stem_cache_actions.dart';
import 'package:Bloomee/services/stems/stem_exporter.dart';
import 'package:Bloomee/services/stems/stem_models.dart';
import 'package:Bloomee/services/stems/stem_service.dart';
import 'package:Bloomee/services/local_music_service.dart';

enum _TrackMenuAction {
  files,
  reveal,
  relink,
  hide,
  playerSettings,
  queue,
  saveVocals,
  saveInstrumental,
  delete
}

Future<void> showMoreBottomSheet(
  BuildContext context,
  Track song, {
  bool edgeToEdgeGlass = false,
  bool showDelete = false,
  bool showSinglePlay = false,
  bool showAddToQueue = true,
  bool showPlayNext = true,
  bool showAddToFavorites = true,
  VoidCallback? onDelete,
  String? deleteLabel,
  VoidCallback? onSleepTimer,
  VoidCallback? onPlayerSettings,
  bool showStemActions = false,
}) async {
  final playerCubit = context.read<BloomeePlayerCubit>();
  final libraryCubit = context.read<LibraryItemsCubit>();
  final playlistCubit = context.read<AddToPlaylistCubit>();
  final player = playerCubit.bloomeePlayer;
  final service = showStemActions ? player.stemService : null;
  final availability = service != null && service.supports(song)
      ? service.bundleChanges
          .where((id) => id == null || id == song.id)
          .startWith(null)
          // Let the opening frame finish before touching the stem store. The
          // lookup is independent of the menu's first-paint path and can
          // otherwise compete with the sheet animation on Windows.
          .switchMap((_) =>
              Stream.fromFuture(_availabilityAfterFirstFrame(service, song)))
      : null;

  final action = await showInteractionSheet<_TrackMenuAction>(
    context: context,
    isScrollControlled: true,
    useSafeArea: !edgeToEdgeGlass,
    isDismissible: true,
    enableDrag: true,
    backgroundColor: Colors.transparent,
    barrierColor: edgeToEdgeGlass
        ? Colors.black.withValues(alpha: .30)
        : Theme.of(context).bottomSheetTheme.modalBarrierColor ??
            Colors.black.withValues(alpha: .72),
    elevation: 0,
    sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    // FIX: Apply max width constraint directly to the bottom sheet
    // so outside tap gestures aren't swallowed by an invisible wide container.
    constraints:
        BoxConstraints(maxWidth: edgeToEdgeGlass ? double.infinity : 520),
    builder: (sheetContext) {
      return MultiBlocProvider(
        providers: [
          BlocProvider.value(value: playerCubit),
          BlocProvider.value(value: libraryCubit),
          BlocProvider.value(value: playlistCubit),
        ],
        child: _TrackOptionsBottomSheet(
          song: song,
          edgeToEdgeGlass: edgeToEdgeGlass,
          showDelete: showDelete,
          showSinglePlay: showSinglePlay,
          showAddToQueue: showAddToQueue,
          showPlayNext: showPlayNext,
          showAddToFavorites: showAddToFavorites,
          onDelete: onDelete,
          deleteLabel: deleteLabel,
          onSleepTimer: onSleepTimer,
          showPlayerSettings: onPlayerSettings != null,
          showStemQueue: service != null,
          stemAvailability: availability,
        ),
      );
    },
  );

  if (!context.mounted || action == null) return;
  if (action == _TrackMenuAction.files) {
    await Navigator.of(context)
        .push<void>(DirectBackRoute(builder: (_) => FileTools(track: song)));
    return;
  }
  if (action == _TrackMenuAction.reveal ||
      action == _TrackMenuAction.relink ||
      action == _TrackMenuAction.hide) {
    final labels = AppLocalizations.of(context)!;
    try {
      final local = context.read<LocalMusicCubit>();
      switch (action) {
        case _TrackMenuAction.reveal:
          final path = await local.desktopPath(song.id);
          if (path == null ||
              await LocalMusicService.windowsShell
                      .invokeMethod<bool>('reveal', path) !=
                  true) {
            throw StateError('The local file is unavailable');
          }
        case _TrackMenuAction.relink:
          final pick = await FilePicker.platform.pickFiles(
              type: FileType.custom,
              allowedExtensions: LocalMusicService.desktopAudioExtensions);
          final path = pick?.files.single.path;
          if (path != null && context.mounted) {
            await local.relinkDesktopTrack(song, path);
          }
        case _TrackMenuAction.hide:
          await local.hideDesktopTrack(song);
        default:
          break;
      }
    } catch (error) {
      debugPrint('Local track operation failed: $error');
      if (context.mounted) {
        SnackbarService.showMessage(labels.desktopFileFailed);
      }
    }
    return;
  }
  if (action == _TrackMenuAction.playerSettings) {
    onPlayerSettings?.call();
    return;
  }
  if (service == null) return;
  if (action == _TrackMenuAction.queue) {
    await openStemQueue(context, player);
    return;
  }
  if (action == _TrackMenuAction.delete) {
    await confirmStemCacheClear(context, player, trackId: song.id);
    return;
  }

  final l10n = AppLocalizations.of(context)!;
  final vocals = action == _TrackMenuAction.saveVocals;
  await reportStemExport(
      context,
      const StemExporter().saveAs(
        service,
        song,
        vocals ? StemMode.vocals : StemMode.instrumental,
        modeLabel: vocals ? l10n.stemModeVocals : l10n.stemModeInstrumental,
      ));
}

Future<StemAvailability> _availabilityAfterFirstFrame(
    StemService service, Track song) async {
  await WidgetsBinding.instance.endOfFrame;
  return service.availability(song);
}

class _TrackOptionsBottomSheet extends StatelessWidget {
  final Track song;
  final bool edgeToEdgeGlass;
  final bool showDelete;
  final bool showSinglePlay;
  final bool showAddToQueue;
  final bool showPlayNext;
  final bool showAddToFavorites;
  final VoidCallback? onDelete;
  final String? deleteLabel;
  final VoidCallback? onSleepTimer;
  final bool showPlayerSettings;
  final bool showStemQueue;
  final Stream<StemAvailability>? stemAvailability;

  const _TrackOptionsBottomSheet({
    required this.song,
    required this.edgeToEdgeGlass,
    required this.showDelete,
    required this.showSinglePlay,
    required this.showAddToQueue,
    required this.showPlayNext,
    required this.showAddToFavorites,
    this.onDelete,
    this.deleteLabel,
    this.onSleepTimer,
    required this.showPlayerSettings,
    required this.showStemQueue,
    this.stemAvailability,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final maxHeight = MediaQuery.of(context).size.height * 0.85;

    return Padding(
      padding: edgeToEdgeGlass
          ? EdgeInsets.zero
          : EdgeInsets.fromLTRB(
              10, 0, 10, MediaQuery.paddingOf(context).bottom + 10),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: maxHeight,
        ),
        child: ContextActionSheetSurface(
          surfaceKey: const ValueKey('track-menu-surface'),
          edgeToEdgeGlass: edgeToEdgeGlass,
          child: Column(
            // FIX: Ensure it only takes needed height so top taps can dismiss
            mainAxisSize: MainAxisSize.min,
            children: [
              ContextActionSheetHeader(
                onClose: () => Navigator.pop(context),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                child: SheetHeaderArrival(
                    child: SongCardWidget(
                  song: song,
                  showOptions: false,
                  showCopyBtn: true,
                  showInfoBtn: true,
                  growToFitText: true,
                )),
              ),
              Flexible(
                child: SingleChildScrollView(
                  primary: interactionSheetPrimary(context),
                  physics: interactionSheetPhysics(context),
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (showSinglePlay || showPlayNext || showAddToQueue) ...[
                        _ActionRow(
                          children: [
                            if (showSinglePlay)
                              _ActionButton(
                                icon: MingCute.play_circle_fill,
                                label: l10n.playerPlayWithMix,
                                accent: Theme.of(context).colorScheme.primary,
                                onTap: (ctx) {
                                  ctx
                                      .read<BloomeePlayerCubit>()
                                      .bloomeePlayer
                                      .updateQueueTracks([song], doPlay: true);
                                  Navigator.pop(ctx);
                                  SnackbarService.showMessage(
                                      l10n.snackbarNowPlaying(song.title));
                                },
                              ),
                            if (showPlayNext)
                              _ActionButton(
                                icon: MingCute.square_arrow_right_line,
                                label: l10n.playerPlayNext,
                                accent: Theme.of(context).colorScheme.tertiary,
                                onTap: (ctx) {
                                  ctx
                                      .read<BloomeePlayerCubit>()
                                      .bloomeePlayer
                                      .addPlayNextTrack(song);
                                  Navigator.pop(ctx);
                                  SnackbarService.showMessage(
                                      l10n.snackbarAddedToNextQueue);
                                },
                              ),
                            if (showAddToQueue)
                              _ActionButton(
                                icon: MingCute.playlist_2_line,
                                label: l10n.playerAddToQueue,
                                accent: Theme.of(context).colorScheme.secondary,
                                onTap: (ctx) {
                                  ctx
                                      .read<BloomeePlayerCubit>()
                                      .bloomeePlayer
                                      .addQueueTrack(song);
                                  Navigator.pop(ctx);
                                  SnackbarService.showMessage(
                                      l10n.snackbarAddedToQueue);
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                      ],
                      if (showPlayerSettings)
                        _CompactTile(
                          icon: MingCute.settings_6_line,
                          title: l10n.playerSettingTitle,
                          onTap: (ctx) => Navigator.pop(
                              ctx, _TrackMenuAction.playerSettings),
                        ),
                      if (onSleepTimer case final openTimer?)
                        _CompactTile(
                          icon: MingCute.alarm_1_line,
                          title: l10n.timerTitle,
                          onTap: (ctx) {
                            Navigator.pop(ctx);
                            openTimer();
                          },
                        ),
                      if (showStemQueue)
                        _CompactTile(
                          icon: Icons.playlist_play_rounded,
                          title: l10n.stemQueueTitle,
                          onTap: (ctx) =>
                              Navigator.pop(ctx, _TrackMenuAction.queue),
                        ),
                      if (showAddToFavorites)
                        _CompactTile(
                          icon: MingCute.heart_line,
                          title: l10n.playerAddToFavorites,
                          onTap: (ctx) {
                            ctx
                                .read<LibraryItemsCubit>()
                                .setTrackLiked(song, true);
                            Navigator.pop(ctx);
                            SnackbarService.showMessage(
                                l10n.snackbarAddedToLiked(song.title));
                          },
                        ),
                      _CompactTile(
                        icon: MingCute.add_circle_line,
                        title: l10n.menuAddToPlaylist,
                        onTap: (ctx) {
                          final router = GoRouter.of(ctx);
                          ctx.read<AddToPlaylistCubit>().setTrack(song);
                          Navigator.pop(ctx);
                          router.pushNamed(RoutePaths.addToPlaylistScreen);
                        },
                      ),
                      if (stemAvailability case final availability?)
                        StreamBuilder<StemAvailability>(
                          stream: availability,
                          builder: (context, snapshot) {
                            if (snapshot.data?.bundle == null) {
                              return const SizedBox.shrink();
                            }
                            final error = Theme.of(context).colorScheme.error;
                            return Column(
                              children: [
                                const Divider(height: 16),
                                _CompactTile(
                                  icon: MingCute.mic_line,
                                  title: l10n.stemExportVocals,
                                  onTap: (ctx) => Navigator.pop(
                                      ctx, _TrackMenuAction.saveVocals),
                                ),
                                _CompactTile(
                                  icon: MingCute.music_2_line,
                                  title: l10n.stemExportInstrumental,
                                  onTap: (ctx) => Navigator.pop(
                                      ctx, _TrackMenuAction.saveInstrumental),
                                ),
                                _CompactTile(
                                  icon: MingCute.delete_2_line,
                                  title: l10n.stemClearTrack,
                                  iconColor: error,
                                  titleColor: error,
                                  onTap: (ctx) => Navigator.pop(
                                      ctx, _TrackMenuAction.delete),
                                ),
                              ],
                            );
                          },
                        ),
                      if (!kIsWeb &&
                          defaultTargetPlatform == TargetPlatform.windows &&
                          isLocalMediaId(song.id)) ...[
                        _CompactTile(
                          icon: Icons.folder_open_rounded,
                          title: l10n.desktopRevealTrack,
                          onTap: (ctx) =>
                              Navigator.pop(ctx, _TrackMenuAction.reveal),
                        ),
                        _CompactTile(
                          icon: Icons.edit_outlined,
                          title: l10n.desktopFileTools,
                          onTap: (ctx) =>
                              Navigator.pop(ctx, _TrackMenuAction.files),
                        ),
                        _CompactTile(
                          icon: Icons.link_rounded,
                          title: l10n.desktopRelinkTrack,
                          onTap: (ctx) =>
                              Navigator.pop(ctx, _TrackMenuAction.relink),
                        ),
                        if (showDelete)
                          _CompactTile(
                            icon: Icons.visibility_off_outlined,
                            title: l10n.desktopHideTrack,
                            onTap: (ctx) =>
                                Navigator.pop(ctx, _TrackMenuAction.hide),
                          ),
                      ],
                      if (showDelete) ...[
                        const SizedBox(height: 8),
                        _CompactTile(
                          icon: MingCute.delete_2_line,
                          title: deleteLabel ?? l10n.menuDeleteTrack,
                          iconColor: Theme.of(context).colorScheme.error,
                          titleColor: Theme.of(context).colorScheme.error,
                          onTap: (ctx) {
                            Navigator.pop(ctx);
                            onDelete?.call();
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Common surface for contextual actions in the player and lyric views.
class ContextActionSheetSurface extends StatelessWidget {
  const ContextActionSheetSurface({
    super.key,
    this.surfaceKey,
    required this.edgeToEdgeGlass,
    required this.child,
  });

  final Key? surfaceKey;
  final bool edgeToEdgeGlass;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    const corner = Radius.circular(24);
    final colors = AppTheme.colorsOf(context);
    final windows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    if (!edgeToEdgeGlass) {
      final appearance = Theme.of(context).extension<AsterTuneTheme>();
      return Material(
        key: surfaceKey,
        color: colors.surfaceContainerLow,
        clipBehavior: Clip.antiAlias,
        elevation: appearance == null ? 0 : 8,
        shadowColor: appearance?.floatingShadow.color,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(corner),
          side: BorderSide(color: colors.outlineVariant),
        ),
        child: child,
      );
    }

    // Keep glass on Windows, but avoid sampling the full player backdrop while
    // the modal route is moving. The surface starts with a static translucent
    // fallback and enables the live lens after the route settles.
    if (windows) {
      return _WindowsGlassActionSheetSurface(
        surfaceKey: surfaceKey,
        colors: colors,
        child: child,
      );
    }

    final light = colors.brightness == Brightness.light;
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: corner),
      child: LiquidGlassSurface(
        borderRadius: 0,
        bezelWidth: 16,
        blurSigma: 12,
        fallbackBlurSigma: 15,
        tintColor: colors.surface.withValues(alpha: light ? .73 : .63),
        iosTintColor: colors.surface.withValues(alpha: light ? .64 : .52),
        // Keep the shader bounds aligned as the sheet moves during drag.
        repaintBoundary: false,
        child: Material(
          key: surfaceKey,
          type: MaterialType.transparency,
          child: SafeArea(
            top: false,
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: 1,
              child: ConstrainedBox(
                constraints:
                    const BoxConstraints(maxWidth: kSettingsContentMaxWidth),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WindowsGlassActionSheetSurface extends StatefulWidget {
  const _WindowsGlassActionSheetSurface({
    required this.surfaceKey,
    required this.colors,
    required this.child,
  });

  final Key? surfaceKey;
  final ColorScheme colors;
  final Widget child;

  @override
  State<_WindowsGlassActionSheetSurface> createState() =>
      _WindowsGlassActionSheetSurfaceState();
}

class _WindowsGlassActionSheetSurfaceState
    extends State<_WindowsGlassActionSheetSurface> {
  Animation<double>? _animation;
  bool _glassEnabled = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bindAnimation();
  }

  @override
  void dispose() {
    _animation?.removeListener(_onAnimationChanged);
    super.dispose();
  }

  void _bindAnimation() {
    final animation = ModalRoute.of(context)?.animation;
    if (identical(animation, _animation)) return;
    _animation?.removeListener(_onAnimationChanged);
    _animation = animation;
    _animation?.addListener(_onAnimationChanged);
    _glassEnabled = animation == null || animation.value >= .999;
  }

  void _onAnimationChanged() {
    final animation = _animation;
    final settled = animation == null || animation.value >= .999;
    if (settled == _glassEnabled) return;
    setState(() => _glassEnabled = settled);
  }

  @override
  Widget build(BuildContext context) {
    const corner = Radius.circular(24);
    final light = widget.colors.brightness == Brightness.light;
    final staticTint =
        widget.colors.surface.withValues(alpha: light ? .86 : .84);

    final content = Material(
      key: widget.surfaceKey,
      type: MaterialType.transparency,
      child: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          heightFactor: 1,
          child: ConstrainedBox(
            constraints:
                const BoxConstraints(maxWidth: kSettingsContentMaxWidth),
            child: widget.child,
          ),
        ),
      ),
    );

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: corner),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          if (!_glassEnabled)
            Positioned.fill(child: ColoredBox(color: staticTint)),
          LiquidGlassSurface(
            // Smaller blur and refraction keep the settled Windows lens
            // legible without redoing the heaviest mobile glass pass.
            bezelWidth: 10,
            refraction: .90,
            blurSigma: 8,
            fallbackBlurSigma: 10,
            tintColor:
                widget.colors.surface.withValues(alpha: light ? .66 : .56),
            iosTintColor:
                widget.colors.surface.withValues(alpha: light ? .60 : .50),
            enabled: _glassEnabled,
            repaintBoundary: _glassEnabled,
            child: content,
          ),
        ],
      ),
    );
  }
}

class ContextActionSheetHeader extends StatelessWidget {
  final VoidCallback onClose;

  const ContextActionSheetHeader({super.key, required this.onClose});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
      child: Row(
        children: [
          Expanded(
            child: Center(
              child: Container(
                width: 34,
                height: 4,
                decoration: BoxDecoration(
                  color: cs.onSurface.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
          ),
          IconButton(
            onPressed: onClose,
            icon: Icon(Icons.close_rounded,
                color: cs.onSurface.withValues(alpha: 0.72)),
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            visualDensity: VisualDensity.standard,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 48, height: 48),
          ),
        ],
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  final List<Widget> children;

  const _ActionRow({required this.children});

  @override
  Widget build(BuildContext context) {
    return MotionBoundary(
        horizontal: true,
        vertical: true,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          child: Row(
            children: [
              for (int i = 0; i < children.length; i++) ...[
                if (i != 0) const SizedBox(width: 8),
                children[i],
              ],
            ],
          ),
        ));
  }
}

class _ActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color accent;
  final void Function(BuildContext context) onTap;

  const _ActionButton({
    required this.icon,
    required this.label,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Material(
      color: cs.surfaceContainerHighest.withValues(alpha: 0.30),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => onTap(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: accent),
              const SizedBox(width: 8),
              Text(
                label,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.2,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompactTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final Color? iconColor;
  final Color? titleColor;
  final void Function(BuildContext context) onTap;

  const _CompactTile({
    required this.icon,
    required this.title,
    this.iconColor,
    this.titleColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final effectiveIconColor =
        iconColor ?? cs.onSurface.withValues(alpha: 0.72);
    final effectiveTitleColor =
        titleColor ?? cs.onSurface.withValues(alpha: 0.90);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => onTap(context),
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: effectiveIconColor.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 18, color: effectiveIconColor),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: effectiveTitleColor,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: cs.onSurface.withValues(alpha: 0.22),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
