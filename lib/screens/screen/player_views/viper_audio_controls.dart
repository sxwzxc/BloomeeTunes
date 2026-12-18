import 'dart:math' as math;

import 'package:Bloomee/core/models/viper_audio_settings.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_slider_tile.dart';
import 'package:Bloomee/screens/screen/player_views/viper_correction_controls.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class ViperAudioControls extends StatelessWidget {
  const ViperAudioControls({
    super.key,
    required this.settings,
    this.expanded = true,
    this.onChanged,
  });

  final ViperAudioSettings settings;
  final bool expanded;
  final ValueChanged<ViperAudioSettings>? onChanged;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final number = NumberFormat('0.#', strings.localeName);
    final percent = NumberFormat.percentPattern(strings.localeName);
    final fractionalPercent = NumberFormat.decimalPercentPattern(
      locale: strings.localeName,
      decimalDigits: 1,
    );
    final groups = <(String, List<ViperEffect>)>[
      if (expanded) ...[
        (
          strings.viperOutputGroup,
          [
            ViperEffect.limiter,
            ViperEffect.fineVolume,
            ViperEffect.lufs,
            ViperEffect.maximizer,
            ViperEffect.balance,
          ]
        ),
        (
          strings.viperDynamicsGroup,
          [
            ViperEffect.agc,
            ViperEffect.fet,
            ViperEffect.impact,
            ViperEffect.dynamicEq,
            ViperEffect.loudness,
            ViperEffect.spectralShaper,
          ]
        ),
      ],
      (
        strings.viperSpatialGroup,
        [
          ViperEffect.differential,
          ViperEffect.headphone,
          ViperEffect.field,
          ViperEffect.reverb,
          ViperEffect.cure,
          if (expanded) ...[ViperEffect.imaging, ViperEffect.echo],
        ]
      ),
      (
        strings.viperToneGroup,
        [
          ViperEffect.bass,
          ViperEffect.dynamicBass,
          ViperEffect.clarity,
          ViperEffect.spectrum,
          ViperEffect.analog,
          ViperEffect.tube,
          ViperEffect.speaker,
          if (expanded) ...[
            ViperEffect.lowEnd,
            ViperEffect.bassExciter,
            ViperEffect.subHarmonic,
            ViperEffect.exciter,
            ViperEffect.tape,
            ViperEffect.vinyl,
            ViperEffect.multiband,
          ],
        ]
      ),
    ];

    String format(ViperUnit unit, double value) => switch (unit) {
          ViperUnit.percent => percent.format(value / 100),
          ViperUnit.tenthPercent => fractionalPercent.format(value / 1000),
          ViperUnit.hertz => '${number.format(value)} Hz',
          ViperUnit.db => '${number.format(value)} dB',
          ViperUnit.tenthDb => '${number.format(value / 10)} dB',
          ViperUnit.dbfs => '${number.format(value)} dBFS',
          ViperUnit.tenthDbfs => '${number.format(value / 10)} dBFS',
          ViperUnit.lufs => '${number.format(value)} LUFS',
          ViperUnit.ms => '${number.format(value)} ms',
          ViperUnit.tenthMs => '${number.format(value / 10)} ms',
          ViperUnit.tenthHz => '${number.format(value / 10)} Hz',
          ViperUnit.ratio => '${number.format(value / 10)}:1',
          ViperUnit.tenth => number.format(value / 10),
          ViperUnit.hundredth =>
            NumberFormat('0.##', strings.localeName).format(value / 100),
          ViperUnit.bit => '${number.format(value)} bit',
          ViperUnit.choice ||
          ViperUnit.toggle ||
          ViperUnit.integer =>
            number.format(value),
        };

    Widget controlTile(ViperEffect effect, ViperControl control) {
      final key = ValueKey('audio-viper-${effect.name}-${control.name}');
      final label = _controlLabel(strings, control);
      final value = settings.value(effect, control);
      final callback = onChanged;
      if (control.unit == ViperUnit.toggle) {
        return SettingToggleTile(
          key: key,
          icon: Icons.tune_rounded,
          title: label,
          value: value != 0,
          optimistic: false,
          onChanged: callback == null
              ? null
              : (next) =>
                  callback(settings.withValue(effect, control, next ? 1 : 0)),
        );
      }
      if (control.unit == ViperUnit.choice) {
        final choices = _choices(strings, control);
        return SettingDropdownTile<int>(
          key: key,
          icon: Icons.tune_rounded,
          title: label,
          value: value,
          items: [
            for (var index = 0; index < choices.length; index++)
              SettingDropdownItem(value: index, label: choices[index]),
          ],
          onChanged: callback == null
              ? null
              : (next) {
                  if (next != null) {
                    callback(settings.withValue(effect, control, next));
                  }
                },
        );
      }
      final logHz = control.unit == ViperUnit.hertz &&
          control.min > 0 &&
          control.max >= 100 * control.min;
      double actual(double position) => logHz ? math.exp(position) : position;
      return SettingSliderTile(
        key: key,
        title: label,
        value: logHz ? math.log(value) : value.toDouble(),
        min: logHz ? math.log(control.min) : control.min.toDouble(),
        max: logHz ? math.log(control.max) : control.max.toDouble(),
        divisions: logHz ? 144 : control.steps ?? control.max - control.min,
        format: (value) => format(control.unit, actual(value).roundToDouble()),
        onChanged: callback == null
            ? null
            : (next) => callback(
                settings.withValue(effect, control, actual(next).round())),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (groupIndex, (title, effects)) in groups.indexed) ...[
          if (groupIndex != 0) const SizedBox(height: 24),
          SettingSectionHeader(label: title),
          SettingCard(children: [
            for (final (index, effect) in effects.indexed) ...[
              if (index != 0) const SettingDivider(),
              SettingToggleTile(
                key: ValueKey('audio-viper-${effect.name}'),
                icon: _icon(effect),
                title: _effectLabel(strings, effect),
                value: settings.enabled(effect),
                optimistic: false,
                onChanged: onChanged == null
                    ? null
                    : (enabled) =>
                        onChanged!(settings.withEnabled(effect, enabled)),
              ),
              if (settings.enabled(effect) &&
                  effect == ViperEffect.dynamicEq) ...[
                for (final control in effect.controls.take(2))
                  controlTile(effect, control),
                for (var band = 0; band < 3; band++)
                  Material(
                      type: MaterialType.transparency,
                      child: ExpansionTile(
                        key: ValueKey('audio-viper-dynamicEq-band-$band'),
                        title: Text(
                            '${strings.viperBand} ${number.format(band + 1)}'),
                        children: [
                          for (final control
                              in effect.controls.skip(2 + 8 * band).take(8))
                            controlTile(effect, control),
                        ],
                      )),
              ] else if (settings.enabled(effect))
                for (final control in effect.controls)
                  if (_visible(effect, control)) controlTile(effect, control),
            ],
          ]),
        ],
        if (expanded) ...[
          const SizedBox(height: 24),
          ViperCorrectionControls(settings: settings, onChanged: onChanged),
        ],
      ],
    );
  }

  bool _visible(ViperEffect effect, ViperControl control) {
    if (effect == ViperEffect.reverb) {
      final model = settings.value(effect, ViperControl.reverbMode);
      return switch (control) {
        ViperControl.preDelay || ViperControl.decay => model != 0,
        ViperControl.diffusion ||
        ViperControl.modulation =>
          model == 1 || model >= 4,
        ViperControl.bassDecay => model >= 2,
        ViperControl.earlyReflections => model == 3 || model == 5,
        _ => true,
      };
    }
    if (effect == ViperEffect.dynamicBass) {
      return control == ViperControl.bassPreset ||
          control == ViperControl.dynamicGain ||
          settings.value(effect, ViperControl.bassPreset) == 19;
    }
    int value(ViperControl c) => settings.value(effect, c);
    return switch (control) {
      ViperControl.limiterCeiling => value(ViperControl.limiterMode) != 2,
      ViperControl.limiterRelease =>
        [0, 3].contains(value(ViperControl.limiterMode)),
      ViperControl.clipShape => value(ViperControl.character) > 0,
      ViperControl.bassExciterCutoff2 ||
      ViperControl.bassExciterDrive2 ||
      ViperControl.bassExciterMix2 =>
        value(ViperControl.bassExciterSecond) != 0,
      ViperControl.echoFilter ||
      ViperControl.echoResonance ||
      ViperControl.echoFilterLfoDepth =>
        value(ViperControl.echoFilterMode) != 3,
      ViperControl.echoLfoRate => value(ViperControl.echoLfoDepth) > 0 ||
          (value(ViperControl.echoFilterMode) != 3 &&
              value(ViperControl.echoFilterLfoDepth) > 0),
      ViperControl.echoDiffusionWidth => value(ViperControl.echoDiffusion) > 0,
      ViperControl.echoDrive => value(ViperControl.echoDistortion) != 0,
      ViperControl.distortRate ||
      ViperControl.distortBits =>
        value(ViperControl.distortModel) == 7,
      _ => true,
    };
  }
}

