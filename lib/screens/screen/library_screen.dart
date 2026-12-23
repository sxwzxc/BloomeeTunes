import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/screens/screen/library_views/playlist_options_sheet.dart';
import 'package:Bloomee/screens/widgets/more_bottom_sheet.dart';
import 'package:Bloomee/screens/widgets/sign_board_widget.dart';
import 'package:Bloomee/screens/widgets/interaction_motion.dart';
import 'package:Bloomee/screens/widgets/artwork_flight.dart';
import 'package:Bloomee/screens/widgets/reorder_motion_proxy.dart';
import 'package:Bloomee/screens/widgets/song_tile.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:Bloomee/screens/widgets/scroll_edge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/core/constants/route_paths.dart';
import 'package:Bloomee/screens/widgets/create_playlist_bottomsheet.dart';
import 'package:Bloomee/screens/widgets/libitem_tile.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:Bloomee/blocs/library/search_cubit/library_search_cubit.dart';
import 'package:Bloomee/core/models/library_search_result.dart';
import 'package:Bloomee/screens/widgets/animated_list_item.dart';
import 'package:Bloomee/l10n/desktop_labels.dart';
import 'package:Bloomee/screens/widgets/desktop_files.dart';
import 'package:Bloomee/core/constants/setting_keys.dart';

class LibraryScreen extends StatelessWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (context) => LibrarySearchCubit(
        searchTracks: context.read<LibraryItemsCubit>().searchMatches,
      ),
      child: const _LibraryScreenView(),
    );
  }
}

class _LibraryScreenView extends StatefulWidget {
  const _LibraryScreenView();

  @override
  State<_LibraryScreenView> createState() => _LibraryScreenViewState();
}

