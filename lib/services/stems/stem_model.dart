import 'dart:io';

import 'package:flutter/services.dart';

import 'local_stem_source.dart';
import 'stem_models.dart';
import 'stem_store.dart';

abstract interface class StemModel {
  Future<File> prepare(Directory work, String jobId, StemCancellation token);
}

final class EmbeddedStemModel implements StemModel {
  static const _asset = 'assets/models/mdx/UVR-MDX-NET-Inst_HQ_4.onnx';
  static const bytes = 59074342;
  final Directory _cache;
  String? _verifiedPath;

  EmbeddedStemModel(Directory storeRoot) : _cache = storeRoot.parent;

  Future<bool> _verify(File file, StemCancellation token) async {
    if (!await file.exists() || await file.length() != bytes) return false;
    token.check();
    final valid = file.path == _verifiedPath ||
        await stemFileSha256(file.path) == stemModelSha256;
    token.check();
    return valid;
  }

  @override
  Future<File> prepare(
      Directory work, String jobId, StemCancellation token) async {
    token.check();
    try {
      if (Platform.isIOS) {
        final path = await LocalStemSource.channel
            .invokeMethod<String>('modelPath', {'asset': _asset});
        if (path != null) {
          final file = File(path);
          if (await _verify(file, token)) {
            _verifiedPath = path;
            return file;
          }
        }
      } else if (Platform.isAndroid) {
        final file =
            File.fromUri(_cache.uri.resolve('model-$stemModelSha256.onnx'));
        if (await _verify(file, token)) {
          _verifiedPath = file.path;
          return file;
        }
        final temporary = File.fromUri(work.uri.resolve('model.onnx'));
        token.check();
        await LocalStemSource.channel.invokeMethod<void>('copyModel', {
          'jobId': jobId,
          'asset': _asset,
          'target': temporary.path,
          'bytes': bytes,
        });
        if (await _verify(temporary, token)) {
          token.check();
          final installed = await temporary.rename(file.path);
          _verifiedPath = installed.path;
          return installed;
        }
      } else if (Platform.isWindows) {
        final file =
            File.fromUri(_cache.uri.resolve('model-$stemModelSha256.onnx'));
        if (await _verify(file, token)) {
          _verifiedPath = file.path;
          return file;
        }

        final temporary = File.fromUri(work.uri.resolve('model.onnx'));
        final data = await rootBundle.load(_asset);
        token.check();
        await temporary.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          flush: true,
        );
        if (!await _verify(temporary, token)) {
          throw const StemException(
              StemIssue.model, 'Bundled model failed verification');
        }

        await _cache.create(recursive: true);
        token.check();
        if (await _verify(file, token)) {
          _verifiedPath = file.path;
          return file;
        }
        try {
          if (await file.exists()) await file.delete();
          final installed = await temporary.rename(file.path);
          if (!await _verify(installed, token)) {
            throw const StemException(
                StemIssue.model, 'Bundled model failed verification');
          }
          _verifiedPath = installed.path;
          return installed;
        } on FileSystemException {
          if (await _verify(file, token)) {
            _verifiedPath = file.path;
            return file;
          }
          rethrow;
        }
      }
      throw const StemException(
          StemIssue.model, 'Bundled model failed verification');
    } on StemException {
      rethrow;
    } on PlatformException catch (e) {
      token.check();
      throw StemException(
          e.code == 'storage' ? StemIssue.storage : StemIssue.model, e);
    } on FileSystemException catch (e) {
      token.check();
      throw StemException(
          e.osError?.errorCode == 28 ? StemIssue.storage : StemIssue.model, e);
    } catch (e) {
      token.check();
      throw StemException(StemIssue.model, e);
    }
  }
}
