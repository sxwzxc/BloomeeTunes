import 'dart:convert';

import 'package:equatable/equatable.dart';

enum VisualSurface { player, lyrics, stage }

enum PlayerVisualMode { cover, visualizer, both }

enum VisualStyle {
  retro,
  halo,
  aurora,
  scope,
  ridges,
  stars,
  tunnel,
  kaleidoscope,
  plasma,
  warp,
  blackHole,
  constellation;

  bool get isCosmic => switch (this) {
        tunnel ||
        kaleidoscope ||
        plasma ||
        warp ||
        blackHole ||
        constellation =>
          true,
        _ => false,
      };
}

enum VisualPalette {
  classic,
  cyan,
  amber,
  bloom,
  ice,
  neon,
  gold,
  violet,
  artwork
}

class VisualParams extends Equatable {
  const VisualParams({
    this.palette = VisualPalette.classic,
    this.bands = 32,
    this.fall = 100,
    this.sensitivity = 100,
    this.holdMs = 300,
    this.segmented = true,
    this.grid = true,
    this.glow = true,
    this.speed = 100,
    this.density = 60,
    this.trails = 4,
  });

  final VisualPalette palette;
  final int bands, fall, sensitivity, holdMs, speed, density, trails;
  final bool segmented, grid, glow;

  static VisualParams defaults(VisualStyle style) => switch (style) {
        VisualStyle.retro => const VisualParams(),
        VisualStyle.halo =>
          const VisualParams(palette: VisualPalette.artwork, bands: 48),
        VisualStyle.aurora =>
          const VisualParams(palette: VisualPalette.bloom, fall: 70),
        VisualStyle.scope => const VisualParams(palette: VisualPalette.cyan),
        VisualStyle.ridges => const VisualParams(
            palette: VisualPalette.amber, bands: 48, trails: 10),
        VisualStyle.stars =>
          const VisualParams(palette: VisualPalette.bloom, density: 80),
        VisualStyle.tunnel ||
        VisualStyle.warp ||
        VisualStyle.constellation =>
          const VisualParams(palette: VisualPalette.ice, bands: 48),
        VisualStyle.kaleidoscope =>
          const VisualParams(palette: VisualPalette.neon, bands: 48),
        VisualStyle.plasma =>
          const VisualParams(palette: VisualPalette.violet, bands: 48),
        VisualStyle.blackHole =>
          const VisualParams(palette: VisualPalette.gold, bands: 48),
      };

  VisualParams copyWith(
          {VisualPalette? palette,
          int? bands,
          int? fall,
          int? sensitivity,
          int? holdMs,
          bool? segmented,
          bool? grid,
          bool? glow,
          int? speed,
          int? density,
          int? trails}) =>
      VisualParams(
        palette: palette ?? this.palette,
        bands: (bands ?? this.bands).clamp(12, 48),
        fall: (fall ?? this.fall).clamp(40, 220),
        sensitivity: (sensitivity ?? this.sensitivity).clamp(40, 200),
        holdMs: (holdMs ?? this.holdMs).clamp(50, 800),
        segmented: segmented ?? this.segmented,
        grid: grid ?? this.grid,
        glow: glow ?? this.glow,
        speed: (speed ?? this.speed).clamp(20, 200),
        density: (density ?? this.density).clamp(10, 100),
        trails: (trails ?? this.trails).clamp(1, 16),
      );

  Map<String, Object> toMap() => {
        'palette': palette.name,
        'bands': bands,
        'fall': fall,
        'sensitivity': sensitivity,
        'holdMs': holdMs,
        'segmented': segmented,
        'grid': grid,
        'glow': glow,
        'speed': speed,
        'density': density,
        'trails': trails,
      };

  factory VisualParams.fromMap(VisualStyle style, Map map) {
    T? field<T>(String key) => map[key] is T ? map[key] as T : null;
    return defaults(style).copyWith(
      palette: VisualPalette.values
          .where((v) => v.name == map['palette'])
          .firstOrNull,
      bands: field('bands'),
      fall: field('fall'),
      sensitivity: field('sensitivity'),
      holdMs: field('holdMs'),
      segmented: field('segmented'),
      grid: field('grid'),
      glow: field('glow'),
      speed: field('speed'),
      density: field('density'),
      trails: field('trails'),
    );
  }

  @override
  List<Object> get props => [
        palette,
        bands,
        fall,
        sensitivity,
        holdMs,
        segmented,
        grid,
        glow,
        speed,
        density,
        trails
      ];
}