IconData _icon(ViperEffect effect) => switch (effect) {
      ViperEffect.differential => Icons.timer_outlined,
      ViperEffect.headphone || ViperEffect.cure => Icons.headphones_rounded,
      ViperEffect.reverb => Icons.waves_rounded,
      ViperEffect.field => Icons.surround_sound_rounded,
      ViperEffect.bass || ViperEffect.dynamicBass => Icons.graphic_eq_rounded,
      ViperEffect.clarity || ViperEffect.spectrum => Icons.auto_graph_rounded,
      ViperEffect.analog || ViperEffect.tube => Icons.tune_rounded,
      ViperEffect.speaker => Icons.speaker_rounded,
      ViperEffect.limiter ||
      ViperEffect.maximizer =>
        Icons.stacked_line_chart_rounded,
      ViperEffect.fineVolume ||
      ViperEffect.agc ||
      ViperEffect.lufs ||
      ViperEffect.loudness =>
        Icons.volume_up_outlined,
      ViperEffect.fet ||
      ViperEffect.impact ||
      ViperEffect.dynamicEq =>
        Icons.monitor_heart_outlined,
      ViperEffect.imaging ||
      ViperEffect.balance =>
        Icons.surround_sound_rounded,
      ViperEffect.echo => Icons.timelapse_rounded,
      ViperEffect.tape || ViperEffect.vinyl => Icons.album_outlined,
      _ => Icons.graphic_eq_rounded,
    };

