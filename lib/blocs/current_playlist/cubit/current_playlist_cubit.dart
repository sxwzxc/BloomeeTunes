// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'dart:async';
import 'dart:developer';
import 'dart:math' as math;

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

part 'current_playlist_state.dart';

/// Cubit for viewing / managing a single playlist.
///
/// Keeps a paged view of the selected playlist up to date with database writes.
class CurrentPlaylistCubit extends Cubit<CurrentPlaylistState> {
  static const int _pageSize = 40;

  Playlist? _playlist;
  final PlaylistDAO _playlistDao;
  int? _playlistId;
  int _loadedCount = 0;
  bool _firstPageRequested = false;
  String? _openedStorageKey;
  Object? _viewOwner;
  int _loadRevision = 0;
  Future<void>? _pageInFlight;
  Future<void>? _refreshInFlight;
  StreamSubscription<Playlist?>? _headerSubscription;
  Playlist? _latestHeader;
  bool _refreshPending = false;

  CurrentPlaylistCubit({
    Playlist? playlist,
    required PlaylistDAO playlistDao,
  })  : _playlist = playlist,
        _playlistDao = playlistDao,
        super(const CurrentPlaylistInitial());

  /// Load a playlist by [playlistName] and emit the loaded state.
  ///
  /// Maintains backward compatibility for existing callers.
  Future<void> setupPlaylist(String playlistName) async {
    await openPlaylist(playlistName);
  }

  /// Open a playlist with staged hydration:
  /// 1) lightweight header state
  /// 2) first page of tracks
  /// 3) load more pages on demand
  Future<void> openPlaylist(
    String playlistName, {
    bool deferFirstPage = false,
    Object? viewOwner,
  }) async {
    unawaited(_stopLoading());
    final revision = _loadRevision;
    _openedStorageKey = playlistName;
    _viewOwner = viewOwner;
    _firstPageRequested = !deferFirstPage;
    _playlist = null;
    _loadedCount = 0;
    emit(
      state.copyWith(
        isFetched: false,
        status: CurrentPlaylistLoadStatus.loading,
        playlist: Playlist(tracks: const [], title: playlistName),
        totalTracks: 0,
        hasMore: false,
        isLoadingMore: false,
        errorMessage: null,
      ),
    );

    final header = await _playlistDao.getPlaylistHeader(playlistName);
    if (isClosed || revision != _loadRevision) return;
    if (header == null) {
      emit(
        state.copyWith(
          status: CurrentPlaylistLoadStatus.error,
          errorMessage: 'Playlist "$playlistName" not found',
        ),
      );
      return;
    }

    final totalTracks = await _playlistDao.getPlaylistTrackCount(header.$1);
    if (isClosed || revision != _loadRevision) return;
    final basePlaylist = header.$2;
    _playlistId = header.$1;

    _playlist = basePlaylist;

    emit(
      state.copyWith(
        isFetched: true,
        status: totalTracks == 0
            ? CurrentPlaylistLoadStatus.success
            : CurrentPlaylistLoadStatus.partial,
        playlist: basePlaylist,
        totalTracks: totalTracks,
        hasMore: totalTracks > 0,
        isLoadingMore: false,
        errorMessage: null,
      ),
    );

    _latestHeader = basePlaylist;
    _headerSubscription = _playlistDao.watchPlaylistHeader(header.$1).listen(
      (next) {
        if (revision != _loadRevision || next == _latestHeader) return;
        _latestHeader = next;
        _refreshPending = true;
        _refreshInFlight ??= _refreshTracks(header.$1, revision);
      },
      onError: (Object error, StackTrace stack) => log(
        'Could not watch playlist changes',
        name: 'CurrentPlaylistCubit',
        error: error,
        stackTrace: stack,
      ),
    );

    if (totalTracks > 0 && !deferFirstPage) {
      await loadMoreTracks();
    }
  }

  Future<void> _refreshTracks(int playlistId, int revision) async {
    // An in-flight append uses the old offset. Replace it with the new prefix
    // instead of merging a page from before the membership change.
    final hadPendingPage = _pageInFlight != null;
    await _pageInFlight;
    try {
      while (!isClosed && revision == _loadRevision && _refreshPending) {
        _refreshPending = false;
        final header = _latestHeader;
        if (header == null) {
          _playlist = null;
          _loadedCount = 0;
          emit(state.copyWith(
            playlist: Playlist(title: state.playlist.title, tracks: const []),
            isFetched: false,
            status: CurrentPlaylistLoadStatus.error,
            totalTracks: 0,
            hasMore: false,
            isLoadingMore: false,
          ));
          continue;
        }

        final limit = !_firstPageRequested
            ? 0
            : math.max(
                _pageSize,
                _loadedCount +
                    (hadPendingPage || !state.hasMore ? _pageSize : 0),
              );
        try {
          final (count, tracks) =
              await _playlistDao.loadTrackWindow(playlistId, limit);
          if (isClosed || revision != _loadRevision) return;
          if (_refreshPending) continue;
          _loadedCount = tracks.length;
          _playlist = header.copyWith(tracks: tracks);
          emit(state.copyWith(
            playlist: _playlist,
            isFetched: true,
            totalTracks: count,
            hasMore: tracks.length < count,
            isLoadingMore: false,
            status: tracks.length < count
                ? CurrentPlaylistLoadStatus.partial
                : CurrentPlaylistLoadStatus.success,
          ));
        } catch (error, stack) {
          if (isClosed || revision != _loadRevision) return;
          emit(state.copyWith(isLoadingMore: false));
          log('Could not refresh playlist tracks',
              name: 'CurrentPlaylistCubit', error: error, stackTrace: stack);
        }
      }
    } finally {
      if (revision == _loadRevision) _refreshInFlight = null;
    }
  }

