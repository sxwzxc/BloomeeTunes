import 'dart:convert';

import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/services/stems/stem_inference.dart';

/// Explicit allowlist: device paths, credentials, plugin storage, queue state,
/// repository URLs and startup flags must never travel in a portable backup.
class BackupSettingsPolicy {
  static const booleanKeys = {
    SettingKeys.autoUpdateNotify,
    SettingKeys.autoSlideCharts,
    SettingKeys.autoPlay,
    SettingKeys.autoResolveUnavailableTracks,
    SettingKeys.eqEnabled,
    SettingKeys.autoGetCountry,
    SettingKeys.autoSaveLyrics,
    SettingKeys.feedOnHome,
    SettingKeys.stemAutoSeparate,
    SettingKeys.stemAutoLookahead,
  };
  static const stringKeys = {
    SettingKeys.strmQuality,
    SettingKeys.crossfadeDuration,
    SettingKeys.eqBandGains,
    SettingKeys.eqPreset,
    SettingKeys.eqSource,
    SettingKeys.downQuality,
    SettingKeys.historyClearTime,
    SettingKeys.languageCode,
    SettingKeys.countryCode,
    SettingKeys.chartShowMap,
    SettingKeys.localMusicConfirmDelete,
    SettingKeys.playbackAudioSettings,
    SettingKeys.visualizer,
    SettingKeys.stemInference,
  };
  static bool supports(String key) =>
      booleanKeys.contains(key) || stringKeys.contains(key);

  static bool valid(String key, dynamic value) {
    if (key == SettingKeys.localMusicConfirmDelete && value is bool) return true;
    if (booleanKeys.contains(key)) return value is bool;
    if (!stringKeys.contains(key) || value is! String) return false;
    switch (key) {
      case SettingKeys.historyClearTime:
        return ['3', '7', '14', '30', '60', '90', '180', '365'].contains(value);
      case SettingKeys.languageCode:
        return ['', 'en', 'de', 'es', 'fr', 'hi', 'ja', 'ko', 'pt', 'pt-br',
          'pt_br', 'tr', 'zh'].contains(value.toLowerCase());
      case SettingKeys.localMusicConfirmDelete:
        return value == 'true' || value == 'false';
      case SettingKeys.playbackAudioSettings:
        return _roundTrips(value, () => PlaybackAudioSettings.fromJson(value).toJson());
      case SettingKeys.visualizer:
        return _roundTrips(value, () => VisualizerSettings.fromJson(value).toJson());
      case SettingKeys.stemInference:
        try {
          final modes = jsonDecode(value);
          final names = StemInferenceMode.values.map((mode) => mode.name).toSet();
          return modes is Map && modes.length == 2 &&
              names.contains(modes['primary']) && names.contains(modes['fallback']) &&
              modes['primary'] != modes['fallback'];
        } on FormatException {
          return false;
        }
      case SettingKeys.countryCode:
        return RegExp(r'^[A-Za-z]{2}$').hasMatch(value);
      case SettingKeys.eqSource:
        return ['builtin', 'device'].contains(value);
      case SettingKeys.crossfadeDuration:
        final number = int.tryParse(value);
        return number != null && number >= 0 && number <= 12;
      case SettingKeys.eqBandGains:
        try {
          final gains = jsonDecode(value);
          return gains is List &&
              gains.length == 10 &&
              gains.every((v) => v is num && v.isFinite && v >= -15 && v <= 15);
        } catch (_) {
          return false;
        }
      case SettingKeys.chartShowMap:
        try {
          final map = jsonDecode(value);
          return map is Map<String, dynamic> &&
              map.values.every((v) => v is bool);
        } catch (_) {
          return false;
        }
      default:
        return value.length <= 256;
    }
  }

  // The models deliberately default or clamp malformed settings at startup.
  // Portable input must be lossless: no silently discarded keys or values.
  static bool _roundTrips(String raw, String Function() normalized) {
    if (raw.length > 64 * 1024) return false;
    try {
      return _same(jsonDecode(raw), jsonDecode(normalized()));
    } catch (_) {
      return false;
    }
  }

  static bool _same(Object? a, Object? b) {
    if (a is List && b is List) {
      return a.length == b.length &&
          a.indexed.every((entry) => _same(entry.$2, b[entry.$1]));
    }
    if (a is Map && b is Map) {
      return a.length == b.length && a.keys.every((key) =>
          b.containsKey(key) && _same(a[key], b[key]));
    }
    return a == b;
  }
}
