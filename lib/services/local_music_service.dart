import 'package:Bloomee/services/download/download_storage.dart';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/backup/serial_executor.dart';
import 'package:Bloomee/services/db/dao/download_dao.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/db/global_db.dart';
import 'package:Bloomee/services/ios_music_library.dart';
import 'package:Bloomee/services/local_music_scan_scope.dart';
import 'package:Bloomee/services/library_tools/library_query.dart';
import 'package:Bloomee/services/library_tools/local_song_order.dart';
import 'package:Bloomee/services/file_tools/windows_file_tools.dart';
import 'package:Bloomee/src/rust/api/local_music.dart';
import 'package:Bloomee/src/rust/api/plugin/models.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show ValueNotifier, visibleForTesting;
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';

class LocalMusicService {
  final DownloadDAO _downloadDao;
  final PlaylistDAO _playlistDao;
  final SettingsDAO _settingsDao;
  final _desktopWrites = SerialExecutor();
  final _orderWrites = SerialExecutor();
  static const _songOrderKey = 'localSongOrder';
  static const _iosVersionsKey = 'iosMusicContentVersions';
  final _tags = <String, ({DateTime? modified, int? year, String genre})>{};
  final desktopScanProgress = ValueNotifier<int>(0);
  int _scanCancellation = 0;

  /// Android discovers shared audio via MediaStore.
  /// iOS uses explicit imports, bookmarks, and the optional system library.
  static bool get isMobile => Platform.isAndroid;
  static bool get supportsFolderPicker => true;
  static bool get supportsExcludedFolders => !Platform.isIOS;
  static const _iosRemovedReferences = 'iosMusicRemovedReferences';
  static const _manualRecordings = 'desktopImportedRecordings';
  static const _hiddenRecordings = 'desktopHiddenRecordings';
  static const _watchFolders = 'windowsWatchMusicFolders';
  static const _desktopArtworkRevision = 'desktopLocalArtworkRevision';
  static const desktopAudioExtensions = [
    'mp3', 'flac', 'm4a', 'ogg', 'opus', 'wav', 'aac', 'aiff', 'wv', 'ape',
    'mpc', 'oga', 'spx', 'wma', 'webm',
  ];
  static const windowsShell = MethodChannel('ls.bloomee/windows');

  Future<bool> getWatchDesktopFolders() async =>
      await _settingsDao.getSettingBool(_watchFolders) ?? false;

  Future<void> setWatchDesktopFolders(bool enabled) => _settingsDao.putSettingBool(_watchFolders, enabled);
  void cancelDesktopScan() => ++_scanCancellation;
  IosMusicScanReport iosReport = const IosMusicScanReport();
  static const _audioIndex = MethodChannel('ls.bloomee/local_music');
  static Future<String?> pickAndroidFolder() =>
      const MethodChannel('ls.bloomee/local_music_folders')
          .invokeMethod<String>('pick');
  static const PermissionRequestOption _audioPermissionRequest =
      PermissionRequestOption(
    androidPermission: AndroidPermission(
      type: RequestType.audio,
      mediaLocation: false,
    ),
  );
  static const Set<String> _builtInPlaylistNames = {
    SettingKeys.localMusicPlaylist,
    SettingKeys.downloadPlaylist,
    SettingKeys.recentlyPlayedPlaylist,
    PlaylistDAO.likedPlaylist,
  };

  static bool supportsPhotoManagerThumbnail(AssetType type) {
    return type == AssetType.image || type == AssetType.video;
  }

  LocalMusicService({
    required DownloadDAO downloadDao,
    required PlaylistDAO playlistDao,
    required SettingsDAO settingsDao,
  })  : _downloadDao = downloadDao,
        _playlistDao = playlistDao,
        _settingsDao = settingsDao;

  factory LocalMusicService.create() {
    final trackDao = TrackDAO(DBProvider.db);
    final playlistDao = PlaylistDAO(DBProvider.db, trackDao);
    return LocalMusicService(
      downloadDao: DownloadDAO(DBProvider.db, trackDao, playlistDao),
      playlistDao: playlistDao,
      settingsDao: SettingsDAO(DBProvider.db),
    );
  }

  // ── Permissions ────────────────────────────────────────────────────────────

  /// Request the permissions needed to access audio files on this platform.
  /// Returns `true` if access is granted (desktop always returns true).
  Future<PermissionState> getPermissionState() async {
    if (!isMobile) return PermissionState.authorized;
    return PhotoManager.getPermissionState(
      requestOption: _audioPermissionRequest,
    );
  }

  Future<bool> requestPermission({bool openSettingsIfDenied = false}) async {
    if (!isMobile) return true;

    var permissionState = await getPermissionState();
    if (!permissionState.hasAccess) {
      permissionState = await PhotoManager.requestPermissionExtend(
        requestOption: _audioPermissionRequest,
      );
    }

    if (!permissionState.hasAccess && openSettingsIfDenied) {
      await PhotoManager.openSetting();
    }

    return permissionState.hasAccess;
  }

  Future<void> openPermissionSettings() async {
    if (!isMobile) return;
    await PhotoManager.openSetting();
  }

  Future<bool> ensureScanPermission() async {
    if (await hasScanPermission()) return true;
    return requestPermission();
  }

  Future<bool> hasScanPermission() async =>
      (await getPermissionState()).hasAccess;

  // ── Scanning ────────────────────────────────────────────────────────────────

