import 'package:equatable/equatable.dart';

enum ViperUnit { percent, choice, hertz, db, tenthDb, ms, tenthMs }

enum ViperControl {
  reverbMode(0, 5, 0, ViperUnit.choice),
  roomSize(0, 100, 50),
  damping(0, 100, 50),
  width(0, 100, 100),
  preDelay(0, 200, 20, ViperUnit.ms, 40),
  decay(0, 100, 45),
  diffusion(0, 100, 70),
  modulation(0, 100, 30),
  bassDecay(0, 100, 50),
  earlyReflections(0, 100, 50),
  wet(0, 100, 65),
  dry(0, 100, 100),
  bassMode(0, 2, 0, ViperUnit.choice),
  bassFrequency(20, 200, 76, ViperUnit.hertz),
  bassGain(0, 12, 6, ViperUnit.db),
  clarityMode(0, 2, 0, ViperUnit.choice),
  clarityGain(0, 140, 60, ViperUnit.tenthDb),
  bassPreset(0, 19, 10, ViperUnit.choice),
  dynamicGain(0, 100, 33),
  x1(50, 2000, 1000, ViperUnit.hertz, 78),
  x2(2000, 8000, 6200, ViperUnit.hertz, 60),
  y1(20, 200, 50, ViperUnit.hertz, 90),
  y2(40, 400, 90, ViperUnit.hertz, 72),
  sideX(0, 100, 30),
  sideY(0, 100, 10),
  headphoneStrength(0, 100, 60),
  headphoneRoom(0, 100, 30),
  cureLevel(0, 2, 0, ViperUnit.choice),
  fieldStrength(0, 100, 30),
  midImage(0, 100, 50),
  leftDelay(0, 500, 0, ViperUnit.tenthMs),
  rightDelay(0, 500, 100, ViperUnit.tenthMs),
  spectrumFrequency(3000, 12000, 7600, ViperUnit.hertz, 90),
  spectrumStrength(0, 60, 45),
  analogMode(0, 2, 0, ViperUnit.choice),
  tubeDrive(-30, 240, 20, ViperUnit.tenthDb),
  speakerStrength(0, 100, 60);

  const ViperControl(this.min, this.max, this.initial,
      [this.unit = ViperUnit.percent, this.steps]);
  final int min;
  final int max;
  final int initial;
  final ViperUnit unit;
  final int? steps;
}

// IDs and parameter order are shared with bloomee_dsp/src/viper/mod.rs.
enum ViperEffect {
  reverb(0, [
    ViperControl.reverbMode,
    ViperControl.roomSize,
    ViperControl.damping,
    ViperControl.width,
    ViperControl.preDelay,
    ViperControl.decay,
    ViperControl.diffusion,
    ViperControl.modulation,
    ViperControl.bassDecay,
    ViperControl.earlyReflections,
    ViperControl.wet,
    ViperControl.dry,
  ]),
  bass(1, [
    ViperControl.bassMode,
    ViperControl.bassFrequency,
    ViperControl.bassGain
  ]),
  clarity(2, [ViperControl.clarityMode, ViperControl.clarityGain]),
  dynamicBass(3, [
    ViperControl.bassPreset,
    ViperControl.dynamicGain,
    ViperControl.x1,
    ViperControl.x2,
    ViperControl.y1,
    ViperControl.y2,
    ViperControl.sideX,
    ViperControl.sideY,
  ]),
  headphone(4, [ViperControl.headphoneStrength, ViperControl.headphoneRoom]),
  cure(5, [ViperControl.cureLevel]),
  field(6, [ViperControl.fieldStrength, ViperControl.midImage]),
  differential(7, [ViperControl.leftDelay, ViperControl.rightDelay]),
  spectrum(8, [ViperControl.spectrumFrequency, ViperControl.spectrumStrength]),
  analog(9, [ViperControl.analogMode]),
  tube(10, [ViperControl.tubeDrive]),
  speaker(11, [ViperControl.speakerStrength]);

  const ViperEffect(this.nativeId, this.controls);
  final int nativeId;
  final List<ViperControl> controls;
}

class ViperAudioSettings extends Equatable {
  const ViperAudioSettings._(this._enabled, this._values);

  static const defaults = ViperAudioSettings._({}, {});

  final Set<ViperEffect> _enabled;
  final Map<ViperEffect, List<int>> _values;

  bool enabled(ViperEffect effect) => _enabled.contains(effect);

  int value(ViperEffect effect, ViperControl control) {
    final index = effect.controls.indexOf(control);
    if (index < 0) throw ArgumentError.value(control, 'control');
    return _values[effect]?[index] ?? control.initial;
  }

  ViperAudioSettings withEnabled(ViperEffect effect, bool enabled) {
    final next = {..._enabled};
    enabled ? next.add(effect) : next.remove(effect);
    return ViperAudioSettings._(Set.unmodifiable(next), _values);
  }

  ViperAudioSettings withValue(
      ViperEffect effect, ViperControl control, int input) {
    final values = [
      for (final current in effect.controls)
        current == control
            ? input.clamp(current.min, current.max)
            : value(effect, current),
    ];
    final next = {..._values};
    _put(next, effect, values);
    return ViperAudioSettings._(_enabled, Map.unmodifiable(next));
  }

  static void _put(Map<ViperEffect, List<int>> presets, ViperEffect effect,
      List<int> values) {
    if (Iterable<int>.generate(values.length)
        .every((i) => values[i] == effect.controls[i].initial)) {
      presets.remove(effect);
    } else {
      presets[effect] = List.unmodifiable(values);
    }
  }

  static ViperAudioSettings fromJson(Object? encoded) {
    if (encoded is! Map<String, dynamic>) return defaults;
    final enabled = <ViperEffect>{};
    final values = <ViperEffect, List<int>>{};
    for (final effect in ViperEffect.values) {
      final row = encoded[effect.name];
      if (row is! Map<String, dynamic>) continue;
      if (row['enabled'] == true) enabled.add(effect);
      final parameters = row['values'];
      if (parameters is! List) continue;
      _put(values, effect, [
        for (var i = 0; i < effect.controls.length; i++)
          _read(
              effect.controls[i], i < parameters.length ? parameters[i] : null),
      ]);
    }
    return ViperAudioSettings._(
        Set.unmodifiable(enabled), Map.unmodifiable(values));
  }

  static int _read(ViperControl c, Object? v) =>
      v is int ? v.clamp(c.min, c.max) : c.initial;

  List<int> _parameters(ViperEffect effect) =>
      _values[effect] ??
      [for (final control in effect.controls) control.initial];

  Map<String, Object> toJson() => {
        for (final effect in ViperEffect.values)
          if (_enabled.contains(effect) || _values.containsKey(effect))
            effect.name: {
              'enabled': enabled(effect),
              'values': _parameters(effect)
            },
      };

  String toNative() => [
        for (final effect in ViperEffect.values)
          if (enabled(effect))
            [effect.nativeId, ..._parameters(effect)].join('/'),
      ].join(';');

  @override
  List<Object> get props => [_enabled, _values];
}
