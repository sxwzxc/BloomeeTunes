import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/utils/performance_probe.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

enum MusicHapticsOutputMode {
  mihapticWaveform('MIHAPTIC_WAVEFORM'),
  continuousEnvelope('CONTINUOUS_ENVELOPE');

  final String wireName;
  const MusicHapticsOutputMode(this.wireName);

  static MusicHapticsOutputMode fromWire(String? raw) {
    for (final value in values) {
      if (value.wireName == raw) return value;
    }
    return MusicHapticsOutputMode.mihapticWaveform;
  }
}

enum MusicHapticsFeelMode {
  beat('BEAT'),
  melody('MELODY');

  final String wireName;
  const MusicHapticsFeelMode(this.wireName);

  static MusicHapticsFeelMode fromWire(String? raw) {
    for (final value in values) {
      if (value.wireName == raw) return value;
    }
    return MusicHapticsFeelMode.beat;
  }
}

enum MusicHapticsResponseCurve {
  logarithmic('LOGARITHMIC'),
  linear('LINEAR');

  final String wireName;
  const MusicHapticsResponseCurve(this.wireName);

  static MusicHapticsResponseCurve fromWire(String? raw) {
    for (final value in values) {
      if (value.wireName == raw) return value;
    }
    return MusicHapticsResponseCurve.logarithmic;
  }
}

enum MusicHapticsAnalysisBackend {
  kotlin('KOTLIN'),
  rust('RUST'),
  rustEnhanced('RUST_ENHANCED');

  final String wireName;
  const MusicHapticsAnalysisBackend(this.wireName);

  static MusicHapticsAnalysisBackend fromWire(Object? raw) {
    if (raw == 'RUST_CRISP') return rust;
    if (raw == 'RUST_REACCENT') return rustEnhanced;
    for (final value in values) {
      if (raw == value.wireName) return value;
    }
    return kotlin;
  }
}

enum MusicHapticsAnalysisMode {
  auto('AUTO'),
  bass('BASS'),
  voice('VOICE'),
  broad('BROAD'),
  custom('CUSTOM');

  final String wireName;
  const MusicHapticsAnalysisMode(this.wireName);

  static MusicHapticsAnalysisMode fromWire(String? raw) {
    for (final value in values) {
      if (value.wireName == raw) return value;
    }
    return MusicHapticsAnalysisMode.auto;
  }
}

enum MusicHapticsAnalysisState {
  idle('idle'),
  analyzing('analyzing'),
  ready('ready'),
  unsupportedSource('unsupported_source'),
  error('error');

  final String wireName;
  const MusicHapticsAnalysisState(this.wireName);

  static MusicHapticsAnalysisState fromWire(String? raw) {
    for (final value in values) {
      if (value.wireName == raw) return value;
    }
    return MusicHapticsAnalysisState.idle;
  }
}

class MusicHapticsConfig extends Equatable {
  static const int minStrengthPercent = 10;
  static const int maxStrengthPercent = 200;
  static const int minSensitivityPercent = 0;
  static const int maxSensitivityPercent = 100;
  static const int minLengthPercent = 50;
  static const int maxLengthPercent = 175;
  static const int minTimingMs = -200;
  static const int maxTimingMs = 1000;
  static const int minCustomHz = 40;
  static const int maxCustomHz = 8000;
  static const int minCustomWidthHz = 40;

  static const MusicHapticsConfig defaults = MusicHapticsConfig();

  final bool enabled;
  final int strengthPercent;
  final int sensitivityPercent;
  final int lengthPercent;
  final int timingMs;
  final MusicHapticsOutputMode outputMode;
  final MusicHapticsFeelMode feelMode;
  final MusicHapticsResponseCurve responseCurve;
  final MusicHapticsAnalysisBackend analysisBackend;
  final MusicHapticsAnalysisMode analysisMode;
  final int customLowHz;
  final int customHighHz;

