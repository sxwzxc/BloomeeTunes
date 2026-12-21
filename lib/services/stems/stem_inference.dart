import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'windows_stem_runtime.dart';

enum StemInferenceMode {
  cpu1('cpu', 1),
  cpu2('cpu', 2),
  cpu4('cpu', 4),
  cpu6('cpu', 6),
  cpu8('cpu', 8),
  xnnpack1('xnnpack', 1),
  xnnpack2('xnnpack', 2),
  xnnpack4('xnnpack', 4),
  webGpu('webgpu', 2),
  qnnGpu('qnnGpu', 2),
  qnnHtp('qnnHtp', 2),
  coreMlAll('coremlAll', 2),
  coreMlGpu('coremlGpu', 2),
  coreMlAne('coremlAne', 2),
  directMl('directml', 2);

  final String backend;
  final int threads;
  const StemInferenceMode(this.backend, this.threads);

  bool get isCpu => backend == 'cpu';
  bool get isQnn => this == qnnGpu || this == qnnHtp;

  static List<StemInferenceMode> forPlatform({
    required bool ios,
    Set<StemInferenceMode> qnn = const {},
  }) =>
      [
        cpu1,
        cpu2,
        cpu4,
        cpu6,
        cpu8,
        if (ios) ...[
          coreMlAll,
          coreMlGpu,
          coreMlAne
        ] else ...[
          xnnpack1,
          xnnpack2,
          xnnpack4,
          webGpu,
          for (final mode in [qnnGpu, qnnHtp])
            if (qnn.contains(mode)) mode,
        ],
      ];

  static Future<List<StemInferenceMode>> available({
    required bool ios,
    bool windows = false,
    Future<Set<StemInferenceMode>> Function() probeQnn = qnnModes,
  }) async {
    if (windows) {
      final capabilities = await WindowsStemRuntime.capabilities();
      if ((capabilities & 1) == 0) return const [];
      return List.unmodifiable([cpu1, cpu2, cpu4, cpu6, cpu8,
        if ((capabilities & 2) != 0) directMl]);
    }
    return List.unmodifiable(forPlatform(ios: ios, qnn: ios ? const {} : await probeQnn()));
  }

  static const _channel = MethodChannel('ls.bloomee/stem_benchmark');

  static Future<Set<StemInferenceMode>> qnnModes() async {
    if (!Platform.isAndroid) return const {};
    try {
      final modes =
          await _channel.invokeListMethod<String>('qnnBackends') ?? [];
      return {
        for (final mode in values)
          if (mode.isQnn && modes.contains(mode.backend)) mode
      };
    } on PlatformException {
      return const {};
    } on MissingPluginException {
      return const {};
    }
  }

  Future<bool> prepare() async {
    if (!isQnn) return true;
    try {
      return await _channel.invokeMethod<bool>('prepareQnn', backend) == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}

typedef StemInferenceSettings = ({
  StemInferenceMode primary,
  StemInferenceMode fallback
});

StemInferenceSettings defaultStemInference({
  required bool ios,
  bool hasQnnHtp = false,
}) {
  if (ios) {
    return (
      primary: StemInferenceMode.coreMlGpu,
      fallback: StemInferenceMode.cpu4,
    );
  }
  return (
    primary: hasQnnHtp ? StemInferenceMode.qnnHtp : StemInferenceMode.xnnpack4,
    fallback: hasQnnHtp ? StemInferenceMode.xnnpack4 : StemInferenceMode.cpu4,
  );
}

extension StoredStemInference on StemInferenceSettings {
  String encode() =>
      jsonEncode({'primary': primary.name, 'fallback': fallback.name});

  static StemInferenceSettings decode(String? encoded,
      List<StemInferenceMode> available, StemInferenceSettings defaults) {
    if (encoded == null) return defaults;
    try {
      final values = jsonDecode(encoded);
      if (values is! Map) return defaults;
      StemInferenceMode? mode(Object? key) =>
          available.where((mode) => mode.name == key).firstOrNull;
      final primary = mode(values['primary']) ?? defaults.primary;
      final fallback = mode(values['fallback']);
      return (
        primary: primary,
        fallback: fallback != null && fallback != primary
            ? fallback
            : defaults.fallback != primary
                ? defaults.fallback
                : defaults.primary,
      );
    } on FormatException {
      return defaults;
    }
  }
}