  Future<List<Track>> scanAndPersist() async {
    final cancellation = _scanCancellation;
    if (Platform.isIOS) {
      await scanIos();
    } else {
      final scope = LocalMusicScanScope(
        included: await getFolders(),
        excluded: await getExcludedFolders(),
      );
      if (isMobile) {
        await _scanMobile(scope);
      } else {
        await _desktopWrites.run(() => _scanDesktop(scope, cancellation));
      }
    }
    if (cancellation == _scanCancellation) {
      await _settingsDao.putSettingStr(SettingKeys.localMusicLastScan, DateTime.now().toIso8601String());
    }
    return getLocalTracks();
  }

  Future<Set<String>> _iosHidden() async =>
      (await _loadFolders(_iosRemovedReferences) ?? []).toSet();

  Future<void> restoreIosStatus() async {
    final state =
        await IosMusicLibrary.channel.invokeMethod<String>('systemState');
    if (state != null && state != iosReport.system) {
      iosReport =
          IosMusicScanReport(system: state, unavailable: iosReport.unavailable);
    }
  }

  @visibleForTesting
  Future<void> scanIos() async {
    final response =
        await IosMusicLibrary.channel.invokeMapMethod<String, Object?>('scan');
    if (response == null) return;
    final complete = Set<String>.from(response['complete'] as List);
    final unavailable = List<String>.from(response['unavailable'] as List);
    final system = response['system'] as String;
    iosReport = IosMusicScanReport(
      unavailable: unavailable,
      system: system,
      cloud: response['cloud'] as int,
      protectedItems: response['protected'] as int,
      unreadable: response['unreadable'] as int,
    );

    final covers = await _getCoverCacheDir();
    final playlistId =
        await _playlistDao.ensurePlaylist(SettingKeys.localMusicPlaylist);
    final existing = {for (final track in await getLocalTracks()) track.id: track};
    final seen = <String>{};
    final pending = <Track>[];
    final hidden = await _iosHidden();
    final versions = <String, String>{};
    try {
      versions.addAll(Map<String, String>.from(jsonDecode(
        await _settingsDao.getSettingStr(_iosVersionsKey) ?? '{}',
      ) as Map));
    } on FormatException {
      // Re-read file metadata if the optional version index cannot be decoded.
    } on TypeError {
      // A malformed old settings row must not prevent a library refresh.
    }
    for (final row in (response['entries'] as List).cast<Map>()) {
      final kind = IosMusicKind.values.byName(row['kind'] as String);
      final path = List<String>.from(row['path'] as List);
      if (kind == IosMusicKind.folder) path.insert(0, row['source'] as String);
      final reference = IosMusicReference(kind, path);
      final id = reference.mediaId;
      if (IosMusicReference.fromMediaId(id) == null || hidden.contains(id)) {
        continue;
      }
      seen.add(id);
      final version = 'art-v2:${row['size']}:${row['mtime']}:${row['directoryMtime']}';
      final previous = existing[id];
      if (kind != IosMusicKind.system &&
          previous != null &&
          (row['offline'] == true ||
              (versions[id] == version &&
                  (previous.thumbnail.url.isEmpty ||
                      await File(previous.thumbnail.url).exists())))) {
        continue;
      }

      final title = row['title'] as String;
      final artist = row['artist'] as String?;
      final album = row['album'] as String?;
      final artists = [
        if (artist != null && artist.isNotEmpty)
          ArtistSummary(id: '', name: artist)
      ];
      var track = Track(
        id: id,
        title: title.isEmpty ? path.last : title,
        artists: artists,
        album: album == null || album.isEmpty
            ? null
            : AlbumSummary(id: '', title: album, artists: artists),
        durationMs:
            row['duration'] is int ? BigInt.from(row['duration'] as int) : null,
        thumbnail: const Artwork(url: '', layout: ImageLayout.square),
        isExplicit: false,
      );
      if (kind != IosMusicKind.system && row['offline'] != true) {
        try {
          final metadataRead = await IosMusicLibrary.withMetadataAccess(
            reference,
            (access) async {
              LocalTrackMeta? meta;
              try {
                meta = await readAudioMetadata(
                    filePath: access.uri.toFilePath(), coverCacheDir: covers);
              } catch (error) {
                log('Could not read iOS audio tags',
                    name: 'LocalMusicService', error: error);
              }
              final artPath = meta?.coverArtPath ??
                  await _cacheIosArtwork(access, covers);
              if (meta != null) {
                track = _metaToTrack(meta, id, artPath);
              } else if (artPath != null) {
                final original = previous ?? track;
                track = Track(
                  id: id,
                  title: original.title,
                  artists: original.artists,
                  album: original.album,
                  durationMs: original.durationMs,
                  isExplicit: original.isExplicit,
                  url: original.url,
                  lyrics: original.lyrics,
                  thumbnail: Artwork(url: artPath, urlLow: artPath,
                      layout: ImageLayout.square),
                );
              }
              return meta != null || artPath != null;
            },
          );
          if (metadataRead) {
            versions[id] = version;
          } else if (previous != null) {
            continue;
          }
        } catch (error) {
          log('Could not read iOS track metadata',
              name: 'LocalMusicService', error: error);
          if (previous != null) continue;
        }
      }
      pending.add(track);
    }

    // Reuse downloaded tracks and their existing IDs, never index them as copies.
    final downloads =
        await _playlistDao.loadPlaylist(DownloadDAO.downloadsPlaylistName);
    for (final track in downloads.tracks) {
      if (hidden.contains(track.id)) continue;
      final record = await _downloadDao.getDownloadRecord(track.id);
      if (record == null) continue;
      seen.add(track.id);
      if (!existing.containsKey(track.id)) {
        pending.add(track);
      }
    }
    if (pending.isNotEmpty) {
      await _playlistDao.addTracksToPlaylist(playlistId, pending);
    }
    for (final id in existing.keys.where((id) => !seen.contains(id))) {
      final reference = IosMusicReference.fromMediaId(id);
      if (reference != null && complete.contains(reference.source)) {
        await _playlistDao.removeTrackFromPlaylist(playlistId, id);
        versions.remove(id);
      }
    }
    await _settingsDao.putSettingStr(
        _iosVersionsKey, jsonEncode(versions));
  }

