import 'package:flutter/material.dart';
import 'package:Bloomee/screens/widgets/interaction_sheet.dart';
import 'package:Bloomee/routes/direct_back_route.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:icons_plus/icons_plus.dart';

import 'package:Bloomee/blocs/backup/backup_cubit.dart';
import 'package:Bloomee/blocs/current_playlist/cubit/current_playlist_cubit.dart';
import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/astertune_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/desktop_labels.dart';
import 'package:Bloomee/screens/screen/library_views/playlist_edit_view.dart';
import 'package:Bloomee/screens/widgets/backup_import_flow.dart';
import 'package:Bloomee/screens/widgets/bloomee_ui_kit/bloomee_dialog.dart';
import 'package:Bloomee/screens/widgets/desktop_files.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/services/desktop_window.dart';
import 'package:Bloomee/utils/load_image.dart';

part 'playlist_info_dialog.dart';

enum _PlaylistAction {
  play,
  queue,
  edit,
  pin,
  share,
  export,
  exportM3u,
  delete
}

typedef _PlaylistOption = (_PlaylistAction, IconData, String);

Future<void> showPlaylistOptions(
    BuildContext context, CurrentPlaylistState state) async {
  final playlist = state.playlist;
  final action = await _showOptionsSheet(
    context,
    title: playlist.title,
    coverUrl: _playlistSheetCover(playlist),
    trackCount: state.totalTracks,
    isLibrary: false,
  );
  if (action == null || !context.mounted) return;

  if (action == _PlaylistAction.edit) {
    await context.read<CurrentPlaylistCubit>().ensureAllTracksLoaded();
    if (!context.mounted) return;
    await Navigator.of(context).push<void>(
      DirectBackRoute(builder: (_) => const PlaylistEditView()),
    );
  } else {
    await _export(context, action, playlist.title);
  }
}

Future<void> showLibraryPlaylistOptions(
    BuildContext context, PlaylistItemProperties item) async {
  final action = await _showOptionsSheet(
    context,
    title: item.playlistName,
    coverUrl: item.coverImgUrl,
    trackCount: item.trackCount,
    subtitle: item.subTitle,
    isLibrary: true,
    isPinned: item.isPinned,
  );
  if (action == null || !context.mounted) return;

  final l10n = AppLocalizations.of(context)!;
  switch (action) {
    case _PlaylistAction.play || _PlaylistAction.queue:
      final library = context.read<LibraryItemsCubit>();
      final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
      final tracks = await library.getPlaylistTracks(item.storageKey);
      if (!context.mounted) return;
      if (tracks == null || tracks.isEmpty) {
        SnackbarService.showMessage(l10n.playlistEmptyState);
        return;
      }
      final playlist = Playlist(title: item.playlistName, tracks: tracks);
      if (action == _PlaylistAction.play) {
        player.playOrResumePlaylist(playlist);
        SnackbarService.showMessage(l10n.snackbarNowPlaying(item.playlistName));
      } else {
        player.addPlaylistToQueue(playlist);
        SnackbarService.showMessage(
            l10n.snackbarPlaylistAddedToQueue(item.playlistName));
      }
    case _PlaylistAction.pin:
      await context.read<LibraryItemsCubit>().togglePin(item.playlistId);
    case _PlaylistAction.delete:
      final library = context.read<LibraryItemsCubit>();
      await showBloomeeDialog<void>(
        context: context,
        title: l10n.playlistDelete,
        subtitle: item.playlistName,
        icon: MingCute.delete_2_line,
        actions: [
          BloomeeDialogAction.text(l10n.buttonCancel),
          BloomeeDialogAction.filled(
            l10n.buttonDelete,
            isDestructive: true,
            onPressed: () => library.removePlaylistByName(item.storageKey),
          ),
        ],
      );
    default:
      await _export(context, action, item.storageKey);
  }
}

Future<void> _export(
    BuildContext context, _PlaylistAction action, String playlistName) async {
  switch (action) {
    case _PlaylistAction.share || _PlaylistAction.export:
      await BackupImportFlow.export(context,
          share: action == _PlaylistAction.share, playlistName: playlistName);
    case _PlaylistAction.exportM3u:
      await DesktopFilesHost.exportPlaylist(context, playlistName);
    default:
      break;
  }
}

