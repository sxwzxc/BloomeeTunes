// ignore_for_file: public_member_api_docs, sort_constructors_first
part of 'settings_cubit.dart';

class SettingsState extends Equatable {
  static const defaultThemeMode = ThemeMode.light;
  final bool settingsReady; // true only after all settings loaded from DB
  final bool autoUpdateNotify;
  final bool autoSlideCharts;
  final String downPath;
  final String downQuality;
  final String strmQuality;
  final bool autoBackup;
  final String historyClearTime;
  final bool autoGetCountry;
  final bool lFMPicks;
  final bool lastFMScrobble;
  final bool autoSaveLyrics;
  final bool autoPlay;
  final bool autoResolveUnavailableTracks;
  final PlayerTheme playerTheme;
  final ThemeMode themeMode;
  final bool musicHapticsEnabled;
  final MusicHapticsConfig musicHapticsConfig;
  final String languageCode;
  final String countryCode;
  final Map chartMap;
  final int crossfadeDuration; // seconds, 0 = disabled
  final bool eqEnabled;
  final List<double> eqBandGains; // 10 gains, -15..+15 dB
  final String eqPreset;

  /// EQ routing source: 'builtin' or 'device'.
  /// See [EqSourceValues] for valid values.
  final String eqSource;

  final String homePluginId; // content resolver plugin for home sections
  final String searchPluginId; // persisted search plugin selection
  final List<String> resolverPriority; // content resolver priority order
  final List<String> lyricsPriority; // lyrics provider plugin priority order
  final String suggestionPluginId; // search suggestion provider plugin

  const SettingsState({
    required this.settingsReady,
    required this.autoUpdateNotify,
    required this.autoSlideCharts,
    required this.downPath,
    required this.downQuality,
    required this.strmQuality,
    required this.autoBackup,
    required this.historyClearTime,
    required this.autoGetCountry,
    required this.languageCode,
    required this.countryCode,
    required this.autoSaveLyrics,
    required this.lFMPicks,
    required this.lastFMScrobble,
    required this.chartMap,
    required this.autoPlay,
    required this.autoResolveUnavailableTracks,
    this.playerTheme = PlayerTheme.defaults,
    this.themeMode = defaultThemeMode,
    this.musicHapticsEnabled = false,
    this.musicHapticsConfig = MusicHapticsConfig.defaults,
    required this.crossfadeDuration,
    required this.eqEnabled,
    required this.eqBandGains,
    required this.eqPreset,
    required this.eqSource,
    required this.homePluginId,
    required this.searchPluginId,
    required this.resolverPriority,
    required this.lyricsPriority,
    required this.suggestionPluginId,
  });

