import 'dart:async';

import 'package:flutter/services.dart';

import 'stem_models.dart';

final class StemPlatformPolicy {
  static const _channel = MethodChannel('ls.bloomee/stem_policy');
  static const _display = MethodChannel('ls.bloomee/stem_display');
  final _expirations = StreamController<String>.broadcast();

  StemPlatformPolicy() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'expire' && call.arguments is String) {
        _expirations.add(call.arguments as String);
      }
    });
  }

  Stream<String> get expirations => _expirations.stream;

  Future<StemIssue?> check(StemPriority priority, int bytes) async {
    final result = await _channel.invokeMethod<String>('check', {
      'lookahead': priority == StemPriority.lookahead,
      'bytes': bytes,
    });
    return result == null ? null : StemIssue.values.byName(result);
  }

  Future<bool> begin(String id, String track, StemNotice notice) async =>
      await _channel.invokeMethod<bool>('begin', {
        'id': id,
        'track': track,
        'title': notice.title,
        'cancel': notice.cancel,
      }) ??
      false;

  Future<void> progress(String id, int units) =>
      _channel.invokeMethod<void>('progress', {'id': id, 'units': units});

  Future<void> end(String id, bool success) =>
      _channel.invokeMethod<void>('end', {'id': id, 'success': success});

  Future<void> setScreenAwake(bool enabled) =>
      _display.invokeMethod<void>('setAwake', enabled);

  Future<void> dispose() async {
    _channel.setMethodCallHandler(null);
    await _expirations.close();
  }
}
