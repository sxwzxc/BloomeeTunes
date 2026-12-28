import 'dart:convert';

import 'package:equatable/equatable.dart';

enum PlayerBackgroundSource { artwork, preset, custom, wallpaper }

enum PlayerTone { system, dark, light }

enum PlayerFlowMode { classic, aurora, obsidian, bloom }

enum LyricsTransportStyle { none, liquidGlass, minimal }

class PlayerTheme extends Equatable {
  static const defaults = PlayerTheme._();
  static const minLyricsTextSize = 80;
  static const maxLyricsTextSize = 140;

  const PlayerTheme._({
    this.source = PlayerBackgroundSource.artwork,
    this.tone = PlayerTone.dark,
    this.flowMode = PlayerFlowMode.classic,
    this.colors = const [0x306CFF, 0x08D1B9, 0xEC4779],
    this.animated = true,
    this.speed = 100,
    this.wallpaperId = 0,
    this.miniPlayerLiquidGlass = true,
    this.lyricsTransportStyle = LyricsTransportStyle.liquidGlass,
    this.lyricsWordByWord = true,
    this.lyricsShowPronunciation = true,
    this.lyricsTextSize = 100,
  });

  final PlayerBackgroundSource source;
  final PlayerTone tone;
  final PlayerFlowMode flowMode;
  final List<int> colors;
  final bool animated;
  final int speed;
  final int wallpaperId;
  final bool miniPlayerLiquidGlass;
  final LyricsTransportStyle lyricsTransportStyle;
  final bool lyricsWordByWord;
  final bool lyricsShowPronunciation;
  final int lyricsTextSize;
  double get lyricsTextScale => lyricsTextSize / 100;

  PlayerFlowMode get activeMode => source == PlayerBackgroundSource.wallpaper
      ? PlayerFlowMode.classic
      : flowMode;

  PlayerTheme copyWith({
    PlayerBackgroundSource? source,
    PlayerTone? tone,
    PlayerFlowMode? flowMode,
    List<int>? colors,
    bool? animated,
    int? speed,
    int? wallpaperId,
    bool? miniPlayerLiquidGlass,
    LyricsTransportStyle? lyricsTransportStyle,
    bool? lyricsWordByWord,
    bool? lyricsShowPronunciation,
    int? lyricsTextSize,
  }) =>
      PlayerTheme._(
        source: source ?? this.source,
        tone: tone ?? this.tone,
        flowMode: flowMode ?? this.flowMode,
        colors: colors != null &&
                colors.length == 3 &&
                colors.every((rgb) => rgb >= 0 && rgb <= 0xffffff)
            ? List.unmodifiable(colors)
            : this.colors,
        animated: animated ?? this.animated,
        speed: (speed ?? this.speed).clamp(50, 200),
        wallpaperId: wallpaperId ?? this.wallpaperId,
        miniPlayerLiquidGlass:
            miniPlayerLiquidGlass ?? this.miniPlayerLiquidGlass,
        lyricsTransportStyle: lyricsTransportStyle ?? this.lyricsTransportStyle,
        lyricsWordByWord: lyricsWordByWord ?? this.lyricsWordByWord,
        lyricsShowPronunciation:
            lyricsShowPronunciation ?? this.lyricsShowPronunciation,
        lyricsTextSize: (lyricsTextSize ?? this.lyricsTextSize)
            .clamp(minLyricsTextSize, maxLyricsTextSize),
      );

  String toJson() => jsonEncode({
        'source': source.name,
        'tone': tone.name,
        'flowMode': flowMode.name,
        'colors': colors,
        'animated': animated,
        'speed': speed,
        'wallpaperId': wallpaperId,
        'miniPlayerLiquidGlass': miniPlayerLiquidGlass,
        'lyricsTransportStyle': lyricsTransportStyle.name,
        'lyricsWordByWord': lyricsWordByWord,
        'lyricsShowPronunciation': lyricsShowPronunciation,
        'lyricsTextSize': lyricsTextSize,
      });

  static PlayerTheme fromJson(String? raw) {
    if (raw == null || raw.isEmpty) return defaults;
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return defaults;
      final colors = data['colors'];
      final id = data['wallpaperId'];
      return defaults.copyWith(
        source: PlayerBackgroundSource.values.asNameMap()[data['source']],
        tone: PlayerTone.values.asNameMap()[data['tone']],
        flowMode: PlayerFlowMode.values.asNameMap()[data['flowMode']],
        colors: colors is List && colors.length == 3
            ? colors.whereType<int>().toList()
            : null,
        animated: data['animated'] is bool ? data['animated'] : null,
        speed: data['speed'] is int ? data['speed'] : null,
        wallpaperId: id is int && id > 0 ? id : 0,
        miniPlayerLiquidGlass: data['miniPlayerLiquidGlass'] is bool
            ? data['miniPlayerLiquidGlass']
            : null,
        lyricsTransportStyle: LyricsTransportStyle.values
            .asNameMap()[data['lyricsTransportStyle']],
        lyricsWordByWord:
            data['lyricsWordByWord'] is bool ? data['lyricsWordByWord'] : null,
        lyricsShowPronunciation: data['lyricsShowPronunciation'] is bool
            ? data['lyricsShowPronunciation']
            : null,
        lyricsTextSize:
            data['lyricsTextSize'] is int ? data['lyricsTextSize'] : null,
      );
    } on FormatException {
      return defaults;
    }
  }

  @override
  List<Object> get props => [
        source,
        tone,
        flowMode,
        colors,
        animated,
        speed,
        wallpaperId,
        miniPlayerLiquidGlass,
        lyricsTransportStyle,
        lyricsWordByWord,
        lyricsShowPronunciation,
        lyricsTextSize,
      ];
}