  Future<String?> _cacheIosArtwork(IosMusicFileAccess access, String covers) async {
    try {
      final bytes = await access.readArtwork();
      return await _cacheArtworkBytes(bytes, covers);
    } catch (error) {
      log('Could not read iOS artwork', name: 'LocalMusicService', error: error);
      return null;
    }
  }

  Future<String?> _cacheAndroidArtwork(String id, String covers) async {
    try {
      final bytes = await _audioIndex.invokeMethod<Uint8List>(
          'readAlbumArtwork', {'id': id});
      return await _cacheArtworkBytes(bytes, covers);
    } catch (error) {
      log('Could not read Android artwork', name: 'LocalMusicService', error: error);
      return null;
    }
  }

  static Future<String?> _cacheArtworkBytes(List<int>? bytes, String covers) async {
    if (bytes == null || bytes.isEmpty) return null;
    final file = File(p.join(covers, '${sha256.convert(bytes)}.jpg'));
    if (!await file.exists()) {
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
    }
    return file.path;
  }

  /// Android: MediaStore enumeration via photo_manager → Lofty metadata.
  Future<void> _scanMobile(LocalMusicScanScope scope) async {
    final albums = await PhotoManager.getAssetPathList(
      type: RequestType.audio,
      onlyAll: true,
      // Pre-Android 10 MediaStore appends LIMIT to sortOrder. An empty
      // order produces invalid SQL ("ORDER BY LIMIT ...") on those devices.
      filterOption: FilterOptionGroup(orders: const [OrderOption()]),
    );
    if (albums.isEmpty) return;

    final album = albums.first;
    final count = await album.assetCountAsync;

    final coverCacheDir = await _getCoverCacheDir();
    final playlistId =
        await _playlistDao.ensurePlaylist(SettingKeys.localMusicPlaylist);

    final scannedMediaIds = <String>{};
    const pageSize = 200;

    for (int start = 0; start < count; start += pageSize) {
      final end = (start + pageSize).clamp(0, count);
      final assets = await album.getAssetListRange(start: start, end: end);

      final paths = scope.hasRules && assets.isNotEmpty
          ? await _audioIndex.invokeMapMethod<String, String>(
              'indexedPaths', {'ids': assets.map((a) => a.id).toList()})
          : null;
      for (final asset in assets) {
        if (scope.hasRules) {
          final original = paths?[asset.id];
          if (original == null || !scope.includesFile(original)) continue;
        }
        final mediaId = buildMobileLocalMediaId(asset.id);
        scannedMediaIds.add(mediaId);

        try {
          final file = await asset.file;
          if (file == null) continue;
          final filePath = file.path;
          final meta = await readAudioMetadata(
            filePath: filePath,
            coverCacheDir: coverCacheDir,
          );

          String? artPath = meta.coverArtPath;
          artPath ??= await _cacheAndroidArtwork(asset.id, coverCacheDir);
          artPath ??= await _cacheMobileThumbnail(
            asset: asset,
            coverCacheDir: coverCacheDir,
          );

          final track = _metaToTrack(meta, mediaId, artPath);

          await _downloadDao.putDownloadRecord(
            fileName: p.basename(filePath),
            filePath: p.dirname(filePath),
            track: track,
            lastDownloaded: (asset.modifiedDateSecond ?? 0) > 0
                ? asset.modifiedDateTime
                : _fileLastModified(filePath),
          );
          await _playlistDao.addTrackToPlaylist(playlistId, track);
        } catch (e) {
          log('Skipping MediaStore asset ${asset.id}: $e',
              name: 'LocalMusicService');
        }
      }
    }

    await _reconcileCatalog(playlistId, scannedMediaIds);
  }

  /// Desktop: configured folders → Rust/Lofty metadata.
  Future<void> _scanDesktop(LocalMusicScanScope scope, int cancellation) async {
    desktopScanProgress.value = 0;
    bool cancelled() => cancellation != _scanCancellation;
    if (cancelled()) return;
    var incomplete = false;
    final refreshArtwork = await _settingsDao.getSettingStr(_desktopArtworkRevision) != '2';
    final tracks = await _indexDesktop(
      _walkScanFolders(scope, onError: () => incomplete = true),
      refreshArtwork: refreshArtwork,
      cancelled: cancelled,
      onScanned: (count) => desktopScanProgress.value = count,
    );
    // Disconnected drives or unreadable folders are not deletions.
    if (incomplete || cancelled()) return;
    final playlistId =
        await _playlistDao.ensurePlaylist(SettingKeys.localMusicPlaylist);
    await _reconcileCatalog(playlistId, {
      ...await _readRecordingIds(_manualRecordings),
      ...tracks.map((track) => track.id),
    });
    if (refreshArtwork) await _settingsDao.putSettingStr(_desktopArtworkRevision, '2');
  }

