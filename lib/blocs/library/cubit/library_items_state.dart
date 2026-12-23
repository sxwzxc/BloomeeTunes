part of 'library_items_cubit.dart';

final class TrackLikeChange {
  const TrackLikeChange(this.mediaId, this.liked);
  final String mediaId;
  final bool liked;
}

sealed class LibraryItemsState extends Equatable {
  final List<PlaylistItemProperties> playlists;
  final TrackLikeChange? likeChange;

  const LibraryItemsState({this.playlists = const [], this.likeChange});

  @override
  List<Object?> get props => [playlists, likeChange];

  LibraryItemsState copyWith({List<PlaylistItemProperties>? playlists, TrackLikeChange? likeChange}) {
    return LibraryItemsLoaded(
      playlists: playlists ?? this.playlists,
      likeChange: likeChange ?? this.likeChange,
    );
  }
}

/// Library is being loaded for the first time.
final class LibraryItemsLoading extends LibraryItemsState {}

/// Data successfully loaded.
final class LibraryItemsLoaded extends LibraryItemsState {
  const LibraryItemsLoaded({required super.playlists, super.likeChange});
}

/// Error during data fetch.
final class LibraryItemsError extends LibraryItemsState {
  final String message;
  const LibraryItemsError(this.message);

  @override
  List<Object?> get props => [message];
}

/// View-model for a single playlist row in the library list.
///
/// Uses domain [PlaylistType] — never DB types.
class PlaylistItemProperties extends Equatable {
  final String playlistName;
  final String storageKey;
  final String? coverImgUrl;
  final String? subTitle;
  final int? trackCount;
  final PlaylistType type;
  final bool isPinned;
  final int sortOrder;
  final int playlistId;

  const PlaylistItemProperties({
    required this.playlistName,
    required this.storageKey,
    this.coverImgUrl,
    this.subTitle,
    this.trackCount,
    this.type = PlaylistType.userPlaylist,
    this.isPinned = false,
    this.sortOrder = 0,
    this.playlistId = 0,
  });

  @override
  List<Object?> get props => [
        playlistName,
        storageKey,
        coverImgUrl,
        subTitle,
        trackCount,
        type,
        isPinned,
        sortOrder,
        playlistId
      ];
}