  const MusicHapticsConfig({
    this.enabled = false,
    this.strengthPercent = 100,
    this.sensitivityPercent = 85,
    this.lengthPercent = 100,
    this.timingMs = 0,
    this.outputMode = MusicHapticsOutputMode.mihapticWaveform,
    this.feelMode = MusicHapticsFeelMode.beat,
    this.responseCurve = MusicHapticsResponseCurve.logarithmic,
    this.analysisBackend = MusicHapticsAnalysisBackend.rustEnhanced,
    this.analysisMode = MusicHapticsAnalysisMode.auto,
    this.customLowHz = 80,
    this.customHighHz = 1000,
  });

  static bool isValidCustomBand(int lowHz, int highHz) =>
      lowHz >= minCustomHz &&
      lowHz <= maxCustomHz - minCustomWidthHz &&
      highHz >= lowHz + minCustomWidthHz &&
      highHz <= maxCustomHz;

  static bool isLocalUri(Uri? uri) {
    if (uri == null) return false;
    final scheme = uri.scheme.toLowerCase();
    return scheme == 'file' ||
        scheme == 'content' ||
        scheme == IosMusicReference.scheme ||
        (scheme.isEmpty && uri.path.startsWith('/'));
  }

  MusicHapticsConfig normalized() {
    final safeLow =
        customLowHz.clamp(minCustomHz, maxCustomHz - minCustomWidthHz);
    final safeHigh =
        customHighHz.clamp(safeLow + minCustomWidthHz, maxCustomHz);
    return MusicHapticsConfig(
      enabled: enabled,
      strengthPercent:
          strengthPercent.clamp(minStrengthPercent, maxStrengthPercent),
      sensitivityPercent: sensitivityPercent.clamp(
          minSensitivityPercent, maxSensitivityPercent),
      lengthPercent: lengthPercent.clamp(minLengthPercent, maxLengthPercent),
      timingMs: timingMs.clamp(minTimingMs, maxTimingMs),
      outputMode: outputMode,
      feelMode: feelMode,
      responseCurve: responseCurve,
      analysisBackend: analysisBackend,
      analysisMode: analysisMode,
      customLowHz: safeLow,
      customHighHz: safeHigh,
    );
  }

  MusicHapticsConfig copyWith({
    bool? enabled,
    int? strengthPercent,
    int? sensitivityPercent,
    int? lengthPercent,
    int? timingMs,
    MusicHapticsOutputMode? outputMode,
    MusicHapticsFeelMode? feelMode,
    MusicHapticsResponseCurve? responseCurve,
    MusicHapticsAnalysisBackend? analysisBackend,
    MusicHapticsAnalysisMode? analysisMode,
    int? customLowHz,
    int? customHighHz,
  }) {
    return MusicHapticsConfig(
      enabled: enabled ?? this.enabled,
      strengthPercent: strengthPercent ?? this.strengthPercent,
      sensitivityPercent: sensitivityPercent ?? this.sensitivityPercent,
      lengthPercent: lengthPercent ?? this.lengthPercent,
      timingMs: timingMs ?? this.timingMs,
      outputMode: outputMode ?? this.outputMode,
      feelMode: feelMode ?? this.feelMode,
      responseCurve: responseCurve ?? this.responseCurve,
      analysisBackend: analysisBackend ?? this.analysisBackend,
      analysisMode: analysisMode ?? this.analysisMode,
      customLowHz: customLowHz ?? this.customLowHz,
      customHighHz: customHighHz ?? this.customHighHz,
    ).normalized();
  }

  Map<String, Object> toMap() => {
        'enabled': enabled,
        'strengthPercent': strengthPercent,
        'sensitivityPercent': sensitivityPercent,
        'lengthPercent': lengthPercent,
        'timingMs': timingMs,
        'outputMode': outputMode.wireName,
        'feelMode': feelMode.wireName,
        'responseCurve': responseCurve.wireName,
        'analysisBackend': analysisBackend.wireName,
        'analysisMode': analysisMode.wireName,
        'customLowHz': customLowHz,
        'customHighHz': customHighHz,
      };

  String toJson() => jsonEncode(toMap());