  SettingsState copyWith({
    bool? settingsReady,
    bool? autoUpdateNotify,
    bool? autoSlideCharts,
    String? downPath,
    String? downQuality,
    String? strmQuality,
    bool? autoBackup,
    String? historyClearTime,
    bool? autoGetCountry,
    String? languageCode,
    String? countryCode,
    bool? lFMPicks,
    bool? lastFMScrobble,
    Map? chartMap,
    bool? autoSaveLyrics,
    bool? autoPlay,
    bool? autoResolveUnavailableTracks,
    PlayerTheme? playerTheme,
    ThemeMode? themeMode,
    bool? musicHapticsEnabled,
    MusicHapticsConfig? musicHapticsConfig,
    int? crossfadeDuration,
    bool? eqEnabled,
    List<double>? eqBandGains,
    String? eqPreset,
    String? eqSource,
    String? homePluginId,
    String? searchPluginId,
    List<String>? resolverPriority,
    List<String>? lyricsPriority,
    String? suggestionPluginId,
  }) {
    return SettingsState(
      settingsReady: settingsReady ?? this.settingsReady,
      autoUpdateNotify: autoUpdateNotify ?? this.autoUpdateNotify,
      autoSlideCharts: autoSlideCharts ?? this.autoSlideCharts,
      downPath: downPath ?? this.downPath,
      downQuality: downQuality ?? this.downQuality,
      strmQuality: strmQuality ?? this.strmQuality,
      autoBackup: autoBackup ?? this.autoBackup,
      historyClearTime: historyClearTime ?? this.historyClearTime,
      autoGetCountry: autoGetCountry ?? this.autoGetCountry,
      languageCode: languageCode ?? this.languageCode,
      countryCode: countryCode ?? this.countryCode,
      lFMPicks: lFMPicks ?? this.lFMPicks,
      lastFMScrobble: lastFMScrobble ?? this.lastFMScrobble,
      chartMap: Map.from(chartMap ?? this.chartMap),
      autoSaveLyrics: autoSaveLyrics ?? this.autoSaveLyrics,
      autoPlay: autoPlay ?? this.autoPlay,
      autoResolveUnavailableTracks:
          autoResolveUnavailableTracks ?? this.autoResolveUnavailableTracks,
      playerTheme: playerTheme ?? this.playerTheme,
      themeMode: themeMode ?? this.themeMode,
      musicHapticsEnabled:
          musicHapticsEnabled ?? musicHapticsConfig?.enabled ?? this.musicHapticsEnabled,
      musicHapticsConfig: musicHapticsConfig ??
          (musicHapticsEnabled != null
              ? this.musicHapticsConfig.copyWith(enabled: musicHapticsEnabled)
              : this.musicHapticsConfig),
      crossfadeDuration: crossfadeDuration ?? this.crossfadeDuration,
      eqEnabled: eqEnabled ?? this.eqEnabled,
      eqBandGains: eqBandGains != null
          ? List<double>.from(eqBandGains)
          : List<double>.from(this.eqBandGains),
      eqPreset: eqPreset ?? this.eqPreset,
      eqSource: eqSource ?? this.eqSource,
      homePluginId: homePluginId ?? this.homePluginId,
      searchPluginId: searchPluginId ?? this.searchPluginId,
      resolverPriority: resolverPriority != null
          ? List<String>.from(resolverPriority)
          : List<String>.from(this.resolverPriority),
      lyricsPriority: lyricsPriority != null
          ? List<String>.from(lyricsPriority)
          : List<String>.from(this.lyricsPriority),
      suggestionPluginId: suggestionPluginId ?? this.suggestionPluginId,
    );
  }

  @override
  List<Object?> get props => [
        settingsReady,
        autoUpdateNotify,
        autoSlideCharts,
        downPath,
        downQuality,
        strmQuality,
        autoBackup,
        historyClearTime,
        autoGetCountry,
        languageCode,
        countryCode,
        chartMap,
        lFMPicks,
        lastFMScrobble,
        autoSaveLyrics,
        autoPlay,
        autoResolveUnavailableTracks,
        playerTheme,
        themeMode,
        musicHapticsEnabled,
        musicHapticsConfig,
        crossfadeDuration,
        eqEnabled,
        eqBandGains,
        eqPreset,
        eqSource,
        homePluginId,
        searchPluginId,
        resolverPriority,
        lyricsPriority,
        suggestionPluginId,
      ];
}

class SettingsInitial extends SettingsState {
  SettingsInitial()
      : super(
          settingsReady: false,
          autoUpdateNotify: true,
          autoSlideCharts: true,
          downPath: "",
          downQuality: "Medium",
          strmQuality: "High",
          autoBackup: true,
          historyClearTime: "30",
          autoGetCountry: true,
          languageCode: '',
          countryCode: "US",
          chartMap: {},
          lFMPicks: false,
          lastFMScrobble: true,
          autoSaveLyrics: false,
          autoPlay: true,
          autoResolveUnavailableTracks: true,
          crossfadeDuration: PlaybackPreferences.defaultCrossfade,
          eqEnabled: false,
          eqBandGains: List<double>.filled(10, 0.0),
          eqPreset: 'Flat',
          eqSource: EqSourceValues.builtin,
          homePluginId: '',
          searchPluginId: '',
          resolverPriority: const [],
          lyricsPriority: const [],
          suggestionPluginId: '',
        );
}
