import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:Bloomee/services/backup/serial_executor.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'stem_models.dart';

const stemModelSha256 =
    '3c4b5b9b05090fdf238f38ba5046813982d50e2a652e9cb3324ea79720c3c9c8';
const stemAlgorithm = 'mdx-inst-hq4-v1';
const stemFormat = 'flac-44100-stereo-16';
const _names = ['vocals.flac', 'instrumental.flac'];
final _idPattern = RegExp(r'^[a-f0-9]{32}$');
final _hashPattern = RegExp(r'^[a-f0-9]{64}$');

Future<String> stemFileSha256(String path) => Isolate.run(() async {
      final digest = await sha256.bind(File(path).openRead()).single;
      return digest.toString();
    });

String _trackKey(String id) => sha256.convert(utf8.encode(id)).toString();

class StemLease {
  final Future<void> Function() _release;
  bool _released = false;

  StemLease._(this._release);

  Future<void> release() async {
    if (_released) return;
    _released = true;
    await _release();
  }
}

/// Only the atomic pointer makes a bundle visible. Leases belong to native
/// readers, not to screens, and outlive invalidation of the pointer.
final class StemStore {
  final Directory root;
  final _serial = SerialExecutor();
  final _references = <String, int>{};
  final _verified = <String, String>{};
  final _changes = StreamController<void>.broadcast();

  Stream<void> get changes => _changes.stream;

  StemStore(String supportPath)
      : root = Directory(p.join(supportPath, 'stem_store', 'v1'));

  Directory get _work => Directory(p.join(root.path, '.work'));
  Directory _track(String id) => Directory(p.join(root.path, _trackKey(id)));
  Directory _objects(Directory track) =>
      Directory(p.join(track.path, 'objects'));
  File _current(Directory track) => File(p.join(track.path, 'current.json'));

  Future<Directory> createWork(String jobId, {StemJob? job}) =>
      _serial.run(() async {
        if (!_idPattern.hasMatch(jobId)) throw ArgumentError.value(jobId);
        final dir = Directory(p.join(_work.path, jobId));
        if (await dir.exists()) throw StateError('Duplicate separation job ID');
        await dir.create(recursive: true);
        try {
          if (job != null) {
            await File(p.join(dir.path, 'job.json')).writeAsString(
                jsonEncode({
                  'trackId': job.trackId,
                  'priority': job.priority.name,
                }),
                flush: true);
          }
          return dir;
        } catch (_) {
          await _remove(dir);
          rethrow;
        }
      });

  Future<void> discardWork(Directory work) => _serial.run(() async {
        if (p.equals(p.dirname(work.path), _work.path) &&
            _idPattern.hasMatch(p.basename(work.path))) {
          await _remove(work);
        }
      });

  Future<StemBundle?> lookup(StemSource source) async {
    // Read the atomic pointer without waiting behind an in-progress AI commit.
    // If a concurrent clear removes the object, _read simply returns a miss.
    final found = await _read(_track(source.trackId), source.trackId);
    return found?.bundle.sourceRevision == source.revision
        ? found?.bundle
        : null;
  }

  /// Reattach an unchanged input after a file move or metadata-only revision.
  Future<StemBundle?> reuse(
          StemSource source, String digest, StemCancellation token) =>
      _serial.run(() async {
        final track = _track(source.trackId);
        final found = await _read(track, source.trackId);
        if (found == null || found.bundle.sourceSha256 != digest) return null;
        if (!await _verify(found, token: token)) return null;
        token.check();
        if (found.bundle.sourceRevision == source.revision) return found.bundle;
        final bundle = StemBundle(
            trackId: source.trackId,
            id: found.bundle.id,
            sourceRevision: source.revision,
            sourceSha256: digest,
            directory: found.bundle.directory,
            output: found.bundle.output,
            trackTitle: found.bundle.trackTitle);
        await _publish(track, bundle, token);
        _notify();
        return bundle;
      });