  factory MusicHapticsConfig.fromMap(
    Map<String, dynamic> map, {
    bool? fallbackEnabled,
  }) {
    int readInt(String key, int fallback) {
      final raw = map[key];
      if (raw is int) return raw;
      if (raw is num) return raw.round();
      if (raw is String) return int.tryParse(raw) ?? fallback;
      return fallback;
    }

    return MusicHapticsConfig(
      enabled: (map['enabled'] as bool?) ?? fallbackEnabled ?? false,
      strengthPercent: readInt('strengthPercent', defaults.strengthPercent),
      sensitivityPercent:
          readInt('sensitivityPercent', defaults.sensitivityPercent),
      lengthPercent: readInt('lengthPercent', defaults.lengthPercent),
      timingMs: readInt('timingMs', defaults.timingMs),
      outputMode: MusicHapticsOutputMode.fromWire(map['outputMode'] as String?),
      feelMode: MusicHapticsFeelMode.fromWire(map['feelMode'] as String?),
      responseCurve:
          MusicHapticsResponseCurve.fromWire(map['responseCurve'] as String?),
      analysisBackend: MusicHapticsAnalysisBackend.fromWire(
        map['analysisBackend'] ?? defaults.analysisBackend.wireName,
      ),
      analysisMode:
          MusicHapticsAnalysisMode.fromWire(map['analysisMode'] as String?),
      customLowHz: readInt('customLowHz', defaults.customLowHz),
      customHighHz: readInt('customHighHz', defaults.customHighHz),
    ).normalized();
  }

  factory MusicHapticsConfig.fromJson(
    String? raw, {
    bool? fallbackEnabled,
  }) {
    if (raw == null || raw.trim().isEmpty) {
      return MusicHapticsConfig(enabled: fallbackEnabled ?? false);
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final parsed = MusicHapticsConfig.fromMap(
          decoded,
          fallbackEnabled: fallbackEnabled,
        );
        if (fallbackEnabled != null && !decoded.containsKey('enabled')) {
          return parsed.copyWith(enabled: fallbackEnabled);
        }
        return parsed;
      }
    } catch (_) {
      // Corrupt or legacy config falls back safely to defaults.
    }
    return MusicHapticsConfig(enabled: fallbackEnabled ?? false);
  }

  @override
  List<Object?> get props => [
        enabled,
        strengthPercent,
        sensitivityPercent,
        lengthPercent,
        timingMs,
        outputMode,
        feelMode,
        responseCurve,
        analysisBackend,
        analysisMode,
        customLowHz,
        customHighHz,
      ];
}

class MusicHapticsCapabilities extends Equatable {
  final bool available;
  final bool adjustableStrength;
  final bool miHapticAvailable;

  const MusicHapticsCapabilities({
    this.available = false,
    this.adjustableStrength = false,
    this.miHapticAvailable = false,
  });

  factory MusicHapticsCapabilities.fromMap(Map<Object?, Object?>? map) {
    if (map == null) return const MusicHapticsCapabilities();
    return MusicHapticsCapabilities(
      available: map['available'] == true,
      adjustableStrength: map['adjustableStrength'] == true,
      miHapticAvailable: map['miHapticAvailable'] == true,
    );
  }

  @override
  List<Object?> get props => [available, adjustableStrength, miHapticAvailable];
}

class MusicHapticsStatus extends Equatable {
  final MusicHapticsAnalysisState state;
  final int pulseCount;
  final int levelCount;
  final bool isMelody;
  final bool rustFallback;
  final MusicHapticsCapabilities capabilities;

  const MusicHapticsStatus({
    this.state = MusicHapticsAnalysisState.idle,
    this.pulseCount = 0,
    this.levelCount = 0,
    this.isMelody = false,
    this.rustFallback = false,
    this.capabilities = const MusicHapticsCapabilities(),
  });

  factory MusicHapticsStatus.fromMap(Map<Object?, Object?>? map) {
    if (map == null) return const MusicHapticsStatus();
    return MusicHapticsStatus(
      state: MusicHapticsAnalysisState.fromWire(map['state'] as String?),
      pulseCount: (map['pulseCount'] as num?)?.toInt() ?? 0,
      levelCount: (map['levelCount'] as num?)?.toInt() ?? 0,
      isMelody: map['isMelody'] == true,
      rustFallback: map['rustFallback'] == true,
      capabilities: MusicHapticsCapabilities.fromMap(map),
    );
  }