  Future<List<Track>> importDesktopFiles(List<String> paths) =>
      _desktopWrites.run(() async {
        if (Platform.isAndroid || Platform.isIOS) return [];
        final tracks = await _indexDesktop(_selectedPaths(paths), explicit: true);
        if (tracks.isNotEmpty) {
          final ids = tracks.map((track) => track.id).toSet();
          await _saveRecordingIds(_manualRecordings,
              {...await _readRecordingIds(_manualRecordings), ...ids});
          final hidden = await _readRecordingIds(_hiddenRecordings);
          if (hidden.any(ids.contains)) {
            await _saveRecordingIds(_hiddenRecordings, hidden..removeAll(ids));
          }
        }
        return tracks;
      });

  Future<void> hideDesktopTrack(Track track) => _desktopWrites.run(() async {
        if (!isLocalMediaId(track.id)) return;
        await _saveRecordingIds(
            _hiddenRecordings, {...await _readRecordingIds(_hiddenRecordings), track.id});
        final playlist = await _playlistDao.getPlaylistByName(SettingKeys.localMusicPlaylist);
        if (playlist != null) await _playlistDao.removeTrackFromPlaylist(playlist.id, track.id);
      });

  Future<void> relinkDesktopTrack(Track track, String newPath) =>
      _desktopWrites.run(() => _relinkDesktopTrack(track, newPath));

  Future<void> _relinkDesktopTrack(Track track, String newPath,
      {bool remember = true}) async {
        if (!isLocalMediaId(track.id)) throw ArgumentError.value(track.id);
        final path = p.normalize(p.absolute(newPath));
        final key = _pathKey(path);
        final mappings = await _downloadDao.localMappings();
        if (mappings.any((row) => row.mediaId != track.id &&
            _pathKey(p.join(row.filePath, row.fileName)) == key)) {
          throw StateError('The selected file already belongs to another recording');
        }
        final stat = await File(path).stat();
        if (stat.type != FileSystemEntityType.file) {
          throw const FileSystemException('Choose a supported audio file');
        }
        final meta = await scanAudioFiles(directories: [path],
            coverCacheDir: await _getCoverCacheDir());
        if (meta.length != 1) {
          throw const FileSystemException('Choose a supported audio file');
        }
        await _downloadDao.putDownloadRecord(
          fileName: p.basename(path), filePath: p.dirname(path),
          track: _metaToTrack(meta.single, track.id, meta.single.coverArtPath),
          lastDownloaded: stat.modified,
        );
        _tags[key] = (modified: stat.modified, year: meta.single.year, genre: meta.single.genre ?? '');
        if (remember) await _saveRecordingIds(_manualRecordings,
            {...await _readRecordingIds(_manualRecordings), track.id});
  }

  Future<void> renameDesktopTrack(Track track, String name) => _desktopWrites.run(() async {
    if (!Platform.isWindows || !isLocalMediaId(track.id)) throw UnsupportedError('Local audio only');
    final source = await desktopPath(track.id);
    if (source == null) throw const FileSystemException('The local file is unavailable');
    final target = WindowsFileTools.renameTarget(source, name);
    if (p.equals(source, target)) return;
    WindowsFileTools.moveWithoutReplacing(source, target);
    try {
      await _relinkDesktopTrack(track, target, remember: false);
    } catch (_) {
      WindowsFileTools.moveWithoutReplacing(target, source);
      rethrow;
    }
  });

  Future<void> updateDesktopTags(Track track, Map<String, String> changes) => _desktopWrites.run(() async {
    if (!isLocalMediaId(track.id)) throw UnsupportedError('Local audio only');
    final path = await desktopPath(track.id);
    if (path == null) throw const FileSystemException('The local file is unavailable');
    await WindowsFileTools.updateTags(path, changes);
    await _relinkDesktopTrack(track, path, remember: false);
  });

  Future<String?> desktopPath(String id) async {
    final row = await _downloadDao.getDownloadRecord(id);
    if (row == null || DownloadStorage.isDocument(row.filePath)) return null;
    return p.join(row.filePath, row.fileName);
  }

  Future<List<String>> desktopPaths(Iterable<String> ids) async {
    final mappings = {for (final record in await _downloadDao.localMappings())
      record.mediaId: p.join(record.filePath, record.fileName)};
    final paths = <String>[];
    for (final id in ids) {
      final path = mappings[id];
      if (path != null && await File(path).exists()) paths.add(path);
    }
    return paths;
  }

