import 'dart:convert';
import 'dart:io';

import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/db/dao/download_dao.dart';
import 'package:Bloomee/services/download/download_storage.dart';
import 'package:Bloomee/services/ios_music_library.dart';
import 'package:Bloomee/services/player/local_playback_uri.dart';
import 'package:flutter/services.dart';

import 'stem_models.dart';

final class LocalStemSource implements StemSourceAccess {
  static const channel = MethodChannel('ls.bloomee/stem_source');
  final DownloadDAO _downloads;
  final _copies = <String, StemProgress>{};

  LocalStemSource(this._downloads) {
    if (Platform.isAndroid) {
      channel.setMethodCallHandler((call) async {
        if (call.method != 'copyProgress') return;
        final args = call.arguments as Map;
        _copies[args['jobId']]?.call(
            StemPhase.preparing, args['bytes'] as int, args['total'] as int);
      });
    }
  }

  @override
  bool supports(Track track) => eligibleMediaId(track.id,
      ios: Platform.isIOS, android: Platform.isAndroid);

  static bool eligibleMediaId(String id,
      {bool ios = false, bool android = false}) {
    if (!isLocalMediaId(id)) return false;
    final ref = IosMusicReference.fromMediaId(id);
    if (ios) return ref?.kind == IosMusicKind.managed;
    return android &&
        ref == null &&
        !(localIdOf(id)?.startsWith('bloomee-ios:') ?? true);
  }

  @override
  Future<StemSource?> lookup(Track track) async {
    if (!supports(track)) return null;
    try {
      if (Platform.isIOS) {
        final ref = IosMusicReference.fromMediaId(track.id)!;
        final path = await IosMusicLibrary.channel
            .invokeMethod<String>('stemSource', {'uri': ref.uri.toString()});
        return path == null ? null : await _file(track.id, Uri.file(path));
      }

      final localId = localIdOf(track.id)!;
      if (RegExp(r'^\d+$').hasMatch(localId)) {
        if (!await _downloads.hasDownloadRegistration(track.id)) return null;
        return await _content(track.id,
            Uri.parse('content://media/external/audio/media/$localId'));
      }
      final record = await _downloads.getDownloadRecord(track.id);
      if (record == null) return null;
      final uri = DownloadStorage.mediaUri(record.filePath, record.fileName);
      if (!isLocalPlaybackUri(uri)) return null;
      return uri.isScheme('file')
          ? await _file(track.id, uri)
          : await _content(track.id, uri);
    } on FileSystemException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<StemSource?> _file(String id, Uri uri) async {
    final file = File.fromUri(uri);
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file || stat.size <= 0) return null;
    await (await file.open()).close();
    final revision = jsonEncode([
      uri.toString(),
      stat.size,
      stat.modified.microsecondsSinceEpoch,
      stat.changed.microsecondsSinceEpoch,
    ]);
    return StemSource(id, uri, revision, stat.size);
  }

  Future<StemSource?> _content(String id, Uri uri) async {
    final values = await channel
        .invokeMapMethod<String, Object>('inspect', {'uri': uri.toString()});
    if (values == null) return null;
    return StemSource(id, uri, jsonEncode([uri.toString(), values['version']]),
        values['bytes'] as int);
  }

  @override
  Future<File> prepare(StemSource source, Directory work, String jobId,
      StemCancellation cancellation, StemProgress progress) async {
    cancellation.check();
    if (source.uri.isScheme('file')) return File.fromUri(source.uri);

    final target = File.fromUri(work.uri.resolve('source.audio'));
    _copies[jobId] = progress;
    try {
      await channel.invokeMethod<void>('copy', {
        'uri': source.uri.toString(),
        'jobId': jobId,
        'target': target.path,
        'bytes': source.bytes,
      });
      cancellation.check();
      return target;
    } on PlatformException catch (e) {
      cancellation.check();
      throw StemException(
          switch (e.code) {
            'storage' => StemIssue.storage,
            'changed' => StemIssue.sourceChanged,
            _ => StemIssue.sourceUnavailable,
          },
          e.message);
    } finally {
      _copies.remove(jobId);
    }
  }

  @override
  Future<void> cancel(String jobId) async {
    if (Platform.isAndroid) {
      await channel.invokeMethod<void>('cancelCopy', {'jobId': jobId});
    }
  }
}
