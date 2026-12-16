import 'dart:async';
import 'dart:developer';

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/adapters/track_adapter.dart';
import 'package:Bloomee/core/models/exported.dart' hide Lyrics;
import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:Bloomee/services/db/dao/lyrics_dao.dart';
import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

part 'lyrics_state.dart';

class LyricsCubit extends Cubit<LyricsState> {
  final LyricsDAO _lyricsDao;
  final Future<Lyrics?> Function(Track)? _loadLocalLyrics;
  StreamSubscription? _mediaItemSubscription;

  int _requestSerial = 0;

  LyricsCubit(
    BloomeePlayerCubit playerCubit, {
    required LyricsDAO lyricsDao,
    Future<Lyrics?> Function(Track)? loadLocalLyrics,
  })  : _lyricsDao = lyricsDao,
        _loadLocalLyrics = loadLocalLyrics,
        super(LyricsInitial()) {
    _mediaItemSubscription =
        playerCubit.bloomeePlayer.mediaItem.stream.listen((item) {
      if (item != null) {
        getLyrics(mediaItemToTrack(item));
      }
    });
  }

  bool _isStale(int requestId) => isClosed || requestId != _requestSerial;

  Future<void> getLyrics(Track track) async {
    if (isClosed) return;
    if (state is LyricsLoading && state.track.id == track.id) return;
    if (state.track.id == track.id && state is LyricsLoaded) {
      return;
    }

    final requestId = ++_requestSerial;
    emit(LyricsLoading(track));

    Lyrics? cached;
    try {
      cached = await _lyricsDao.getLyrics(track.id);
    } catch (error) {
      log('Could not read cached lyrics: $error', name: 'LyricsCubit');
    }
    if (_isStale(requestId)) return;

    if (cached != null && cached.mediaID == track.id && cached.hasContent) {
      emit(LyricsLoaded(cached, track));
      log('Lyrics loaded for ID: ${track.id} [Offline]', name: 'LyricsCubit');
      return;
    }

    Lyrics? local;
    try {
      local = await _loadLocalLyrics?.call(track);
    } catch (error) {
      log('Could not read local lyrics: $error', name: 'LyricsCubit');
    }
    if (_isStale(requestId)) return;
    if (local != null && local.mediaID == track.id && local.hasContent) {
      emit(LyricsLoaded(local, track));
      return;
    }
    emit(LyricsError(track));
  }

  Future<void> setLyricsToDB(Lyrics lyrics, String mediaID,
      {int? offset}) async {
    final updated = lyrics.copyWith(mediaID: mediaID, offset: offset);
    await _lyricsDao.putLyrics(updated, offset: offset);
    if (!isClosed && state.track.id == mediaID) {
      // A manual choice wins over any older automatic lookup still in flight.
      ++_requestSerial;
      emit(LyricsLoaded(updated, state.track));
    }
    log('Lyrics updated for ID: ${updated.mediaID} (offset: $offset)',
        name: 'LyricsCubit');
  }

  Future<void> deleteLyricsFromDB(Track track) async {
    await _lyricsDao.removeLyricsById(track.id);
    if (!isClosed && state.track.id == track.id) {
      emit(LyricsInitial());
      unawaited(getLyrics(track));
    }
    log('Lyrics deleted for ID: ${track.id}', name: 'LyricsCubit');
  }

  @override
  Future<void> close() {
    ++_requestSerial;
    _mediaItemSubscription?.cancel();
    return super.close();
  }
}
