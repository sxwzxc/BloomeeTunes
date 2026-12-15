import 'dart:developer';

import 'package:Bloomee/services/local_music_service.dart';
import 'package:Bloomee/src/rust/api/plugin/models.dart';
import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:file_picker/file_picker.dart';

part 'local_music_state.dart';

class LocalMusicCubit extends Cubit<LocalMusicState> {
  final LocalMusicService _service;
  bool _scanInProgress = false;
  bool _editingFolders = false;

  LocalMusicCubit({LocalMusicService? service})
      : _service = service ?? LocalMusicService.create(),
        super(const LocalMusicInitial());

  /// Opening the library only reads the saved index unless the user opted
  /// into a startup scan. An empty index is not a reason to scan on its own.
  Future<void> load({bool atStartup = false}) async {
    if (_scanInProgress) return;
    emit(const LocalMusicLoading());
    try {
      await _refreshLoadedTracks();
      if (atStartup && await _service.getAutoScan()) {
        await scan(requestPermission: false);
      }
    } catch (e, stack) {
      log('load failed: $e\n$stack', name: 'LocalMusicCubit');
      if (!isClosed) emit(LocalMusicError(e.toString()));
    }
  }

  Future<void> scan({bool requestPermission = true}) async {
    if (isClosed || _scanInProgress || _editingFolders) return;
    _scanInProgress = true;
    try {
      if (LocalMusicService.isMobile) {
        final granted = requestPermission
            ? await _service.ensureScanPermission()
            : await _service.hasScanPermission();
        if (!granted) {
          if (requestPermission && !isClosed) {
            emit(const LocalMusicNoPermission());
          }
          return;
        }
      }
      final folders = await _service.getFolders();
      if (isClosed) return;
      emit(LocalMusicScanning(folders: folders));
      final tracks = await _service.scanAndPersist();
      if (!isClosed) emit(LocalMusicLoaded(tracks: tracks, folders: folders));
    } catch (e, stack) {
      log('scan failed: $e\n$stack', name: 'LocalMusicCubit');
      if (!isClosed) emit(LocalMusicError(e.toString()));
    } finally {
      _scanInProgress = false;
    }
  }

  Future<void> addFolderViaPicker({bool excluded = false}) =>
      _editFolders(() async {
        if (!LocalMusicService.supportsFolderPicker) return;
        final result = await FilePicker.platform.getDirectoryPath();
        if (result == null || isClosed) return;
        await _service.addFolder(result, excluded: excluded);
        await _refreshLoadedTracks();
      });

  Future<void> removeFolder(String path, {bool excluded = false}) =>
      _editFolders(() async {
        await _service.removeFolder(path, excluded: excluded);
        await _refreshLoadedTracks();
      });

  Future<void> _editFolders(Future<void> Function() action) async {
    if (_scanInProgress || _editingFolders || isClosed) return;
    _editingFolders = true;
    try {
      await action();
    } catch (error, stack) {
      log('Cannot update scan folders', error: error, stackTrace: stack,
          name: 'LocalMusicCubit');
      if (!isClosed) emit(LocalMusicError(error.toString()));
    } finally {
      _editingFolders = false;
    }
  }

  /// Get the current list of scan folders.
  Future<List<String>> getFolders() => _service.getFolders();
  Future<List<String>> getExcludedFolders() => _service.getExcludedFolders();

  Future<void> resolvePermissionAction() async {
    if (!LocalMusicService.isMobile) {
      await load();
      return;
    }

    final granted =
        await _service.requestPermission(openSettingsIfDenied: true);
    if (granted) {
      await scan();
      return;
    }

    if (!isClosed) emit(const LocalMusicNoPermission());
  }

  /// Delete a track and refresh the loaded list.
  Future<void> deleteTrack(Track track) async {
    await _service.deleteTrack(track);
    await _refreshLoadedTracks();
  }

  Future<List<String>> getUserPlaylistsContainingTrack(String mediaId) {
    return _service.getUserPlaylistsContainingTrack(mediaId);
  }

  /// Refresh without rescanning — just reload from DB.
  Future<void> _refreshLoadedTracks() async {
    final tracks = await _service.getLocalTracks();
    final folders = await _service.getFolders();
    if (!isClosed) emit(LocalMusicLoaded(tracks: tracks, folders: folders));
  }

  Future<bool> shouldConfirmDelete() => _service.shouldConfirmDelete();

  Future<void> setConfirmDelete(bool value) => _service.setConfirmDelete(value);

  Future<bool> getAutoScan() => _service.getAutoScan();

  Future<void> setAutoScan(bool value) => _service.setAutoScan(value);

  Future<String> getLastScan() => _service.getLastScan();

  /// Clean up artwork files not referenced by any track.
  Future<void> cleanOrphanedArtwork() => _service.cleanOrphanedArtwork();
}
