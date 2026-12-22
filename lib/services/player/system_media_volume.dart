import 'dart:developer';

import 'package:flutter/services.dart';

/// The device's media volume, independent of the playback engine's deck gains.
abstract final class SystemMediaVolume {
  static const channel = MethodChannel('ls.bloomee/system_media_volume');

  static Future<double?> read() => _request('get');

  /// Returns the actual level, or null when the output cannot be adjusted.
  static Future<double?> set(double level) => level.isFinite
      ? _request('set', level.clamp(0.0, 1.0))
      : Future.value(null);

  static Future<double?> _request(String method, [double? level]) async {
    try {
      final value = await channel.invokeMethod<double>(method, level);
      return value != null && value.isFinite ? value.clamp(0.0, 1.0) : null;
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error, stack) {
      log('System media volume is unavailable',
          name: 'SystemMediaVolume', error: error, stackTrace: stack);
      return null;
    }
  }
}
