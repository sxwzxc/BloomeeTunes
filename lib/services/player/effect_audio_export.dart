import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:Bloomee/core/constants/app_brand.dart';
import 'package:Bloomee/core/constants/sentinel_values.dart';
import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/ios_music_library.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'local_playback_uri.dart';
import 'media_resolver_service.dart';
import 'mpv_effect_audio_renderer.dart';
import 'playback_audio_filters.dart';

class RenderedEffectAudio {
  final File file;
  final File? _original;

  RenderedEffectAudio._(this.file, this._original);

  Future<void> delete() async {
    try {
      if (await file.exists()) await file.delete();
      if (await file.parent.exists()) await file.parent.delete();
    } on FileSystemException catch (error) {
      log('Could not remove temporary audio export',
          name: 'EffectAudioExporter', error: error);
    }
  }
}

/// Resolves one local track, retains any read lease through rendering, and
/// keeps the staged WAV alive until the user is done with the system picker.
class EffectAudioExporter {
  static const _channel = MethodChannel('ls.bloomee/stem_export');
  final Future<ResolvedMediaSource> Function(Track) _resolve;
  final EffectAudioRender _render;
  final Future<Directory> Function() _temporaryDirectory;

  EffectAudioExporter({
    Future<ResolvedMediaSource> Function(Track)? resolve,
    EffectAudioRender? render,
    Future<Directory> Function()? temporaryDirectory,
  })  : _resolve = resolve ??
            ((track) => MediaResolverService.create().resolve(track)),
        _render = render ?? const MpvEffectAudioRenderer().call,
        _temporaryDirectory = temporaryDirectory ?? getTemporaryDirectory;

  static bool supports(Track track) =>
      !isTrackNull(track) &&
      pluginIdOf(track.id) != 'cue' &&
      IosMusicReference.fromMediaId(track.id)?.kind != IosMusicKind.system;

  Future<RenderedEffectAudio> render(
    Track track,
    AudioEffectsRenderProfile profile,
    EffectAudioExportCancellation cancellation, {
    required String nameSuffix,
    required void Function(double?) onProgress,
  }) async {
    cancellation.check();
    if (!supports(track)) {
      throw const EffectAudioExportException(EffectAudioExportIssue.source);
    }
    final resolved =
        await _resolve(track).onError<FileSystemException>((error, _) {
      throw EffectAudioExportException(
          EffectAudioExportIssue.source, error.message);
    });
    var uri = resolved.uri;
    cancellation.check();
    if (!isLocalPlaybackUri(uri,
        ios: defaultTargetPlatform == TargetPlatform.iOS)) {
      throw const EffectAudioExportException(EffectAudioExportIssue.source);
    }

    IosMusicFileAccess? lease;
    RenderedEffectAudio? staged;
    var succeeded = false;
    try {
      if (uri.isScheme(IosMusicReference.scheme)) {
        try {
          lease = await IosMusicLibrary.acquireForProcessing(uri);
          uri = lease.uri;
        } on PlatformException catch (error) {
          throw EffectAudioExportException(
              error.code == 'stem_source_not_downloaded'
                  ? EffectAudioExportIssue.notDownloaded
                  : EffectAudioExportIssue.source);
        } on FileSystemException {
          throw const EffectAudioExportException(EffectAudioExportIssue.source);
        }
      }

      cancellation.check();
      final stage = await (await _temporaryDirectory())
          .createTemp('bloomee_effect_export_');
      final output =
          File(p.join(stage.path, _fileName(track.title, nameSuffix)));
      staged = RenderedEffectAudio._(
          output, uri.isScheme('file') ? File.fromUri(uri) : null);
      cancellation.check();
      await _render(uri, output, profile, cancellation, onProgress);
      cancellation.check();
      succeeded = true;
      return staged;
    } finally {
      try {
        await lease?.release();
      } catch (error) {
        log('Could not release export source',
            name: 'EffectAudioExporter', error: error);
      }
      if (!succeeded) await staged?.delete();
    }
  }

  Future<bool> save(RenderedEffectAudio staged) async {
    final name = p.basename(staged.file.path);
    if (defaultTargetPlatform
        case TargetPlatform.android || TargetPlatform.iOS) {
      return await _channel.invokeMethod<bool>('saveEffect', {
            'path': staged.file.path,
            'name': name,
          }) ??
          false;
    }
    final destination = await FilePicker.platform.saveFile(
        fileName: name,
        type: FileType.custom,
        allowedExtensions: const ['wav']);
    if (destination == null) return false;
    final target = File(destination);
    final original = staged._original;
    if (original != null &&
        await target.exists() &&
        await FileSystemEntity.identical(original.path, target.path)) {
      throw const FileSystemException(
          'The audio export cannot replace its source');
    }
    final stage = await target.parent.createTemp('.bloomee_export_');
    final partial =
        RenderedEffectAudio._(File(p.join(stage.path, 'audio.wav')), null);
    try {
      await staged.file.copy(partial.file.path);
      await partial.file.rename(target.path);
      return true;
    } finally {
      await partial.delete();
    }
  }

  static String _fileName(String title, String nameSuffix) {
    final invalid = RegExp(r'[<>:"/\\|?*\x00-\x1f\x7f]');
    final safe = title.replaceAll(invalid, '_').trim();
    final suffix = ' - ${nameSuffix.replaceAll(invalid, '_')}.wav';
    var bytes = utf8.encode(suffix).length;
    final basename = StringBuffer();
    for (final rune in safe.runes) {
      final character = String.fromCharCode(rune);
      bytes += utf8.encode(character).length;
      if (bytes > 180) break;
      basename.write(character);
    }
    return '${basename.isEmpty ? AppBrand.name : basename}$suffix';
  }
}
