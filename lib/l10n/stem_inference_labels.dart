import 'package:Bloomee/services/stems/stem_inference.dart';

import 'app_localizations.dart';

String stemProcessingLabel(AppLocalizations l10n, String? percent) {
  final language = l10n.localeName.split(RegExp('[_-]')).first;
  final label = switch (language) {
    'de' => 'Verarbeitung',
    'es' => 'Procesando',
    'fr' => 'Traitement',
    'hi' =>
      '\u092a\u094d\u0930\u0915\u094d\u0930\u093f\u092f\u093e \u091c\u093e\u0930\u0940',
    'ja' => '\u51e6\u7406\u4e2d',
    'ko' => '\ucc98\ub9ac \uc911',
    'pt' => 'Processando',
    'tr' => '\u0130\u015fleniyor',
    'zh' => '\u5904\u7406\u4e2d',
    _ => 'Processing',
  };
  if (percent == null) return label;
  final separator = language == 'zh' || language == 'ja' ? '' : ' ';
  return '$label$separator$percent';
}

String stemInferenceLabel(AppLocalizations l10n, StemInferenceMode mode) =>
    switch (mode) {
      StemInferenceMode.webGpu => 'WebGPU (Vulkan)',
      StemInferenceMode.directMl => 'DirectML (GPU)',
      StemInferenceMode.qnnGpu => 'QNN (Adreno GPU)',
      StemInferenceMode.qnnHtp => 'QNN (Hexagon HTP)',
      StemInferenceMode.coreMlAll => l10n.stemBenchmarkCoreMlAuto,
      StemInferenceMode.coreMlGpu => 'Core ML (CPU + GPU)',
      StemInferenceMode.coreMlAne => 'Core ML (CPU + ANE)',
      _ =>
        l10n.stemBenchmarkThreads(mode.isCpu ? 'CPU' : 'XNNPACK', mode.threads),
    };
