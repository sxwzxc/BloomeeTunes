import 'package:Bloomee/core/models/lyrics_models.dart';

/// Last line that has actually started, including duplicate timestamps.
/// Before the first timestamp there is deliberately no active lyric.
int lyricIndexAt(List<ParsedLyric> lines, Duration position) {
  var low = 0;
  var high = lines.length;
  while (low < high) {
    final middle = (low + high) >> 1;
    if (lines[middle].start <= position) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return low - 1;
}

/// The original time range for a line-only karaoke sweep. A final line
/// without an authored end can use the track end, on the same offset clock.
Duration? lyricSweepEnd(ParsedLyric line, Duration? nextStart,
    {Duration? trackEnd}) {
  final end = line.end ?? nextStart ?? trackEnd;
  return end != null && end > line.start ? end : null;
}

/// Interpolate between two nearby playback samples for the visible lyric clock.
///
/// Returning the full sample interval keeps the display clock alive until the
/// next sample. A shorter fixed cap leaves a visible gap on sources that emit
/// position updates less often than that cap.
Duration? lyricClockInterpolationDuration(Duration delta) {
  if (delta <= Duration.zero || delta > const Duration(milliseconds: 600)) {
    return null;
  }
  // Keep the word clock responsive to the next native sample. A long native
  // polling gap should not leave an animation running long enough for a late
  // or duplicated sample to reverse it on the following frame.
  return delta < const Duration(milliseconds: 64)
      ? delta
      : const Duration(milliseconds: 64);
}

Duration lyricSeekPosition(Duration start, Duration offset, Duration duration) {
  var position = start - offset;
  if (position.isNegative) position = Duration.zero;
  if (duration > Duration.zero && position > duration) return duration;
  return position;
}