  Future<StemBundle> commit({
    required String jobId,
    required StemSource source,
    required String sourceSha256,
    required Directory work,
    required StemOutput output,
    String? trackTitle,
    required StemCancellation cancellation,
  }) async {
    if (!_idPattern.hasMatch(jobId) ||
        !p.equals(work.path, p.join(_work.path, jobId)) ||
        !_hashPattern.hasMatch(sourceSha256) ||
        !_hashPattern.hasMatch(output.vocalsSha256) ||
        !_hashPattern.hasMatch(output.instrumentalSha256) ||
        output.frames <= 0) {
      throw const StemException(StemIssue.corrupt);
    }
    cancellation.check();
    final title = trackTitle == null
        ? null
        : String.fromCharCodes(trackTitle.runes.take(256));
    final staging = await Directory(p.join(work.path, 'bundle')).create();
    final lengths = <int>[];
    for (final name in _names) {
      final file = await File(p.join(work.path, name))
          .rename(p.join(staging.path, name));
      lengths.add(await file.length());
      cancellation.check();
    }
    final candidate = StemBundle(
        trackId: source.trackId,
        id: jobId,
        sourceRevision: source.revision,
        sourceSha256: sourceSha256,
        directory: staging,
        output: output,
        trackTitle: title);
    final checked = await _entry(candidate, lengths);
    // Hash the private staging files before taking the publication lock. A
    // large completed job cannot hold up readers of existing bundles.
    if (checked == null ||
        !await _verify(checked, token: cancellation, remember: false)) {
      throw const StemException(StemIssue.corrupt);
    }
    await File(p.join(staging.path, 'manifest.json')).writeAsString(
      jsonEncode({
        'mediaId': source.trackId,
        'bundleId': jobId,
        'sourceRevision': source.revision,
        'sourceSha256': sourceSha256,
        'modelSha256': stemModelSha256,
        'algorithm': stemAlgorithm,
        'format': stemFormat,
        if (title != null) 'trackTitle': title,
        'frames': output.frames,
        'bytes': lengths,
        'sha256': [output.vocalsSha256, output.instrumentalSha256],
      }),
      flush: true,
    );
    return _serial.run(() async {
      cancellation.check();
      final track = _track(source.trackId);
      final objects = await _objects(track).create(recursive: true);
      cancellation.check();
      final bundle = StemBundle(
          trackId: source.trackId,
          id: jobId,
          sourceRevision: source.revision,
          sourceSha256: sourceSha256,
          directory: await staging.rename(p.join(objects.path, jobId)),
          output: output,
          trackTitle: title);
      try {
        final entry = await _entry(bundle, lengths);
        if (entry == null) {
          throw const StemException(StemIssue.corrupt);
        }
        await _publish(track, bundle, cancellation);
        _remember(entry);
      } catch (_) {
        _verified.remove(bundle.directory.path);
        await _remove(bundle.directory);
        rethrow;
      }
      await _prune(track, keep: jobId);
      _notify();
      return bundle;
    });
  }

  Future<void> _publish(
      Directory track, StemBundle bundle, StemCancellation token) async {
    final temp = File(p.join(track.path, '.current.tmp'));
    try {
      await temp.writeAsString(
          jsonEncode({
            'bundleId': bundle.id,
            'sourceRevision': bundle.sourceRevision,
          }),
          flush: true);
      token.check();
      await temp.rename(_current(track).path);
    } finally {
      await _remove(temp);
    }
  }

  Future<StemLease?> acquire(StemBundle bundle) => _serial.run(() async {
        final track = _track(bundle.trackId);
        final found = await _read(track, bundle.trackId);
        if (found?.bundle.id != bundle.id ||
            found?.bundle.sourceRevision != bundle.sourceRevision) {
          return null;
        }
        if (!await _verify(found!)) {
          await _unpublish(track);
          return null;
        }
        final key = bundle.directory.path;
        _references.update(key, (count) => count + 1, ifAbsent: () => 1);
        return StemLease._(() => _serial.run(() async {
              final count = _references[key]!;
              if (count > 1) {
                _references[key] = count - 1;
              } else {
                _references.remove(key);
                final keep = (await _read(track))?.bundle.id;
                if (keep != bundle.id) {
                  await _prune(track, keep: keep);
                  _notify();
                }
              }
            }));
      });

