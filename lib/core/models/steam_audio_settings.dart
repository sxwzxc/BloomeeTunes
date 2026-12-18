import 'package:equatable/equatable.dart';

enum SteamAudioMode {
  fixed,
  clockwise,
  counterclockwise,
  sweep,
  highOrbit,
  custom
}

class SteamAudioPoint extends Equatable {
  static const front = SteamAudioPoint._(0, 0);
  static const right = SteamAudioPoint._(90, 0);
  static const back = SteamAudioPoint._(180, 0);
  static const left = SteamAudioPoint._(-90, 0);
  static const above = SteamAudioPoint._(0, 75);

  final int azimuth;
  final int elevation;

  const SteamAudioPoint._(this.azimuth, this.elevation);

  factory SteamAudioPoint(int azimuth, int elevation) => SteamAudioPoint._(
        azimuth.clamp(-180, 180),
        elevation.clamp(-90, 90),
      );

  static SteamAudioPoint? fromJson(Object? value) {
    if (value case [final int azimuth, final int elevation]) {
      return SteamAudioPoint(azimuth, elevation);
    }
    return null;
  }

  List<int> toJson() => [azimuth, elevation];

  @override
  List<Object> get props => [azimuth, elevation];
}

class SteamAudioSettings extends Equatable {
  static const minPeriod = 3;
  static const maxPeriod = 30;
  static const maxPoints = 12;
  static const _clockwise = [
    SteamAudioPoint.front,
    SteamAudioPoint.right,
    SteamAudioPoint.back,
    SteamAudioPoint.left,
  ];
  static const defaults = SteamAudioSettings._();

  final bool enabled;
  final SteamAudioMode mode;
  final int periodSeconds;
  final SteamAudioPoint fixedPoint;
  final List<SteamAudioPoint> customPoints;

  const SteamAudioSettings._({
    this.enabled = false,
    this.mode = SteamAudioMode.clockwise,
    this.periodSeconds = 8,
    this.fixedPoint = SteamAudioPoint.front,
    this.customPoints = _clockwise,
  });

  List<SteamAudioPoint> get activePoints => switch (mode) {
        SteamAudioMode.fixed => [fixedPoint],
        SteamAudioMode.clockwise => _clockwise,
        SteamAudioMode.counterclockwise => const [
            SteamAudioPoint.front,
            SteamAudioPoint.left,
            SteamAudioPoint.back,
            SteamAudioPoint.right,
          ],
        SteamAudioMode.sweep => const [
            SteamAudioPoint.left,
            SteamAudioPoint.right,
          ],
        SteamAudioMode.highOrbit => const [
            SteamAudioPoint.front,
            SteamAudioPoint._(90, 20),
            SteamAudioPoint._(180, 65),
            SteamAudioPoint._(-90, 25),
          ],
        SteamAudioMode.custom => customPoints,
      };

  SteamAudioSettings copyWith({
    bool? enabled,
    SteamAudioMode? mode,
    int? periodSeconds,
    SteamAudioPoint? fixedPoint,
    List<SteamAudioPoint>? customPoints,
  }) =>
      SteamAudioSettings._(
        enabled: enabled ?? this.enabled,
        mode: mode ?? this.mode,
        periodSeconds:
            periodSeconds?.clamp(minPeriod, maxPeriod) ?? this.periodSeconds,
        fixedPoint: fixedPoint ?? this.fixedPoint,
        customPoints: customPoints == null || customPoints.length < 2
            ? this.customPoints
            : List.unmodifiable(customPoints.take(maxPoints)),
      );

  static SteamAudioSettings fromJson(Object? value) {
    if (value is! Map<String, dynamic>) return defaults;
    final points = value['customPoints'];
    return defaults.copyWith(
      enabled: value['enabled'] == true,
      mode: SteamAudioMode.values.asNameMap()[value['mode']],
      periodSeconds:
          value['periodSeconds'] is int ? value['periodSeconds'] as int : null,
      fixedPoint: SteamAudioPoint.fromJson(value['fixedPoint']),
      customPoints: points is List
          ? points
              .take(maxPoints)
              .map(SteamAudioPoint.fromJson)
              .whereType<SteamAudioPoint>()
              .toList()
          : null,
    );
  }

  Map<String, Object> toJson() => {
        'enabled': enabled,
        'mode': mode.name,
        'periodSeconds': periodSeconds,
        'fixedPoint': fixedPoint.toJson(),
        'customPoints': customPoints.map((point) => point.toJson()).toList(),
      };

  @override
  List<Object> get props =>
      [enabled, mode, periodSeconds, fixedPoint, customPoints];
}
