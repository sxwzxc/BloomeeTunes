import 'dart:convert';

import 'package:equatable/equatable.dart';

import 'steam_audio_settings.dart';
import 'viper_audio_settings.dart';

enum ReverbPreset {
  off(0),
  studio(8),
  hall(4),
  cathedral(17),
  standard(0),
  smallHall1(1),
  smallHall2(2),
  largeHall(5),
  smallRoom(7),
  mediumRoom(9),
  largeRoom(11),
  plateHigh(15),
  plateLow(16),
  longReverb2(18),
  custom(19);

  const ReverbPreset(this.nativeId);
  final int nativeId;
}

enum CrossfeedPreset {
  off(0),
  bs2bWeak(1),
  bs2bStrong(2);

  const CrossfeedPreset(this.nativeId);
  final int nativeId;
}

enum AudioOversampling {
  off(1),
  x2(2),
  x4(4);

  const AudioOversampling(this.factor);
  final int factor;
}

class PlaybackAudioSettings extends Equatable {
  static const defaults = PlaybackAudioSettings._();
  static const minSpeed = 0.5;
  static const maxSpeed = 2.0;
  static const minPreGainDb = -30;
  static const maxPreGainDb = 0;
  static const minWidth = 30;
  static const maxWidth = 75;
  static const neutralWidth = 50;
  static const defaultWidth = 65;

  final double speed;
  final int preGainDb;
  final bool floatProcessing;
  final AudioOversampling oversampling;
  final ReverbPreset reverb;
  final int reverbMix;
  final int roomSize;
  final bool stereoWidthEnabled;
  final int stereoWidth;
  final CrossfeedPreset crossfeed;
  final bool differentialSurround;
  final int differentialStrength;
  final bool dynamicBass;
  final int bassGainDb;
  final bool compressor;
  final int compressionAmount;
  final int compressionTimeMs;
  final SteamAudioSettings steamAudio;
  final ViperAudioSettings viper;

  const PlaybackAudioSettings._({
    this.speed = 1,
    this.preGainDb = 0,
    this.floatProcessing = false,
    this.oversampling = AudioOversampling.off,
    this.reverb = ReverbPreset.off,
    this.reverbMix = 25,
    this.roomSize = 45,
    this.stereoWidthEnabled = false,
    this.stereoWidth = defaultWidth,
    this.crossfeed = CrossfeedPreset.off,
    this.differentialSurround = false,
    this.differentialStrength = 50,
    this.dynamicBass = false,
    this.bassGainDb = 5,
    this.compressor = false,
    this.compressionAmount = 45,
    this.compressionTimeMs = 220,
    this.steamAudio = SteamAudioSettings.defaults,
    this.viper = ViperAudioSettings.defaults,
  });

  int get effectiveStereoWidth =>
      stereoWidthEnabled ? stereoWidth : neutralWidth;

  PlaybackAudioSettings copyWith({
    double? speed,
    int? preGainDb,
    bool? floatProcessing,
    AudioOversampling? oversampling,
    ReverbPreset? reverb,
    int? reverbMix,
    int? roomSize,
    bool? stereoWidthEnabled,
    int? stereoWidth,
    CrossfeedPreset? crossfeed,
    bool? differentialSurround,
    int? differentialStrength,
    bool? dynamicBass,
    int? bassGainDb,
    bool? compressor,
    int? compressionAmount,
    int? compressionTimeMs,
    SteamAudioSettings? steamAudio,
    ViperAudioSettings? viper,
  }) =>
      PlaybackAudioSettings._(
        speed: speed == null || !speed.isFinite
            ? this.speed
            : speed.clamp(minSpeed, maxSpeed),
        preGainDb:
            preGainDb?.clamp(minPreGainDb, maxPreGainDb) ?? this.preGainDb,
        floatProcessing: floatProcessing ?? this.floatProcessing,
        oversampling: oversampling ?? this.oversampling,
        reverb: reverb ?? this.reverb,
        reverbMix: reverbMix?.clamp(0, 100) ?? this.reverbMix,
        roomSize: roomSize?.clamp(0, 100) ?? this.roomSize,
        stereoWidthEnabled: stereoWidthEnabled ?? this.stereoWidthEnabled,
        stereoWidth: stereoWidth?.clamp(minWidth, maxWidth) ?? this.stereoWidth,
        crossfeed: crossfeed ?? this.crossfeed,
        differentialSurround: differentialSurround ?? this.differentialSurround,
        differentialStrength:
            differentialStrength?.clamp(0, 100) ?? this.differentialStrength,
        dynamicBass: dynamicBass ?? this.dynamicBass,
        bassGainDb: bassGainDb?.clamp(3, 15) ?? this.bassGainDb,
        compressor: compressor ?? this.compressor,
        compressionAmount:
            compressionAmount?.clamp(0, 100) ?? this.compressionAmount,
        compressionTimeMs:
            compressionTimeMs?.clamp(60, 300) ?? this.compressionTimeMs,
        steamAudio: steamAudio ?? this.steamAudio,
        viper: viper ?? this.viper,
      );