String _effectLabel(AppLocalizations s, ViperEffect effect) => switch (effect) {
      ViperEffect.reverb => s.viperReverb,
      ViperEffect.bass => s.viperBass,
      ViperEffect.clarity => s.viperClarity,
      ViperEffect.dynamicBass => s.viperDynamicBass,
      ViperEffect.headphone => s.viperHeadphone,
      ViperEffect.cure => s.viperCure,
      ViperEffect.field => s.viperField,
      ViperEffect.differential => s.viperDifferential,
      ViperEffect.spectrum => s.viperSpectrum,
      ViperEffect.analog => s.viperAnalog,
      ViperEffect.tube => s.viperTube,
      ViperEffect.speaker => s.viperSpeaker,
      ViperEffect.limiter => s.viperLimiter,
      ViperEffect.fineVolume => s.viperFineVolume,
      ViperEffect.agc => s.viperAgc,
      ViperEffect.fet => s.viperFet,
      ViperEffect.impact => s.viperImpact,
      ViperEffect.imaging => s.viperImaging,
      ViperEffect.balance => s.viperBalance,
      ViperEffect.maximizer => s.viperMaximizer,
      ViperEffect.lufs => s.viperLufs,
      ViperEffect.loudness => s.viperLoudness,
      ViperEffect.bassExciter => s.viperBassExciter,
      ViperEffect.subHarmonic => s.viperSubHarmonic,
      ViperEffect.exciter => s.viperExciter,
      ViperEffect.dynamicEq => s.viperDynamicEq,
      ViperEffect.echo => s.viperEcho,
      ViperEffect.tape => s.viperTape,
      ViperEffect.vinyl => s.viperVinyl,
      ViperEffect.multiband => s.viperMultiband,
      ViperEffect.lowEnd => s.viperLowEnd,
      ViperEffect.spectralShaper => s.viperSpectralShaper,
    };

