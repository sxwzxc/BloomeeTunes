import 'dart:async';
import 'dart:developer';

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/db/dao/download_dao.dart';
import 'package:Bloomee/services/db/global_db.dart';
import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

part 'downloader_state.dart';

/// Lists and manages files downloaded by previous versions of the app.
class DownloaderCubit extends Cubit<DownloaderState> {
  final DownloadDAO _downloadDao;
  StreamSubscription<void>? _subscription;
  Timer? _refreshTimer;
  int _request = 0;

  DownloaderCubit({required DownloadDAO downloadDao})
      : _downloadDao = downloadDao,
        super(const DownloaderState()) {
    unawaited(_watch());
  }

  Future<void> _watch() async {
    try {
      final changes = await _downloadDao.watchDownloads();
      if (isClosed) return;
      _subscription = changes.listen((_) {
        _refreshTimer?.cancel();
        _refreshTimer = Timer(const Duration(milliseconds: 150), () {
          unawaited(refreshDownloadedSongs());
        });
      });
    } catch (error) {
      log('Could not watch saved audio files: $error', name: 'DownloaderCubit');
    }
  }

  Future<void> refreshDownloadedSongs() async {
    final request = ++_request;
    try {
      final tracks = await _downloadDao.getValidDownloadedTracks();
      if (!isClosed && request == _request) {
        emit(DownloaderState(downloaded: List.unmodifiable(tracks)));
      }
    } catch (error) {
      log('Could not load saved audio files: $error', name: 'DownloaderCubit');
    }
  }

  Future<DownloadDB?> getDownloadInfo(Track song) =>
      _downloadDao.getDownloadRecord(song.id);

  Future<void> removeDownload(Track song) async {
    await _downloadDao.removeDownload(song.id);
    await refreshDownloadedSongs();
  }

  @override
  Future<void> close() async {
    _refreshTimer?.cancel();
    await _subscription?.cancel();
    await super.close();
  }
}
