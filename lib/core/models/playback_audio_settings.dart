import 'dart:convert';

import 'package:equatable/equatable.dart';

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

enum SurroundMode { off, wide, headphones }

class PlaybackAudioSettings extends Equatable {
  static const defaults = PlaybackAudioSettings._();
  static const minSpeed = 0.5;
  static const maxSpeed = 2.0;

  final double speed;
  final ReverbPreset reverb;
  final int reverbMix;
  final int roomSize;
  final SurroundMode surround;
  final int surroundStrength;
  final bool dynamicBass;
  final int bassGainDb;
  final bool compressor;
  final int compressionAmount;
  final int compressionTimeMs;

  const PlaybackAudioSettings._({
    this.speed = 1,
    this.reverb = ReverbPreset.off,
    this.reverbMix = 25,
    this.roomSize = 45,
    this.surround = SurroundMode.off,
    this.surroundStrength = 50,
    this.dynamicBass = false,
    this.bassGainDb = 5,
    this.compressor = false,
    this.compressionAmount = 45,
    this.compressionTimeMs = 220,
  });

  PlaybackAudioSettings copyWith({
    double? speed,
    ReverbPreset? reverb,
    int? reverbMix,
    int? roomSize,
    SurroundMode? surround,
    int? surroundStrength,
    bool? dynamicBass,
    int? bassGainDb,
    bool? compressor,
    int? compressionAmount,
    int? compressionTimeMs,
  }) =>
      PlaybackAudioSettings._(
        speed: speed == null || !speed.isFinite
            ? this.speed
            : speed.clamp(minSpeed, maxSpeed),
        reverb: reverb ?? this.reverb,
        reverbMix: reverbMix?.clamp(0, 100) ?? this.reverbMix,
        roomSize: roomSize?.clamp(0, 100) ?? this.roomSize,
        surround: surround ?? this.surround,
        surroundStrength:
            surroundStrength?.clamp(0, 100) ?? this.surroundStrength,
        dynamicBass: dynamicBass ?? this.dynamicBass,
        bassGainDb: bassGainDb?.clamp(3, 15) ?? this.bassGainDb,
        compressor: compressor ?? this.compressor,
        compressionAmount:
            compressionAmount?.clamp(0, 100) ?? this.compressionAmount,
        compressionTimeMs:
            compressionTimeMs?.clamp(60, 300) ?? this.compressionTimeMs,
      );

  static PlaybackAudioSettings fromJson(String? encoded) {
    if (encoded == null) return defaults;
    try {
      final json = jsonDecode(encoded);
      if (json is! Map<String, dynamic>) return defaults;
      return defaults.copyWith(
        speed: json['speed'] is num ? (json['speed'] as num).toDouble() : null,
        reverb: ReverbPreset.values.asNameMap()[json['reverb']],
        reverbMix: json['reverbMix'] is int ? json['reverbMix'] as int : null,
        roomSize: json['roomSize'] is int ? json['roomSize'] as int : null,
        surround: SurroundMode.values.asNameMap()[json['surround']],
        surroundStrength: json['surroundStrength'] is int
            ? json['surroundStrength'] as int
            : null,
        dynamicBass:
            json['dynamicBass'] is bool ? json['dynamicBass'] as bool : null,
        bassGainDb:
            json['bassGainDb'] is int ? json['bassGainDb'] as int : null,
        compressor:
            json['compressor'] is bool ? json['compressor'] as bool : null,
        compressionAmount: json['compressionAmount'] is int
            ? json['compressionAmount'] as int
            : null,
        compressionTimeMs: json['compressionTimeMs'] is int
            ? json['compressionTimeMs'] as int
            : null,
      );
    } on FormatException {
      return defaults;
    }
  }

  String toJson() => jsonEncode({
        'speed': speed,
        'reverb': reverb.name,
        'reverbMix': reverbMix,
        'roomSize': roomSize,
        'surround': surround.name,
        'surroundStrength': surroundStrength,
        'dynamicBass': dynamicBass,
        'bassGainDb': bassGainDb,
        'compressor': compressor,
        'compressionAmount': compressionAmount,
        'compressionTimeMs': compressionTimeMs,
      });

  @override
  List<Object> get props => [
        speed,
        reverb,
        reverbMix,
        roomSize,
        surround,
        surroundStrength,
        dynamicBass,
        bassGainDb,
        compressor,
        compressionAmount,
        compressionTimeMs,
      ];
}
