import 'dart:convert';

import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/repository/bloomee/settings_repository.dart';
import 'music_haptics.dart';

final class PlaybackPreferences {
  const PlaybackPreferences({required this.crossfade, required this.haptics,
    required this.gains, required this.enabled, required this.source, required this.preset});

  final int crossfade;
  final MusicHapticsConfig haptics;
  final List<double> gains;
  final bool enabled;
  final String source;
  final String preset;

  static const defaultCrossfade = 2;
  static int normalizeCrossfade(int? seconds) =>
      (seconds ?? defaultCrossfade).clamp(0, 12);

  static List<double> normalizeGains(List<num> values) => List.unmodifiable(
      values.length == 10 && values.every((v) => v.isFinite)
          ? values.map((v) => v.toDouble().clamp(-15.0, 15.0))
          : List<double>.filled(10, 0));

  static List<double> _parseGains(String? raw) {
    if (raw != null) {
      try {
        final list = jsonDecode(raw);
        if (list is List && list.every((v) => v is num)) {
          return normalizeGains(list.cast<num>());
        }
      } on FormatException {
        // A corrupt curve must not prevent loading other preferences.
      }
    }
    return normalizeGains(const []);
  }

  static Future<PlaybackPreferences> read(SettingsRepository repo) async {
    final (fade, hapticsOn, config, enabled, gains, source, preset) = await (
      repo.getSettingStr(SettingKeys.crossfadeDuration),
      repo.getSettingBool(SettingKeys.musicHapticsEnabled),
      repo.getSettingStr(SettingKeys.musicHapticsConfig),
      repo.getSettingBool(SettingKeys.eqEnabled),
      repo.getSettingStr(SettingKeys.eqBandGains),
      repo.getSettingStr(SettingKeys.eqSource),
      repo.getSettingStr(SettingKeys.eqPreset),
    ).wait;
    return PlaybackPreferences(
      crossfade: normalizeCrossfade(int.tryParse(fade?.trim() ?? '')),
      haptics: MusicHapticsConfig.fromJson(config, fallbackEnabled: hapticsOn ?? false)
          .copyWith(enabled: hapticsOn ?? false),
      gains: _parseGains(gains),
      enabled: enabled ?? false,
      source: source == EqSourceValues.device ? EqSourceValues.device : EqSourceValues.builtin,
      preset: preset ?? 'Flat',
    );
  }
}