class _LibraryScreenViewState extends State<_LibraryScreenView> {
  final ValueNotifier<String> _searchQuery = ValueNotifier('');
  bool _isSearching = false;
  bool _isReordering = false;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final FocusNode _reorderFocusNode = FocusNode(debugLabel: 'libraryReorder');
  final _browseScroll = ScrollController();
  final _resultsScroll = ScrollController(keepScrollOffset: false);
  double _browseOffset = 0;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
  }

  @override
  void dispose() {
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    _searchFocusNode.dispose();
    _reorderFocusNode.dispose();
    _searchQuery.dispose();
    _browseScroll.dispose();
    _resultsScroll.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    final query = _searchController.text.trim();
    _searchQuery.value = query;
    if (_isSearching)
      _restoreOffset(_resultsScroll, query.isEmpty ? _browseOffset : 0);

    final itemsState = context.read<LibraryItemsCubit>().state;
    context.read<LibrarySearchCubit>().search(query, itemsState);
  }

  void _enterReorder() {
    if (_isReordering) return;
    HapticFeedback.mediumImpact();
    setState(() => _isReordering = true);
    _reorderFocusNode.requestFocus();
  }

  void _exitReorder() {
    if (!_isReordering) return;
    setState(() => _isReordering = false);
  }

  void _openSearch() {
    if (_browseScroll.hasClients) _browseOffset = _browseScroll.offset;
    setState(() {
      _isReordering = false;
      _isSearching = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _isSearching) _searchFocusNode.requestFocus();
    });
  }

  void _closeSearch() {
    _searchFocusNode.unfocus();
    _searchController.clear();
    _searchQuery.value = '';
    context.read<LibrarySearchCubit>().clearSearch();
    setState(() {
      _isSearching = false;
    });
    _restoreOffset(_browseScroll, _browseOffset);
  }

  void _restoreOffset(ScrollController controller, double offset) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !controller.hasClients ||
          !controller.position.hasContentDimensions) return;
      final position = controller.position;
      controller.jumpTo(
          offset.clamp(position.minScrollExtent, position.maxScrollExtent));
    });
  }

  void _backSearch() {
    if (MediaQuery.viewInsetsOf(context).bottom > 0 &&
        _searchFocusNode.hasFocus) {
      _searchFocusNode.unfocus();
    } else {
      _closeSearch();
    }
  }

  /// Dismiss keyboard when interacting with search results
  void _dismissKeyboard() {
    _searchFocusNode.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    // While reordering, Back and Esc leave the mode instead of the screen.
    return PopScope(
      canPop: !_isReordering && !_isSearching,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_isReordering)
          _exitReorder();
        else if (_isSearching) _backSearch();
      },
      child: CallbackShortcuts(
        bindings: {
          if (_isReordering)
            const SingleActivator(LogicalKeyboardKey.escape): _exitReorder,
          if (_isSearching)
            const SingleActivator(LogicalKeyboardKey.escape): _backSearch,
        },
        child: Focus(
          focusNode: _reorderFocusNode,
          child: MotionBoundary(
              horizontal: true,
              enabled: _isReordering,
              child: _buildScaffold(context)),
        ),
      ),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.colorsOf(context).surface,
      body: ScrollEdgeBody(
        ambientBackground: true,
        fadeLength: 12,
        builder: (_) => SafeArea(
          top: false,
          bottom: false,
          child: _buildLibraryBody(),
        ),
      ),
    );
  }

  Widget _buildLibraryBody() =>
      BlocBuilder<LibraryItemsCubit, LibraryItemsState>(
        builder: (context, itemsState) {
          final footerPadding = SliverPadding(
            padding:
                EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
          );
          if (itemsState is LibraryItemsLoading) {
            return const Center(child: CircularProgressIndicator());
          }

          if (itemsState is LibraryItemsError) {
            return Center(
              child: SignBoardWidget(
                message: itemsState.message,
                icon: Icons.error_outline_rounded,
              ),
            );
          }

          final playlists = itemsState.playlists
              .where((item) => item.type == PlaylistType.userPlaylist)
              .toList();
          if (playlists.isEmpty && !_isSearching) {
            return CustomScrollView(
              controller: _browseScroll,
              physics: const BouncingScrollPhysics(),
              slivers: [
                customDiscoverBar(context),
                SliverFillRemaining(
                  child: Center(
                    child: SignBoardWidget(
                      message: AppLocalizations.of(context)!.libraryEmptyState,
                      icon: MingCute.playlist_fill,
                    ),
                  ),
                ),
                footerPadding,
              ],
            );
          }

          return BlocBuilder<LibrarySearchCubit, LibrarySearchState>(
            builder: (context, searchState) {
              final isSearching = searchState is LibrarySearchSuccess;
              final isLoading = searchState is LibrarySearchLoading;

              final filteredPlaylists = isSearching
                  ? searchState.filteredPlaylists
                      .where((item) => item.type == PlaylistType.userPlaylist)
                      .toList()
                  : isLoading
                      ? <PlaylistItemProperties>[]
                      : playlists;
              final filteredSongs =
                  isSearching ? searchState.songResults : <SongSearchResult>[];

              final hasResults =
                  filteredPlaylists.isNotEmpty || filteredSongs.isNotEmpty;

              return CustomScrollView(
                key: ValueKey(
                    _isSearching ? 'library-search-results' : 'library-list'),
                controller: _isSearching ? _resultsScroll : _browseScroll,
                physics: const BouncingScrollPhysics(),
                slivers: [
                  customDiscoverBar(context),
                  if (isLoading)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 4, bottom: 8),
                        child: Center(
                          child: SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTheme.colorsOf(context)
                                  .secondary
                                  .withValues(alpha: 0.6),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_isSearching && !hasResults && !isLoading)
                    SliverFillRemaining(
                      child: Center(
                        child: SignBoardWidget(
                          message: AppLocalizations.of(context)!.emptyNoResults,
                          icon: MingCute.search_line,
                        ),
                      ),
                    ),
                  if (hasResults) ...[
                    if (filteredSongs.isNotEmpty)
                      _buildSongSearchResults(context, filteredSongs),
                    if (filteredPlaylists.isNotEmpty) ...[
                      SliverToBoxAdapter(
                        child: _ReorderHint(
                          visible: _isReordering && !isSearching,
                          hasPinned: filteredPlaylists.any((p) => p.isPinned),
                        ),
                      ),
                      _ListOfPlaylists(
                        playlists: filteredPlaylists,
                        isReorderable: _isReordering && !isSearching,
                        animate: !_isSearching,
                        onEnterReorder: isSearching ? null : _enterReorder,
                      ),
                    ],
                  ],
                  footerPadding,
                ],
              );
            },
          );
        },
      );

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Container(
        decoration: BoxDecoration(
          color: AppTheme.colorsOf(context).onSurface.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
        ),
        child: TextField(
          controller: _searchController,
          focusNode: _searchFocusNode,
          autofocus: false,
          textInputAction: TextInputAction.search,
          style: Default_Theme.secondoryTextStyle.merge(
            TextStyle(
              color: AppTheme.colorsOf(context).onSurface,
              fontSize: 15,
            ),
          ),
          decoration: InputDecoration(
            hintText: AppLocalizations.of(context)!.searchHintLibrary,
            hintStyle: Default_Theme.secondoryTextStyle.merge(
              TextStyle(
                color:
                    AppTheme.colorsOf(context).onSurface.withValues(alpha: 0.4),
                fontSize: 15,
              ),
            ),
            prefixIcon: Icon(
              MingCute.search_line,
              color:
                  AppTheme.colorsOf(context).onSurface.withValues(alpha: 0.5),
              size: 20,
            ),
            suffixIcon: ValueListenableBuilder<String>(
              valueListenable: _searchQuery,
              builder: (context, query, _) {
                return AnimatedSwitcher(
                  duration: const Duration(milliseconds: 150),
                  child: query.isEmpty
                      ? const SizedBox.shrink(key: ValueKey('empty'))
                      : IconButton(
                          key: const ValueKey('clear'),
                          icon: Icon(
                            MingCute.close_fill,
                            color: AppTheme.colorsOf(context)
                                .onSurface
                                .withValues(alpha: 0.5),
                            size: 18,
                          ),
                          onPressed: () {
                            _searchController.clear();
                          },
                        ),
                );
              },
            ),
            border: InputBorder.none,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          ),
        ),
      ),
    );
  }

  Widget _buildSongSearchResults(
      BuildContext context, List<SongSearchResult> songs) {
    return SliverList.builder(
      itemCount: songs.length,
      itemBuilder: (context, index) {
        final result = songs[index];
        final labels = AppLocalizations.of(context)!;
        final name = result.playlistName == SettingKeys.localMusicPlaylist
            ? labels.localMusicTitle
            : result.playlistName;
        return KeyedSubtree(
          key: ValueKey('song_${result.song.id}_${result.playlistName}'),
          child: Padding(
            padding: const EdgeInsets.only(left: 4, right: 0),
            child: SongCardWidget(
              song: result.song,
              showOptions: true,
              subtitleOverride: labels.libraryIn(name),
              onTap: () {
                _dismissKeyboard();
                context
                    .read<BloomeePlayerCubit>()
                    .bloomeePlayer
                    .playTrackWithoutReplacingQueue(result.song);
              },
              onOptionsTap: () {
                showMoreBottomSheet(context, result.song);
              },
            ),
          ),
        );
      },
    );
  }

  SliverAppBar customDiscoverBar(BuildContext context) {
    return SliverAppBar(
      floating: true,
      pinned: _isSearching,
      bottom: _isSearching
          ? PreferredSize(
              preferredSize: Size.fromHeight(
                  MediaQuery.textScalerOf(context).scale(16).clamp(16.0, 40.0) +
                      52),
              child: _buildSearchBar(),
            )
          : null,
      forceMaterialTransparency: true,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: ScrollEdgeBody.overlayStyleOf(context),
      backgroundColor: Colors.transparent,
      title: Row(
        children: [
          Expanded(
            child: Text(
              AppLocalizations.of(context)!.libraryTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Default_Theme.primaryTextStyle.merge(
                TextStyle(
                  fontSize: 34,
                  color: AppTheme.colorsOf(context).onSurface,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, anim) =>
                FadeTransition(opacity: anim, child: child),
            child: _isReordering
                ? _DoneButton(
                    key: const ValueKey('done'),
                    onPressed: _exitReorder,
                  )
                : _headerActions(context),
          ),
        ],
      ),
    );
  }

  Widget _headerActions(BuildContext context) {
    return Row(
      key: const ValueKey('actions'),
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          padding: const EdgeInsets.all(8),
          onPressed: () {
            if (_isSearching) {
              _closeSearch();
            } else {
              _openSearch();
            }
          },
          icon: Icon(
            _isSearching ? MingCute.close_fill : MingCute.search_line,
            size: 24,
            color: _isSearching
                ? AppTheme.colorsOf(context).primary
                : AppTheme.colorsOf(context).onSurface,
          ),
        ),
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows)
          IconButton(
            tooltip: AppLocalizations.of(context)!.desktopImportPlaylist,
            icon: const Icon(Icons.playlist_add_rounded),
            onPressed: () => DesktopFilesHost.importPlaylist(context),
          ),
        IconButton(
          padding: const EdgeInsets.all(8),
          onPressed: () => createPlaylistDialog(context),
          icon: Icon(MingCute.add_fill,
              size: 25, color: AppTheme.colorsOf(context).onSurface),
        ),
      ],
    );
  }
}

