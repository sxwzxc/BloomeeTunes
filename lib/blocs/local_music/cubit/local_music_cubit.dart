import 'dart:async';
import 'dart:developer';
import 'dart:io';

import 'package:Bloomee/services/ios_music_library.dart';
import 'package:Bloomee/services/local_music_service.dart';
import 'package:Bloomee/src/rust/api/plugin/models.dart';
import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';

part 'local_music_state.dart';

class LocalMusicCubit extends Cubit<LocalMusicState> {
  final LocalMusicService _service;
  Completer<void>? _activeScan;
  bool _editingFolders = false;
  AppLifecycleListener? _lifecycle;
  Timer? _refreshTimer;
  IosMusicScanReport get _iosReport =>
      Platform.isIOS ? _service.iosReport : const IosMusicScanReport();

  LocalMusicCubit({LocalMusicService? service})
      : _service = service ?? LocalMusicService.create(),
        super(const LocalMusicInitial()) {
    if (Platform.isIOS) {
      _lifecycle = AppLifecycleListener(
        onResume: () {
          unawaited(_refreshIos());
          _startRefreshTimer();
        },
        onInactive: () => _refreshTimer?.cancel(),
      );
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _startRefreshTimer();
      }
    }
  }

  void _startRefreshTimer() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(_refreshIos());
    });
  }

  Future<void> _refreshIos() async {
    try {
      if (!isClosed && !_editingFolders && await _service.getAutoScan()) {
        await scan(requestPermission: false, quiet: true);
      }
    } catch (error) {
      log('Could not refresh iOS music', name: 'LocalMusicCubit', error: error);
    }
  }

  @override
  Future<void> close() {
    _lifecycle?.dispose();
    _refreshTimer?.cancel();
    return super.close();
  }

  /// Opening the library only reads the saved index unless the user opted
  /// into a startup scan. An empty index is not a reason to scan on its own.
  Future<void> load({bool atStartup = false}) async {
    if (_activeScan != null || _editingFolders) return;
    emit(const LocalMusicLoading());
    try {
      if (Platform.isIOS) await _service.restoreIosStatus();
      await _refreshLoadedTracks();
      if (atStartup && await _service.getAutoScan()) {
        await scan(requestPermission: false);
      }
    } catch (e, stack) {
      log('load failed: $e\n$stack', name: 'LocalMusicCubit');
      if (!isClosed) emit(LocalMusicError(e.toString()));
    }
  }

  Future<void> scan({bool requestPermission = true, bool quiet = false}) async {
    if (isClosed || _editingFolders) return;
    final previous = state;
    final active = _activeScan;
    if (active != null) {
      if (!quiet && previous is LocalMusicLoaded) {
        emit(LocalMusicScanning(folders: previous.folders));
      }
      return active.future;
    }
    final completion = _activeScan = Completer<void>();
    try {
      if (LocalMusicService.isMobile) {
        final granted = requestPermission
            ? await _service.ensureScanPermission()
            : await _service.hasScanPermission();
        if (!granted) {
          if (!isClosed) {
            if (requestPermission) {
              emit(const LocalMusicNoPermission());
            } else if (state is LocalMusicScanning) {
              emit(previous);
            }
          }
          return;
        }
      }
      final folders = await _service.getFolders();
      if (isClosed) return;
      if (!quiet) emit(LocalMusicScanning(folders: folders));
      final tracks = await _service.scanAndPersist();
      if (!isClosed) {
        emit(LocalMusicLoaded(
            tracks: tracks, folders: folders, iosReport: _iosReport));
      }
    } catch (e, stack) {
      log('scan failed: $e\n$stack', name: 'LocalMusicCubit');
      if (!isClosed && (!quiet || state is LocalMusicScanning)) {
        emit(LocalMusicError(e.toString()));
      }
    } finally {
      _activeScan = null;
      completion.complete();
    }
  }

  Future<void> addFolderViaPicker({bool excluded = false}) =>
      _editFolders(() async {
        if (!LocalMusicService.supportsFolderPicker) return;
        if (Platform.isIOS) {
          if (!excluded) await _pickIosFolder();
          return;
        }
        final result = await FilePicker.platform.getDirectoryPath();
        if (result == null || isClosed) return;
        await _service.addFolder(result, excluded: excluded);
        await _refreshLoadedTracks();
      });

  Future<void> _pickIosFolder([String? replacing]) async {
    final picked =
        await IosMusicLibrary.channel.invokeMapMethod<String, Object?>(
      'linkFolder',
      {if (replacing != null) 'id': IosMusicLibrary.folderId(replacing)},
    );
    if (picked != null) await _rescanIos();
  }

  Future<void> relinkIosFolder(String folder) =>
      _editFolders(() => _pickIosFolder(folder));

  Future<Map<String, int>?> importIos({required bool folder}) =>
      _importIos(folder ? 'importFolder' : 'importFiles');

  Future<Map<String, int>?> importIosInbox() => _importIos('importInbox');

  Future<Map<String, int>?> _importIos(String method) async {
    Map<String, int>? counts;
    await _editFolders(() async {
      counts =
          await IosMusicLibrary.channel.invokeMapMethod<String, int>(method);
      if ((counts?['imported'] ?? 0) > 0 || (counts?['duplicate'] ?? 0) > 0) {
        await _rescanIos();
      }
    });
    return counts;
  }

  Future<String?> setIosSystemLibrary(bool enabled) async {
    String? result;
    await _editFolders(() async {
      result = await IosMusicLibrary.channel.invokeMethod<String>(
        'setSystemLibrary',
        {'enabled': enabled},
      );
      await _rescanIos();
    });
    return result;
  }

  Future<void> _rescanIos() async {
    final folders = await _service.getFolders();
    if (isClosed) return;
    emit(LocalMusicScanning(folders: folders));
    final tracks = await _service.scanAndPersist();
    if (!isClosed) {
      emit(LocalMusicLoaded(
          tracks: tracks, folders: folders, iosReport: _iosReport));
    }
  }

  Future<void> removeFolder(String path, {bool excluded = false}) =>
      _editFolders(() async {
        await _service.removeFolder(path, excluded: excluded);
        await _refreshLoadedTracks();
      });

  Future<void> _editFolders(Future<void> Function() action) async {
    if (_editingFolders || isClosed) return;
    _editingFolders = true;
    try {
      // A quiet refresh leaves the picker controls visible. Queue the first
      // user action instead of dropping its tap or overlapping index writes.
      final scan = _activeScan;
      if (scan != null) await scan.future;
      if (isClosed) return;
      await action();
    } catch (error, stack) {
      log('Cannot update scan folders',
          error: error, stackTrace: stack, name: 'LocalMusicCubit');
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
    if (!isClosed) {
      emit(LocalMusicLoaded(
          tracks: tracks, folders: folders, iosReport: _iosReport));
    }
  }

  Future<bool> shouldConfirmDelete() => _service.shouldConfirmDelete();

  Future<void> setConfirmDelete(bool value) => _service.setConfirmDelete(value);

  Future<bool> getAutoScan() => _service.getAutoScan();

  Future<void> setAutoScan(bool value) => _service.setAutoScan(value);

  Future<String> getLastScan() => _service.getLastScan();

  /// Clean up artwork files not referenced by any track.
  Future<void> cleanOrphanedArtwork() => _service.cleanOrphanedArtwork();
}