  static PlaybackAudioSettings fromJson(String? encoded) {
    if (encoded == null) return defaults;
    try {
      final json = jsonDecode(encoded);
      if (json is! Map<String, dynamic>) return defaults;
      int? intValue(String key) => json[key] is int ? json[key] as int : null;
      bool? boolValue(String key) =>
          json[key] is bool ? json[key] as bool : null;

      // Upgrade the old mutually exclusive modes without turning on a mode
      // that was saved with zero strength.
      final legacyStrength = (intValue('surroundStrength') ?? 50).clamp(0, 100);
      final legacyMode = legacyStrength > 0 ? json['surround'] : null;
      final migratedWidth = legacyMode == 'wide'
          ? neutralWidth +
              ((maxWidth - neutralWidth) * legacyStrength / 100).ceil()
          : neutralWidth;
      final savedWidth =
          (intValue('stereoWidth') ?? migratedWidth).clamp(minWidth, maxWidth);
      final widthEnabled = boolValue('stereoWidthEnabled');
      final migratedCrossfeed = legacyMode == 'headphones'
          ? (legacyStrength <= 50
              ? CrossfeedPreset.bs2bWeak
              : CrossfeedPreset.bs2bStrong)
          : CrossfeedPreset.off;
      return defaults.copyWith(
        speed: json['speed'] is num ? (json['speed'] as num).toDouble() : null,
        preGainDb: intValue('preGainDb'),
        floatProcessing: boolValue('floatProcessing'),
        oversampling:
            AudioOversampling.values.asNameMap()[json['oversampling']],
        reverb: ReverbPreset.values.asNameMap()[json['reverb']],
        reverbMix: intValue('reverbMix'),
        roomSize: intValue('roomSize'),
        stereoWidthEnabled: widthEnabled ?? (savedWidth != neutralWidth),
        // Older settings used the neutral value as their off switch.
        stereoWidth: widthEnabled == null && savedWidth == neutralWidth
            ? defaultWidth
            : savedWidth,
        crossfeed: CrossfeedPreset.values.asNameMap()[json['crossfeed']] ??
            migratedCrossfeed,
        differentialSurround: boolValue('differentialSurround'),
        differentialStrength: intValue('differentialStrength'),
        dynamicBass: boolValue('dynamicBass'),
        bassGainDb: intValue('bassGainDb'),
        compressor: boolValue('compressor'),
        compressionAmount: intValue('compressionAmount'),
        compressionTimeMs: intValue('compressionTimeMs'),
        steamAudio: SteamAudioSettings.fromJson(json['steamAudio']),
        viper: ViperAudioSettings.fromJson(json['viper']),
      );
    } on FormatException {
      return defaults;
    }
  }

  String toJson() => jsonEncode({
        'speed': speed,
        'preGainDb': preGainDb,
        'floatProcessing': floatProcessing,
        'oversampling': oversampling.name,
        'reverb': reverb.name,
        'reverbMix': reverbMix,
        'roomSize': roomSize,
        'stereoWidthEnabled': stereoWidthEnabled,
        'stereoWidth': stereoWidth,
        'crossfeed': crossfeed.name,
        'differentialSurround': differentialSurround,
        'differentialStrength': differentialStrength,
        'dynamicBass': dynamicBass,
        'bassGainDb': bassGainDb,
        'compressor': compressor,
        'compressionAmount': compressionAmount,
        'compressionTimeMs': compressionTimeMs,
        'steamAudio': steamAudio.toJson(),
        'viper': viper.toJson(),
      });

  @override
  List<Object> get props => [
        speed,
        preGainDb,
        floatProcessing,
        oversampling,
        reverb,
        reverbMix,
        roomSize,
        stereoWidthEnabled,
        stereoWidth,
        crossfeed,
        differentialSurround,
        differentialStrength,
        dynamicBass,
        bassGainDb,
        compressor,
        compressionAmount,
        compressionTimeMs,
        steamAudio,
        viper,
      ];
}