String _controlLabel(AppLocalizations s, ViperControl control) =>
    switch (control) {
      ViperControl.reverbMode ||
      ViperControl.bassMode ||
      ViperControl.clarityMode ||
      ViperControl.bassPreset ||
      ViperControl.cureLevel ||
      ViperControl.analogMode =>
        s.viperMode,
      ViperControl.roomSize || ViperControl.headphoneRoom => s.audioRoomSize,
      ViperControl.width => s.audioWidthValue,
      ViperControl.damping => s.viperDamping,
      ViperControl.preDelay => s.viperPreDelay,
      ViperControl.decay => s.viperDecay,
      ViperControl.diffusion => s.viperDiffusion,
      ViperControl.modulation => s.viperModulation,
      ViperControl.bassDecay => s.viperBassDecay,
      ViperControl.earlyReflections => s.viperReflections,
      ViperControl.wet => s.viperWet,
      ViperControl.dry => s.viperDry,
      ViperControl.bassFrequency ||
      ViperControl.spectrumFrequency =>
        s.viperFrequency,
      ViperControl.x1 ||
      ViperControl.x2 ||
      ViperControl.y1 ||
      ViperControl.y2 =>
        '${s.viperFrequency} ${control.name.toUpperCase()}',
      ViperControl.sideX => '${s.viperSideGain} X',
      ViperControl.sideY => '${s.viperSideGain} Y',
      ViperControl.bassGain ||
      ViperControl.clarityGain ||
      ViperControl.dynamicGain =>
        s.viperGain,
      ViperControl.headphoneStrength ||
      ViperControl.fieldStrength =>
        s.audioSurroundStrength,
      ViperControl.speakerStrength ||
      ViperControl.spectrumStrength =>
        s.viperStrength,
      ViperControl.midImage => s.viperCenter,
      ViperControl.leftDelay => s.viperLeftDelay,
      ViperControl.rightDelay => s.viperRightDelay,
      ViperControl.tubeDrive => s.viperDrive,
      ViperControl.limiterMode ||
      ViperControl.maximizerMode ||
      ViperControl.eq1Mode ||
      ViperControl.eq2Mode ||
      ViperControl.eq3Mode ||
      ViperControl.echoMode ||
      ViperControl.exciterMode ||
      ViperControl.distortModel =>
        s.viperMode,
      ViperControl.limiterCeiling || ViperControl.maxCeiling => s.viperCeiling,
      ViperControl.limiterRelease ||
      ViperControl.fetRelease ||
      ViperControl.maxRelease ||
      ViperControl.eq1Release ||
      ViperControl.eq2Release ||
      ViperControl.eq3Release =>
        s.viperRelease,
      ViperControl.postGain => s.viperPostGain,
      ViperControl.outputTrim || ViperControl.subTrim => s.viperTrim,
      ViperControl.agcTarget || ViperControl.lufsTarget => s.viperTarget,
      ViperControl.agcBoost || ViperControl.lufsBoost => s.viperMaxBoost,
      ViperControl.lufsCut => s.viperMaxCut,
      ViperControl.fetThreshold ||
      ViperControl.eq1Threshold ||
      ViperControl.eq2Threshold ||
      ViperControl.eq3Threshold =>
        s.viperThreshold,
      ViperControl.fetRatio ||
      ViperControl.eq1Ratio ||
      ViperControl.eq2Ratio ||
      ViperControl.eq3Ratio =>
        s.viperRatio,
      ViperControl.fetAttack ||
      ViperControl.eq1Attack ||
      ViperControl.eq2Attack ||
      ViperControl.eq3Attack =>
        s.viperAttack,
      ViperControl.fetMakeup => s.viperMakeup,
      ViperControl.impactLow ||
      ViperControl.distortLow ||
      ViperControl.split1 =>
        '${s.viperCrossover} 1',
      ViperControl.impactHigh ||
      ViperControl.distortHigh ||
      ViperControl.split2 =>
        '${s.viperCrossover} 2',
      ViperControl.split3 => '${s.viperCrossover} 3',
      ViperControl.attackLow => '${s.viperAttack} (1)',
      ViperControl.attackMid => '${s.viperAttack} (2)',
      ViperControl.attackHigh => '${s.viperAttack} (3)',
      ViperControl.sustainLow => '${s.viperSustain} (1)',
      ViperControl.sustainMid => '${s.viperSustain} (2)',
      ViperControl.sustainHigh => '${s.viperSustain} (3)',
      ViperControl.impactRange ||
      ViperControl.eq1Range ||
      ViperControl.eq2Range ||
      ViperControl.eq3Range =>
        s.viperRange,
      ViperControl.mix ||
      ViperControl.subMix ||
      ViperControl.bassExciterMix =>
        s.viperMix,
      ViperControl.bassExciterMix2 => '${s.viperMix} (2)',
      ViperControl.monoBelow => s.viperMonoBelow,
      ViperControl.imageLow ||
      ViperControl.loudnessLow =>
        '${s.viperFrequency} (1)',
      ViperControl.imageMid ||
      ViperControl.loudnessHigh =>
        '${s.viperFrequency} (2)',
      ViperControl.imageHigh => '${s.viperFrequency} (3)',
      ViperControl.widthLow => '${s.audioWidthValue} (1)',
      ViperControl.widthMid => '${s.audioWidthValue} (2)',
      ViperControl.widthHigh => '${s.audioWidthValue} (3)',
      ViperControl.pan => s.viperBalance,
      ViperControl.mono => s.viperMono,
      ViperControl.swap => s.viperSwap,
      ViperControl.maxGain => s.viperGain,
      ViperControl.character => s.viperCharacter,
      ViperControl.transient => s.viperTransient,
      ViperControl.stereoLink => s.viperStereoLink,
      ViperControl.intersample => s.viperIntersample,
      ViperControl.oversampling => s.viperOversampling,
      ViperControl.clipShape => s.viperClipShape,
      ViperControl.lufsSpeed => s.viperResponse,
      ViperControl.peakGuard => s.viperPeakGuard,
      ViperControl.listeningLevel => s.viperListeningLevel,
      ViperControl.referenceLevel => s.viperReferenceLevel,
      ViperControl.referenceOffset => s.viperReferenceOffset,
      ViperControl.loudnessStrength => s.viperStrength,
      ViperControl.lowSlope => '${s.viperSlope} (1)',
      ViperControl.highSlope => '${s.viperSlope} (2)',
      ViperControl.lowWeight => '${s.viperStrength} (1)',
      ViperControl.highWeight => '${s.viperStrength} (2)',
      ViperControl.loudnessHighPass ||
      ViperControl.lowSubsonic =>
        s.viperSubsonic,
      ViperControl.bassExciterCutoff || ViperControl.subBand => s.viperCutoff,
      ViperControl.bassExciterCutoff2 => '${s.viperCutoff} (2)',
      ViperControl.bassExciterSecond => '${s.viperBand} 2',
      ViperControl.half => 'f/2',
      ViperControl.third => 'f/3',
      ViperControl.fourth => 'f/4',
      ViperControl.fifth => 'f/5',
      ViperControl.sixth => 'f/6',
      ViperControl.seventh => 'f/7',
      ViperControl.eighth => 'f/8',
      ViperControl.ninth => 'f/9',
      ViperControl.tenth => 'f/10',
      ViperControl.exciterLow ||
      ViperControl.distortLowMix =>
        '${s.viperBand} 1',
      ViperControl.exciterLowMid ||
      ViperControl.distortMidMix =>
        '${s.viperBand} 2',
      ViperControl.exciterHighMid ||
      ViperControl.distortHighMix =>
        '${s.viperBand} 3',
      ViperControl.exciterHigh => '${s.viperBand} 4',
      ViperControl.bassExciterDrive ||
      ViperControl.exciterDrive ||
      ViperControl.echoDrive ||
      ViperControl.distortDrive =>
        s.viperDrive,
      ViperControl.bassExciterDrive2 => '${s.viperDrive} (2)',
      ViperControl.eqStereo => s.viperChannels,
      ViperControl.eq1Hz ||
      ViperControl.eq2Hz ||
      ViperControl.eq3Hz =>
        s.viperFrequency,
      ViperControl.eq1Q || ViperControl.eq2Q || ViperControl.eq3Q => 'Q',
      ViperControl.echoInput => s.viperInput,
      ViperControl.echoDelay => s.viperDelayTime,
      ViperControl.echoOffset => s.viperRightDelay,
      ViperControl.echoWidth => s.audioWidthValue,
      ViperControl.echoFeedback => s.viperFeedback,
      ViperControl.echoFilter => s.viperCutoff,
      ViperControl.echoResonance => s.viperResonance,
      ViperControl.echoFilterMode => s.viperFilter,
      ViperControl.echoSampleRate ||
      ViperControl.distortRate =>
        s.viperSampleRate,
      ViperControl.echoBits || ViperControl.distortBits => s.viperBitDepth,
      ViperControl.echoLfoRate => '${s.viperModulation} (LFO)',
      ViperControl.echoLfoDepth => '${s.viperModulation} (${s.viperDelayTime})',
      ViperControl.echoFilterLfoDepth =>
        '${s.viperModulation} (${s.viperFilter})',
      ViperControl.echoDiffusion => s.viperDiffusion,
      ViperControl.echoDiffusionWidth =>
        '${s.viperDiffusion} (${s.audioWidthValue})',
      ViperControl.echoDistortion => s.viperDistortion,
      ViperControl.echoTone || ViperControl.distortTone => s.viperTone,
      ViperControl.echoWet => s.viperWet,
      ViperControl.tapeWow => s.viperWow,
      ViperControl.tapeFlutter => s.viperFlutter,
      ViperControl.tapeSaturation => s.viperSaturation,
      ViperControl.tapeBias || ViperControl.distortBias => s.viperBias,
      ViperControl.tapeBump => s.viperHeadBump,
      ViperControl.vinylSurface => s.viperSurface,
      ViperControl.vinylCrackle => s.viperCrackle,
      ViperControl.vinylCrackleSize => s.viperCrackleSize,
      ViperControl.vinylPop => s.viperPops,
      ViperControl.vinylClick => s.viperClicks,
      ViperControl.vinylSizzle => s.viperSizzle,
      ViperControl.vinylHiss => s.viperHiss,
      ViperControl.vinylPrickle => s.viperPrickle,
      ViperControl.vinylRumble => s.viperRumble,
      ViperControl.vinylWear => s.viperWear,
      ViperControl.vinylFollow => s.viperFollow,
      ViperControl.lowShelfHz => '${s.viperFrequency} (1)',
      ViperControl.lowShelfGain => '${s.viperGain} (1)',
      ViperControl.lowMudHz => '${s.viperFrequency} (2)',
      ViperControl.lowMudGain => '${s.viperGain} (2)',
      ViperControl.shaperAmount => s.viperMaxCut,
      ViperControl.shaperSensitivity => s.viperSensitivity,
      ViperControl.shaperSpeed => s.viperResponse,
      ViperControl.shaperFocus => s.viperFocus,
      ViperControl.shaperLow => '${s.viperFrequency} (1)',
      ViperControl.shaperHigh => '${s.viperFrequency} (2)',
      ViperControl.catchTones => s.viperCatchTones,
      ViperControl.listenCut => s.viperListenCut,
    };

