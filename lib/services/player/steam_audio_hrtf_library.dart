import 'dart:io';
import 'dart:typed_data';

import 'package:Bloomee/core/models/steam_audio_settings.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'mpv_effect_audio_renderer.dart';
import 'playback_audio_filters.dart';

enum SteamAudioHrtfImportIssue { invalid, tooLarge, storage }

class SteamAudioHrtfImportException implements Exception {
  const SteamAudioHrtfImportException(this.issue);
  final SteamAudioHrtfImportIssue issue;
}

typedef SteamAudioHrtfProfile = ({String id, String name});

/// Profiles are local assets. Settings and presets keep only a content ID, not
/// a path to an iOS security-scoped file or an Android picker cache.
class SteamAudioHrtfLibrary {
  SteamAudioHrtfLibrary(
      {Directory? directory, Future<void> Function(File)? validate})
      : _root = directory,
        _validate = validate ?? _validateWithMpv;

  static const maxBytes = 32 * 1024 * 1024;
  static const _magic = [0x89, 0x48, 0x44, 0x46, 0x0d, 0x0a, 0x1a, 0x0a];
  Directory? _root;
  final Future<void> Function(File) _validate;

  Future<Directory> _directory() async => _root ??= Directory(p.join(
      (await getApplicationSupportDirectory()).path, 'steam-audio-hrtf'));

  File _sofa(Directory root, String id) => File(p.join(root.path, '$id.sofa'));
  File _label(Directory root, String id) => File(p.join(root.path, '$id.name'));

  Future<File?> resolve(String id) async {
    if (!SteamAudioRendering.isHrtfProfileId(id)) return null;
    final file = _sofa(await _directory(), id);
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    final length = await file.length();
    return length > 0 && length <= maxBytes ? file : null;
  }

  Future<SteamAudioHrtfProfile> _profile(Directory root, String id) async {
    final label = _label(root, id);
    String? name;
    try {
      if (await label.exists() && await label.length() <= 512) {
        name = (await label.readAsString()).trim();
      }
    } on FileSystemException {
      // The validated SOFA is sufficient even if its display name was lost.
    } on FormatException {
      // A damaged label must not make other profiles inaccessible.
    }
    return (
      id: id,
      name: name == null || name.isEmpty ? id.substring(0, 8) : name
    );
  }

  Future<List<SteamAudioHrtfProfile>> list() async {
    final root = await _directory();
    if (!await root.exists()) return const [];
    final profiles = <SteamAudioHrtfProfile>[];
    await for (final entry in root.list(followLinks: false)) {
      if (entry is! File || p.extension(entry.path) != '.sofa') continue;
      final id = p.basenameWithoutExtension(entry.path);
      if (await resolve(id) != null) profiles.add(await _profile(root, id));
    }
    return profiles
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  Future<SteamAudioHrtfProfile> importSofa(
      String filename, Stream<List<int>> input) async {
    const invalid =
        SteamAudioHrtfImportException(SteamAudioHrtfImportIssue.invalid);
    const tooLarge =
        SteamAudioHrtfImportException(SteamAudioHrtfImportIssue.tooLarge);
    if (!filename.toLowerCase().endsWith('.sofa')) throw invalid;
    final data = BytesBuilder(copy: false);
    await for (final chunk in input) {
      if (data.length + chunk.length > maxBytes) throw tooLarge;
      data.add(chunk);
    }
    final bytes = data.takeBytes();
    if (bytes.length <= _magic.length ||
        _magic.indexed.any((part) => bytes[part.$1] != part.$2)) {
      throw invalid;
    }

    final id = sha256.convert(bytes).toString();
    final root = await _directory();
    final target = _sofa(root, id);
    final existing = await resolve(id);
    if (existing != null &&
        await existing.length() == bytes.length &&
        (await sha256.bind(existing.openRead()).first).toString() == id) {
      return _profile(root, id);
    }

    await root.create(recursive: true);
    final staging = await root.createTemp('.import-');
    try {
      final candidate =
          await File(p.join(staging.path, 'profile.sofa')).writeAsBytes(bytes);
      try {
        await _validate(candidate);
      } on EffectAudioExportException {
        throw invalid;
      }
      final name = String.fromCharCodes(p
          .basenameWithoutExtension(filename)
          .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '')
          .trim()
          .runes
          .take(96));
      await _label(root, id).writeAsString(name);
      await candidate.rename(target.path);
      return await _profile(root, id);
    } finally {
      await staging.delete(recursive: true);
    }
  }

  Future<void> remove(String id) async {
    if (!SteamAudioRendering.isHrtfProfileId(id)) return;
    final root = await _directory();
    for (final file in [_sofa(root, id), _label(root, id)]) {
      if (await file.exists()) await file.delete();
    }
  }

  static Future<void> _validateWithMpv(File sofa) async {
    const rate = 48000;
    const samples = 4096;
    final pcm = ByteData(44 + samples * 4);
    for (final (offset, text) in [(0, 'RIFF'), (8, 'WAVEfmt '), (36, 'data')]) {
      for (final (index, unit) in text.codeUnits.indexed) {
        pcm.setUint8(offset + index, unit);
      }
    }
    pcm.setUint32(4, pcm.lengthInBytes - 8, Endian.little);
    pcm.setUint32(16, 16, Endian.little);
    pcm.setUint16(20, 1, Endian.little);
    pcm.setUint16(22, 2, Endian.little);
    pcm.setUint32(24, rate, Endian.little);
    pcm.setUint32(28, rate * 4, Endian.little);
    pcm.setUint16(32, 4, Endian.little);
    pcm.setUint16(34, 16, Endian.little);
    pcm.setUint32(40, samples * 4, Endian.little);
    final input = File(p.join(sofa.parent.path, 'probe.wav'));
    await input.writeAsBytes(pcm.buffer.asUint8List());
    // Exercise the higher-order decoder in a separate mpv instance. This also
    // rejects a runtime that accepted the format but failed to render with it.
    await const MpvEffectAudioRenderer()(
      input.uri,
      File(p.join(sofa.parent.path, 'probe-output.wav')),
      (
        filterGraph: '$steamAudioFilterName=${steamAudioSofaOption(sofa.path)}',
        speed: 1
      ),
      EffectAudioExportCancellation(),
      (_) {},
    );
  }
}
