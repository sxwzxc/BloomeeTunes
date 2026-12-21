import 'package:Bloomee/services/stems/stem_inference.dart';

import 'app_localizations.dart';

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
