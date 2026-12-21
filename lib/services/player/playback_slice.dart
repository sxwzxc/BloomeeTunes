import 'package:Bloomee/plugins/utils/media_id.dart';

/// CUE tracks refer to a registered local recording, never to a path from a
/// playlist or backup. Their public timeline is relative to INDEX 01.
final class PlaybackSlice {
  final String recordingId;
  final Duration start;
  final Duration end;

  const PlaybackSlice(this.recordingId, this.start, this.end);

  Duration get length => end - start;
  String get id => buildMediaId('cue',
      '${start.inMilliseconds}:${end.inMilliseconds}:${localIdOf(recordingId)}');

  static PlaybackSlice? parse(String id) {
    final parts = tryParseMediaId(id);
    if (parts == null || parts.pluginId != 'cue') return null;
    final match = RegExp(r'^(\d{1,10}):(\d{1,10}):([a-zA-Z0-9_-]{1,128})$')
        .firstMatch(parts.localId);
    if (match == null) return null;
    final start = int.parse(match[1]!);
    final end = int.parse(match[2]!);
    if (end <= start) return null;
    return PlaybackSlice(buildMediaId(kLocalPluginId, match[3]!),
        Duration(milliseconds: start), Duration(milliseconds: end));
  }

  Duration relative(Duration value) => Duration(
      microseconds: (value - start).inMicroseconds.clamp(0, length.inMicroseconds));
}