  @override
  List<Object?> get props =>
      [state, pulseCount, levelCount, isMelody, rustFallback, capabilities];
}

enum HapticMonitorState {
  idle,
  disabled,
  unavailable,
  unsupportedSource,
  analyzing,
  ready,
  error,
}

class HapticMonitorFrame {
  const HapticMonitorFrame(
    this.state, {
    this.drive = 0,
    this.waveform,
    this.spectrum,
    this.bands = 0,
    this.minHz = 30,
    this.maxHz = 8000,
    this.positionMs,
    this.rate = 0,
    this.timelineStartMs,
    this.timelineRevision,
  });

  factory HapticMonitorFrame.fromMap(Map<Object?, Object?> map,
      {HapticMonitorFrame? knownTimeline}) {
    final state = switch (map['state']) {
      'idle' => HapticMonitorState.idle,
      'disabled' => HapticMonitorState.disabled,
      'unavailable' => HapticMonitorState.unavailable,
      'unsupported_source' => HapticMonitorState.unsupportedSource,
      'analyzing' => HapticMonitorState.analyzing,
      'ready' => HapticMonitorState.ready,
      _ => HapticMonitorState.error,
    };
    final start = map['timelineStartMs'] as int?;
    final revision = map['timelineRevision'] as int?;
    final reuse = state == HapticMonitorState.ready &&
        start != null &&
        revision != null &&
        start == knownTimeline?.timelineStartMs &&
        revision == knownTimeline?.timelineRevision;
    return HapticMonitorFrame(
      state,
      drive: (map['drive'] as int? ?? 0).clamp(0, 100),
      waveform: (map['waveform'] as Uint8List?) ??
          (reuse ? knownTimeline!.waveform : null),
      spectrum: (map['spectrum'] as Uint8List?) ??
          (reuse ? knownTimeline!.spectrum : null),
      bands: map['bands'] as int? ?? 0,
      minHz: map['minHz'] as int? ?? 30,
      maxHz: map['maxHz'] as int? ?? 8000,
      positionMs: map['positionMs'] as int?,
      rate: (map['rate'] as num?)?.toDouble() ?? 0,
      timelineStartMs: start,
      timelineRevision: revision,
    );
  }

  final HapticMonitorState state;
  final int drive;
  final Uint8List? waveform;
  final Uint8List? spectrum;
  final int bands;
  final int minHz;
  final int maxHz;
  final int? positionMs;
  final double rate;
  final int? timelineStartMs;
  final int? timelineRevision;
}

/// Bridges the active player's local media source, clock, and haptic profile
/// to the native engine without blocking audio.
class MusicHaptics {
  static const _channel = MethodChannel('ls.bloomee/music_haptics');
  static bool get isAndroid => Platform.isAndroid;
  static bool get isMobile => Platform.isAndroid || Platform.isIOS;

  static Future<bool>? _availableFuture;
  static Future<bool> get available =>
      _availableFuture ??= _checkAvailability();

  static Future<bool> _checkAvailability() async {
    if (!isMobile) return false;
    final caps = await getCapabilities();
    return caps.available;
  }

  static Future<MusicHapticsCapabilities> getCapabilities() async {
    if (!isMobile) return const MusicHapticsCapabilities();
    try {
      final result =
          await _channel.invokeMethod<Map<Object?, Object?>>('capabilities');
      return MusicHapticsCapabilities.fromMap(result);
    } on PlatformException {
      return const MusicHapticsCapabilities();
    } on MissingPluginException {
      return const MusicHapticsCapabilities();
    }
  }

  static Future<MusicHapticsStatus> getStatus() async {
    if (!isMobile) return const MusicHapticsStatus();
    PerformanceProbe.count(PerfEvent.hapticStatusRead);
    try {
      final result =
          await _channel.invokeMethod<Map<Object?, Object?>>('status');
      return MusicHapticsStatus.fromMap(result);
    } on PlatformException {
      return const MusicHapticsStatus();
    } on MissingPluginException {
      return const MusicHapticsStatus();
    }
  }

