import 'dart:async';
import 'dart:developer';

import 'package:Bloomee/blocs/local_music/cubit/local_music_cubit.dart';
import 'package:Bloomee/screens/widgets/interaction_sheet.dart';
import 'package:Bloomee/routes/direct_back_route.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/core/models/song_playback_stats.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/desktop_labels.dart';
import 'package:Bloomee/l10n/song_library_labels.dart';
import 'package:Bloomee/screens/widgets/astertune_surface.dart';
import 'package:Bloomee/screens/widgets/desktop_files.dart';
import 'package:Bloomee/screens/widgets/catalog_scan_status.dart';
import 'package:Bloomee/screens/screen/library_views/music_tools.dart';
import 'package:Bloomee/screens/screen/library_views/local_song_order_view.dart';
import 'package:Bloomee/screens/screen/library_views/playback_stats_view.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/core/di/service_locator.dart';
import 'package:Bloomee/screens/widgets/bloomee_ui_kit/bloomee_dialog.dart';
import 'package:Bloomee/screens/widgets/more_bottom_sheet.dart';
import 'package:Bloomee/screens/widgets/sign_board_widget.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/screens/widgets/song_tile.dart';
import 'package:Bloomee/screens/widgets/song_alphabet_index.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/services/library_tools/local_song_order.dart';
import 'package:Bloomee/services/local_music_service.dart';
import 'package:Bloomee/services/ios_music_library.dart';
import 'package:Bloomee/utils/performance_probe.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:Bloomee/screens/widgets/scroll_edge.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:path/path.dart' as p;
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

class LocalMusicScreen extends StatefulWidget {
  const LocalMusicScreen({super.key, this.watchStats});

  final Stream<List<SongPlaybackStats>> Function()? watchStats;

  @override
  State<LocalMusicScreen> createState() => _LocalMusicScreenState();
}

enum _MusicAction {
  openAudio,
  openPlaylist,
  musicTools,
  playbackStats,
  importFiles,
  addFolder,
  scan,
  folders,
  importFolder,
  importInbox,
  toggleSystem,
}

enum _SortAction { ascending, descending, edit }

class _LocalMusicScreenState extends State<LocalMusicScreen> {
  bool _isSearch = false;
  bool _iosImportPending = false;
  final TextEditingController _searchController = TextEditingController();
  final _songIndex = ItemScrollController();
  final _songPositions = ItemPositionsListener.create();
  final _listScroll = ScrollController();
  final _localSearchFocus = FocusNode();
  (String, double)? _browseAnchor;
  double? _browseOffset;
  LocalSongOrder _order = const LocalSongOrder();
  bool _changedOrder = false;
  LocalMusicLoaded? _sortedState;
  LocalSongOrder? _sortedOrder;
  Map<String, int> _sortedCounts = const {};
  List<LocalSongRow> _sortedRows = const [];
  final _searchKeys = <String, List<String>>{};
  String _query = '';
  String? _filteredQuery;
  List<LocalSongRow> _filteredRows = const [];
  List<LocalSongRow>? _projectedRows;
  List<Track> _projectedTracks = const [];
  Map<String, int> _projectedSections = const {};
  Set<String> _projectedLetters = const {};
  Map<String, int> _latestCounts = const {};
  StreamSubscription<Map<String, int>>? _countSubscription;
  late final AppLifecycleListener _lifecycle;
  bool _visible = false;

