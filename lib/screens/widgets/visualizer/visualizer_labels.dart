import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:flutter/material.dart';

extension VisualStyleLabel on VisualStyle {
  String label(AppLocalizations l) => switch (this) {
        VisualStyle.retro => l.visualizerRetro,
        VisualStyle.halo => l.visualizerHalo,
        VisualStyle.aurora => l.visualizerAurora,
        VisualStyle.scope => l.visualizerScope,
        VisualStyle.ridges => l.visualizerRidges,
        VisualStyle.stars => l.visualizerStars,
      };

  IconData get icon => switch (this) {
        VisualStyle.retro => Icons.equalizer_rounded,
        VisualStyle.halo => Icons.blur_circular_rounded,
        VisualStyle.aurora => Icons.waves_rounded,
        VisualStyle.scope => Icons.monitor_heart_outlined,
        VisualStyle.ridges => Icons.landscape_outlined,
        VisualStyle.stars => Icons.auto_awesome_outlined,
      };
}

extension VisualPaletteLabel on VisualPalette {
  String label(AppLocalizations l) => switch (this) {
        VisualPalette.classic => l.visualizerClassic,
        VisualPalette.cyan => l.visualizerCyan,
        VisualPalette.amber => l.visualizerAmber,
        VisualPalette.bloom => l.visualizerBloom,
        VisualPalette.artwork => l.visualizerArtwork,
      };
}

extension SurfaceLabel on VisualSurface {
  String label(AppLocalizations l) => switch (this) {
        VisualSurface.player => l.visualizerPlayer,
        VisualSurface.lyrics => l.lyricsTitle,
        VisualSurface.stage => l.visualizerStageTitle,
      };
}