List<String> _choices(AppLocalizations s, ViperControl control) =>
    switch (control) {
      ViperControl.reverbMode => [
          s.viperClassic,
          s.viperPlate,
          s.audioHall,
          s.viperRoom,
          s.viperSmoothHall,
          s.viperSmoothRoom
        ],
      ViperControl.bassMode => [s.viperNatural, 'Pure Bass+', s.viperSubwoofer],
      ViperControl.clarityMode => [s.viperNatural, 'OZone+', 'XHiFi'],
      ViperControl.bassPreset => [..._deviceProfiles, s.eqPresetCustom],
      ViperControl.cureLevel || ViperControl.analogMode => [
          s.viperLight,
          s.viperMedium,
          s.viperStrong
        ],
      ViperControl.limiterMode => [
          s.viperPeak,
          s.viperSoftClip,
          s.viperOff,
          'ViPER ${s.viperClassic}'
        ],
      ViperControl.maximizerMode => [
          s.viperTransparent,
          s.viperPunchy,
          s.viperWarm,
          s.viperAggressive
        ],
      ViperControl.oversampling => [s.viperDefault, '2\u00d7', '4\u00d7'],
      ViperControl.clipShape => [s.viperSmooth, s.viperClassic, s.viperHard],
      ViperControl.lufsSpeed => [s.viperSlow, s.viperMedium, s.viperFast],
      ViperControl.exciterMode => [
          'Tanh',
          s.viperCubic,
          s.viperSoftClip,
          s.viperTube,
          s.viperAsymmetric
        ],
      ViperControl.eqStereo => [s.viperStereo, s.viperMidOnly, s.viperSideOnly],
      ViperControl.eq1Mode || ViperControl.eq2Mode || ViperControl.eq3Mode => [
          s.viperAboveThreshold,
          s.viperBelowThreshold
        ],
      ViperControl.echoMode => [s.viperMono, s.viperStereo, s.viperPingPong],
      ViperControl.echoFilterMode => [
          s.viperLowPass,
          s.viperHighPass,
          s.viperBandPass,
          s.viperOff
        ],
      ViperControl.echoDistortion => [
          s.viperOff,
          s.viperSoftClip,
          s.viperHard,
          s.viperAsymmetric
        ],
      ViperControl.distortModel => [
          s.viperSoftClip,
          s.viperHard,
          s.viperTube,
          'Softsign',
          s.viperFold,
          s.viperFuzz,
          s.viperRectify,
          s.viperCrusher
        ],
      ViperControl.shaperFocus => [
          s.viperNarrow,
          s.viperBalanced,
          s.viperBroad
        ],
      _ => throw ArgumentError.value(control, 'control'),
    };

// Catalog names carried over from the reference's Dynamic System presets.
const _deviceProfiles = [
  'Extreme Headphone (v2)',
  'High-end Headphone (v2)',
  'Common Headphone (v2)',
  'Low-end Headphone (v2)',
  'Common Earphone (v2)',
  'Extreme Headphone (v1)',
  'High-end Headphone (v1)',
  'Common Headphone (v1)',
  'Common Earphone (v1)',
  'Apple Earphone',
  'Monster Earphone',
  'Moto Earphone',
  'Philips Earphone',
  'SHP2000',
  'SHP9000',
  'Unknown Type I',
  'Unknown Type II',
  'Unknown Type III',
  'Unknown Type IV',
];
