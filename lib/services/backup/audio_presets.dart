import 'dart:convert';
import 'dart:io';

import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/core/models/backup/backup_settings_policy.dart';
import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'backup_files.dart';
import 'serial_executor.dart';

final class AudioPreset {
  const AudioPreset(this.name, this.effects, this.enabled, this.gains);
  static const format = 'bloomee.audio-preset';
  final String name;
  final PlaybackAudioSettings effects;
  final bool enabled;
  final List<double> gains;

  Map<String, Object> toJson() => {
    'format': format, 'v': 1, 'name': name, 'effects': effects.toJson(),
    'eqEnabled': enabled, 'eqBandGains': gains,
  };

  static AudioPreset parse(Object? value) {
    if (value is! Map || value['format'] != format || value['v'] != 1 ||
        value['name'] is! String || value['eqEnabled'] is! bool ||
        !BackupSettingsPolicy.valid(SettingKeys.playbackAudioSettings, value['effects']) ||
        !BackupSettingsPolicy.valid(SettingKeys.eqBandGains, jsonEncode(value['eqBandGains']))) {
      throw const FormatException('Invalid audio preset');
    }
    final name = value['name'] as String;
    if (name.trim().isEmpty || name.length > 80 || name.contains(RegExp(r'[\x00-\x1f]'))) {
      throw const FormatException('Invalid audio preset name');
    }
    return AudioPreset(name.trim(), PlaybackAudioSettings.fromJson(value['effects'] as String),
        value['eqEnabled'] as bool,
        List.unmodifiable((value['eqBandGains'] as List).cast<num>().map((gain) => gain.toDouble())));
  }
}

final class AudioPresets {
  AudioPresets(this._settings);
  factory AudioPresets.local() => AudioPresets(SettingsDAO(DBProvider.db));
  static const _key = 'savedAudioPresets';
  static const _limit = 64;
  static const _maxBytes = 128 * 1024;
  static final _writes = SerialExecutor();
  final SettingsDAO _settings;
  final _files = BackupFiles();

  bool get canShare => _files.canShareFiles;

  Future<List<AudioPreset>> read() async {
    final raw = await _settings.getSettingStr(_key);
    if (raw == null) return [];
    final data = jsonDecode(raw);
    if (data is! List || data.length > _limit) throw const FormatException('Invalid stored presets');
    return data.map(AudioPreset.parse).toList();
  }

  Future<bool> save(AudioPreset value, {bool replace = false}) => _writes.run(() async {
    final preset = AudioPreset.parse(value.toJson());
    final presets = await read();
    final index = presets.indexWhere((item) => item.name.toLowerCase() == preset.name.toLowerCase());
    if (index >= 0) {
      if (!replace) return false;
      presets[index] = preset;
    } else {
      if (presets.length >= _limit) throw StateError('Too many saved presets');
      presets.add(preset);
    }
    await _saveList(presets);
    return true;
  });

  Future<void> remove(String name) => _writes.run(() async {
    final presets = await read();
    await _saveList(presets..removeWhere((preset) => preset.name == name));
  });

  Future<void> _saveList(List<AudioPreset> values) =>
      _settings.putSettingStr(_key, jsonEncode(values.map((value) => value.toJson()).toList()));

  Future<AudioPreset?> pick() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.custom,
        allowedExtensions: const ['json'], withReadStream: true);
    final file = result?.files.single;
    if (file == null) return null;
    if (file.size > _maxBytes) throw const FormatException('Audio preset is too large');
    final stream = file.readStream ?? (file.path == null ? null : File(file.path!).openRead());
    if (stream == null) throw const FileSystemException('Audio preset is unavailable');
    final bytes = <int>[];
    await for (final chunk in stream) {
      if (bytes.length + chunk.length > _maxBytes) throw const FormatException('Audio preset is too large');
      bytes.addAll(chunk);
    }
    return AudioPreset.parse(jsonDecode(utf8.decode(bytes)));
  }

  Future<void> export(AudioPreset value, {bool share = false}) async {
    final directory = await (await getTemporaryDirectory()).createTemp('bloomee_preset_');
    try {
      final file = File(p.join(directory.path, BackupFiles.safeName('${value.name}.json')));
      await file.writeAsString(jsonEncode(value.toJson()), flush: true);
      if (share) {
        await _files.share(file.path);
      } else {
        await _files.save(file.path);
      }
    } finally {
      await directory.delete(recursive: true);
    }
  }
}
