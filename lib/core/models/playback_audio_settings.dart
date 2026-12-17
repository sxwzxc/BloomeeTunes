import 'dart:convert';

import 'package:equatable/equatable.dart';

enum ReverbPreset { off, studio, hall, cathedral, custom }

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

  const PlaybackAudioSettings._({
    this.speed = 1,
    this.reverb = ReverbPreset.off,
    this.reverbMix = 25,
    this.roomSize = 45,
    this.surround = SurroundMode.off,
    this.surroundStrength = 50,
  });

  PlaybackAudioSettings copyWith({
    double? speed,
    ReverbPreset? reverb,
    int? reverbMix,
    int? roomSize,
    SurroundMode? surround,
    int? surroundStrength,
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
      });

  @override
  List<Object> get props =>
      [speed, reverb, reverbMix, roomSize, surround, surroundStrength];
}
