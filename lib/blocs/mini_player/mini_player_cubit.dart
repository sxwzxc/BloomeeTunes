// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'dart:async';
import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/exported.dart';

// ─── State ───────────────────────────────────────────────────────────────────

/// Visibility & playback state for the mini-player.
///
/// Intentionally simple — only 2 concrete states instead of 7.
/// The widget reads [isVisible], [isPlaying], and [isLoading] to decide layout.
class MiniPlayerState extends Equatable {
  /// The current track metadata. null → nothing loaded yet.
  final Track? track;

  /// Whether audio is actively playing.
  final bool isPlaying;

  /// Whether the engine is loading or buffering (show spinner).
  final bool isLoading;

  /// Whether the player is resolving the media URL (before engine loads).
  final bool isResolving;

  /// Whether the track has finished (show replay icon).
  final bool isCompleted;

  /// Whether the engine is in an error state.
  final bool hasError;

  const MiniPlayerState({
    this.track,
    this.isPlaying = false,
    this.isLoading = false,
    this.isResolving = false,
    this.isCompleted = false,
    this.hasError = false,
  });

  /// Mini player is visible whenever there's a track to show.
  bool get isVisible => track != null && track!.id != 'Null';

  const MiniPlayerState.hidden()
      : track = null,
        isPlaying = false,
        isLoading = false,
        isResolving = false,
        isCompleted = false,
        hasError = false;

  MiniPlayerState copyWith({
    Track? track,
    bool? isPlaying,
    bool? isLoading,
    bool? isResolving,
    bool? isCompleted,
    bool? hasError,
  }) {
    return MiniPlayerState(
      track: track ?? this.track,
      isPlaying: isPlaying ?? this.isPlaying,
      isLoading: isLoading ?? this.isLoading,
      isResolving: isResolving ?? this.isResolving,
      isCompleted: isCompleted ?? this.isCompleted,
      hasError: hasError ?? this.hasError,
    );
  }

  @override
  List<Object?> get props => [
        track == null ? null : _trackIdentity(track!),
        isPlaying,
        isLoading,
        isResolving,
        isCompleted,
        hasError,
      ];
}

String _trackIdentity(Track track) => [
      track.id,
      track.title,
      track.artists.map((artist) => '${artist.id}:${artist.name}').join('|'),
      track.album?.id ?? '',
      track.album?.title ?? '',
      track.durationMs?.toString() ?? '',
      track.thumbnail.url,
      track.thumbnail.urlLow ?? '',
      track.thumbnail.urlHigh ?? '',
      track.isExplicit,
    ].join('\u001f');

// ─── Cubit ───────────────────────────────────────────────────────────────────

/// Drives the mini-player widget.
///
/// Design principles:
/// - **Show instantly**: As soon as [mediaItem] emits a non-null track, the
///   mini-player appears — even if the engine is still loading. This gives
///   the user immediate feedback that their tap registered.
/// - **Survive resizes**: No animations or conditions based on screen size.
///   Visibility is purely data-driven ([isVisible]).
/// - **Minimal state machine**: One [MiniPlayerState] with boolean flags
///   instead of a sealed class hierarchy with 5+ subtypes.
class MiniPlayerCubit extends Cubit<MiniPlayerState> {
  final BloomeePlayerCubit _playerCubit;
  StreamSubscription? _sub;

  MiniPlayerCubit({required BloomeePlayerCubit playerCubit})
      : _playerCubit = playerCubit,
        super(const MiniPlayerState.hidden()) {
    _listen();
  }

  void _listen() {
    _sub = _playerCubit.playbackUiSnapshot
        .distinct((previous, next) =>
            previous.trackKey == next.trackKey &&
            previous.engineState == next.engineState &&
            previous.isPlaying == next.isPlaying &&
            previous.isResolving == next.isResolving)
        .listen((snapshot) {
      final track = snapshot.track;
      if (track == null || track.id == 'Null') {
        if (state.isVisible) emit(const MiniPlayerState.hidden());
        return;
      }

      emit(MiniPlayerState(
        track: track,
        isPlaying: snapshot.isPlaying,
        isLoading: snapshot.isLoading,
        isResolving: snapshot.isResolving,
        isCompleted: snapshot.isCompleted,
        hasError: snapshot.hasError,
      ));
    });
  }

  @override
  Future<void> close() {
    _sub?.cancel();
    return super.close();
  }
}