  Stream<List<SongPlaybackStats>> _watchStats() =>
      widget.watchStats?.call() ?? ServiceLocator.playbackStatsDAO.watch();
  bool get _isIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  bool get _isWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: (_) => _syncCountWatch());
    _searchController.addListener(_onQueryChange);
    _restoreOrder();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    unawaited(_countSubscription?.cancel());
    _searchController.removeListener(_onQueryChange);
    _searchController.dispose();
    _localSearchFocus.dispose();
    _listScroll.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = PlayerViewActivity.canUpdate(context);
    _syncCountWatch();
  }

  void _syncCountWatch() {
    if (!_visible ||
        !PlayerViewActivity.windowVisible ||
        _order.by != LocalSongSort.playCount) {
      unawaited(_countSubscription?.cancel());
      _countSubscription = null;
      return;
    }
    if (_countSubscription != null) return;
    final stream = widget.watchStats == null
        ? ServiceLocator.playbackStatsDAO.watchPlayCounts()
        : _watchStats().map((entries) => {
              for (final row in entries) songIdentityKey(row.song): row.plays,
            });
    _countSubscription = stream.listen((counts) {
      if (mounted && !mapEquals(_latestCounts, counts)) {
        setState(() => _latestCounts = counts);
      }
    }, onError: (Object error, StackTrace stack) {
      log('Could not read play counts',
          name: 'LocalMusicScreen', error: error, stackTrace: stack);
    });
  }

  Future<void> _restoreOrder() async {
    try {
      final stored = await context.read<LocalMusicCubit>().loadSongOrder();
      if (mounted && !_changedOrder) {
        setState(() => _order = stored);
        _syncCountWatch();
      }
    } catch (error) {
      log('Could not read local song order',
          name: 'LocalMusicScreen', error: error);
    }
  }

  void _onQueryChange() {
    final query = _searchController.text.trim().toLowerCase();
    if (query == _query) return;
    setState(() => _query = query);
    if (query.isEmpty) {
      _restoreBrowsePosition();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _query == query) _jumpToTop();
      });
    }
  }

  void _jumpToTop() {
    if (_songIndex.isAttached) _songIndex.jumpTo(index: 0);
    if (_listScroll.hasClients) _listScroll.jumpTo(0);
  }

  Future<void> _setOrder(LocalSongOrder order) async {
    final cubit = context.read<LocalMusicCubit>();
    _jumpToTop();
    setState(() {
      _changedOrder = true;
      _order = order;
    });
    _syncCountWatch();
    try {
      await cubit.saveSongOrder(order);
    } catch (error) {
      log('Could not save local song order',
          name: 'LocalMusicScreen', error: error);
      if (mounted && identical(_order, order)) {
        SnackbarService.showMessage(
            AppLocalizations.of(context)!.songOrderFailed);
      }
    }
  }

  Future<void> _editOrder(LocalMusicLoaded state) async {
    final originalOrder = _order;
    final ascending =
        _order.by == LocalSongSort.custom ? _order.ascending : true;
    final seed = _order.copyWith(
        by: LocalSongSort.custom,
        ascending: ascending,
        customIds: _order.customIds.isEmpty
            ? _sortedRows.map((row) => row.track.id).toList()
            : null);
    final tracks = seed.sort(state.tracks).map((row) => row.track).toList();
    final ids = await Navigator.of(context).push<List<String>>(DirectBackRoute(
      builder: (_) => LocalSongOrderView(tracks: tracks),
    ));
    if (!mounted || ids == null) return;
    final live = context.read<LocalMusicCubit>().state;
    if (live is! LocalMusicLoaded ||
        !identical(_order, originalOrder) ||
        !setEquals(tracks.map((track) => track.id).toSet(),
            seed.sort(live.tracks).map((row) => row.track.id).toSet())) {
      SnackbarService.showMessage(
          AppLocalizations.of(context)!.songOrderFailed);
      return;
    }
    await _setOrder(
        seed.copyWith(customIds: ascending ? ids : ids.reversed.toList()));
  }

  List<LocalSongRow> _rows(LocalMusicLoaded state, Map<String, int> counts) {
    if (!identical(state, _sortedState)) _searchKeys.clear();
    if (!identical(state, _sortedState) ||
        !identical(_order, _sortedOrder) ||
        !identical(_sortedCounts, counts)) {
      _sortedState = state;
      _sortedOrder = _order;
      _sortedCounts = counts;
      PerformanceProbe.count(PerfEvent.librarySort);
      _sortedRows =
          _order.sort(state.tracks, files: state.files, plays: counts);
      _filteredQuery = null;
    }
    final query = _query;
    if (query.isEmpty) return _sortedRows;
    if (_filteredQuery == query) return _filteredRows;
    final previous = _filteredQuery;
    final candidates = previous != null && query.startsWith(previous)
        ? _filteredRows
        : _sortedRows;
    _filteredQuery = query;
    return _filteredRows = candidates.where((row) {
      final track = row.track;
      final keys = _searchKeys.putIfAbsent(
          track.id,
          () => [
                track.title,
                track.album?.title,
                state.files[track.id]?.name,
                ...track.artists.map((artist) => artist.name)
              ]
                  .whereType<String>()
                  .map((value) => value.toLowerCase())
                  .toList());
      return keys.any((value) => value.contains(query));
    }).toList();
  }

  List<Track> _tracks(List<LocalSongRow> rows) {
    if (!identical(_projectedRows, rows)) {
      _projectedRows = rows;
      _projectedTracks = [for (final row in rows) row.track];
      final sections = <String, int>{};
      for (final (index, row) in rows.indexed) {
        if (row.section case final section?) {
          sections.putIfAbsent(section, () => index);
        }
      }
      _projectedSections = sections;
      _projectedLetters = sections.keys.toSet();
    }
    return _projectedTracks;
  }

  void _toggleSearch() {
    if (_isSearch) {
      _localSearchFocus.unfocus();
      setState(() => _isSearch = false);
      _searchController.clear();
      _restoreBrowsePosition();
      return;
    }
    final anchor = _songPositions.itemPositions.value
        .where((row) =>
            row.itemLeadingEdge >= 0 &&
            row.itemLeadingEdge < 1 &&
            row.index < _sortedRows.length)
        .fold<ItemPosition?>(
            null,
            (best, row) =>
                best == null || row.itemLeadingEdge < best.itemLeadingEdge
                    ? row
                    : best);
    _browseAnchor = anchor == null
        ? null
        : (_sortedRows[anchor.index].track.id, anchor.itemLeadingEdge);
    _browseOffset = _listScroll.hasClients ? _listScroll.offset : null;
    setState(() => _isSearch = true);
  }

  void _restoreBrowsePosition() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _searchController.text.trim().isNotEmpty) return;
      if (_browseAnchor case (final id, final align)
          when _songIndex.isAttached) {
        final index = _sortedRows.indexWhere((row) => row.track.id == id);
        if (index >= 0) _songIndex.jumpTo(index: index, alignment: align);
      } else if (_browseOffset case final offset? when _listScroll.hasClients) {
        final position = _listScroll.position;
        _listScroll.jumpTo(
            offset.clamp(position.minScrollExtent, position.maxScrollExtent));
      }
    });
  }

  void _backSearch() {
    if (MediaQuery.viewInsetsOf(context).bottom > 0 &&
        _localSearchFocus.hasFocus) {
      _localSearchFocus.unfocus();
    } else {
      _toggleSearch();
    }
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

  Future<void> _handleMusicAction(_MusicAction action) async {
    final cubit = context.read<LocalMusicCubit>();
    switch (action) {
      case _MusicAction.openAudio:
        await DesktopFilesHost.pickAudio(context);
      case _MusicAction.openPlaylist:
        await DesktopFilesHost.importPlaylist(context);
      case _MusicAction.musicTools:
        await Navigator.of(context).push<void>(DirectBackRoute(
          builder: (_) => const SafeArea(
            top: false,
            left: false,
            right: false,
            child: MusicTools(),
          ),
        ));
      case _MusicAction.playbackStats:
        await Navigator.of(context).push<void>(DirectBackRoute(
          builder: (_) => PlaybackStatsView(watch: _watchStats),
        ));
      case _MusicAction.importFiles:
        await _importIosMusic();
      case _MusicAction.addFolder:
        await cubit.addFolderViaPicker();
      case _MusicAction.scan:
        await cubit.scan();
      case _MusicAction.folders:
        await _showMusicFolders();
      case _MusicAction.importFolder:
        await _importIosMusic(folder: true);
      case _MusicAction.importInbox:
        await _importIosMusic(inbox: true);
      case _MusicAction.toggleSystem:
        final state = cubit.state;
        final systemOn =
            state is LocalMusicLoaded && state.iosReport.system == 'on';
        await _setIosSystemLibrary(!systemOn);
    }
  }

  Future<void> _setIosSystemLibrary(bool enabled) async {
    final cubit = context.read<LocalMusicCubit>();
    final labels = AppLocalizations.of(context)!;
    final result = await cubit.setIosSystemLibrary(enabled);
    if (result != 'denied' || !mounted) return;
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
      ),
    );
    if (open == true) {
      await IosMusicLibrary.channel.invokeMethod<void>('openSettings');
    }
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
    return PopScope(
        canPop: !_isSearch,
        onPopInvokedWithResult: (popped, _) {
          if (!popped && _isSearch) _backSearch();
        },
        child: CallbackShortcuts(
            bindings: {
              if (_isSearch)
                const SingleActivator(LogicalKeyboardKey.escape): _backSearch,
            },
            child: BlocBuilder<LocalMusicCubit, LocalMusicState>(
              builder: (context, state) => _buildPage(context, state,
                  counts: _order.by == LocalSongSort.playCount
                      ? _latestCounts
                      : const {}),
            )));
  }

  Widget _buildPage(BuildContext context, LocalMusicState state,
      {Map<String, int> counts = const {}}) {
    if (state is LocalMusicLoaded &&
        _order.by.hasAlphabet &&
        state.tracks.isNotEmpty) {
      return _buildIndexedPage(context, state, _rows(state, counts));
    }
    return Scaffold(
      backgroundColor: AppTheme.colorsOf(context).surface,
      body: ScrollEdgeBody(
        ambientBackground: true,
        fadeLength: 12,
        builder: (_) => SafeArea(
          top: false,
          bottom: false,
          child: CustomScrollView(
            controller: _listScroll,
            slivers: [
              _buildSliverAppBar(context, state),
              ..._buildBody(context, state, counts),
              SliverPadding(
                  padding: EdgeInsets.only(
                      bottom: 16 + MediaQuery.paddingOf(context).bottom)),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildBody(
      BuildContext context, LocalMusicState state, Map<String, int> counts) {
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
      return [_buildErrorSliver(state)];
    }
    if (state is LocalMusicLoaded) {
      return _buildLoadedSlivers(context, state, _rows(state, counts));
    }
    return [const SliverToBoxAdapter(child: SizedBox.shrink())];
  }

  Widget _buildEmptyActions(BuildContext context) {
    final labels = AppLocalizations.of(context)!;
    final cubit = context.read<LocalMusicCubit>();
    const folderIcon = Icon(MingCute.new_folder_line, size: 20);
    final folderLabel = Text(labels.localMusicAddFolder);
    final filledStyle = FilledButton.styleFrom(
      backgroundColor: AppTheme.colorsOf(context).primary,
      foregroundColor: Colors.white,
    );
    final outlinedStyle = OutlinedButton.styleFrom(
      foregroundColor: AppTheme.colorsOf(context).onSurface,
    );
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        if (_isIos)
          FilledButton.icon(
              onPressed: _iosImportPending ? null : () => _importIosMusic(),
              icon: _iosImportPending
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.library_add_outlined, size: 20),
              label: Text(labels.iosMusicImportFiles),
              style: filledStyle),
        if (LocalMusicService.supportsFolderPicker)
          if (_isIos)
            OutlinedButton.icon(
              onPressed:
                  _iosImportPending ? null : () => cubit.addFolderViaPicker(),
              icon: folderIcon,
              label: folderLabel,
              style: outlinedStyle,
            )
          else
            FilledButton.icon(
              onPressed: () => cubit.addFolderViaPicker(),
              icon: folderIcon,
              label: folderLabel,
              style: filledStyle,
            ),
        OutlinedButton.icon(
          onPressed: _iosImportPending ? null : () => cubit.scan(),
          icon: const Icon(MingCute.refresh_2_line, size: 20),
          label: Text(labels.localMusicScanNow),
          style: outlinedStyle,
        ),
      ],
    );
  }

  Widget _buildLoadingSliver() {
    return const SliverFillRemaining(
      child: Center(
        child: CircularProgressIndicator(),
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
                  color: AppTheme.colorsOf(context)
                      .onSurfaceVariant
                      .withValues(alpha: 0.5),
                  size: 64),
              const SizedBox(height: 20),
              Text(
                  AppLocalizations.of(context)!.localMusicStorageAccessRequired,
                  style: TextStyle(
                      color: AppTheme.colorsOf(context).onSurface,
                      fontSize: 20,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Text(
                AppLocalizations.of(context)!.localMusicStorageAccessDesc,
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: AppTheme.colorsOf(context)
                        .onSurfaceVariant
                        .withValues(alpha: 0.7),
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
                  backgroundColor: AppTheme.colorsOf(context).primary,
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
            const CircularProgressIndicator(),
            const SizedBox(height: 20),
            Text(AppLocalizations.of(context)!.localMusicScanning,
                style: TextStyle(
                    color: AppTheme.colorsOf(context).onSurfaceVariant,
                    fontSize: 15,
                    fontWeight: FontWeight.w500)),
            if (_isWindows) const CatalogScanStatus(),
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
      BuildContext context, LocalMusicLoaded state, List<LocalSongRow> rows) {
    final l10n = AppLocalizations.of(context)!;
    if (state.tracks.isEmpty) {
      final notice = _iosScanNotice(l10n, state.iosReport);
      return [
        if (!_isSearch &&
            LocalMusicService.supportsFolderPicker &&
            state.folders.isNotEmpty)
          SliverToBoxAdapter(
            child: _buildFolderList(
              context,
              state,
              cubit: context.read<LocalMusicCubit>(),
              showScanNotice: false,
            ),
          ),
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SignBoardWidget(
                  message: l10n.localMusicNoMusicFound,
                  icon: MingCute.music_2_line,
                ),
                if (!_isSearch) ...[
                  const SizedBox(height: 24),
                  _buildEmptyActions(context),
                  if (notice != null) ...[
                    const SizedBox(height: 12),
                    Text(notice, textAlign: TextAlign.center),
                  ],
                ],
              ],
            ),
          ),
        ),
      ];
    }

    final tracks = _tracks(rows);
    return [
      SliverToBoxAdapter(child: _buildTrackActions(context, state, tracks)),
      if (tracks.isEmpty)
        SliverFillRemaining(hasScrollBody: false, child: _noResults(context))
      else
        SliverList.builder(
          itemCount: tracks.length,
          itemBuilder: (context, index) => _buildTrack(context, tracks, index),
        ),
    ];
  }

  Widget _noResults(BuildContext context) => Center(
      child: SignBoardWidget(
          message: AppLocalizations.of(context)!.localMusicNoSearchResults,
          icon: MingCute.search_2_line));

  Widget _buildIndexedPage(
      BuildContext context, LocalMusicLoaded state, List<LocalSongRow> rows) {
    final tracks = _tracks(rows);
    final sections = _projectedSections;
    final letters = _projectedLetters;
    final usePageBackdrop = !_isIos;
    final page = Scaffold(
      backgroundColor: usePageBackdrop
          ? Colors.transparent
          : AppTheme.colorsOf(context).surface,
      appBar: AppBar(
        forceMaterialTransparency: true,
        systemOverlayStyle: ScrollEdgeBody.overlayStyleOf(context),
        automaticallyImplyLeading: false,
        toolbarHeight: _toolbarHeight(context),
        titleSpacing: 16,
        title: _buildToolbarTitle(context),
        actions: _buildToolbarActions(context, state),
      ),
      body: ScrollEdgeBody(
          ambientBackground: !usePageBackdrop,
          builder: (context) => SafeArea(
                top: false,
                bottom: false,
                child: LayoutBuilder(builder: (context, constraints) {
                  final actions = _buildTrackActions(context, state, tracks);
                  final list = tracks.isEmpty
                      ? _noResults(context)
                      : _buildIndexedTracks(
                          context, rows, tracks, sections, letters);
                  return Column(children: [
                    ConstrainedBox(
                      constraints:
                          BoxConstraints(maxHeight: constraints.maxHeight * .6),
                      child: SingleChildScrollView(child: actions),
                    ),
                    Expanded(child: list),
                  ]);
                }),
              )),
    );
    // The indexed list starts below the toolbar. Place the wash behind both
    // so the transparent toolbar cannot expose a separate scaffold color.
    return usePageBackdrop ? AsterTuneBackdrop(child: page) : page;
  }

  Widget _buildIndexedTracks(BuildContext context, List<LocalSongRow> rows,
      List<Track> tracks, Map<String, int> sections, Set<String> letters) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final sectionStyle = Theme.of(context)
        .textTheme
        .labelLarge
        ?.copyWith(color: AppTheme.colorsOf(context).onSurfaceVariant);
    return Row(children: [
      Expanded(
        child: ScrollablePositionedList.builder(
          itemScrollController: _songIndex,
          itemPositionsListener: _songPositions,
          padding: EdgeInsets.only(bottom: 16 + bottom),
          itemCount: rows.length,
          itemBuilder: (context, index) {
            final letter = rows[index].section!;
            final track = _buildTrack(context, tracks, index);
            if (sections[letter] != index) return track;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 0),
                  child: Semantics(
                      header: true, child: Text(letter, style: sectionStyle)),
                ),
                track,
              ],
            );
          },
        ),
      ),
      Padding(
        padding: EdgeInsets.only(bottom: bottom),
        child: SongAlphabetIndex(
          sections: letters,
          ascending: _order.ascending,
          onJump: (letter) {
            final index = sections[letter];
            if (_songIndex.isAttached && index != null) {
              _songIndex.jumpTo(index: index);
            }
          },
        ),
      ),
    ]);
  }

  Widget _buildTrackActions(
      BuildContext context, LocalMusicLoaded state, List<Track> tracks) {
    final labels = AppLocalizations.of(context)!;
    void play({required bool shuffle}) {
      context.read<BloomeePlayerCubit>().bloomeePlayer.loadPlaylist(
            Playlist(tracks: tracks, title: labels.navLocal),
            doPlay: true,
            shuffling: shuffle,
          );
    }

    return SizedBox(
        width: double.infinity,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(labels.localMusicTrackCount(tracks.length),
                  style: TextStyle(
                      color: AppTheme.colorsOf(context).onSurfaceVariant,
                      fontSize: 13)),
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (tracks.isNotEmpty)
                    _ActionChipButton(
                        icon: MingCute.shuffle_line,
                        label: labels.localMusicShuffle,
                        onTap: () => play(shuffle: true)),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    if (tracks.isNotEmpty)
                      Flexible(
                          child: _ActionChipButton(
                              icon: MingCute.play_fill,
                              label: labels.localMusicPlayAll,
                              onTap: () => play(shuffle: false))),
                    PopupMenuButton<Object>(
                      tooltip: labels.songSort,
                      icon: const Icon(Icons.sort_rounded),
                      color: AppTheme.colorsOf(context).surfaceContainerHigh,
                      itemBuilder: (_) => [
                        for (final sort in LocalSongSort.values)
                          CheckedPopupMenuItem(
                              value: sort,
                              checked: sort == _order.by,
                              child: Text(labels.songSortBy(sort))),
                        const PopupMenuDivider(),
                        CheckedPopupMenuItem(
                            value: _SortAction.ascending,
                            checked: _order.ascending,
                            child: Text(labels.songSortAscending)),
                        CheckedPopupMenuItem(
                            value: _SortAction.descending,
                            checked: !_order.ascending,
                            child: Text(labels.songSortDescending)),
                        const PopupMenuDivider(),
                        PopupMenuItem(
                            value: _SortAction.edit,
                            child: Text(labels.songEditOrder)),
                      ],
                      onSelected: (selection) {
                        if (selection == _SortAction.edit) {
                          _editOrder(state);
                        } else if (selection is LocalSongSort) {
                          if (selection == _order.by) return;
                          final ascending =
                              selection != LocalSongSort.modified &&
                                  selection != LocalSongSort.playCount;
                          _setOrder(_order.copyWith(
                              by: selection, ascending: ascending));
                        } else {
                          _setOrder(_order.copyWith(
                              ascending: selection == _SortAction.ascending));
                        }
                      },
                    ),
                  ]),
                ],
              ),
            ],
          ),
        ));
  }

  Widget _buildTrack(BuildContext context, List<Track> tracks, int index) {
    final track = tracks[index];
    final labels = AppLocalizations.of(context)!;
    return SongCardWidget(
      key: ValueKey('local-track-${track.id}'),
      song: track,
      showOptions: true,
      growToFitText: true,
      onTap: () {
        final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
        if (_isSearch && _searchController.text.trim().isNotEmpty) {
          player.playTrackWithoutReplacingQueue(track);
        } else {
          player.loadPlaylist(Playlist(tracks: tracks, title: labels.navLocal),
              idx: index, doPlay: true);
        }
      },
      onOptionsTap: () {
        final referenceOnly = _isIos &&
            IosMusicReference.fromMediaId(track.id)?.kind !=
                IosMusicKind.managed;
        showMoreBottomSheet(context, track,
            showDelete: true,
            deleteLabel: referenceOnly
                ? labels.iosMusicRemoveReference
                : _isWindows
                    ? labels.desktopRecycleTrack
                    : null,
            onDelete: () => _handleDelete(track));
      },
    );
  }

  String? _iosScanNotice(AppLocalizations l10n, IosMusicScanReport report) {
    if (!_isIos) return null;
    if (report.system == 'denied') return l10n.iosMusicPermissionDenied;
    if (report.cloud + report.protectedItems + report.unreadable == 0) {
      return null;
    }
    return l10n.iosMusicSkipped(
      report.cloud,
      report.protectedItems,
      report.unreadable,
    );
  }

  Future<void> _showMusicFolders() async {
    final cubit = context.read<LocalMusicCubit>();
    await showInteractionSheet<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (context) => SafeArea(
        top: false,
        child: FractionallySizedBox(
          heightFactor: 0.75,
          child: BlocBuilder<LocalMusicCubit, LocalMusicState>(
            bloc: cubit,
            builder: (context, state) {
              final l10n = AppLocalizations.of(context)!;
              return SingleChildScrollView(
                primary: interactionSheetPrimary(context),
                physics: interactionSheetPhysics(context,
                    fallback: const ScrollPhysics()),
                padding: const EdgeInsets.only(bottom: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (state is! LocalMusicLoaded)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Text(l10n.localMusicFolders,
                            style: Theme.of(context).textTheme.titleLarge),
                      ),
                    if (state is LocalMusicLoaded)
                      _buildFolderList(context, state, cubit: cubit)
                    else if (state is LocalMusicError)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(l10n.localMusicScanFailed(state.message)),
                      )
                    else
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildFolderList(
    BuildContext context,
    LocalMusicLoaded state, {
    required LocalMusicCubit cubit,
    bool showScanNotice = true,
  }) {
    final l10n = AppLocalizations.of(context)!;
    final notice =
        showScanNotice ? _iosScanNotice(l10n, state.iosReport) : null;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(l10n.localMusicFolders, style: textTheme.titleLarge),
          ),
          if (notice != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(notice),
            ),
          if (state.folders.isEmpty)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(!_isIos && LocalMusicService.isMobile
                  ? l10n.localSettingAndroidAllFolders
                  : l10n.localSettingNoFolders),
            ),
          for (final folder in state.folders)
            _buildFolderRow(context, cubit, folder, state.iosReport),
        ],
      ),
    );
  }

  Widget _buildFolderRow(BuildContext context, LocalMusicCubit cubit,
      String folder, IosMusicScanReport report) {
    final l10n = AppLocalizations.of(context)!;
    final name =
        _isIos ? IosMusicLibrary.folderName(folder) : p.basename(folder);
    final unavailable =
        _isIos && report.unavailable.contains(IosMusicLibrary.folderId(folder));
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      leading: const Icon(MingCute.folder_2_fill),
      title: Text(name.isEmpty ? folder : name),
      subtitle: unavailable
          ? Text(l10n.iosMusicFolderUnavailable)
          : _isIos
              ? null
              : Text(folder, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (unavailable)
            IconButton(
              tooltip: l10n.iosMusicRelinkFolder,
              onPressed: () => cubit.relinkIosFolder(folder),
              icon: const Icon(Icons.link_off_rounded),
            ),
          IconButton(
            tooltip: l10n.localMusicRemoveFolder,
            onPressed: () => cubit.removeFolder(folder),
            icon: const Icon(MingCute.close_line),
          ),
        ],
      ),
    );
  }

  List<PopupMenuEntry<_MusicAction>> _musicMenu(
      BuildContext context, LocalMusicState state) {
    final l10n = AppLocalizations.of(context)!;
    final systemOn =
        state is LocalMusicLoaded && state.iosReport.system == 'on';
    final canPickFolder = LocalMusicService.supportsFolderPicker;
    PopupMenuItem<_MusicAction> item(_MusicAction action, String label) =>
        PopupMenuItem(value: action, child: Text(label));
    return [
      item(_MusicAction.playbackStats, l10n.playbackStats),
      const PopupMenuDivider(),
      if (_isIos) item(_MusicAction.importFiles, l10n.iosMusicImportFiles),
      if (_isWindows) ...[
        item(_MusicAction.openAudio, l10n.desktopOpenAudio),
        item(_MusicAction.openPlaylist, l10n.desktopImportPlaylist),
        item(_MusicAction.musicTools, l10n.desktopMusicTools),
        const PopupMenuDivider(),
      ],
      if (canPickFolder) item(_MusicAction.addFolder, l10n.localMusicAddFolder),
      item(_MusicAction.scan, l10n.localMusicScanNow),
      if (canPickFolder && state is LocalMusicLoaded)
        item(_MusicAction.folders, l10n.localMusicFolders),
      if (_isIos) ...[
        const PopupMenuDivider(),
        item(_MusicAction.importFolder, l10n.iosMusicImportFolder),
        item(_MusicAction.importInbox, l10n.iosMusicImportInbox),
        item(_MusicAction.toggleSystem,
            systemOn ? l10n.iosMusicDisableSystem : l10n.iosMusicEnableSystem),
      ],
    ];
  }

  static const _titleSize = 34.0;

  double _toolbarHeight(BuildContext context) =>
      (MediaQuery.textScalerOf(context).scale(_titleSize) + 16)
          .clamp(kToolbarHeight, double.infinity);

  SliverAppBar _buildSliverAppBar(BuildContext context, LocalMusicState state) {
    return SliverAppBar(
      floating: true,
      pinned: _isSearch,
      forceMaterialTransparency: true,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: ScrollEdgeBody.overlayStyleOf(context),
      backgroundColor: Colors.transparent,
      automaticallyImplyLeading: false,
      toolbarHeight: _toolbarHeight(context),
      titleSpacing: 16,
      title: _buildToolbarTitle(context),
      actions: _buildToolbarActions(context, state),
    );
  }

  Widget _buildToolbarTitle(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return _isSearch
        ? TextField(
            key: const ValueKey('search'),
            controller: _searchController,
            focusNode: _localSearchFocus,
            autofocus: true,
            cursorColor: AppTheme.colorsOf(context).onSurface,
            decoration: InputDecoration(
              hintText: l10n.localMusicSearchHint,
              border: InputBorder.none,
              hintStyle: TextStyle(
                  color: AppTheme.colorsOf(context)
                      .onSurface
                      .withValues(alpha: 0.4)),
            ),
            style: Default_Theme.secondoryTextStyle.merge(TextStyle(
                color: AppTheme.colorsOf(context).onSurface, fontSize: 16.0)),
          )
        : Text(
            l10n.navLocal,
            key: const ValueKey('title'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Default_Theme.primaryTextStyle.merge(TextStyle(
              fontSize: _titleSize,
              color: AppTheme.colorsOf(context).onSurface,
              fontWeight: FontWeight.w700,
            )),
          );
  }

  List<Widget> _buildToolbarActions(
      BuildContext context, LocalMusicState state) {
    final l10n = AppLocalizations.of(context)!;
    return [
      IconButton(
        tooltip:
            _isSearch ? l10n.localMusicCloseSearch : l10n.localMusicOpenSearch,
        icon: Icon(_isSearch ? Icons.close : MingCute.search_2_line,
            color: AppTheme.colorsOf(context).onSurface),
        onPressed: _toggleSearch,
      ),
      if (!_isSearch)
        PopupMenuButton<_MusicAction>(
          enabled: !_iosImportPending &&
              (state is LocalMusicLoaded ||
                  state is LocalMusicError ||
                  state is LocalMusicNoPermission),
          tooltip: l10n.tooltipMoreOptions,
          icon: Icon(Icons.more_horiz,
              color: AppTheme.colorsOf(context).onSurface),
          onSelected: _handleMusicAction,
          itemBuilder: (context) => _musicMenu(context, state),
        ),
      const SizedBox(width: 8),
    ];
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
      color: AppTheme.colorsOf(context).primary.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: AppTheme.colorsOf(context).primary),
              const SizedBox(width: 6),
              Flexible(
                  child: Text(label,
                      style: TextStyle(
                          color: AppTheme.colorsOf(context).primary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600))),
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
                color: AppTheme.colorsOf(context)
                    .onSurfaceVariant
                    .withValues(alpha: 0.7),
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
                        color: AppTheme.colorsOf(context)
                            .onSurfaceVariant
                            .withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: AppTheme.colorsOf(context)
                              .onSurfaceVariant
                              .withValues(alpha: 0.1),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(MingCute.playlist_2_line,
                              size: 14,
                              color: AppTheme.colorsOf(context)
                                  .onSurfaceVariant
                                  .withValues(alpha: 0.8)),
                          const SizedBox(width: 6),
                          Text(
                            playlist,
                            style: TextStyle(
                              color: AppTheme.colorsOf(context).onSurface,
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
                    activeColor: AppTheme.colorsOf(context).primary,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4)),
                    side: BorderSide(
                        color: AppTheme.colorsOf(context)
                            .onSurfaceVariant
                            .withValues(alpha: 0.5)),
                  ),
                ),
                const SizedBox(width: 12),
                GestureDetector(
                  onTap: () => setState(() => _dontAskAgain = !_dontAskAgain),
                  child: Text(AppLocalizations.of(context)!.dialogDontAskAgain,
                      style: TextStyle(
                          color: AppTheme.colorsOf(context)
                              .onSurfaceVariant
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
                  foregroundColor: AppTheme.colorsOf(context)
                      .onSurfaceVariant
                      .withValues(alpha: 0.72),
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