  Future<List<LibrarySong>> desktopSongs(List<Track> tracks, {bool readTags = false}) async {
    final recordings = {for (final row in await _downloadDao.localMappings()) row.mediaId: row};
    if (readTags) {
      final coverCacheDir = await _getCoverCacheDir();
      final paths = <String>[];
      final revisions = <String, DateTime?>{};
      Future<void> load() async {
        if (paths.isEmpty) return;
        for (final meta in await scanAudioFiles(directories: paths, coverCacheDir: coverCacheDir)) {
          final key = _pathKey(meta.filePath);
          _tags[key] = (modified: revisions[key], year: meta.year, genre: meta.genre ?? '');
        }
        paths.clear();
        revisions.clear();
      }
      for (final track in tracks) {
        final row = recordings[track.id];
        if (row == null) continue;
        final path = p.join(row.filePath, row.fileName);
        final key = _pathKey(path);
        if (_tags[key]?.modified == row.lastDownloaded && _tags.containsKey(key)) continue;
        if (!await File(path).exists()) continue;
        revisions[key] = row.lastDownloaded;
        paths.add(path);
        if (paths.length == 128) await load();
      }
      await load();
    }
    return [for (final track in tracks) _librarySong(track, recordings[track.id])];
  }

  LibrarySong _librarySong(Track track, DownloadDB? row) {
    if (row == null) return LibrarySong(track, '');
    final path = p.join(row.filePath, row.fileName);
    final tags = _tags[_pathKey(path)];
    return LibrarySong(track, path, year: tags?.year, genre: tags?.genre ?? '',
        inspected: tags != null);
  }

  static String _pathKey(String path) =>
      Platform.isWindows ? p.normalize(path).toLowerCase() : p.normalize(path);

  Future<Set<String>> _readRecordingIds(String key) async {
    final raw = await _settingsDao.getSettingStr(key);
    if (raw == null) return {};
    try {
      final ids = jsonDecode(raw);
      if (ids is List) return ids.whereType<String>().where(isLocalMediaId).toSet();
    } on FormatException { /* Ignore an invalid device-only preference. */ }
    return {};
  }

  Future<void> _saveRecordingIds(String key, Set<String> ids) =>
      _settingsDao.putSettingStr(key, jsonEncode(ids.toList()));

