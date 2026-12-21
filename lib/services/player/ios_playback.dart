import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:flutter/services.dart';

class IosPlayback {
  static const channel = MethodChannel('ls.bloomee/ios_playback');
  static final events = const EventChannel('ls.bloomee/ios_playback_events')
      .receiveBroadcastStream()
      .cast<Map<Object?, Object?>>();
  static int _lastSession = 0;

  static bool handles(Uri uri) =>
      uri.scheme == IosMusicReference.scheme &&
      uri.host == IosMusicKind.system.name;

  final int id = ++_lastSession;

  Future<Map<String, Object?>?> open(
    Uri uri, {
    required bool play,
    required bool loop,
    required double volume,
    required double speed,
    required Duration position,
  }) =>
      channel.invokeMapMethod<String, Object?>('open', {
        'session': id,
        'uri': uri.toString(),
        'play': play,
        'loop': loop,
        'volume': volume,
        'speed': speed,
        'position': position.inMilliseconds,
      });

  Future<void> send(String method, [Object? value]) =>
      channel.invokeMethod<void>(method, {'session': id, 'value': value});

  Future<Uint8List?> spectrum(int startMs) => channel.invokeMethod<Uint8List>(
        'spectrum',
        {'session': id, 'startMs': startMs},
      );

  Future<void> seek(Duration position) => channel.invokeMethod<void>(
        'seek',
        {'session': id, 'position': position.inMilliseconds},
      );
}
