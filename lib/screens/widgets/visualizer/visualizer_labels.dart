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
        VisualStyle.tunnel => l.visualizerTunnel,
        VisualStyle.kaleidoscope => l.visualizerKaleidoscope,
        VisualStyle.plasma => l.visualizerPlasma,
        VisualStyle.warp => l.visualizerWarp,
        VisualStyle.blackHole => l.visualizerBlackHole,
        VisualStyle.constellation => l.visualizerConstellation,
      };

  IconData get icon => switch (this) {
        VisualStyle.retro => Icons.equalizer_rounded,
        VisualStyle.halo => Icons.blur_circular_rounded,
        VisualStyle.aurora => Icons.waves_rounded,
        VisualStyle.scope => Icons.monitor_heart_outlined,
        VisualStyle.ridges => Icons.landscape_outlined,
        VisualStyle.stars => Icons.auto_awesome_outlined,
        VisualStyle.tunnel => Icons.hexagon_outlined,
        VisualStyle.kaleidoscope => Icons.filter_vintage_outlined,
        VisualStyle.plasma => Icons.water_drop_outlined,
        VisualStyle.warp => Icons.flare_rounded,
        VisualStyle.blackHole => Icons.donut_large_rounded,
        VisualStyle.constellation => Icons.hub_outlined,
      };
}

extension VisualPaletteLabel on VisualPalette {
  String label(AppLocalizations l) => switch (this) {
        VisualPalette.classic => l.visualizerClassic,
        VisualPalette.cyan => l.visualizerCyan,
        VisualPalette.amber => l.visualizerAmber,
        VisualPalette.bloom => l.visualizerBloom,
        VisualPalette.ice => l.visualizerIce,
        VisualPalette.neon => l.visualizerNeon,
        VisualPalette.gold => l.visualizerGold,
        VisualPalette.violet => l.visualizerViolet,
        VisualPalette.artwork => l.visualizerArtwork,
      };
}

extension VisualModeLabel on PlayerVisualMode {
  String label(AppLocalizations l) => switch (this) {
        PlayerVisualMode.cover => l.visualizerCover,
        PlayerVisualMode.visualizer => l.visualizerOnly,
        PlayerVisualMode.both => l.visualizerBoth,
      };
}

extension SurfaceLabel on VisualSurface {
  String label(AppLocalizations l) => switch (this) {
        VisualSurface.player => l.visualizerPlayer,
        VisualSurface.lyrics => l.lyricsTitle,
        VisualSurface.stage => l.visualizerStageTitle,
      };
}