  Future<void> invalidate(StemBundle bundle) => _serial.run(() async {
        final track = _track(bundle.trackId);
        if ((await _pointer(track))?.id == bundle.id) await _unpublish(track);
      });

  /// Returns the number of bundles deferred until the last native reader closes.
  Future<int> clear({String? trackId}) => _serial.run(() async {
        var deferred = 0;
        for (final track
            in trackId == null ? await _tracks() : [_track(trackId)]) {
          deferred += await _unpublish(track);
        }
        return deferred;
      });

  Future<int> _unpublish(Directory track) async {
    final pointer = _current(track);
    if (await pointer.exists()) await pointer.delete();
    final deferred = await _prune(track);
    _notify();
    return deferred;
  }

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  Future<void> dispose() => _changes.close();

  /// Published results remain manageable even if the original is unavailable.
  Future<List<StemBundle>> bundles() async {
    final results = <StemBundle>[];
    for (final track in await _tracks()) {
      if ((await _read(track))?.bundle case final bundle?) results.add(bundle);
    }
    return results;
  }

  Future<StemCacheStats> stats() => _serial.run(() async {
        var count = 0;
        var bytes = 0;
        for (final track in await _tracks()) {
          if (await _read(track) != null) count++;
          await for (final file
              in track.list(recursive: true, followLinks: false)) {
            if (file is File) {
              try {
                bytes += await file.length();
              } on FileSystemException {
                // It was removed outside the app.
              }
            }
          }
        }
        return StemCacheStats(count, bytes);
      });

  Future<List<StemJob>> recover() => _serial.run(() async {
        final interrupted = <StemJob>[];
        if (await _work.exists()) {
          await for (final entry in _work.list(followLinks: false)) {
            final jobId = p.basename(entry.path);
            if (entry is! Directory || !_idPattern.hasMatch(jobId)) continue;
            try {
              final json =
                  await _readJson(File(p.join(entry.path, 'job.json')));
              final trackId = json['trackId'] as String;
              if ((await _pointer(_track(trackId)))?.id != jobId) {
                interrupted.add(StemJob(
                    id: jobId,
                    trackId: trackId,
                    priority:
                        StemPriority.values.byName(json['priority'] as String),
                    phase: StemPhase.interrupted,
                    issue: StemIssue.background));
              }
            } on Object {
              // A crash may have interrupted creation of the journal itself.
            }
          }
        }
        await _remove(_work);
        for (final track in await _tracks()) {
          await _remove(File(p.join(track.path, '.current.tmp')));
          final valid = await _read(track);
          if (valid == null) {
            await _unpublish(track);
          } else {
            await _prune(track, keep: valid.bundle.id);
          }
        }
        return interrupted;
      });

  Future<List<Directory>> _tracks() async => await root.exists()
      ? await root
          .list(followLinks: false)
          .where((entry) =>
              entry is Directory &&
              _hashPattern.hasMatch(p.basename(entry.path)))
          .cast<Directory>()
          .toList()
      : [];

  Future<int> _prune(Directory track, {String? keep}) async {
    final objects = _objects(track);
    if (!await objects.exists()) return 0;
    var deferred = 0;
    await for (final entry in objects.list(followLinks: false)) {
      if (entry is! Directory || p.basename(entry.path) == keep) continue;
      if (_references.containsKey(entry.path)) {
        deferred++;
      } else {
        _verified.remove(entry.path);
        await _remove(entry);
      }
    }
    if (keep == null && deferred == 0 && await track.exists()) {
      // Remove the empty per-track bookkeeping too.
      await _remove(track);
    }
    return deferred;
  }

