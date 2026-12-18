import 'package:equatable/equatable.dart';

import 'viper_correction.dart';

enum ViperUnit {
  percent,
  tenthPercent,
  choice,
  toggle,
  hertz,
  db,
  tenthDb,
  dbfs,
  tenthDbfs,
  lufs,
  ms,
  tenthMs,
  tenthHz,
  ratio,
  tenth,
  hundredth,
  bit,
  integer,
}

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
  speakerStrength(0, 100, 60),
  limiterMode(0, 3, 0, ViperUnit.choice),
  limiterCeiling(-600, -1, -1, ViperUnit.tenthDbfs),
  limiterRelease(15, 5000, 600, ViperUnit.tenthMs, 332),
  postGain(-150, 150, 0, ViperUnit.tenthDb),
  outputTrim(-1000, 0, 0, ViperUnit.tenthDb, 200),
  agcTarget(10, 80, 30),
  agcBoost(0, 20, 12, ViperUnit.db),
  fetThreshold(-600, 0, -180, ViperUnit.tenthDbfs, 120),
  fetRatio(10, 200, 40, ViperUnit.ratio),
  fetAttack(1, 1000, 50, ViperUnit.tenthMs, 333),
  fetRelease(10, 1000, 120, ViperUnit.ms, 198),
  fetMakeup(0, 240, 0, ViperUnit.tenthDb, 120),
  impactLow(60, 1000, 200, ViperUnit.hertz, 188),
  impactHigh(1000, 12000, 3000, ViperUnit.hertz, 110),
  attackLow(-100, 100, 45),
  sustainLow(-100, 100, -20),
  attackMid(-100, 100, 30),
  sustainMid(-100, 100, -15),
  attackHigh(-100, 100, 0),
  sustainHigh(-100, 100, 0),
  impactRange(0, 24, 9, ViperUnit.db),
  mix(0, 100, 100),
  monoBelow(0, 500, 120, ViperUnit.hertz),
  imageLow(20, 2000, 250, ViperUnit.hertz, 198),
  imageMid(200, 8000, 1500, ViperUnit.hertz, 156),
  imageHigh(1000, 16000, 6000, ViperUnit.hertz, 150),
  widthLow(0, 400, 100),
  widthMid(0, 400, 115),
  widthHigh(0, 400, 160),
  pan(-100, 100, 0),
  mono(0, 100, 0),
  swap(0, 1, 0, ViperUnit.toggle),
  maximizerMode(0, 3, 0, ViperUnit.choice),
  maxGain(0, 240, 60, ViperUnit.tenthDb),
  maxCeiling(-120, 0, -3, ViperUnit.tenthDbfs),
  maxRelease(1, 1000, 200, ViperUnit.ms, 333),
  character(0, 100, 0),
  transient(0, 100, 0),
  stereoLink(0, 100, 100),
  intersample(0, 1, 1, ViperUnit.toggle),
  oversampling(0, 2, 1, ViperUnit.choice),
  clipShape(0, 2, 0, ViperUnit.choice),
  lufsTarget(-30, -5, -14, ViperUnit.lufs),
  lufsBoost(0, 12, 6, ViperUnit.db),
  lufsCut(0, 24, 12, ViperUnit.db),
  lufsSpeed(0, 2, 1, ViperUnit.choice),
  peakGuard(0, 1, 1, ViperUnit.toggle),
  listeningLevel(-80, 0, -20, ViperUnit.db),
  referenceLevel(-80, 0, 0, ViperUnit.db),
  referenceOffset(-20, 20, 0, ViperUnit.db),
  loudnessStrength(0, 100, 100),
  loudnessLow(30, 250, 75, ViperUnit.hertz),
  lowSlope(10, 100, 52, ViperUnit.hundredth),
  lowWeight(0, 90, 55),
  loudnessHigh(1000, 16000, 10000, ViperUnit.hertz, 150),
  highSlope(10, 100, 90, ViperUnit.hundredth),
  highWeight(0, 1000, 225, ViperUnit.tenthPercent, 200),
  loudnessHighPass(0, 100, 0, ViperUnit.hertz),
  bassExciterCutoff(40, 300, 100, ViperUnit.hertz),
  bassExciterDrive(0, 100, 40),
  bassExciterMix(0, 100, 50),
  bassExciterSecond(0, 1, 0, ViperUnit.toggle),
  bassExciterCutoff2(40, 300, 60, ViperUnit.hertz),
  bassExciterDrive2(0, 100, 40),
  bassExciterMix2(0, 100, 40),
  half(0, 100, 100),
  third(0, 100, 0),
  fourth(0, 100, 0),
  fifth(0, 100, 0),
  sixth(0, 100, 0),
  seventh(0, 100, 0),
  eighth(0, 100, 0),
  ninth(0, 100, 0),
  tenth(0, 100, 0),
  subBand(40, 300, 120, ViperUnit.hertz),
  subMix(0, 100, 50),
  subTrim(-120, 60, 0, ViperUnit.tenthDb),
  split1(50, 1000, 150, ViperUnit.hertz, 190),
  split2(200, 4000, 900, ViperUnit.hertz, 190),
  split3(1500, 12000, 4500, ViperUnit.hertz, 210),
  exciterLow(0, 100, 30),
  exciterLowMid(0, 100, 12),
  exciterHighMid(0, 100, 18),
  exciterHigh(0, 100, 35),
  exciterMode(0, 4, 3, ViperUnit.choice),
  exciterDrive(10, 120, 60, ViperUnit.tenth),
  eqStereo(0, 2, 0, ViperUnit.choice),
  eq1Hz(20, 20000, 180, ViperUnit.hertz),
  eq1Q(1, 100, 10, ViperUnit.tenth),
  eq1Threshold(-80, 0, -22, ViperUnit.dbfs),
  eq1Ratio(10, 200, 30, ViperUnit.ratio),
  eq1Attack(1, 1000, 150, ViperUnit.tenthMs, 333),
  eq1Release(10, 1000, 150, ViperUnit.ms, 198),
  eq1Range(-24, 24, -6, ViperUnit.db),
  eq1Mode(0, 1, 0, ViperUnit.choice),
  eq2Hz(20, 20000, 3200, ViperUnit.hertz),
  eq2Q(1, 100, 14, ViperUnit.tenth),
  eq2Threshold(-80, 0, -26, ViperUnit.dbfs),
  eq2Ratio(10, 200, 30, ViperUnit.ratio),
  eq2Attack(1, 1000, 30, ViperUnit.tenthMs, 333),
  eq2Release(10, 1000, 80, ViperUnit.ms, 198),
  eq2Range(-24, 24, -5, ViperUnit.db),
  eq2Mode(0, 1, 0, ViperUnit.choice),
  eq3Hz(20, 20000, 6800, ViperUnit.hertz),
  eq3Q(1, 100, 30, ViperUnit.tenth),
  eq3Threshold(-80, 0, -30, ViperUnit.dbfs),
  eq3Ratio(10, 200, 40, ViperUnit.ratio),
  eq3Attack(1, 1000, 10, ViperUnit.tenthMs, 333),
  eq3Release(10, 1000, 40, ViperUnit.ms, 198),
  eq3Range(-24, 24, -8, ViperUnit.db),
  eq3Mode(0, 1, 0, ViperUnit.choice),
  echoInput(0, 100, 100),
  echoDelay(1, 2000, 320, ViperUnit.ms, 1999),
  echoOffset(-500, 500, 0, ViperUnit.ms, 200),
  echoMode(0, 2, 2, ViperUnit.choice),
  echoWidth(0, 100, 0),
  echoFeedback(0, 100, 40),
  echoFilter(20, 16000, 6000, ViperUnit.hertz),
  echoResonance(0, 100, 6),
  echoFilterMode(0, 3, 0, ViperUnit.choice),
  echoSampleRate(1, 100, 100),
  echoBits(2, 24, 24, ViperUnit.bit),
  echoLfoRate(1, 100, 8, ViperUnit.tenthHz),
  echoLfoDepth(0, 100, 0),
  echoFilterLfoDepth(0, 100, 0),
  echoDiffusion(0, 100, 0),
  echoDiffusionWidth(0, 100, 0),
  echoDistortion(0, 3, 0, ViperUnit.choice),
  echoDrive(0, 100, 25),
  echoTone(-100, 100, 0),
  echoWet(0, 100, 28),
  tapeWow(0, 100, 25),
  tapeFlutter(0, 100, 30),
  tapeSaturation(0, 100, 35),
  tapeBias(-100, 100, -20),
  tapeBump(-60, 120, 30, ViperUnit.tenthDb),
  vinylSurface(0, 100, 30),
  vinylCrackle(0, 100, 35),
  vinylCrackleSize(0, 100, 30),
  vinylPop(0, 100, 12),
  vinylClick(0, 100, 10),
  vinylSizzle(0, 100, 0),
  vinylHiss(0, 100, 15),
  vinylPrickle(0, 100, 8),
  vinylRumble(0, 100, 20),
  vinylWear(0, 240, 20, ViperUnit.tenthDb),
  vinylFollow(0, 100, 60),
  distortModel(0, 7, 0, ViperUnit.choice),
  distortLow(40, 1500, 250, ViperUnit.hertz),
  distortHigh(1500, 12000, 4000, ViperUnit.hertz),
  distortLowMix(0, 100, 25),
  distortMidMix(0, 100, 20),
  distortHighMix(0, 100, 15),
  distortDrive(0, 100, 40),
  distortBias(-100, 100, 0),
  distortTone(-100, 100, 0),
  distortRate(1, 100, 35),
  distortBits(2, 24, 12, ViperUnit.bit),
  lowSubsonic(0, 100, 30, ViperUnit.hertz),
  lowShelfHz(40, 200, 90, ViperUnit.hertz),
  lowShelfGain(-120, 120, 30, ViperUnit.tenthDb),
  lowMudHz(150, 800, 300, ViperUnit.hertz),
  lowMudGain(-120, 120, -25, ViperUnit.tenthDb),
  shaperAmount(0, 120, 60, ViperUnit.tenthDb),
  shaperSensitivity(0, 100, 60),
  shaperSpeed(0, 100, 50),
  shaperFocus(0, 2, 1, ViperUnit.choice),
  shaperLow(500, 8000, 2000, ViperUnit.hertz, 150),
  shaperHigh(2000, 16000, 10000, ViperUnit.hertz, 140),
  catchTones(0, 1, 0, ViperUnit.toggle),
  listenCut(0, 1, 0, ViperUnit.toggle);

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
  speaker(11, [ViperControl.speakerStrength]),
  limiter(12, [
    ViperControl.limiterMode,
    ViperControl.limiterCeiling,
    ViperControl.limiterRelease,
    ViperControl.postGain
  ]),
  fineVolume(13, [ViperControl.outputTrim]),
  agc(14, [ViperControl.agcTarget, ViperControl.agcBoost]),
  fet(15, [
    ViperControl.fetThreshold,
    ViperControl.fetRatio,
    ViperControl.fetAttack,
    ViperControl.fetRelease,
    ViperControl.fetMakeup
  ]),
  impact(16, [
    ViperControl.impactLow,
    ViperControl.impactHigh,
    ViperControl.attackLow,
    ViperControl.sustainLow,
    ViperControl.attackMid,
    ViperControl.sustainMid,
    ViperControl.attackHigh,
    ViperControl.sustainHigh,
    ViperControl.impactRange,
    ViperControl.mix
  ]),
  imaging(17, [
    ViperControl.monoBelow,
    ViperControl.imageLow,
    ViperControl.imageMid,
    ViperControl.imageHigh,
    ViperControl.widthLow,
    ViperControl.widthMid,
    ViperControl.widthHigh,
    ViperControl.mix
  ]),
  balance(18, [ViperControl.pan, ViperControl.mono, ViperControl.swap]),
  maximizer(19, [
    ViperControl.maximizerMode,
    ViperControl.maxGain,
    ViperControl.maxCeiling,
    ViperControl.maxRelease,
    ViperControl.character,
    ViperControl.transient,
    ViperControl.stereoLink,
    ViperControl.intersample,
    ViperControl.oversampling,
    ViperControl.clipShape
  ]),
  lufs(20, [
    ViperControl.lufsTarget,
    ViperControl.lufsBoost,
    ViperControl.lufsCut,
    ViperControl.lufsSpeed,
    ViperControl.peakGuard
  ]),
  loudness(21, [
    ViperControl.listeningLevel,
    ViperControl.referenceLevel,
    ViperControl.referenceOffset,
    ViperControl.loudnessStrength,
    ViperControl.loudnessLow,
    ViperControl.lowSlope,
    ViperControl.lowWeight,
    ViperControl.loudnessHigh,
    ViperControl.highSlope,
    ViperControl.highWeight,
    ViperControl.loudnessHighPass
  ]),
  bassExciter(22, [
    ViperControl.bassExciterCutoff,
    ViperControl.bassExciterDrive,
    ViperControl.bassExciterMix,
    ViperControl.bassExciterSecond,
    ViperControl.bassExciterCutoff2,
    ViperControl.bassExciterDrive2,
    ViperControl.bassExciterMix2
  ]),
  subHarmonic(23, [
    ViperControl.half,
    ViperControl.third,
    ViperControl.fourth,
    ViperControl.fifth,
    ViperControl.sixth,
    ViperControl.seventh,
    ViperControl.eighth,
    ViperControl.ninth,
    ViperControl.tenth,
    ViperControl.subBand,
    ViperControl.subMix,
    ViperControl.subTrim
  ]),
  exciter(24, [
    ViperControl.split1,
    ViperControl.split2,
    ViperControl.split3,
    ViperControl.exciterLow,
    ViperControl.exciterLowMid,
    ViperControl.exciterHighMid,
    ViperControl.exciterHigh,
    ViperControl.exciterMode,
    ViperControl.exciterDrive,
    ViperControl.mix
  ]),
  dynamicEq(25, [
    ViperControl.mix,
    ViperControl.eqStereo,
    ViperControl.eq1Hz,
    ViperControl.eq1Q,
    ViperControl.eq1Threshold,
    ViperControl.eq1Ratio,
    ViperControl.eq1Attack,
    ViperControl.eq1Release,
    ViperControl.eq1Range,
    ViperControl.eq1Mode,
    ViperControl.eq2Hz,
    ViperControl.eq2Q,
    ViperControl.eq2Threshold,
    ViperControl.eq2Ratio,
    ViperControl.eq2Attack,
    ViperControl.eq2Release,
    ViperControl.eq2Range,
    ViperControl.eq2Mode,
    ViperControl.eq3Hz,
    ViperControl.eq3Q,
    ViperControl.eq3Threshold,
    ViperControl.eq3Ratio,
    ViperControl.eq3Attack,
    ViperControl.eq3Release,
    ViperControl.eq3Range,
    ViperControl.eq3Mode
  ]),
  echo(26, [
    ViperControl.echoInput,
    ViperControl.echoDelay,
    ViperControl.echoOffset,
    ViperControl.echoMode,
    ViperControl.echoWidth,
    ViperControl.echoFeedback,
    ViperControl.echoFilter,
    ViperControl.echoResonance,
    ViperControl.echoFilterMode,
    ViperControl.echoSampleRate,
    ViperControl.echoBits,
    ViperControl.echoLfoRate,
    ViperControl.echoLfoDepth,
    ViperControl.echoFilterLfoDepth,
    ViperControl.echoDiffusion,
    ViperControl.echoDiffusionWidth,
    ViperControl.echoDistortion,
    ViperControl.echoDrive,
    ViperControl.echoTone,
    ViperControl.echoWet,
    ViperControl.dry
  ]),
  tape(27, [
    ViperControl.tapeWow,
    ViperControl.tapeFlutter,
    ViperControl.tapeSaturation,
    ViperControl.tapeBias,
    ViperControl.tapeBump,
    ViperControl.mix
  ]),
  vinyl(28, [
    ViperControl.vinylSurface,
    ViperControl.vinylCrackle,
    ViperControl.vinylCrackleSize,
    ViperControl.vinylPop,
    ViperControl.vinylClick,
    ViperControl.vinylSizzle,
    ViperControl.vinylHiss,
    ViperControl.vinylPrickle,
    ViperControl.vinylRumble,
    ViperControl.vinylWear,
    ViperControl.vinylFollow,
    ViperControl.mix
  ]),
  multiband(29, [
    ViperControl.distortModel,
    ViperControl.distortLow,
    ViperControl.distortHigh,
    ViperControl.distortLowMix,
    ViperControl.distortMidMix,
    ViperControl.distortHighMix,
    ViperControl.distortDrive,
    ViperControl.distortBias,
    ViperControl.distortTone,
    ViperControl.distortRate,
    ViperControl.distortBits,
    ViperControl.mix
  ]),
  lowEnd(30, [
    ViperControl.lowSubsonic,
    ViperControl.lowShelfHz,
    ViperControl.lowShelfGain,
    ViperControl.lowMudHz,
    ViperControl.lowMudGain,
    ViperControl.mix
  ]),
  spectralShaper(31, [
    ViperControl.shaperAmount,
    ViperControl.shaperSensitivity,
    ViperControl.shaperSpeed,
    ViperControl.shaperFocus,
    ViperControl.shaperLow,
    ViperControl.shaperHigh,
    ViperControl.eqStereo,
    ViperControl.catchTones,
    ViperControl.listenCut
  ]);

  const ViperEffect(this.nativeId, this.controls);
  final int nativeId;
  final List<ViperControl> controls;

  bool get requiresExpanded => nativeId >= limiter.nativeId;
}

