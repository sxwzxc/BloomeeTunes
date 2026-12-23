import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';

enum PerfEvent {
  uiProgressConnect,
  uiProgressDisconnect,
  uiProgressSample,
  enginePosition,
  mediaStatePublication,
  spectrumRead,
  artworkFailure,
  librarySort,
  playCountRead,
  statsWrite,
  queueWrite,
  checkpointWrite,
  preloadRequest,
  preloadReady,
  preloadClear,
  hapticClockCall,
  hapticStatusRead,
  idleStemRelease,
}

/// Build a diagnostic profile with ASTERTUNE_PERF=true. Snapshots contain
/// counts only, not paths, media metadata, per-frame logs or traces.
abstract final class PerformanceProbe {
  static const _enabled =
      !kReleaseMode && bool.fromEnvironment('ASTERTUNE_PERF');
  static final _counts = List<int>.filled(PerfEvent.values.length, 0);
  static final _clock = Stopwatch()..start();

  static void count(PerfEvent event) {
    if (_enabled) _counts[event.index]++;
  }

  static void register() {
    if (!_enabled) return;
    developer.registerExtension('ext.astertune.performance', (_, args) async {
      if (args['reset'] == 'true') {
        _counts.fillRange(0, _counts.length, 0);
        _clock.reset();
      }
      return developer.ServiceExtensionResponse.result(jsonEncode({
        'elapsedMs': _clock.elapsedMilliseconds,
        'counts': {for (final event in PerfEvent.values) event.name: _counts[event.index]},
      }));
    });
  }
}