  Stream<String> _selectedPaths(List<String> paths) async* {
    for (final input in paths) {
      final path = p.normalize(p.absolute(input));
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type == FileSystemEntityType.directory) {
        yield* _walkScanFolders(LocalMusicScanScope(
            included: [path], excluded: await getExcludedFolders()));
      } else if (type == FileSystemEntityType.file) {
        yield path;
      }
    }
  }

  Future<List<Track>> _indexDesktop(Stream<String> paths, {bool explicit = false,
      bool refreshArtwork = false,
      bool Function()? cancelled, void Function(int)? onScanned}) async {
    final hidden = explicit ? <String>{} : await _readRecordingIds(_hiddenRecordings);
    final existing = {for (final track in await getLocalTracks()) track.id: track};
    final mappings = await _downloadDao.localMappings();
    final byPath = {for (final row in mappings)
      _pathKey(p.join(row.filePath, row.fileName)): row};
    final reserved = mappings.map((row) => row.mediaId).toSet();
    final playlist = await _playlistDao.ensurePlaylist(SettingKeys.localMusicPlaylist);
    final covers = await _getCoverCacheDir();
    final seen = <String>{};
    final ordered = <String, Track?>{};
    final batch = <String, ({String path, String id, DateTime modified})>{};

    Future<void> writeBatch() async {
      if (batch.isEmpty) return;
      final metas = await scanAudioFiles(
          directories: batch.values.map((row) => row.path).toList(), coverCacheDir: covers);
      if (cancelled?.call() == true) return;
      final rows = <LocalRecording>[];
      for (final meta in metas) {
        final row = batch[_pathKey(meta.filePath)];
        if (row == null) continue;
        final track = _metaToTrack(meta, row.id, meta.coverArtPath);
        _tags[_pathKey(row.path)] = (modified: row.modified, year: meta.year, genre: meta.genre ?? '');
        ordered[row.id] = track;
        rows.add((track: track, path: row.path, modified: row.modified));
      }
      await _downloadDao.putLocalRecordings(playlist, rows);
      batch.clear();
    }

    await for (final path in paths) {
      if (cancelled?.call() == true) break;
      final extension = p.extension(path).toLowerCase();
      if (extension.isEmpty || !desktopAudioExtensions.contains(extension.substring(1))) continue;
      final key = _pathKey(path);
      if (!seen.add(key)) continue;
      if (seen.length % 32 == 0) onScanned?.call(seen.length);
      final old = byPath[key];
      var id = old?.mediaId ?? buildLocalMediaId(path);
      for (var salt = 1; old == null && reserved.contains(id); salt++) {
        id = buildLocalMediaId('$path\u0000$salt');
      }
      if (hidden.contains(id)) continue;
      final stat = await File(path).stat();
      if (stat.type != FileSystemEntityType.file) continue;
      reserved.add(id);
      final track = existing[id];
      if (track != null && old?.lastDownloaded == stat.modified &&
          (track.thumbnail.url.isEmpty
              ? !refreshArtwork && !explicit
              : await File(track.thumbnail.url).exists())) {
        ordered[id] = track;
      } else {
        ordered[id] = track;
        batch[key] = (path: path, id: id, modified: stat.modified);
        if (batch.length >= 256) await writeBatch();
      }
    }
    if (cancelled?.call() != true) await writeBatch();
    onScanned?.call(seen.length);
    return ordered.values.whereType<Track>().toList();
  }

  Stream<String> _walkScanFolders(LocalMusicScanScope scope, {void Function()? onError}) async* {
    final pending = [...scope.included];
    final visited = <String>{};
    while (pending.isNotEmpty) {
      final folder = p.normalize(pending.removeLast());
      final key = Platform.isWindows ? folder.toLowerCase() : folder;
      if (scope.isExcluded(folder) || !visited.add(key)) continue;
      try {
        await for (final entry in Directory(folder).list(followLinks: false)) {
          if (scope.isExcluded(entry.path)) continue;
          if (entry is Directory) {
            if (p.basename(entry.path).startsWith('.bloomee_tags_')) continue;
            pending.add(entry.path);
          } else if (entry is File) {
            yield entry.path;
          }
        }
      } on FileSystemException catch (error) {
        onError?.call();
        log('Cannot scan $folder: $error', name: 'LocalMusicService');
      }
    }
  }

  // ── Library access ──────────────────────────────────────────────────────────

  Future<List<Track>> getLocalTracks() async {
    final playlist =
        await _playlistDao.loadPlaylist(SettingKeys.localMusicPlaylist);
    return playlist.tracks;
  }

  Future<LocalSongOrder> loadSongOrder() async =>
      LocalSongOrder.decode(await _settingsDao.getSettingStr(_songOrderKey));

  Future<void> saveSongOrder(LocalSongOrder order) => _orderWrites.run(
      () => _settingsDao.putSettingStr(_songOrderKey, order.encode()));

  Future<Map<String, LocalSongFile>> songFiles(List<Track> tracks) async {
    if (tracks.isEmpty) return const {};
    final ids = tracks.map((track) => track.id).toSet();
    final files = <String, LocalSongFile>{
      for (final row in await _downloadDao.registeredMappings())
        if (ids.contains(row.mediaId))
          row.mediaId: (name: row.fileName, modified: row.lastDownloaded),
    };
    if (Platform.isIOS) {
      Map<dynamic, dynamic> versions = const {};
      final stored = await _settingsDao.getSettingStr(_iosVersionsKey);
      if (stored != null) {
        try {
          final decoded = jsonDecode(stored);
          if (decoded is Map) versions = decoded;
        } on FormatException { /* A scan can rebuild these timestamps. */ }
      }
      for (final id in ids) {
        final reference = IosMusicReference.fromMediaId(id);
        if (reference == null || reference.kind == IosMusicKind.system) continue;
        final version = versions[id];
        final parts = version is String ? version.split(':') : const <String>[];
        final mtime = parts.length > 2 && parts[0] == 'art-v2'
            ? int.tryParse(parts[2]) ?? 0 : 0;
        files[id] = (name: reference.path.last, modified: mtime > 0
            ? DateTime.fromMillisecondsSinceEpoch(mtime) : null);
      }
    }
    return files;
  }

  Future<List<String>> getUserPlaylistsContainingTrack(String mediaId) async {
    final playlistNames =
        await _playlistDao.getPlaylistsContainingTrack(mediaId);
    final userPlaylists = playlistNames
        .where((name) => !_builtInPlaylistNames.contains(name))
        .toList()
      ..sort();
    return userPlaylists;
  }

  // ── Deletion ───────────────────────────────────────────────────────────────

  /// Delete a local track: remove the audio file, its artwork cache, and all
  /// DB records (download record, playlist entry, orphan track row).
  Future<void> deleteTrack(Track track) => Platform.isWindows
      ? _desktopWrites.run(() => _deleteTrack(track)) : _deleteTrack(track);

  Future<void> _deleteTrack(Track track) async {
    if (Platform.isIOS) {
      final reference = IosMusicReference.fromMediaId(track.id);
      if (reference?.kind == IosMusicKind.managed) {
        await IosMusicLibrary.channel.invokeMethod<void>('deleteManaged', {
          'uri': reference!.uri.toString(),
        });
        await _deleteCachedArtwork(track);
        await _removeTrackFromAllPlaylists(track.id);
      } else {
        final hidden = (await _iosHidden())..add(track.id);
        await _settingsDao.putSettingStr(
            _iosRemovedReferences, jsonEncode(hidden.toList()));
        final playlist = await _playlistDao
            .getPlaylistByName(SettingKeys.localMusicPlaylist);
        if (playlist != null) {
          await _playlistDao.removeTrackFromPlaylist(playlist.id, track.id);
        }
      }
      return;
    }
    final record = await _downloadDao.getDownloadRecord(track.id);

    final deletedFromDevice = await _deleteTrackFromDevice(
      track: track,
      record: record,
    );
    if (!deletedFromDevice) {
      throw const FileSystemException(
        'Failed to delete the selected track from device storage.',
      );
    }

    // Clean up cached artwork.
    await _deleteCachedArtwork(track);

    await _removeTrackFromAllPlaylists(track.id);

    // Remove download record (without re-deleting the file).
    await _downloadDao.removeDownloadRecord(track.id);
    if (!isMobile && !Platform.isIOS) {
      final manual = await _readRecordingIds(_manualRecordings);
      if (manual.remove(track.id)) await _saveRecordingIds(_manualRecordings, manual);
    }

    log('Deleted local track: ${track.title}', name: 'LocalMusicService');
  }

  Future<bool> _deleteTrackFromDevice({
    required Track track,
    required DownloadDB? record,
  }) async {
    if (isMobile && isLocalMediaId(track.id)) {
      final assetId = localIdOf(track.id);
      if (assetId == null || assetId.isEmpty) {
        return false;
      }
      try {
        final deletedIds = await PhotoManager.editor.deleteWithIds([assetId]);
        final deleted = deletedIds.contains(assetId);
        if (deleted) {
          log('Deleted MediaStore asset: $assetId', name: 'LocalMusicService');
        }
        return deleted;
      } catch (e) {
        log('Failed to delete MediaStore asset $assetId: $e',
            name: 'LocalMusicService');
        return false;
      }
    }

    if (record == null) {
      return false;
    }

    if (DownloadStorage.isDocument(record.filePath)) {
      await DownloadStorage.delete(record.filePath, record.fileName);
      return true;
    }
    final filePath = p.join(record.filePath, record.fileName);
    if (Platform.isWindows) {
      return await windowsShell.invokeMethod<bool>('recycle', filePath) ?? false;
    }
    return _deleteFile(filePath);
  }

  /// Delete the cached cover art file for a track.
  Future<void> _deleteCachedArtwork(Track track) async {
    final artUrl = track.thumbnail.url;
    if (artUrl.isEmpty) return;

    try {
      final stillReferenced = await _isArtworkStillReferenced(
        deletedTrackId: track.id,
        artworkPath: artUrl,
      );
      if (stillReferenced) {
        return;
      }

      final file = File(artUrl);
      if (await file.exists()) {
        await file.delete();
        log('Deleted artwork cache: $artUrl', name: 'LocalMusicService');
      }
    } catch (e) {
      log('Failed to delete artwork: $e', name: 'LocalMusicService');
    }
  }

  /// Remove orphaned artwork files not referenced by any current local track.
  Future<void> cleanOrphanedArtwork() async {
    final coverDir = Directory(await _getCoverCacheDir());
    if (!coverDir.existsSync()) return;

    final tracks = await getLocalTracks();
    final referencedPaths = <String>{};
    for (final track in tracks) {
      if (track.thumbnail.url.isNotEmpty) {
        referencedPaths.add(track.thumbnail.url);
      }
      if (track.thumbnail.urlLow != null &&
          track.thumbnail.urlLow!.isNotEmpty) {
        referencedPaths.add(track.thumbnail.urlLow!);
      }
    }

    await for (final entity in coverDir.list()) {
      if (entity is File && !referencedPaths.contains(entity.path)) {
        try {
          await entity.delete();
          log('Removed orphan artwork: ${entity.path}',
              name: 'LocalMusicService');
        } catch (e) {
          log('Failed to remove orphan: $e', name: 'LocalMusicService');
        }
      }
    }
  }

  /// Platform-appropriate file deletion.
  Future<bool> _deleteFile(String filePath) async {
    try {
      final file = File(filePath);
      if (await file.exists()) {
        await file.delete();
        log('Deleted file: $filePath', name: 'LocalMusicService');
        return true;
      }
      return false;
    } catch (e) {
      log('Failed to delete file $filePath: $e', name: 'LocalMusicService');
      return false;
    }
  }

  Future<bool> _isArtworkStillReferenced({
    required String deletedTrackId,
    required String artworkPath,
  }) async {
    final localTracks = await getLocalTracks();
    for (final track in localTracks) {
      if (track.id == deletedTrackId) continue;
      if (track.thumbnail.url == artworkPath ||
          track.thumbnail.urlLow == artworkPath ||
          track.thumbnail.urlHigh == artworkPath) {
        return true;
      }
    }
    return false;
  }

  Future<void> _removeTrackFromAllPlaylists(String mediaId) async {
    final playlistNames =
        await _playlistDao.getPlaylistsContainingTrack(mediaId);
    for (final name in playlistNames) {
      final playlist = await _playlistDao.getPlaylistByName(name);
      if (playlist == null) continue;
      await _playlistDao.removeTrackFromPlaylist(playlist.id, mediaId);
    }
  }

  /// Get/set the user preference for whether to confirm before deleting.
  Future<bool> shouldConfirmDelete() async {
    final val = await _settingsDao.getSettingStr(
      SettingKeys.localMusicConfirmDelete,
      defaultValue: 'true',
    );
    return val != 'false';
  }

  Future<void> setConfirmDelete(bool confirm) async {
    await _settingsDao.putSettingStr(
      SettingKeys.localMusicConfirmDelete,
      confirm.toString(),
    );
  }

  Future<bool> getAutoScan() async {
    final val = await _settingsDao.getSettingBool(
      SettingKeys.localMusicAutoScan,
      defaultValue: false,
    );
    return val ?? false;
  }

  Future<void> setAutoScan(bool value) async {
    await _settingsDao.putSettingBool(SettingKeys.localMusicAutoScan, value);
  }

  Future<String> getLastScan() async {
    return await _settingsDao.getSettingStr(
          SettingKeys.localMusicLastScan,
          defaultValue: '',
        ) ??
        '';
  }
  // ── Folder management ──────────────────────────────────────────────────────

  Future<List<String>> getFolders() async {
    if (Platform.isIOS) return IosMusicLibrary.folders();
    final folders = await _loadFolders(SettingKeys.localMusicFolders);
    if (folders != null) return folders;
    if (isMobile) return [];
    return _defaultDesktopFolders();
  }

  Future<List<String>> getExcludedFolders() async =>
      await _loadFolders(SettingKeys.localMusicExcludedFolders) ?? [];

  Future<List<String>?> _loadFolders(String key) async {
    final json = await _settingsDao.getSettingStr(key);
    if (json == null) return null;
    try {
      return List<String>.from(jsonDecode(json));
    } catch (_) {
      return [];
    }
  }

  Future<void> addFolder(String path, {bool excluded = false}) async {
    if (!p.isAbsolute(path)) throw ArgumentError.value(path, 'path');
    var normalized = p.normalize(path);
    try {
      normalized = p.normalize(await Directory(path).resolveSymbolicLinks());
    } on FileSystemException {
      // A document picker path can be valid for MediaStore but not for direct IO.
    }
    final folders = excluded ? await getExcludedFolders() : await getFolders();
    if (!folders.any((folder) => p.equals(folder, normalized))) {
      await _saveFolders([...folders, normalized], excluded: excluded);
    }
  }

  Future<void> removeFolder(String path, {bool excluded = false}) async {
    if (Platform.isIOS && !excluded) {
      final id = IosMusicLibrary.folderId(path);
      await IosMusicLibrary.channel
          .invokeMethod<void>('unlinkFolder', {'id': id});
      final playlist =
          await _playlistDao.getPlaylistByName(SettingKeys.localMusicPlaylist);
      if (playlist == null) return;
      for (final track in await _playlistDao.getPlaylistTracks(playlist.id)) {
        if (IosMusicReference.fromMediaId(track.mediaId)?.source == id) {
          await _playlistDao.removeTrackFromPlaylist(
              playlist.id, track.mediaId);
        }
      }
      return;
    }
    final folders = excluded ? await getExcludedFolders() : await getFolders();
    folders.removeWhere((folder) => p.equals(folder, path));
    await _saveFolders(folders, excluded: excluded);
    if (Platform.isAndroid && !excluded) {
      await _audioIndex.invokeMethod<void>('releaseFolder', {'path': path});
    }
  }

  // ── Private ─────────────────────────────────────────────────────────────────

  Track _metaToTrack(LocalTrackMeta meta, String mediaId, [String? artPath]) {
    final artists =
        meta.artists.map((name) => ArtistSummary(id: '', name: name)).toList();

    AlbumSummary? album;
    if (meta.album != null && meta.album!.isNotEmpty) {
      album = AlbumSummary(
        id: '',
        title: meta.album!,
        artists: artists,
        year: meta.year,
      );
    }

    final artwork = Artwork(
      url: artPath ?? '',
      urlLow: artPath,
      layout: ImageLayout.square,
    );

    return Track(
      id: mediaId,
      title: meta.title ?? p.basenameWithoutExtension(meta.filePath),
      artists: artists,
      album: album,
      durationMs: meta.durationMs,
      thumbnail: artwork,
      isExplicit: false,
    );
  }

  /// Cache a MediaStore thumbnail for an audio asset into our cover-art dir.
  /// Uses `asset.id` as the stable cache key.
  Future<String?> _cacheMobileThumbnail({
    required AssetEntity asset,
    required String coverCacheDir,
  }) async {
    if (!supportsPhotoManagerThumbnail(asset.type)) {
      return null;
    }

    final cacheFile = File(p.join(coverCacheDir, '${asset.id}.jpg'));
    if (cacheFile.existsSync()) return cacheFile.path;

    try {
      final data = await asset.thumbnailDataWithSize(
        const ThumbnailSize.square(512),
      );
      if (data == null || data.isEmpty) return null;

      await cacheFile.parent.create(recursive: true);
      await cacheFile.writeAsBytes(data, flush: true);
      return cacheFile.path;
    } catch (error, stackTrace) {
      log(
        'Failed to cache MediaStore thumbnail for ${asset.id}: $error',
        name: 'LocalMusicService',
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  Future<void> _reconcileCatalog(
    int playlistId,
    Set<String> scannedMediaIds,
  ) async {
    final existingTracks = await _playlistDao.getPlaylistTracks(playlistId);
    for (final trackDB in existingTracks) {
      if (!isLocalMediaId(trackDB.mediaId)) continue;
      if (scannedMediaIds.contains(trackDB.mediaId)) continue;

      await _playlistDao.removeTrackFromPlaylist(playlistId, trackDB.mediaId);
      // Keep the playback mapping for tracks referenced by other playlists.
    }
  }

  Future<void> _saveFolders(List<String> folders,
      {required bool excluded}) async {
    await _settingsDao.putSettingStr(
      excluded
          ? SettingKeys.localMusicExcludedFolders
          : SettingKeys.localMusicFolders,
      jsonEncode(folders),
    );
  }

  Future<String> _getCoverCacheDir() async {
    final cacheDir = await getApplicationCacheDirectory();
    return p.join(cacheDir.path, 'local_cover_art');
  }

  DateTime? _fileLastModified(String filePath) {
    try {
      return File(filePath).lastModifiedSync();
    } catch (_) {
      return null;
    }
  }

  Future<List<String>> _defaultDesktopFolders() async {
    final dirs = <String>[];
    if (Platform.isWindows) {
      final userProfile = Platform.environment['USERPROFILE'];
      if (userProfile != null) {
        final music = Directory(p.join(userProfile, 'Music'));
        if (music.existsSync()) dirs.add(music.path);
      }
    } else {
      final home = Platform.environment['HOME'];
      if (home != null) {
        final music = Directory(p.join(home, 'Music'));
        if (music.existsSync()) dirs.add(music.path);
      }
    }
    try {
      final downloads = await getDownloadsDirectory();
      if (downloads != null && downloads.existsSync()) {
        dirs.add(downloads.path);
      }
    } catch (_) {}
    return dirs;
  }
}
