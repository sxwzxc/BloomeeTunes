import 'package:Bloomee/core/models/viper_audio_settings.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_slider_tile.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class ViperAudioControls extends StatelessWidget {
  const ViperAudioControls({super.key, required this.settings, this.onChanged});

  final ViperAudioSettings settings;
  final ValueChanged<ViperAudioSettings>? onChanged;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final number = NumberFormat('0.#', strings.localeName);
    final percent = NumberFormat.percentPattern(strings.localeName);
    final ordered = [
      ViperEffect.differential,
      ViperEffect.headphone,
      ViperEffect.field,
      ViperEffect.reverb,
      ViperEffect.bass,
      ViperEffect.dynamicBass,
      ViperEffect.clarity,
      ViperEffect.spectrum,
      ViperEffect.cure,
      ViperEffect.analog,
      ViperEffect.tube,
      ViperEffect.speaker,
    ];

    String format(ViperUnit unit, double value) => switch (unit) {
          ViperUnit.percent => percent.format(value / 100),
          ViperUnit.hertz => '${number.format(value)} Hz',
          ViperUnit.db => '${number.format(value)} dB',
          ViperUnit.tenthDb => '${number.format(value / 10)} dB',
          ViperUnit.ms => '${number.format(value)} ms',
          ViperUnit.tenthMs => '${number.format(value / 10)} ms',
          ViperUnit.choice => number.format(value),
        };

    Widget controlTile(ViperEffect effect, ViperControl control) {
      final key = ValueKey('audio-viper-${effect.name}-${control.name}');
      final label = _controlLabel(strings, control);
      final value = settings.value(effect, control);
      final callback = onChanged;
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
                  if (next != null)
                    callback(settings.withValue(effect, control, next));
                },
        );
      }
      return SettingSliderTile(
        key: key,
        title: label,
        value: value.toDouble(),
        min: control.min.toDouble(),
        max: control.max.toDouble(),
        divisions: control.steps ?? control.max - control.min,
        format: (value) => format(control.unit, value),
        onChanged: callback == null
            ? null
            : (next) =>
                callback(settings.withValue(effect, control, next.round())),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingSectionHeader(label: strings.viperGroup),
        SettingCard(children: [
          for (final (index, effect) in ordered.indexed) ...[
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
            if (settings.enabled(effect))
              for (final control in effect.controls)
                if (_visible(effect, control)) controlTile(effect, control),
          ],
        ]),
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
    return true;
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
