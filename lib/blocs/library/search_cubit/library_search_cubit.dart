import 'dart:async';
import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:Bloomee/core/models/library_search_result.dart';
import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';

part 'library_search_state.dart';

/// Signature for a function that searches tracks by query string.
typedef TrackSearchFn = Future<List<SongSearchResult>> Function(String query);

class LibrarySearchCubit extends Cubit<LibrarySearchState> {
  final TrackSearchFn _searchTracks;

  LibrarySearchCubit({required TrackSearchFn searchTracks})
      : _searchTracks = searchTracks,
        super(LibrarySearchInitial());

  int _request = 0;
  Timer? _debounce;

  void search(String query, LibraryItemsState itemsState) {
    final request = ++_request;
    _debounce?.cancel();
    query = query.trim();

    if (query.isEmpty) {
      emit(LibrarySearchInitial());
      return;
    }

    _debounce = Timer(const Duration(milliseconds: 300),
        () => _performSearch(query, itemsState, request));
  }

  void clearSearch() {
    ++_request;
    _debounce?.cancel();
    emit(LibrarySearchInitial());
  }

  @override
  Future<void> close() {
    _debounce?.cancel();
    return super.close();
  }

  Future<void> _performSearch(
      String query, LibraryItemsState itemsState, int request) async {
    if (isClosed || request != _request) return;
    emit(LibrarySearchLoading());

    try {
      final filteredPlaylists =
          _filterList(itemsState.playlists, query, (p) => p.playlistName);
      final songResults = await _searchTracks(query);

      if (isClosed || request != _request) return;

      emit(LibrarySearchSuccess(
        query: query,
        songResults: songResults,
        filteredPlaylists: filteredPlaylists,
      ));
    } catch (e) {
      if (isClosed || request != _request) return;
      emit(const LibrarySearchError("Failed to search library"));
    }
  }

  List<T> _filterList<T>(
      List<T> list, String query, String Function(T) getName) {
    return list.where((item) {
      return getName(item).toLowerCase().contains(query.toLowerCase());
    }).toList();
  }

}
