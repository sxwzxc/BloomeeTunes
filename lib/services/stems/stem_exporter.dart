import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:Bloomee/core/constants/app_brand.dart';
import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:Bloomee/services/file_tools/windows_file_tools.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'stem_models.dart';
import 'stem_service.dart';

enum StemExportResult { saved, cancelled, unavailable }

final class StemExporter {
  static const channel = MethodChannel('ls.bloomee/stem_export');

  final TargetPlatform? platform;

  const StemExporter({this.platform});

  Future<({int saved, int failed})?> saveWindowsBatch(StemService service,
      List<({StemBundle bundle, String title})> sources, StemMode mode,
      {required String modeLabel}) async {
    if (!Platform.isWindows || mode == StemMode.original) return null;
    final folder = await FilePicker.platform.getDirectoryPath();
    if (folder == null || sources.isEmpty) return null;
    final stage = await Directory(folder).createTemp('.bloomee_stems_');
    var saved = 0;
    try {
      for (final item in sources) {
        final lease = await service.acquire(item.bundle);
        if (lease == null) continue;
        try {
          final name = _fileName(item.title, modeLabel);
          var target = p.join(folder, name);
          for (var suffix = 2; await File(target).exists(); suffix++) {
            target = p.join(folder, '${p.basenameWithoutExtension(name)} ($suffix).flac');
          }
          final partial = await item.bundle.file(mode).copy(p.join(stage.path, 'stem.flac'));
          WindowsFileTools.moveWithoutReplacing(partial.path, target);
          saved++;
        } on FileSystemException catch (error) {
          log('Could not export a separated track', name: 'StemExporter', error: error);
        } finally {
          await lease.release();
        }
      }
    } finally {
      try { await stage.delete(recursive: true); } on FileSystemException { /* Staging only. */ }
    }
    return (saved: saved, failed: sources.length - saved);
  }

  Future<StemExportResult> saveAs(
      StemService service, Track song, StemMode mode,
      {required String modeLabel}) async {
    if (mode == StemMode.original) throw ArgumentError.value(mode, 'mode');

    final bundle = (await service.availability(song)).bundle;
    if (bundle == null) return StemExportResult.unavailable;
    return saveBundleAs(service, bundle, mode,
        title: song.title, modeLabel: modeLabel);
  }

  Future<StemExportResult> saveBundleAs(
      StemService service, StemBundle bundle, StemMode mode,
      {required String title, required String modeLabel}) async {
    if (mode == StemMode.original) throw ArgumentError.value(mode, 'mode');
    final lease = await service.acquire(bundle);
    if (lease == null) return StemExportResult.unavailable;

    try {
      final source = bundle.file(mode);
      final name = _fileName(title, modeLabel);
      final saved = switch (platform ?? defaultTargetPlatform) {
        TargetPlatform.iOS => await _saveOnIos(source, name),
        TargetPlatform.android => await _save(source, name),
        TargetPlatform.windows => await _saveOnWindows(source, name),
        _ => throw UnsupportedError('Stem export is only available on mobile'),
      };
      return saved ? StemExportResult.saved : StemExportResult.cancelled;
    } finally {
      await lease.release();
    }
  }

  Future<bool> _saveOnWindows(File source, String name) async {
    final destination = await FilePicker.platform.saveFile(
        fileName: name, type: FileType.custom, allowedExtensions: const ['flac']);
    if (destination == null) return false;
    final target = File(destination);
    if (p.extension(destination).toLowerCase() != '.flac' ||
        p.isWithin(source.parent.path, destination) ||
        (await target.exists() && await FileSystemEntity.identical(source.path, destination))) {
      throw const FileSystemException('Choose a FLAC file outside the separation cache');
    }
    final stage = await target.parent.createTemp('.bloomee_stem_');
    try {
      final partial = await source.copy(p.join(stage.path, 'stem.flac'));
      await partial.rename(target.path);
      return true;
    } finally {
      await stage.delete(recursive: true);
    }
  }

  Future<bool> _save(File source, String name) async =>
      await channel.invokeMethod<bool>('save', {
        'path': source.path,
        'name': name,
      }) ??
      false;

  Future<bool> _saveOnIos(File source, String name) async {
    final stage = await (await getTemporaryDirectory())
        .createTemp('bloomee_stem_export_');
    final staged = File(p.join(stage.path, name));
    try {
      // The Files picker uses the source basename for the exported copy.
      await source.copy(staged.path);
      return await _save(staged, name);
    } finally {
      try {
        if (await staged.exists()) await staged.delete();
        await stage.delete();
      } on FileSystemException catch (error) {
        log('Could not remove temporary export',
            name: 'StemExporter', error: error);
      }
    }
  }

  static String _fileName(String title, String modeLabel) {
    final invalid = RegExp(r'[<>:"/\\|?*\x00-\x1f\x7f]');
    final safeTitle = title.replaceAll(invalid, '_').trim();
    final suffix = ' - ${modeLabel.replaceAll(invalid, '_')}.flac';
    var bytes = utf8.encode(suffix).length;
    final prefix = StringBuffer();
    for (final rune in safeTitle.runes) {
      final character = String.fromCharCode(rune);
      bytes += utf8.encode(character).length;
      if (bytes > 180) break;
      prefix.write(character);
    }
    return '${prefix.isEmpty ? AppBrand.name : prefix}$suffix';
  }
}
