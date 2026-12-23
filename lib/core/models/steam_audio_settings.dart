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
  final int? distanceCm;

  const SteamAudioPoint._(this.azimuth, this.elevation, [this.distanceCm]);

  factory SteamAudioPoint(int azimuth, int elevation, {int? distanceCm}) =>
      SteamAudioPoint._(
        azimuth.clamp(-180, 180),
        elevation.clamp(-90, 90),
        distanceCm?.clamp(SteamAudioRendering.minDistanceCm,
            SteamAudioRendering.maxDistanceCm),
      );

  static SteamAudioPoint? fromJson(Object? value) {
    return switch (value) {
      [final int az, final int el] => SteamAudioPoint(az, el),
      [final int az, final int el, final int cm] =>
        SteamAudioPoint(az, el, distanceCm: cm),
      _ => null,
    };
  }

  List<int> toJson() => [azimuth, elevation, if (distanceCm case final cm?) cm];

  @override
  List<Object?> get props => [azimuth, elevation, distanceCm];
}

class SteamAudioRendering extends Equatable {
  static const minDistanceCm = 25;
  static const maxDistanceCm = 4000;
  static const maxSpreadDegrees = 180;
  static const minGainDb = -24;
  static const maxGainDb = 12;
  static const maxAmbisonicOrder = 3;
  static const minStereoAngle = 5;
  static const maxStereoAngle = 180;
  static const defaults = SteamAudioRendering._();
  static final _hrtfProfileId = RegExp(r'^[0-9a-f]{64}$');

  static bool isHrtfProfileId(String value) =>
      value.length == 64 && _hrtfProfileId.hasMatch(value);

  final int distanceCm;
  final bool distanceAttenuation;
  final int referenceDistanceCm;
  final int airAbsorption;
  final int spreadDegrees;
  final int spatialMix;
  final int wetGainDb;
  final int ambisonicOrder;
  final bool stereoSources;
  final int stereoAngle;
  final String hrtfProfileId;

  const SteamAudioRendering._({
    this.distanceCm = 100,
    this.distanceAttenuation = false,
    this.referenceDistanceCm = 100,
    this.airAbsorption = 0,
    this.spreadDegrees = 0,
    this.spatialMix = 100,
    this.wetGainDb = 3,
    this.ambisonicOrder = maxAmbisonicOrder,
    this.stereoSources = true,
    this.stereoAngle = 30,
    this.hrtfProfileId = '',
  });

  bool get hasDistanceModel => distanceAttenuation || airAbsorption > 0;

  SteamAudioRendering copyWith({
    int? distanceCm,
    bool? distanceAttenuation,
    int? referenceDistanceCm,
    int? airAbsorption,
    int? spreadDegrees,
    int? spatialMix,
    int? wetGainDb,
    int? ambisonicOrder,
    bool? stereoSources,
    int? stereoAngle,
    String? hrtfProfileId,
  }) =>
      SteamAudioRendering._(
        distanceCm:
            distanceCm?.clamp(minDistanceCm, maxDistanceCm) ?? this.distanceCm,
        distanceAttenuation: distanceAttenuation ?? this.distanceAttenuation,
        referenceDistanceCm:
            referenceDistanceCm?.clamp(minDistanceCm, maxDistanceCm) ??
                this.referenceDistanceCm,
        airAbsorption: airAbsorption?.clamp(0, 100) ?? this.airAbsorption,
        spreadDegrees:
            spreadDegrees?.clamp(0, maxSpreadDegrees) ?? this.spreadDegrees,
        spatialMix: spatialMix?.clamp(0, 100) ?? this.spatialMix,
        wetGainDb: wetGainDb?.clamp(minGainDb, maxGainDb) ?? this.wetGainDb,
        ambisonicOrder:
            ambisonicOrder?.clamp(1, maxAmbisonicOrder) ?? this.ambisonicOrder,
        stereoSources: stereoSources ?? this.stereoSources,
        stereoAngle: stereoAngle?.clamp(minStereoAngle, maxStereoAngle) ??
            this.stereoAngle,
        hrtfProfileId: hrtfProfileId == null
            ? this.hrtfProfileId
            : isHrtfProfileId(hrtfProfileId)
                ? hrtfProfileId
                : '',
      );

  static SteamAudioRendering fromJson(Object? value) {
    if (value is! Map<String, dynamic>) return defaults;
    int? read(String key) => value[key] is int ? value[key] as int : null;
    return defaults.copyWith(
      distanceCm: read('distanceCm'),
      distanceAttenuation: value['distanceAttenuation'] == true,
      referenceDistanceCm: read('referenceDistanceCm'),
      airAbsorption: read('airAbsorption'),
      spreadDegrees: read('spreadDegrees'),
      spatialMix: read('spatialMix'),
      wetGainDb: read('wetGainDb'),
      ambisonicOrder: read('ambisonicOrder'),
      stereoSources: value['stereoSources'] is bool
          ? value['stereoSources'] as bool
          : null,
      stereoAngle: read('stereoAngle'),
      hrtfProfileId: value['hrtfProfileId'] is String
          ? value['hrtfProfileId'] as String
          : null,
    );
  }

  Map<String, Object> toJson() => {
        'distanceCm': distanceCm,
        'distanceAttenuation': distanceAttenuation,
        'referenceDistanceCm': referenceDistanceCm,
        'airAbsorption': airAbsorption,
        'spreadDegrees': spreadDegrees,
        'spatialMix': spatialMix,
        'wetGainDb': wetGainDb,
        'ambisonicOrder': ambisonicOrder,
        'stereoSources': stereoSources,
        'stereoAngle': stereoAngle,
        'hrtfProfileId': hrtfProfileId,
      };

  @override
  List<Object> get props => [
        distanceCm,
        distanceAttenuation,
        referenceDistanceCm,
        airAbsorption,
        spreadDegrees,
        spatialMix,
        wetGainDb,
        ambisonicOrder,
        stereoSources,
        stereoAngle,
        hrtfProfileId,
      ];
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
  final SteamAudioRendering rendering;

  const SteamAudioSettings._({
    this.enabled = false,
    this.mode = SteamAudioMode.clockwise,
    this.periodSeconds = 8,
    this.fixedPoint = SteamAudioPoint.front,
    this.customPoints = _clockwise,
    this.rendering = SteamAudioRendering.defaults,
  });

  bool usesAmbisonics({bool stereoSourcesAvailable = true}) =>
      mode != SteamAudioMode.fixed ||
      rendering.spreadDegrees > 0 ||
      (stereoSourcesAvailable && rendering.stereoSources);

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
    SteamAudioRendering? rendering,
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
        rendering: rendering ?? this.rendering,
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
      rendering: SteamAudioRendering.fromJson(value['rendering']),
    );
  }

  Map<String, Object> toJson() => {
        'enabled': enabled,
        'mode': mode.name,
        'periodSeconds': periodSeconds,
        'fixedPoint': fixedPoint.toJson(),
        'customPoints': customPoints.map((point) => point.toJson()).toList(),
        'rendering': rendering.toJson(),
      };

  @override
  List<Object> get props =>
      [enabled, mode, periodSeconds, fixedPoint, customPoints, rendering];
}
