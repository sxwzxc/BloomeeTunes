import 'dart:convert';

import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/player/playback_session.dart';
import 'package:flutter_test/flutter_test.dart';

class _Settings implements SettingsDAO {
  String? checkpoint;

  @override
  Future<String?> getSettingStr(String key, {String? defaultValue}) async {
    expect(key, SettingKeys.playbackCheckpoint);
    return checkpoint ?? defaultValue;
  }

  @override
  Future<void> putSettingStr(String key, String value) async {
    expect(key, SettingKeys.playbackCheckpoint);
    checkpoint = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const saved = (
    id: 'song',
    position: Duration(seconds: 29),
    volume: 0.35,
    muted: true,
  );

  for (final supportsAppVolume in [false, true]) {
    test(
        'legacy checkpoints preserve position (app volume: $supportsAppVolume)',
        () async {
      final settings = _Settings()
        ..checkpoint = jsonEncode({
          'v': 1,
          'id': saved.id,
          'ms': saved.position.inMilliseconds,
          'rememberPosition': true,
          'rememberVolume': true,
          'volume': saved.volume,
          'muted': saved.muted,
        });
      final session = PlaybackSession(
        settings,
        supportsAppVolume: supportsAppVolume,
        capture: () => saved,
        saveQueue: () async {},
        onFailure: () => fail('Could not save the playback checkpoint'),
      );
      expect(session.options.value.volume, supportsAppVolume);
      final restored = (await session.restore())!;
      expect(restored.id, saved.id);
      expect(restored.position, saved.position);
      expect(restored.volume, supportsAppVolume ? saved.volume : 1);
      expect(restored.muted, supportsAppVolume);

      await session.setOptions((position: true, volume: true));
      expect(session.options.value.volume, supportsAppVolume);
      final stored = jsonDecode(settings.checkpoint!) as Map;
      expect(stored['ms'], saved.position.inMilliseconds);
      expect(stored['rememberVolume'], supportsAppVolume);
      expect(stored['volume'], supportsAppVolume ? saved.volume : null);
      expect(stored['muted'], supportsAppVolume ? true : null);
    });
  }
}