/// Header action shown in place of search/add/import while reordering.
class _DoneButton extends StatelessWidget {
  final VoidCallback onPressed;
  const _DoneButton({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: AppTheme.colorsOf(context).onSurface,
          foregroundColor: AppTheme.colorsOf(context).surface,
          minimumSize: const Size(0, 34),
          padding: const EdgeInsets.symmetric(horizontal: 18),
          shape: const StadiumBorder(),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: Default_Theme.secondoryTextStyle.merge(const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
          )),
        ),
        child: Text(AppLocalizations.of(context)!.importDone),
      ),
    );
  }
}

/// One quiet line under the header explaining the mode; no card, no colour.
class _ReorderHint extends StatelessWidget {
  final bool visible;
  final bool hasPinned;
  const _ReorderHint({required this.visible, required this.hasPinned});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: !visible
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Row(
                children: [
                  Icon(
                    Icons.swap_vert_rounded,
                    size: 16,
                    color: AppTheme.colorsOf(context)
                        .onSurfaceVariant
                        .withValues(alpha: 0.45),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      hasPinned
                          ? l10n.libraryReorderHintPinned
                          : l10n.libraryReorderHint,
                      style: Default_Theme.secondoryTextStyle.merge(TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: AppTheme.colorsOf(context)
                            .onSurfaceVariant
                            .withValues(alpha: 0.55),
                      )),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _ListOfPlaylists extends StatefulWidget {
  final List<PlaylistItemProperties> playlists;
  final bool isReorderable;
  final VoidCallback? onEnterReorder;
  final bool animate;
  const _ListOfPlaylists({
    required this.playlists,
    this.isReorderable = false,
    this.onEnterReorder,
    this.animate = true,
  });

  @override
  State<_ListOfPlaylists> createState() => _ListOfPlaylistsState();
}

class _ListOfPlaylistsState extends State<_ListOfPlaylists> {
  final _drag = ReorderSnapshot<Object>();
  List<PlaylistItemProperties> get playlists => widget.playlists;
  bool get isReorderable => widget.isReorderable;
  Iterable<Object> _order(List<PlaylistItemProperties> items) =>
      items.map((p) => (p.playlistId, p.isPinned));

  Widget _buildTile(BuildContext context, PlaylistItemProperties playlist) {
    final PlaylistArtworkEntry entry = (
      storageKey: playlist.storageKey,
      artwork: playlist.coverImgUrl ?? '',
      tag: ('library-playlist', playlist.storageKey)
    );
    final l10n = AppLocalizations.of(context)!;
    void openMenu() {
      showLibraryPlaylistOptions(context, playlist);
    }

    return LibItemCard(
      onTap: isReorderable
          ? null
          : () => context.pushNamed(RoutePaths.playlistView,
              extra: entry.artwork.isEmpty
                  ? entry.storageKey
                  : <String, String>{
                      'playlistKey': entry.storageKey,
                      'artwork': entry.artwork,
                    }),
      onSecondaryTap: isReorderable ? null : openMenu,
      onLongPress: isReorderable ? null : (widget.onEnterReorder ?? openMenu),
      onMenuTap: isReorderable ? null : openMenu,
      showMenuButton: !isReorderable,
      title: playlist.playlistName,
      coverArt: playlist.coverImgUrl ?? '',
      artworkTag: isReorderable ? null : entry.tag,
      subtitle: switch (playlist.trackCount) {
        int count => l10n.playlistSongCount(count),
        null => playlist.subTitle ?? '',
      },
      type: LibItemTypes.userPlaylist,
      isPinned: playlist.isPinned,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!isReorderable) {
      return SliverList.builder(
        itemCount: playlists.length,
        itemBuilder: (context, index) {
          if (!widget.animate) return _buildTile(context, playlists[index]);
          return AnimatedListItem(
            index: index,
            child: _buildTile(context, playlists[index]),
          );
        },
      );
    }

    // Mouse: drag anywhere on the row straight away. Touch: long-press the
    // row (so scrolling still works) or drag the handle immediately.
    final pointerIsMouse = switch (defaultTargetPlatform) {
      TargetPlatform.windows ||
      TargetPlatform.linux ||
      TargetPlatform.macOS =>
        true,
      _ => false,
    };
    final pinnedCount = playlists.where((p) => p.isPinned).length;
    final cubit = context.read<LibraryItemsCubit>();
    void move(int from, int slot, {bool drag = false}) {
      final live = cubit.state.playlists;
      if (from < 0 ||
          from >= playlists.length ||
          !listEquals(_order(live).toList(), _order(playlists).toList()) ||
          (drag && !_drag.accept(from, _order(live)))) return;
      final target = playlists[from].isPinned
          ? slot.clamp(0, pinnedCount)
          : slot.clamp(pinnedCount, playlists.length);
      if (from != target && from + 1 != target)
        cubit.reorderLibrary(from, target);
    }

    return SliverReorderableList(
      itemBuilder: (context, index) {
        final body = AbsorbPointer(
          child: _buildTile(context, playlists[index]),
        );
        final row = Row(
          children: [
            Expanded(
              child: pointerIsMouse
                  ? ReorderableDragStartListener(index: index, child: body)
                  : ReorderableDelayedDragStartListener(
                      index: index, child: body),
            ),
            ReorderableDragStartListener(
              index: index,
              child: SizedBox(
                width: 48,
                height: 80,
                child: PopupMenuButton<int>(
                  tooltip: AppLocalizations.of(context)!.libraryReorderHint,
                  icon: const Icon(Icons.drag_handle_rounded, size: 22),
                  onSelected: (slot) => move(index, slot),
                  itemBuilder: (context) => [
                    if (index > 0 &&
                        playlists[index - 1].isPinned ==
                            playlists[index].isPinned)
                      PopupMenuItem(
                          value: index - 1,
                          child: Text(
                              AppLocalizations.of(context)!.stemQueueMoveUp)),
                    if (index + 1 < playlists.length &&
                        playlists[index + 1].isPinned ==
                            playlists[index].isPinned)
                      PopupMenuItem(
                          value: index + 2,
                          child: Text(
                              AppLocalizations.of(context)!.stemQueueMoveDown)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
        );
        return KeyedSubtree(
          key: ValueKey(playlists[index].playlistId),
          child: pointerIsMouse
              ? MouseRegion(cursor: SystemMouseCursors.grab, child: row)
              : row,
        );
      },
      itemCount: playlists.length,
      proxyDecorator: reorderMotionProxy,
      onReorderStart: (index) => _drag.begin(index, _order(playlists)),
      onReorderItem: (from, to) =>
          move(from, to > from ? to + 1 : to, drag: true),
    );
  }
}