class ViperAudioSettings extends Equatable {
  const ViperAudioSettings._(this._enabled, this._values, this.parametricEq,
      this.ddc, this.ddcEnabled);

  static const defaults =
      ViperAudioSettings._({}, {}, ViperParametricEq.defaults, null, false);

  final Set<ViperEffect> _enabled;
  final Map<ViperEffect, List<int>> _values;
  final ViperParametricEq parametricEq;
  final ViperDdcProfile? ddc;
  final bool ddcEnabled;

  ViperAudioSettings withParametricEq(ViperParametricEq eq) =>
      ViperAudioSettings._(_enabled, _values, eq, ddc, ddcEnabled);

  ViperAudioSettings withDdc(ViperDdcProfile? profile, {bool enabled = true}) =>
      ViperAudioSettings._(
          _enabled, _values, parametricEq, profile, profile != null && enabled);

  bool enabled(ViperEffect effect) => _enabled.contains(effect);

  int value(ViperEffect effect, ViperControl control) {
    final index = effect.controls.indexOf(control);
    if (index < 0) throw ArgumentError.value(control, 'control');
    return _values[effect]?[index] ?? control.initial;
  }

  ViperAudioSettings withEnabled(ViperEffect effect, bool enabled) {
    final next = {..._enabled};
    enabled ? next.add(effect) : next.remove(effect);
    return ViperAudioSettings._(
        Set.unmodifiable(next), _values, parametricEq, ddc, ddcEnabled);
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
    return ViperAudioSettings._(
        _enabled, Map.unmodifiable(next), parametricEq, ddc, ddcEnabled);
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
    final ddc = ViperDdcProfile.fromJson(encoded['ddc']);
    return ViperAudioSettings._(
        Set.unmodifiable(enabled),
        Map.unmodifiable(values),
        ViperParametricEq.fromJson(encoded['parametricEq']),
        ddc,
        ddc != null && encoded['ddcEnabled'] == true);
  }

  static int _read(ViperControl c, Object? v) =>
      v is int ? v.clamp(c.min, c.max) : c.initial;

  List<int> _parameters(ViperEffect effect) =>
      _values[effect] ??
      [for (final control in effect.controls) control.initial];

  Map<String, Object> toJson() => {
        if (parametricEq != ViperParametricEq.defaults)
          'parametricEq': parametricEq.toJson(),
        if (ddc != null) 'ddc': ddc!.toJson(),
        if (ddc != null) 'ddcEnabled': ddcEnabled,
        for (final effect in ViperEffect.values)
          if (_enabled.contains(effect) || _values.containsKey(effect))
            effect.name: {
              'enabled': enabled(effect),
              'values': _parameters(effect)
            },
      };

  String toNative({bool expanded = true}) => [
        for (final effect in ViperEffect.values)
          if (enabled(effect) && (expanded || !effect.requiresExpanded))
            [effect.nativeId, ..._parameters(effect)].join('/'),
        if (expanded) ...[
          if (parametricEq.toNative() case final String row) row,
          if (ddcEnabled && ddc != null) ddc!.toNative(),
        ],
      ].join(';');

  @override
  List<Object?> get props => [_enabled, _values, parametricEq, ddc, ddcEnabled];
}
