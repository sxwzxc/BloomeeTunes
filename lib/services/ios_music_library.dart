import 'dart:io';

import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class IosMusicLibrary {
  static const channel = MethodChannel('ls.bloomee/ios_music');

  static Future<Uri> playbackUri(IosMusicReference ref) async {
    if (ref.isExternal) return ref.uri;
    final support = await getApplicationSupportDirectory();
    final root = p.join(support.path, 'ImportedMusic');
    final full = p.joinAll([root, ...ref.path]);
    if (!p.isWithin(root, full) || !await File(full).exists()) {
      throw const FileSystemException('Imported file no longer exists');
    }
    return Uri.file(full);
  }

  static Future<List<String>> folders() async =>
      (await channel.invokeListMethod<Map<Object?, Object?>>('folders') ?? [])
          .map((folder) => Uri(
                scheme: IosMusicReference.scheme,
                host: folder['id'] as String,
                pathSegments: [folder['name'] as String],
              ).toString())
          .toList();

  static String folderId(String value) => Uri.parse(value).host.toUpperCase();

  static String folderName(String value) =>
      Uri.tryParse(value)?.pathSegments.lastOrNull ?? value;

  static Future<T> withMetadataPath<T>(
    IosMusicReference ref,
    Future<T> Function(String path) read,
  ) =>
      withMetadataAccess(ref, (access) => read(access.uri.toFilePath()));

  static Future<T> withMetadataAccess<T>(
    IosMusicReference ref,
    Future<T> Function(IosMusicFileAccess access) read,
  ) async {
    final access = await _acquire('acquireMetadata', ref.uri);
    try {
      return await read(access);
    } finally {
      await access.release();
    }
  }

  static Future<IosMusicFileAccess> acquireForPlayback(Uri uri,
          {bool preloading = false}) =>
      _acquire(preloading ? 'acquirePreload' : 'acquirePlayback', uri);

  /// Opens a managed or linked file without downloading an iCloud placeholder.
  static Future<IosMusicFileAccess> acquireForProcessing(Uri uri) =>
      _acquire('acquireStemSource', uri);

  static Future<IosMusicFileAccess> _acquire(String method, Uri uri) async {
    final result = await channel.invokeMapMethod<String, String>(
      method,
      {'uri': uri.toString()},
    );
    if (result == null) throw const FileSystemException('File not readable');
    return IosMusicFileAccess(Uri.file(result['path']!), result['token']!);
  }
}

class IosMusicFileAccess {
  final Uri uri;
  final String _token;
  const IosMusicFileAccess(this.uri, this._token);

  Future<Uint8List?> readArtwork() => IosMusicLibrary.channel
      .invokeMethod<Uint8List>('readArtwork', {'token': _token});

  Future<Uint8List?> readSidecarLyrics(String format) =>
      IosMusicLibrary.channel.invokeMethod<Uint8List>(
          'readSidecarLyrics', {'token': _token, 'format': format});

  Future<void> release() => IosMusicLibrary.channel.invokeMethod<void>(
        'releaseAccess',
        {'token': _token},
      );
}

class IosMusicScanReport {
  final List<String> unavailable;
  final String system;
  final int cloud;
  final int protectedItems;
  final int unreadable;

  const IosMusicScanReport({
    this.unavailable = const [],
    this.system = 'off',
    this.cloud = 0,
    this.protectedItems = 0,
    this.unreadable = 0,
  });
}
