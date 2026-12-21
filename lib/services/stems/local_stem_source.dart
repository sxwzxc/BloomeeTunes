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
  final DownloadDAO? _androidDownloads;
  final DownloadDAO? _desktopDownloads;
  final _copies = <String, StemProgress>{};

  LocalStemSource.ios() : _androidDownloads = null, _desktopDownloads = null;

  LocalStemSource.desktop(this._desktopDownloads) : _androidDownloads = null;

  LocalStemSource.android(DownloadDAO downloads)
      : _androidDownloads = downloads, _desktopDownloads = null {
    channel.setMethodCallHandler((call) async {
      if (call.method != 'copyProgress') return;
      final args = call.arguments as Map;
      _copies[args['jobId']]?.call(
          StemPhase.preparing, args['bytes'] as int, args['total'] as int);
    });
  }

  @override
  bool supports(Track track) => _desktopDownloads != null
      ? isLocalMediaId(track.id) && IosMusicReference.fromMediaId(track.id) == null
      : eligibleMediaId(track.id,
          ios: _androidDownloads == null, android: _androidDownloads != null);

  static bool eligibleMediaId(String id,
      {bool ios = false, bool android = false}) {
    if (!isLocalMediaId(id)) return false;
    final ref = IosMusicReference.fromMediaId(id);
    if (ios) {
      return ref?.kind == IosMusicKind.managed ||
          ref?.kind == IosMusicKind.folder;
    }
    return android &&
        ref == null &&
        !(localIdOf(id)?.startsWith('bloomee-ios:') ?? true);
  }

  @override
  Future<StemSource?> lookup(Track track) async {
    if (!supports(track)) return null;
    try {
      if (_desktopDownloads case final downloads?) {
        final record = await downloads.getDownloadRecord(track.id);
        if (record == null) return null;
        final uri = DownloadStorage.mediaUri(record.filePath, record.fileName);
        return uri.isScheme('file') && isLocalPlaybackUri(uri)
            ? await _file(track.id, uri) : null;
      }
      final downloads = _androidDownloads;
      if (downloads == null) {
        final uri = IosMusicReference.fromMediaId(track.id)!.uri;
        final access = await _acquireIos(uri);
        try {
          return await _file(track.id, access.uri, sourceUri: uri);
        } finally {
          await access.release();
        }
      }

      final localId = localIdOf(track.id)!;
      if (RegExp(r'^\d+$').hasMatch(localId)) {
        if (!await downloads.hasDownloadRegistration(track.id)) return null;
        return await _content(track.id,
            Uri.parse('content://media/external/audio/media/$localId'));
      }
      final record = await downloads.getDownloadRecord(track.id);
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

  Future<IosMusicFileAccess> _acquireIos(Uri uri) async {
    try {
      return await IosMusicLibrary.acquireForProcessing(uri);
    } on PlatformException catch (error) {
      final issue = error.code == 'stem_source_not_downloaded'
          ? StemIssue.sourceNotDownloaded
          : StemIssue.sourceUnavailable;
      throw StemException(issue, error);
    }
  }

  Future<StemSource?> _file(String id, Uri uri, {Uri? sourceUri}) async {
    final file = File.fromUri(uri);
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file || stat.size <= 0) return null;
    await (await file.open(mode: FileMode.read)).close();
    final revision = jsonEncode([
      uri.toString(),
      stat.size,
      stat.modified.microsecondsSinceEpoch,
      stat.changed.microsecondsSinceEpoch,
    ]);
    return StemSource(id, sourceUri ?? uri, revision, stat.size);
  }

  Future<StemSource?> _content(String id, Uri uri) async {
    final values = await channel
        .invokeMapMethod<String, Object>('inspect', {'uri': uri.toString()});
    if (values == null) return null;
    return StemSource(id, uri, jsonEncode([uri.toString(), values['version']]),
        values['bytes'] as int);
  }

  @override
  Future<PreparedStemInput> prepare(
      StemSource source,
      Directory work,
      String jobId,
      StemCancellation cancellation,
      StemProgress progress) async {
    cancellation.check();
    if (source.uri.isScheme(IosMusicReference.scheme)) {
      return _prepareIos(source, cancellation);
    }
    if (source.uri.isScheme('file')) {
      return PreparedStemInput(File.fromUri(source.uri));
    }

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
      return PreparedStemInput(target);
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

  Future<PreparedStemInput> _prepareIos(
      StemSource source, StemCancellation cancellation) async {
    IosMusicFileAccess? access;
    try {
      access = await _acquireIos(source.uri);
      cancellation.check();
      final fresh =
          await _file(source.trackId, access.uri, sourceUri: source.uri);
      cancellation.check();
      if (fresh?.revision != source.revision) {
        throw const StemException(StemIssue.sourceChanged);
      }
      // The task owns this access even when playback moves to another file.
      final input =
          PreparedStemInput(File.fromUri(access.uri), release: access.release);
      access = null;
      return input;
    } on StemException {
      cancellation.check();
      rethrow;
    } on FileSystemException catch (error) {
      cancellation.check();
      throw StemException(StemIssue.sourceUnavailable, error);
    } finally {
      await access?.release();
    }
  }

  @override
  Future<void> cancel(String jobId) async {
    if (_androidDownloads != null) {
      await channel.invokeMethod<void>('cancelCopy', {'jobId': jobId});
    }
  }
}