Future<_PlaylistAction?> _showOptionsSheet(
  BuildContext context, {
  required String title,
  required String? coverUrl,
  required int? trackCount,
  required bool isLibrary,
  String? subtitle,
  bool isPinned = false,
}) {
  final canShare = context.read<BackupCubit>().canShareFiles;
  return _showPlaylistSheet<_PlaylistAction>(
    context: context,
    builder: (context) {
      final l10n = AppLocalizations.of(context)!;
      final groups = <List<_PlaylistOption>>[
        if (isLibrary) ...[
          [
            (
              _PlaylistAction.play,
              MingCute.play_circle_line,
              l10n.playlistPlay
            ),
            (
              _PlaylistAction.queue,
              MingCute.playlist_2_line,
              l10n.playlistAddToQueue
            ),
          ],
          [
            (
              _PlaylistAction.pin,
              isPinned ? MingCute.unlink_line : MingCute.pin_2_line,
              isPinned ? l10n.playlistUnpin : l10n.playlistPinToTop,
            ),
          ],
        ] else
          [(_PlaylistAction.edit, MingCute.edit_2_line, l10n.playlistEdit)],
        [
          if (canShare)
            (
              _PlaylistAction.share,
              MingCute.share_forward_line,
              isLibrary ? l10n.playlistShare : l10n.playlistShareFile,
            ),
          (
            _PlaylistAction.export,
            MingCute.file_export_line,
            l10n.playlistExportFile
          ),
          if (DesktopWindow.isSupported)
            (
              _PlaylistAction.exportM3u,
              Icons.playlist_play_rounded,
              l10n.desktopExportPlaylist
            ),
        ],
        if (isLibrary)
          [
            (
              _PlaylistAction.delete,
              MingCute.delete_2_line,
              l10n.playlistDelete
            )
          ],
      ];
      return _PlaylistSheet(
        surfaceKey: const ValueKey('playlist-options-surface'),
        title: title,
        coverUrl: coverUrl,
        subtitle: switch (trackCount) {
          0 => l10n.playlistEmptyState,
          int count => l10n.playlistSongCount(count),
          null => subtitle,
        },
        children: [
          for (var i = 0; i < groups.length; i++) ...[
            if (i > 0) const Divider(height: 13, indent: 8, endIndent: 8),
            for (final (action, icon, label) in groups[i])
              _PlaylistOptionTile(
                action: action,
                icon: icon,
                label: label,
                enabled: trackCount != 0 ||
                    (action != _PlaylistAction.play &&
                        action != _PlaylistAction.queue),
              ),
          ],
        ],
      );
    },
  );
}

String? _playlistSheetCover(Playlist playlist) =>
    playlist.thumbnail?.url ?? playlist.tracks.firstOrNull?.thumbnail.url;

Future<T?> _showPlaylistSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) =>
    showInteractionSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      elevation: 0,
      constraints: const BoxConstraints(maxWidth: 520),
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: builder,
    );

class _PlaylistSheet extends StatelessWidget {
  const _PlaylistSheet({
    required this.surfaceKey,
    required this.title,
    required this.coverUrl,
    required this.subtitle,
    required this.children,
  });

  final Key surfaceKey;
  final String title;
  final String? coverUrl;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colorsOf(context);
    final appearance = Theme.of(context).extension<AsterTuneTheme>();
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .85,
        ),
        child: Material(
          key: surfaceKey,
          color: colors.surfaceContainerLow,
          elevation: 8,
          shadowColor: appearance?.floatingShadow.color,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AsterTuneTheme.dialogRadius),
            side: BorderSide(color: colors.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SheetHeaderArrival(
                  child: _PlaylistSheetHeader(
                      title: title, coverUrl: coverUrl, subtitle: subtitle)),
              if (children.isNotEmpty) ...[
                const Divider(height: 1, indent: 16, endIndent: 16),
                Flexible(
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context)
                        .copyWith(scrollbars: false),
                    child: Scrollbar(
                      thumbVisibility: true,
                      child: SingleChildScrollView(
                        primary: true,
                        physics: interactionSheetPhysics(context,
                            fallback: const ScrollPhysics()),
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                        child: Column(children: children),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PlaylistSheetHeader extends StatelessWidget {
  const _PlaylistSheetHeader({
    required this.title,
    required this.coverUrl,
    required this.subtitle,
  });

  final String title;
  final String? coverUrl;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colorsOf(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(20, 16, 12, 16),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 52,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(
                    color: colors.primaryContainer,
                    child: Icon(MingCute.playlist_line,
                        color: colors.onPrimaryContainer, size: 24),
                  ),
                  if (coverUrl != null && coverUrl!.trim().isNotEmpty)
                    LoadImageCached(imageUrl: coverUrl!, width: 52, height: 52),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.secondoryTextStyleMedium.copyWith(
                      color: colors.onSurface,
                      fontSize: 18,
                      height: 1.2,
                    ),
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.secondoryTextStyle.copyWith(
                      color: colors.onSurfaceVariant,
                      fontSize: 13,
                      height: 1.25,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded),
            color: colors.onSurfaceVariant,
            visualDensity: VisualDensity.standard,
            constraints: const BoxConstraints.tightFor(width: 48, height: 48),
          ),
        ],
      ),
    );
  }
}

class _PlaylistOptionTile extends StatelessWidget {
  const _PlaylistOptionTile({
    required this.action,
    required this.icon,
    required this.label,
    required this.enabled,
  });

  final _PlaylistAction action;
  final IconData icon;
  final String label;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colorsOf(context);
    final featured = enabled &&
        (action == _PlaylistAction.play || action == _PlaylistAction.edit);
    final foreground = !enabled
        ? colors.onSurface.withValues(alpha: .38)
        : featured
            ? colors.onPrimaryContainer
            : action == _PlaylistAction.delete
                ? colors.error
                : colors.onSurface;
    final radius = BorderRadius.circular(8);
    return Material(
      color: featured ? colors.primaryContainer : Colors.transparent,
      borderRadius: radius,
      child: Semantics(
        button: true,
        enabled: enabled,
        child: InkWell(
          onTap: enabled ? () => Navigator.of(context).pop(action) : null,
          borderRadius: radius,
          focusColor: colors.primary.withValues(alpha: .22),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: Row(
                children: [
                  Icon(icon, size: 20, color: foreground),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      label,
                      style: AppTheme.secondoryTextStyleMedium.copyWith(
                        color: foreground,
                        fontSize: 16,
                        fontWeight:
                            featured ? FontWeight.w700 : FontWeight.w500,
                        height: 1.25,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
