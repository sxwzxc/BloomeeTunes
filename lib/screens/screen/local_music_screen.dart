import 'dart:developer';

import 'package:Bloomee/blocs/local_music/cubit/local_music_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/constants/app_features.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/screens/screen/home_views/setting_view.dart';
import 'package:Bloomee/screens/widgets/bloomee_ui_kit/bloomee_dialog.dart';
import 'package:Bloomee/screens/widgets/more_bottom_sheet.dart';
import 'package:Bloomee/screens/widgets/sign_board_widget.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/screens/widgets/song_tile.dart';
import 'package:Bloomee/services/local_music_service.dart';
import 'package:Bloomee/services/ios_music_library.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:path/path.dart' as p;

class LocalMusicScreen extends StatefulWidget {
  const LocalMusicScreen({super.key});

  @override
  State<LocalMusicScreen> createState() => _LocalMusicScreenState();
}

class _LocalMusicScreenState extends State<LocalMusicScreen> {
  bool _isSearch = false;
  bool _iosImportPending = false;
  final TextEditingController _searchController = TextEditingController();
  List<Track> _filteredTracks = [];
  bool get _isIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_filterTracks);
  }

  @override
  void dispose() {
    _searchController.removeListener(_filterTracks);
    _searchController.dispose();
    super.dispose();
  }

  void _filterTracks() {
    final state = context.read<LocalMusicCubit>().state;
    if (state is LocalMusicLoaded) {
      _syncFilteredTracks(state.tracks);
    }
  }

  void _syncFilteredTracks(List<Track> tracks) {
    final query = _searchController.text.trim().toLowerCase();
    final filtered = query.isEmpty
        ? tracks
        : tracks.where((track) {
            final haystack = [
              track.title,
              track.album,
              ...track.artists.map((artist) => artist.name),
            ].join(' ').toLowerCase();
            return haystack.contains(query);
          }).toList();

    if (!mounted) return;
    setState(() {
      _filteredTracks = filtered;
    });
  }

  void _toggleSearch() {
    setState(() {
      _isSearch = !_isSearch;
      if (!_isSearch) {
        _searchController.clear();
      }
    });
  }

  String _compactFolderPath(String folder) {
    final normalized = folder.replaceAll('\\', '/');
    if (normalized.length <= 38) {
      return normalized;
    }
    return '...${normalized.substring(normalized.length - 35)}';
  }

  Future<void> _handleDelete(Track track) async {
    final cubit = context.read<LocalMusicCubit>();
    try {
      final linkedPlaylists =
          await cubit.getUserPlaylistsContainingTrack(track.id);
      final managed = _isIos &&
          IosMusicReference.fromMediaId(track.id)?.kind == IosMusicKind.managed;
      final shouldConfirm =
          managed || (!_isIos && await cubit.shouldConfirmDelete());
      if (!mounted) return;

      if (shouldConfirm) {
        final result = await showDialog<_DeleteResult>(
          context: context,
          builder: (context) => _DeleteConfirmDialog(
            trackTitle: track.title,
            linkedPlaylists: linkedPlaylists,
            alwaysConfirm: managed,
          ),
        );

        if (!mounted || result == null) {
          return;
        }

        if (result.neverAskAgain) {
          await cubit.setConfirmDelete(false);
        }
      }

      await cubit.deleteTrack(track);
      if (!mounted) return;
      final labels = AppLocalizations.of(context)!;
      SnackbarService.showMessage(_isIos && !managed
          ? labels.iosMusicReferenceRemoved
          : labels.snackbarDeletedTrack(track.title));
    } catch (error, stackTrace) {
      log('Failed to delete local track: $error\n$stackTrace',
          name: 'LocalMusicScreen');
      if (!mounted) return;
      SnackbarService.showMessage(
          AppLocalizations.of(context)!.snackbarDeleteFailed(track.title));
    }
  }

  Future<void> _iosAction(String action) async {
    final cubit = context.read<LocalMusicCubit>();
    final labels = AppLocalizations.of(context)!;
    if (action == 'link') return cubit.addFolderViaPicker();
    if (action == 'systemOn' || action == 'systemOff') {
      final result = await cubit.setIosSystemLibrary(action == 'systemOn');
      if (result == 'denied' && mounted) {
        final open = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
                  content: Text(labels.iosMusicPermissionDenied),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: Text(labels.buttonCancel)),
                    TextButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: Text(labels.settingsTitle)),
                  ],
                ));
        if (open == true) {
          await IosMusicLibrary.channel.invokeMethod<void>('openSettings');
        }
      }
      return;
    }
    if (action == 'importFolder') await _importIosMusic(folder: true);
    if (action == 'importInbox') await _importIosMusic(inbox: true);
  }

  Future<void> _importIosMusic(
      {bool folder = false, bool inbox = false}) async {
    if (_iosImportPending) return;
    final labels = AppLocalizations.of(context)!;
    final cubit = context.read<LocalMusicCubit>();
    setState(() => _iosImportPending = true);
    try {
      final counts = await (inbox
          ? cubit.importIosInbox()
          : cubit.importIos(folder: folder));
      if (counts != null && mounted) {
        SnackbarService.showMessage(labels.iosMusicImportSummary(
          counts['imported'] ?? 0,
          counts['duplicate'] ?? 0,
          counts['failed'] ?? 0,
        ));
      }
    } finally {
      if (mounted) setState(() => _iosImportPending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Scaffold(
        backgroundColor: Default_Theme.themeColor,
        body: BlocConsumer<LocalMusicCubit, LocalMusicState>(
          listener: (context, state) {
            if (state is LocalMusicLoaded) {
              _syncFilteredTracks(state.tracks);
            }
          },
          builder: (context, state) {
            return CustomScrollView(
              slivers: [
                _buildSliverAppBar(context, state),
                ..._buildBody(context, state),
              ],
            );
          },
        ),
      ),
    );
  }

  List<Widget> _buildBody(BuildContext context, LocalMusicState state) {
    if (state is LocalMusicLoading || state is LocalMusicInitial) {
      return [_buildLoadingSliver()];
    }
    if (state is LocalMusicNoPermission) {
      return [_buildNoPermissionSliver(context)];
    }
    if (state is LocalMusicScanning) {
      return [_buildScanningSliver()];
    }
    if (state is LocalMusicError) {
      return [
        if (_isIos && !_isSearch) _buildIosMusicActions(context),
        _buildErrorSliver(state),
      ];
    }
    if (state is LocalMusicLoaded) {
      return _buildLoadedSlivers(context, state);
    }
    return [const SliverToBoxAdapter(child: SizedBox.shrink())];
  }

  Widget _buildIosMusicActions(BuildContext context) {
    final labels = AppLocalizations.of(context)!;
    final cubit = context.read<LocalMusicCubit>();
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            FilledButton.icon(
              onPressed: _iosImportPending ? null : () => _importIosMusic(),
              icon: _iosImportPending
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.library_add_outlined, size: 20),
              label: Text(labels.iosMusicImportFiles),
              style: FilledButton.styleFrom(
                backgroundColor: Default_Theme.accentColor2,
                foregroundColor: Colors.white,
              ),
            ),
            OutlinedButton.icon(
              onPressed:
                  _iosImportPending ? null : () => cubit.addFolderViaPicker(),
              icon: const Icon(MingCute.new_folder_line, size: 20),
              label: Text(labels.localMusicAddFolder),
              style: OutlinedButton.styleFrom(
                foregroundColor: Default_Theme.primaryColor1,
              ),
            ),
            OutlinedButton.icon(
              onPressed: _iosImportPending ? null : () => cubit.scan(),
              icon: const Icon(MingCute.refresh_2_line, size: 20),
              label: Text(labels.localMusicScanNow),
              style: OutlinedButton.styleFrom(
                foregroundColor: Default_Theme.primaryColor1,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadingSliver() {
    return const SliverFillRemaining(
      child: Center(
        child: CircularProgressIndicator(color: Default_Theme.accentColor2),
      ),
    );
  }

  Widget _buildNoPermissionSliver(BuildContext context) {
    return SliverFillRemaining(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.shield_outlined,
                  color: Default_Theme.primaryColor2.withValues(alpha: 0.5),
                  size: 64),
              const SizedBox(height: 20),
              Text(
                  AppLocalizations.of(context)!.localMusicStorageAccessRequired,
                  style: const TextStyle(
                      color: Default_Theme.primaryColor1,
                      fontSize: 20,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Text(
                AppLocalizations.of(context)!.localMusicStorageAccessDesc,
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: Default_Theme.primaryColor2.withValues(alpha: 0.7),
                    fontSize: 14,
                    height: 1.4),
              ),
              const SizedBox(height: 32),
              FilledButton.icon(
                onPressed: () =>
                    context.read<LocalMusicCubit>().resolvePermissionAction(),
                icon: const Icon(Icons.lock_open_rounded, size: 20),
                label: Text(
                    AppLocalizations.of(context)!.localMusicGrantPermission),
                style: FilledButton.styleFrom(
                  backgroundColor: Default_Theme.accentColor2,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildScanningSliver() {
    return SliverFillRemaining(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(color: Default_Theme.accentColor2),
            const SizedBox(height: 20),
            Text(AppLocalizations.of(context)!.localMusicScanning,
                style: const TextStyle(
                    color: Default_Theme.primaryColor2,
                    fontSize: 15,
                    fontWeight: FontWeight.w500)),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorSliver(LocalMusicError state) {
    return SliverFillRemaining(
      child: Center(
        child: SignBoardWidget(
            message: AppLocalizations.of(context)!
                .localMusicScanFailed(state.message),
            icon: Icons.error_outline),
      ),
    );
  }

  List<Widget> _buildLoadedSlivers(
      BuildContext context, LocalMusicLoaded state) {
    // Resolve exactly which tracks to show to prevent logical mismatched plays.
    final displayedTracks =
        _isSearch && _searchController.text.trim().isNotEmpty
            ? _filteredTracks
            : state.tracks;

    final widgets = <Widget>[
      if (_isIos && !_isSearch) _buildIosMusicActions(context),
    ];

    if (LocalMusicService.supportsFolderPicker && state.folders.isNotEmpty) {
      widgets.add(_buildFolderChips(context, state.folders, state.iosReport));
    }
    final report = state.iosReport;
    if (_isIos &&
        (report.cloud + report.protectedItems + report.unreadable > 0 ||
            report.system == 'denied')) {
      final labels = AppLocalizations.of(context)!;
      widgets.add(SliverToBoxAdapter(
          child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Text(report.system == 'denied'
            ? labels.iosMusicPermissionDenied
            : labels.iosMusicSkipped(
                report.cloud, report.protectedItems, report.unreadable)),
      )));
    }

    if (state.tracks.isNotEmpty) {
      widgets.add(SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Text(
                AppLocalizations.of(context)!
                    .localMusicTrackCount(displayedTracks.length),
                style: TextStyle(
                    color: Default_Theme.primaryColor2.withValues(alpha: 0.6),
                    fontSize: 13),
              ),
              const Spacer(),
              if (displayedTracks.isNotEmpty) ...[
                _ActionChipButton(
                  icon: MingCute.shuffle_line,
                  label: AppLocalizations.of(context)!.localMusicShuffle,
                  onTap: () => context
                      .read<BloomeePlayerCubit>()
                      .bloomeePlayer
                      .loadPlaylist(
                        Playlist(
                            tracks: displayedTracks,
                            title:
                                AppLocalizations.of(context)!.localMusicTitle),
                        doPlay: true,
                        shuffling: true,
                      ),
                ),
                const SizedBox(width: 8),
                _ActionChipButton(
                  icon: MingCute.play_fill,
                  label: AppLocalizations.of(context)!.localMusicPlayAll,
                  onTap: () => context
                      .read<BloomeePlayerCubit>()
                      .bloomeePlayer
                      .loadPlaylist(
                        Playlist(
                            tracks: displayedTracks,
                            title:
                                AppLocalizations.of(context)!.localMusicTitle),
                        doPlay: true,
                      ),
                ),
              ],
            ],
          ),
        ),
      ));
    }

    if (state.tracks.isEmpty) {
      widgets.add(
        SliverFillRemaining(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SignBoardWidget(
                    message:
                        AppLocalizations.of(context)!.localMusicNoMusicFound,
                    icon: MingCute.music_2_line),
                if (!_isIos) const SizedBox(height: 24),
                if (!_isIos && LocalMusicService.supportsFolderPicker)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: FilledButton.icon(
                      onPressed: () =>
                          context.read<LocalMusicCubit>().addFolderViaPicker(),
                      icon: const Icon(MingCute.new_folder_line, size: 20),
                      label: Text(
                          AppLocalizations.of(context)!.localMusicAddFolder),
                      style: FilledButton.styleFrom(
                        backgroundColor: Default_Theme.accentColor2,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 24, vertical: 12),
                      ),
                    ),
                  ),
                if (!_isIos)
                  OutlinedButton.icon(
                    onPressed: () => context.read<LocalMusicCubit>().scan(),
                    icon: const Icon(MingCute.refresh_2_line, size: 20),
                    label:
                        Text(AppLocalizations.of(context)!.localMusicScanNow),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Default_Theme.primaryColor1,
                      side: BorderSide(
                          color: Default_Theme.primaryColor2
                              .withValues(alpha: 0.2)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 12),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    } else if (displayedTracks.isEmpty) {
      widgets.add(
        SliverFillRemaining(
          child: Center(
            child: SignBoardWidget(
                message:
                    AppLocalizations.of(context)!.localMusicNoSearchResults,
                icon: MingCute.search_2_line),
          ),
        ),
      );
    } else {
      widgets.add(
        SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, index) {
              final track = displayedTracks[index];
              return SongCardWidget(
                key: ValueKey('local-track-${track.id}'),
                song: track,
                showOptions: true,
                onTap: () {
                  context.read<BloomeePlayerCubit>().bloomeePlayer.loadPlaylist(
                        Playlist(
                            tracks: displayedTracks,
                            title:
                                AppLocalizations.of(context)!.localMusicTitle),
                        idx: index,
                        doPlay: true,
                      );
                },
                onOptionsTap: () {
                  final referenceOnly = _isIos &&
                      IosMusicReference.fromMediaId(track.id)?.kind !=
                          IosMusicKind.managed;
                  showMoreBottomSheet(context, track,
                      showDelete: true,
                      deleteLabel: referenceOnly
                          ? AppLocalizations.of(context)!
                              .iosMusicRemoveReference
                          : null,
                      onDelete: () => _handleDelete(track));
                },
              );
            },
            childCount: displayedTracks.length,
          ),
        ),
      );
      widgets.add(const SliverPadding(padding: EdgeInsets.only(bottom: 80)));
    }

    return widgets;
  }

  SliverToBoxAdapter _buildFolderChips(
      BuildContext context, List<String> folders, IosMusicScanReport report) {
    final labels = AppLocalizations.of(context)!;
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppLocalizations.of(context)!.localMusicFolders,
              style: const TextStyle(
                color: Default_Theme.primaryColor1,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: folders.map((folder) {
                final name = _isIos
                    ? IosMusicLibrary.folderName(folder)
                    : p.basename(folder);
                final unavailable = _isIos &&
                    report.unavailable
                        .contains(IosMusicLibrary.folderId(folder));
                return Tooltip(
                  message: unavailable
                      ? labels.iosMusicFolderUnavailable
                      : (_isIos ? name : folder),
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 260),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color:
                          Default_Theme.primaryColor2.withValues(alpha: 0.04),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color:
                            Default_Theme.primaryColor2.withValues(alpha: 0.08),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          MingCute.folder_2_fill,
                          color: Default_Theme.primaryColor2
                              .withValues(alpha: 0.6),
                          size: 22,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Default_Theme.primaryColor1,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (!_isIos) const SizedBox(height: 2),
                              if (!_isIos)
                                Text(
                                  _compactFolderPath(folder),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Default_Theme.primaryColor2
                                        .withValues(alpha: 0.5),
                                    fontSize: 11,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (unavailable)
                          IconButton(
                            tooltip: labels.iosMusicRelinkFolder,
                            onPressed: () => context
                                .read<LocalMusicCubit>()
                                .relinkIosFolder(folder),
                            icon: const Icon(Icons.link_off_rounded, size: 18),
                          ),
                        IconButton(
                          tooltip: AppLocalizations.of(context)!
                              .localMusicRemoveFolder,
                          onPressed: () => context
                              .read<LocalMusicCubit>()
                              .removeFolder(folder),
                          icon: Icon(
                            MingCute.close_line,
                            size: 18,
                            color: Default_Theme.primaryColor2
                                .withValues(alpha: 0.6),
                          ),
                          style: IconButton.styleFrom(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(32, 32),
                            maximumSize: const Size(32, 32),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  SliverAppBar _buildSliverAppBar(BuildContext context, LocalMusicState state) {
    return SliverAppBar(
      floating: true,
      pinned: false,
      surfaceTintColor: Colors.transparent,
      backgroundColor: Default_Theme.themeColor,
      automaticallyImplyLeading: false,
      titleSpacing: 16,
      title: AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        child: _isSearch
            ? TextField(
                key: const ValueKey('search'),
                controller: _searchController,
                autofocus: true,
                cursorColor: Default_Theme.primaryColor1,
                decoration: InputDecoration(
                  hintText: AppLocalizations.of(context)!.localMusicSearchHint,
                  border: InputBorder.none,
                  hintStyle: TextStyle(
                      color:
                          Default_Theme.primaryColor1.withValues(alpha: 0.4)),
                ),
                style: Default_Theme.secondoryTextStyle.merge(const TextStyle(
                    color: Default_Theme.primaryColor1, fontSize: 16.0)),
              )
            : Text(
                AppLocalizations.of(context)!.localMusicTitle,
                key: const ValueKey('title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Default_Theme.primaryTextStyle.merge(const TextStyle(
                  fontSize: 34,
                  color: Default_Theme.primaryColor1,
                  fontWeight: FontWeight.w700,
                )),
              ),
      ),
      actions: [
        if (!_isSearch && !_isIos && state is LocalMusicLoaded)
          IconButton(
            tooltip: AppLocalizations.of(context)!.localMusicScanNow,
            icon: const Icon(MingCute.refresh_2_line,
                color: Default_Theme.primaryColor1),
            onPressed: () => context.read<LocalMusicCubit>().scan(),
          ),
        if (!_isSearch && _isIos && state is! LocalMusicScanning)
          PopupMenuButton<String>(
            enabled: !_iosImportPending,
            tooltip: AppLocalizations.of(context)!.tooltipMoreOptions,
            icon: const Icon(Icons.more_horiz),
            onSelected: _iosAction,
            itemBuilder: (context) {
              final l10n = AppLocalizations.of(context)!;
              final systemOn =
                  state is LocalMusicLoaded && state.iosReport.system == 'on';
              return [
                PopupMenuItem(
                    value: 'importFolder',
                    child: Text(l10n.iosMusicImportFolder)),
                PopupMenuItem(
                    value: 'importInbox',
                    child: Text(l10n.iosMusicImportInbox)),
                PopupMenuItem(
                    value: 'link', child: Text(l10n.iosMusicLinkFolder)),
                PopupMenuItem(
                    value: systemOn ? 'systemOff' : 'systemOn',
                    child: Text(systemOn
                        ? l10n.iosMusicDisableSystem
                        : l10n.iosMusicEnableSystem)),
              ];
            },
          ),
        if (!_isSearch &&
            !_isIos &&
            state is! LocalMusicScanning &&
            LocalMusicService.supportsFolderPicker)
          IconButton(
            tooltip: AppLocalizations.of(context)!.localMusicAddFolder,
            icon: const Icon(MingCute.new_folder_line,
                color: Default_Theme.primaryColor1),
            onPressed: () =>
                context.read<LocalMusicCubit>().addFolderViaPicker(),
          ),
        IconButton(
          tooltip: _isSearch
              ? AppLocalizations.of(context)!.localMusicCloseSearch
              : AppLocalizations.of(context)!.localMusicOpenSearch,
          icon: Icon(_isSearch ? Icons.close : MingCute.search_2_line,
              color: Default_Theme.primaryColor1),
          onPressed: _toggleSearch,
        ),
        if (!_isSearch && !onlineMusicEnabled)
          IconButton(
            tooltip: AppLocalizations.of(context)!.settingsTitle,
            icon: const Icon(MingCute.settings_3_line,
                color: Default_Theme.primaryColor1),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const SettingsView()),
            ),
          ),
        const SizedBox(width: 8),
      ],
    );
  }
}

class _ActionChipButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _ActionChipButton(
      {required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Default_Theme.accentColor2.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: Default_Theme.accentColor2),
              const SizedBox(width: 6),
              Text(label,
                  style: const TextStyle(
                      color: Default_Theme.accentColor2,
                      fontSize: 13,
                      fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

class _DeleteResult {
  final bool neverAskAgain;
  const _DeleteResult({required this.neverAskAgain});
}

class _DeleteConfirmDialog extends StatefulWidget {
  final String trackTitle;
  final List<String> linkedPlaylists;
  final bool alwaysConfirm;

  const _DeleteConfirmDialog({
    required this.trackTitle,
    required this.linkedPlaylists,
    required this.alwaysConfirm,
  });

  @override
  State<_DeleteConfirmDialog> createState() => _DeleteConfirmDialogState();
}

class _DeleteConfirmDialogState extends State<_DeleteConfirmDialog> {
  bool _dontAskAgain = false;

  @override
  Widget build(BuildContext context) {
    return BloomeeDialogSurface(
      title: AppLocalizations.of(context)!.dialogDeleteTrack,
      subtitle: AppLocalizations.of(context)!
          .dialogDeleteTrackMessage(widget.trackTitle),
      icon: Icons.delete_outline_rounded,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.linkedPlaylists.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              AppLocalizations.of(context)!.dialogDeleteTrackLinkedPlaylists,
              style: TextStyle(
                color: Default_Theme.primaryColor2.withValues(alpha: 0.7),
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: widget.linkedPlaylists
                  .map(
                    (playlist) => Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color:
                            Default_Theme.primaryColor2.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: Default_Theme.primaryColor2
                              .withValues(alpha: 0.1),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(MingCute.playlist_2_line,
                              size: 14,
                              color: Default_Theme.primaryColor2
                                  .withValues(alpha: 0.8)),
                          const SizedBox(width: 6),
                          Text(
                            playlist,
                            style: const TextStyle(
                              color: Default_Theme.primaryColor1,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
          if (!widget.alwaysConfirm) const SizedBox(height: 16),
          if (!widget.alwaysConfirm)
            Row(
              children: [
                SizedBox(
                  width: 24,
                  height: 24,
                  child: Checkbox(
                    value: _dontAskAgain,
                    onChanged: (v) =>
                        setState(() => _dontAskAgain = v ?? false),
                    activeColor: Default_Theme.accentColor2,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4)),
                    side: BorderSide(
                        color:
                            Default_Theme.primaryColor2.withValues(alpha: 0.5)),
                  ),
                ),
                const SizedBox(width: 12),
                GestureDetector(
                  onTap: () => setState(() => _dontAskAgain = !_dontAskAgain),
                  child: Text(AppLocalizations.of(context)!.dialogDontAskAgain,
                      style: TextStyle(
                          color: Default_Theme.primaryColor2
                              .withValues(alpha: 0.8),
                          fontSize: 14)),
                ),
              ],
            ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                style: TextButton.styleFrom(
                  foregroundColor:
                      Default_Theme.primaryColor2.withValues(alpha: 0.72),
                  textStyle: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                child: Text(AppLocalizations.of(context)!.buttonCancel),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: () => Navigator.pop(
                    context, _DeleteResult(neverAskAgain: _dontAskAgain)),
                style: TextButton.styleFrom(
                  backgroundColor:
                      const Color(0xFFFF4D6A).withValues(alpha: 0.14),
                  foregroundColor: const Color(0xFFFF4D6A),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                  textStyle: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                child: Text(AppLocalizations.of(context)!.buttonDelete),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