  Future<({String id, String revision})?> _pointer(Directory track) async {
    try {
      final json = await _readJson(_current(track));
      final id = json['bundleId'] as String;
      final revision = json['sourceRevision'] as String;
      return _idPattern.hasMatch(id) ? (id: id, revision: revision) : null;
    } on Object {
      return null;
    }
  }

  Future<_Entry?> _read(Directory track, [String? trackId]) async {
    try {
      final pointer = await _pointer(track);
      if (pointer == null) return null;
      final dir = Directory(p.join(_objects(track).path, pointer.id));
      final json = await _readJson(File(p.join(dir.path, 'manifest.json')));
      final id = json['mediaId'] as String;
      final source = json['sourceSha256'] as String;
      final frames = json['frames'] as int;
      final hashes = (json['sha256'] as List).cast<String>();
      if ((trackId != null && trackId != id) ||
          _trackKey(id) != p.basename(track.path) ||
          pointer.id != json['bundleId'] ||
          json['modelSha256'] != stemModelSha256 ||
          json['algorithm'] != stemAlgorithm ||
          json['format'] != stemFormat ||
          !_hashPattern.hasMatch(source) ||
          frames <= 0 ||
          hashes.length != 2 ||
          !hashes.every(_hashPattern.hasMatch)) {
        return null;
      }
      return await _entry(
          StemBundle(
              trackId: id,
              id: pointer.id,
              sourceRevision: pointer.revision,
              sourceSha256: source,
              directory: dir,
              output: StemOutput(frames, hashes[0], hashes[1]),
              trackTitle: json['trackTitle'] as String?),
          (json['bytes'] as List).cast<int>());
    } on Object {
      return null;
    }
  }

  Future<_Entry?> _entry(StemBundle bundle, List<int> lengths) async {
    if (lengths.length != 2) return null;
    final stamps = <String>[];
    for (var i = 0; i < _names.length; ++i) {
      final file = p.join(bundle.directory.path, _names[i]);
      final stat = await FileStat.stat(file);
      if (stat.type != FileSystemEntityType.file ||
          stat.size <= 42 ||
          stat.size != lengths[i]) {
        return null;
      }
      stamps.add('${stat.size}:${stat.modified.microsecondsSinceEpoch}:'
          '${stat.changed.microsecondsSinceEpoch}');
    }
    return _Entry(bundle, stamps.join('/'));
  }

  static String _verificationStamp(_Entry entry) =>
      '${entry.stamp}:${entry.bundle.output.vocalsSha256}:${entry.bundle.output.instrumentalSha256}';

  void _remember(_Entry entry) {
    if (_verified.length >= 64) _verified.remove(_verified.keys.first);
    _verified[entry.bundle.directory.path] = _verificationStamp(entry);
  }

  Future<bool> _verify(_Entry entry,
      {StemCancellation? token, bool remember = true}) async {
    final bundle = entry.bundle;
    final path = bundle.directory.path;
    if (_verified[path] == _verificationStamp(entry)) return true;
    try {
      token?.check();
      if (await stemFileSha256(p.join(path, _names[0])) !=
          bundle.output.vocalsSha256) {
        return false;
      }
      token?.check();
      if (await stemFileSha256(p.join(path, _names[1])) !=
          bundle.output.instrumentalSha256) {
        return false;
      }
      token?.check();
      if (remember) _remember(entry);
      return true;
    } on FileSystemException {
      return false;
    }
  }

  static Future<Map<String, Object?>> _readJson(File file) async {
    if (await file.length() > 32768) {
      throw const FormatException('Oversize manifest');
    }
    return (jsonDecode(await file.readAsString()) as Map)
        .cast<String, Object?>();
  }

  static Future<void> _remove(FileSystemEntity entity) async {
    try {
      if (await entity.exists()) {
        await entity.delete(recursive: entity is Directory);
      }
    } on FileSystemException {
      // The next maintenance run can remove abandoned staging files.
    }
  }
}

class _Entry {
  final StemBundle bundle;
  final String stamp;
  const _Entry(this.bundle, this.stamp);
}