  static Future<HapticMonitorFrame?> readMonitor(Duration position,
      {HapticMonitorFrame? knownTimeline}) async {
    if (!isMobile) {
      return const HapticMonitorFrame(HapticMonitorState.unavailable);
    }
    try {
      final result = await _channel.invokeMapMethod<Object?, Object?>(
        'telemetry',
        {
          'position': position.inMilliseconds,
          if (knownTimeline?.waveform != null &&
              knownTimeline?.spectrum != null) ...{
            'timelineStartMs': knownTimeline!.timelineStartMs,
            'timelineRevision': knownTimeline.timelineRevision,
          },
        },
      );
      return result == null
          ? null
          : HapticMonitorFrame.fromMap(result, knownTimeline: knownTimeline);
    } on PlatformException {
      return const HapticMonitorFrame(HapticMonitorState.error);
    } on MissingPluginException {
      return const HapticMonitorFrame(HapticMonitorState.unavailable);
    }
  }

  static Future<void> previewConfig(MusicHapticsConfig config) async {
    if (!isMobile) return;
    await _invoke('preview', config.normalized().toMap());
  }

  MusicHapticsConfig _config = MusicHapticsConfig.defaults;
  Uri? _source;
  Uri? _nextSource;
  int? _lastPosition;
  double? _lastRate;

  MusicHapticsConfig get config => _config;

  void setConfig(MusicHapticsConfig next) {
    final normalized = next.normalized();
    if (!isMobile) {
      _config = normalized;
      return;
    }
    final changed = normalized != _config;
    final becameEnabled = !_config.enabled && normalized.enabled;
    _config = normalized;
    if (!changed) return;

    _lastPosition = null;
    _send('configure', _config.toMap());
    if (becameEnabled && _source != null) {
      _publishSource();
      _publishNextSource();
    } else if (!_config.enabled) {
      _send('suspend');
    }
  }

  void setEnabled(bool enabled) {
    setConfig(_config.copyWith(enabled: enabled));
  }

  void setSource(Uri? source) {
    if (!isMobile) return;
    if (_source == source) return;
    _source = source;
    _nextSource = null;
    _lastPosition = null;
    _lastRate = null;
    _publishSource();
  }

  void setNextSource(Uri? source) {
    if (!isMobile) return;
    final local = MusicHapticsConfig.isLocalUri(source) ? source : null;
    if (_nextSource == local) return;
    _nextSource = local;
    _publishNextSource();
  }

  void _publishNextSource() =>
      _send('nextSource', {'uri': _nextSource?.toString()});

  void _publishSource() {
    final source = _source;
    if (source == null) {
      _send('clear');
    } else {
      _send('source', {'uri': source.toString()});
    }
  }

  void sync(Duration position, double rate) {
    if (!isMobile ||
        !_config.enabled ||
        !MusicHapticsConfig.isLocalUri(_source)) {
      return;
    }
    // Core Haptics ignores clocks outside an active iOS scene. Android's
    // background haptic playback is a separate, supported consumer.
    if (Platform.isIOS) {
      final lifecycle = SchedulerBinding.instance.lifecycleState;
      if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
        _lastPosition = null;
        return;
      }
    }
    final ms = position.inMilliseconds;
    if (ms == _lastPosition && rate == _lastRate) return;
    _lastPosition = ms;
    _lastRate = rate;
    PerformanceProbe.count(PerfEvent.hapticClockCall);
    _send('sync', {'position': ms, 'rate': rate});
  }

  void suspend() {
    if (!isMobile) return;
    if (_lastPosition == null) return;
    _lastPosition = null;
    _send('suspend');
  }

  void preview([MusicHapticsConfig? overrideConfig]) {
    if (!isMobile) return;
    final target = (overrideConfig ?? _config).normalized();
    _send('preview', target.toMap());
  }

  static void _send(String method, [Map<String, Object?>? arguments]) {
    unawaited(_invoke(method, arguments));
  }

  static Future<void> _invoke(
      String method, Map<String, Object?>? arguments) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on PlatformException {
      // Haptics is optional; platform errors cannot affect playback.
    } on MissingPluginException {
      // An AudioService engine may briefly have no attached Activity.
    }
  }
}