  /// Load the next track page if available.
  Future<void> loadMoreTracks() {
    _firstPageRequested = true;
    final refresh = _refreshInFlight;
    if (refresh != null) {
      final revision = _loadRevision;
      return refresh.then((_) async {
        if (!isClosed && revision == _loadRevision) {
          await loadMoreTracks();
        }
      });
    }
    if (_playlistId == null || !state.hasMore) return Future<void>.value();
    return _pageInFlight ??= _loadMoreTracks();
  }

  Future<void> _loadMoreTracks() async {
    final revision = _loadRevision;
    final playlistId = _playlistId!;
    emit(state.copyWith(isLoadingMore: true));

    try {
      final pageTracks = await _playlistDao.loadTracksPage(
        playlistId,
        offset: _loadedCount,
        limit: _pageSize,
      );
      if (isClosed || revision != _loadRevision || _refreshInFlight != null) {
        return;
      }

      final merged = <Track>[
        ...state.playlist.tracks,
        ...pageTracks,
      ];

      _loadedCount = merged.length;
      final hasMore = pageTracks.isNotEmpty && _loadedCount < state.totalTracks;
      _playlist = state.playlist.copyWith(tracks: merged);

      emit(
        state.copyWith(
          playlist: _playlist,
          hasMore: hasMore,
          isLoadingMore: false,
          status: hasMore
              ? CurrentPlaylistLoadStatus.partial
              : CurrentPlaylistLoadStatus.success,
          errorMessage: null,
        ),
      );
    } catch (error) {
      if (isClosed || revision != _loadRevision || _refreshInFlight != null) {
        return;
      }
      emit(
        state.copyWith(
          isLoadingMore: false,
          status: CurrentPlaylistLoadStatus.error,
          errorMessage: error.toString(),
        ),
      );
    } finally {
      if (revision == _loadRevision) _pageInFlight = null;
    }
  }

  /// Ensure all pages are loaded (needed for play-all / shuffle behavior).
  Future<Playlist> ensureAllTracksLoaded() async {
    final revision = _loadRevision;
    while (!isClosed && revision == _loadRevision) {
      final refresh = _refreshInFlight;
      if (refresh != null) {
        await refresh;
        continue;
      }
      if (!state.hasMore) return state.playlist;
      await loadMoreTracks();
      if (state.status == CurrentPlaylistLoadStatus.error) break;
    }
    return Playlist(title: state.playlist.title, tracks: const []);
  }

  /// Remove a track. The committed DB change updates the paged view.
  Future<(Track, int)?> removeTrack(Track track) async {
    final playlistId = _playlistId;
    if (playlistId == null) return null;
    final tracks = state.playlist.tracks;
    final index = tracks.indexWhere((t) => t.id == track.id);
    if (index == -1) return null;
    await _playlistDao.removeTrackFromPlaylist(playlistId, track.id);
    return (tracks[index], index);
  }

  String getTitle() => state.playlist.title;

  int getPlaylistLength() => _playlist?.tracks.length ?? 0;

  String? getPlaylistCoverArt() {
    if (_playlist != null && _playlist!.tracks.isNotEmpty) {
      return _playlist!.tracks.first.thumbnail.url;
    }
    return '';
  }

  /// Persists a fully reordered track list, replacing the old DB order.
  ///
  /// This is the canonical save from the edit view: it does a clean
  /// delete-then-re-insert so gaps from prior deletions never cause
  /// the position-index mismatch that silently broke the old approach.
  Future<void> updatePlaylist(List<Track> reorderedTracks) async {
    final playlistId = _playlistId;
    if (playlistId == null) return;
    final revision = _loadRevision;
    final fullyLoaded = await ensureAllTracksLoaded();
    if (revision != _loadRevision || isClosed) return;
    final existingTracks = fullyLoaded.tracks;

    if (reorderedTracks.length != existingTracks.length) {
      throw StateError(
        'Refusing to save partial playlist reorder: expected '
        '${existingTracks.length} tracks, got ${reorderedTracks.length}.',
      );
    }

    final expectedIds = existingTracks.map((t) => t.id).toSet();
    final providedIds = reorderedTracks.map((t) => t.id).toSet();
    if (expectedIds.length != providedIds.length ||
        !expectedIds.containsAll(providedIds)) {
      throw StateError(
        'Refusing to save playlist reorder with mismatched track set.',
      );
    }

    await _playlistDao.setPlaylistTracks(playlistId, reorderedTracks,
        expectedTrackIds: expectedIds);
  }

  /// Reorder tracks. [oldIndex] and [newIndex] are 0-based UI positions.
  Future<void> reorderTrack(int oldIndex, int newIndex) async {
    if (_playlist == null || _playlistId == null) return;
    await _playlistDao.reorderTrack(_playlistId!, oldIndex, newIndex);
  }

  /// Returns the name of the currently loaded playlist, or null if none.
  String? get currentPlaylistName => _playlist?.title;

  Future<void> refreshAfterImport() async {
    final key = _openedStorageKey;
    if (key != null && !isClosed) {
      await openPlaylist(key, viewOwner: _viewOwner);
    }
  }

  void detachView(Object owner) {
    if (!identical(owner, _viewOwner)) return;
    _viewOwner = null;
    _openedStorageKey = null;
    _playlist = null;
    unawaited(_stopLoading());
  }

  Future<void>? _stopLoading() {
    _loadRevision++;
    _playlistId = null;
    _pageInFlight = null;
    _refreshInFlight = null;
    _refreshPending = false;
    _latestHeader = null;
    final subscription = _headerSubscription;
    _headerSubscription = null;
    return subscription?.cancel();
  }

  @override
  Future<void> close() async {
    final cancellation = _stopLoading();
    await super.close();
    await cancellation;
  }
}