class VisualizerProfile extends Equatable {
  const VisualizerProfile(this.style,
      {this.enabled = true,
      this.blendCover = false,
      this.showLyrics = false,
      Map<VisualStyle, VisualParams> saved = const {}})
      : _saved = saved;
  final VisualStyle style;
  final bool enabled;
  final bool blendCover;
  PlayerVisualMode get playerMode => !enabled
      ? PlayerVisualMode.cover
      : blendCover
          ? PlayerVisualMode.both
          : PlayerVisualMode.visualizer;
  final bool showLyrics;
  final Map<VisualStyle, VisualParams> _saved;

  VisualParams get params => _saved[style] ?? VisualParams.defaults(style);

  VisualizerProfile copyWith(
          {VisualStyle? style,
          bool? enabled,
          PlayerVisualMode? playerMode,
          bool? showLyrics,
          VisualParams? params}) =>
      VisualizerProfile(
        style ?? this.style,
        enabled: playerMode == null
            ? enabled ?? this.enabled
            : playerMode != PlayerVisualMode.cover,
        blendCover: playerMode == null
            ? blendCover
            : playerMode == PlayerVisualMode.both,
        showLyrics: showLyrics ?? this.showLyrics,
        saved: params == null
            ? _saved
            : {..._saved, (style ?? this.style): params},
      );

  Map<String, Object> toMap() => {
        'enabled': enabled,
        if (blendCover) 'blendCover': true,
        'showLyrics': showLyrics,
        'style': style.name,
        for (final e in _saved.entries) e.key.name: e.value.toMap(),
      };

  @override
  List<Object> get props => [style, enabled, blendCover, showLyrics, _saved];
}

class VisualizerSettings extends Equatable {
  const VisualizerSettings._(this._profiles, this.saveFailed,
      {this.intensity = 100, this.cosmicPalette});
  static const defaults = VisualizerSettings._({
    VisualSurface.player: VisualizerProfile(VisualStyle.retro),
    VisualSurface.lyrics: VisualizerProfile(VisualStyle.aurora),
    VisualSurface.stage: VisualizerProfile(VisualStyle.halo),
  }, false);
  final Map<VisualSurface, VisualizerProfile> _profiles;
  final bool saveFailed;
  final int intensity;
  final VisualPalette? cosmicPalette;
  VisualizerProfile operator [](VisualSurface surface) => _profiles[surface]!;

  VisualizerSettings update(VisualSurface surface, VisualizerProfile profile) =>
      VisualizerSettings._({..._profiles, surface: profile}, false,
          intensity: intensity, cosmicPalette: cosmicPalette);
  VisualizerSettings withIntensity(int value) =>
      VisualizerSettings._(_profiles, false,
          intensity: value.clamp(40, 200), cosmicPalette: cosmicPalette);
  VisualizerSettings withCosmicPalette(VisualPalette? value) =>
      VisualizerSettings._(_profiles, false,
          intensity: intensity, cosmicPalette: value);
  VisualizerSettings failed() => VisualizerSettings._(_profiles, true,
      intensity: intensity, cosmicPalette: cosmicPalette);

  String toJson() => jsonEncode({
        'intensity': intensity,
        if (cosmicPalette != null) 'cosmicPalette': cosmicPalette!.name,
        for (final e in _profiles.entries) e.key.name: e.value.toMap()
      });

  factory VisualizerSettings.fromJson(String? raw) {
    if (raw == null || raw.isEmpty) return defaults;
    final Object? data;
    try {
      data = jsonDecode(raw);
    } on FormatException {
      return defaults;
    }
    if (data is! Map) return defaults;
    final palette = data['cosmicPalette'];
    var result = defaults.withCosmicPalette(
        VisualPalette.values.where((v) => v.name == palette).firstOrNull);
    if (data['intensity'] case final int value) {
      result = result.withIntensity(value);
    }
    for (final surface in VisualSurface.values) {
      final profile = data[surface.name];
      if (profile is! Map) continue;
      final style = VisualStyle.values
          .where((v) => v.name == profile['style'])
          .firstOrNull;
      result = result.update(
          surface,
          VisualizerProfile(
            style ?? defaults[surface].style,
            enabled:
                surface == VisualSurface.stage || profile['enabled'] != false,
            blendCover: surface == VisualSurface.player &&
                profile['blendCover'] == true,
            showLyrics: profile['showLyrics'] == true,
            saved: {
              for (final effect in VisualStyle.values)
                if (profile[effect.name] case final Map map)
                  effect: VisualParams.fromMap(effect, map),
            },
          ));
    }
    return result;
  }

  VisualizerProfile forDisplay(VisualSurface surface) {
    final profile = this[surface];
    if (!profile.style.isCosmic || cosmicPalette == null) return profile;
    return profile.copyWith(
        params: profile.params.copyWith(palette: cosmicPalette));
  }

  @override
  List<Object?> get props => [_profiles, saveFailed, intensity, cosmicPalette];
}
