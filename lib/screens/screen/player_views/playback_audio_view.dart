import 'dart:developer';

import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class PlaybackAudioSettingsSection extends StatefulWidget {
  const PlaybackAudioSettingsSection({super.key, required this.player});

  final BloomeeMusicPlayer player;

  @override
  State<PlaybackAudioSettingsSection> createState() =>
      _PlaybackAudioSettingsSectionState();
}

class _PlaybackAudioSettingsSectionState
    extends State<PlaybackAudioSettingsSection> {
  bool _saving = false;
  bool _failed = false;

  Future<void> _apply(PlaybackAudioSettings settings) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await widget.player.setPlaybackAudioSettings(settings);
    } catch (error, stack) {
      log('Could not save playback audio settings',
          name: 'PlaybackAudioControls', error: error, stackTrace: stack);
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final engine = widget.player.engine;
    final decimals = NumberFormat('0.##', l10n.localeName);
    final percent = NumberFormat.percentPattern(l10n.localeName);
    String rate(double value) => '${decimals.format(value)}\u00d7';
    String percentage(double value) => percent.format(value / 100);
    String reverbLabel(ReverbPreset preset) => switch (preset) {
          ReverbPreset.off => l10n.audioOff,
          ReverbPreset.studio => l10n.audioStudio,
          ReverbPreset.hall => l10n.audioHall,
          ReverbPreset.cathedral => l10n.audioCathedral,
          ReverbPreset.standard => l10n.audioRoomStandard,
          ReverbPreset.smallHall1 => l10n.audioSmallHall1,
          ReverbPreset.smallHall2 => l10n.audioSmallHall2,
          ReverbPreset.largeHall => l10n.audioLargeHall,
          ReverbPreset.smallRoom => l10n.audioSmallRoom,
          ReverbPreset.mediumRoom => l10n.audioMediumRoom,
          ReverbPreset.largeRoom => l10n.audioLargeRoom,
          ReverbPreset.plateHigh => l10n.audioPlateHigh,
          ReverbPreset.plateLow => l10n.audioPlateLow,
          ReverbPreset.longReverb2 => l10n.audioLongReverb2,
          ReverbPreset.custom => l10n.eqPresetCustom,
        };
    String crossfeedLabel(CrossfeedPreset preset) => switch (preset) {
          CrossfeedPreset.off => l10n.audioOff,
          CrossfeedPreset.bs2bWeak => l10n.audioCrossfeedWeak,
          CrossfeedPreset.bs2bStrong => l10n.audioCrossfeedStrong,
        };

    return StreamBuilder<PlaybackAudioSettings>(
      stream: engine.playbackAudioSettingsStream,
      initialData: engine.playbackAudioSettings,
      builder: (context, snapshot) {
        final settings = snapshot.requireData;
        return StreamBuilder<bool>(
          stream: engine.audioEffectsAvailableStream,
          initialData: engine.audioEffectsAvailable,
          builder: (context, availability) {
            final effectsAvailable = availability.requireData;
            final reset = effectsAvailable
                ? PlaybackAudioSettings.defaults
                : settings.copyWith(speed: 1);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child:
                            SettingSectionHeader(label: l10n.audioEffectsTitle),
                      ),
                    ),
                    IconButton(
                      tooltip: l10n.audioReset,
                      onPressed: _saving || settings == reset
                          ? null
                          : () => _apply(reset),
                      icon: const Icon(Icons.restart_alt_rounded),
                      style: IconButton.styleFrom(
                          minimumSize: const Size.square(48)),
                    ),
                  ],
                ),
                if (_failed)
                  Semantics(
                    liveRegion: true,
                    child: SettingInfoText(
                      text: l10n.audioApplyFailed,
                      color: theme.colorScheme.error,
                    ),
                  ),
                SettingCard(
                  children: [
                    Material(
                      type: MaterialType.transparency,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _AudioSlider(
                              label: l10n.audioSpeed,
                              value: settings.speed,
                              min: PlaybackAudioSettings.minSpeed,
                              max: PlaybackAudioSettings.maxSpeed,
                              divisions: 30,
                              format: rate,
                              onChanged: _saving
                                  ? null
                                  : (value) =>
                                      _apply(settings.copyWith(speed: value)),
                            ),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                for (final speed in [
                                  0.5,
                                  0.75,
                                  1.0,
                                  1.25,
                                  1.5,
                                  2.0
                                ])
                                  _AudioChoice(
                                    label: rate(speed),
                                    selected:
                                        (speed - settings.speed).abs() < 0.001,
                                    onSelected: _saving
                                        ? null
                                        : () => _apply(
                                            settings.copyWith(speed: speed)),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            const Divider(),
                            const SizedBox(height: 12),
                            if (!effectsAvailable)
                              Text(l10n.audioEffectsUnavailable)
                            else ...[
                              Text(l10n.audioReverb,
                                  style: theme.textTheme.titleMedium),
                              const SizedBox(height: 4),
                              Semantics(
                                label: l10n.audioReverb,
                                child: DropdownButton<ReverbPreset>(
                                  key: const Key('audio-reverb-preset'),
                                  isExpanded: true,
                                  menuMaxHeight: 360,
                                  value: settings.reverb,
                                  items: [
                                    for (final preset in ReverbPreset.values)
                                      DropdownMenuItem(
                                          value: preset,
                                          child: Text(reverbLabel(preset))),
                                  ],
                                  onChanged: _saving
                                      ? null
                                      : (preset) {
                                          if (preset != null) {
                                            _apply(settings.copyWith(
                                                reverb: preset));
                                          }
                                        },
                                ),
                              ),
                              if (settings.reverb == ReverbPreset.custom) ...[
                                const SizedBox(height: 8),
                                _AudioSlider(
                                  label: l10n.audioReverbMix,
                                  value: settings.reverbMix.toDouble(),
                                  format: percentage,
                                  onChanged: _saving
                                      ? null
                                      : (value) => _apply(settings.copyWith(
                                          reverbMix: value.round())),
                                ),
                                _AudioSlider(
                                  label: l10n.audioRoomSize,
                                  value: settings.roomSize.toDouble(),
                                  format: percentage,
                                  onChanged: _saving
                                      ? null
                                      : (value) => _apply(settings.copyWith(
                                          roomSize: value.round())),
                                ),
                              ],
                              const Divider(),
                              Material(
                                type: MaterialType.transparency,
                                child: SwitchListTile(
                                  contentPadding: EdgeInsets.zero,
                                  secondary: const SettingIconBox(
                                      icon: Icons.graphic_eq_rounded),
                                  title: Text(l10n.audioDynamicBass),
                                  value: settings.dynamicBass,
                                  onChanged: _saving
                                      ? null
                                      : (value) => _apply(settings.copyWith(
                                          dynamicBass: value)),
                                ),
                              ),
                              if (settings.dynamicBass)
                                _AudioSlider(
                                  label: l10n.audioBassMaxGain,
                                  value: settings.bassGainDb.toDouble(),
                                  min: 3,
                                  max: 15,
                                  divisions: 12,
                                  format: (value) =>
                                      '+${decimals.format(value)} dB',
                                  onChanged: _saving
                                      ? null
                                      : (value) => _apply(settings.copyWith(
                                          bassGainDb: value.round())),
                                ),
                              const Divider(),
                              Material(
                                type: MaterialType.transparency,
                                child: SwitchListTile(
                                  contentPadding: EdgeInsets.zero,
                                  secondary: const SettingIconBox(
                                      icon: Icons.compress_rounded),
                                  title: Text(l10n.audioCompressor),
                                  value: settings.compressor,
                                  onChanged: _saving
                                      ? null
                                      : (value) => _apply(
                                          settings.copyWith(compressor: value)),
                                ),
                              ),
                              if (settings.compressor) ...[
                                _AudioSlider(
                                  label: l10n.audioCompressionAmount,
                                  value: settings.compressionAmount.toDouble(),
                                  format: percentage,
                                  onChanged: _saving
                                      ? null
                                      : (value) => _apply(settings.copyWith(
                                          compressionAmount: value.round())),
                                ),
                                _AudioSlider(
                                  label: l10n.audioCompressionResponse,
                                  value: settings.compressionTimeMs.toDouble(),
                                  min: 60,
                                  max: 300,
                                  divisions: 24,
                                  format: (value) =>
                                      '${decimals.format(value)} ms',
                                  onChanged: _saving
                                      ? null
                                      : (value) => _apply(settings.copyWith(
                                          compressionTimeMs: value.round())),
                                ),
                              ],
                              const SizedBox(height: 12),
                              const Divider(),
                              const SizedBox(height: 12),
                              _AudioSlider(
                                key: const Key('audio-stereo-width'),
                                label: l10n.audioStereoWidth,
                                value: settings.stereoWidth.toDouble(),
                                min: PlaybackAudioSettings.minWidth.toDouble(),
                                max: PlaybackAudioSettings.maxWidth.toDouble(),
                                divisions: PlaybackAudioSettings.maxWidth -
                                    PlaybackAudioSettings.minWidth,
                                format: decimals.format,
                                onChanged: _saving
                                    ? null
                                    : (value) => _apply(settings.copyWith(
                                        stereoWidth: value.round())),
                              ),
                              const Divider(),
                              Text(l10n.audioCrossfeed,
                                  style: theme.textTheme.titleMedium),
                              const SizedBox(height: 4),
                              Semantics(
                                label: l10n.audioCrossfeed,
                                child: DropdownButton<CrossfeedPreset>(
                                  key: const Key('audio-crossfeed-preset'),
                                  isExpanded: true,
                                  value: settings.crossfeed,
                                  items: [
                                    for (final preset in CrossfeedPreset.values)
                                      DropdownMenuItem(
                                          value: preset,
                                          child: Text(crossfeedLabel(preset))),
                                  ],
                                  onChanged: _saving
                                      ? null
                                      : (preset) {
                                          if (preset != null) {
                                            _apply(settings.copyWith(
                                                crossfeed: preset));
                                          }
                                        },
                                ),
                              ),
                              const Divider(),
                              Material(
                                type: MaterialType.transparency,
                                child: SwitchListTile(
                                  contentPadding: EdgeInsets.zero,
                                  secondary: const SettingIconBox(
                                      icon: Icons.surround_sound_rounded),
                                  title: Text(l10n.audioDifferentialSurround),
                                  value: settings.differentialSurround,
                                  onChanged: _saving
                                      ? null
                                      : (value) => _apply(settings.copyWith(
                                          differentialSurround: value)),
                                ),
                              ),
                              if (settings.differentialSurround)
                                _AudioSlider(
                                  label: l10n.audioSurroundStrength,
                                  value:
                                      settings.differentialStrength.toDouble(),
                                  format: percentage,
                                  onChanged: _saving
                                      ? null
                                      : (value) => _apply(settings.copyWith(
                                          differentialStrength: value.round())),
                                ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _AudioChoice extends StatelessWidget {
  const _AudioChoice({
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final VoidCallback? onSelected;

  @override
  Widget build(BuildContext context) => ChoiceChip(
        label: Text(label),
        selected: selected,
        materialTapTargetSize: MaterialTapTargetSize.padded,
        onSelected: onSelected == null
            ? null
            : (selected) {
                if (selected) onSelected!();
              },
      );
}

class _AudioSlider extends StatefulWidget {
  const _AudioSlider({
    super.key,
    required this.label,
    required this.value,
    required this.format,
    required this.onChanged,
    this.min = 0,
    this.max = 100,
    this.divisions = 20,
  });

  final String label;
  final double value;
  final String Function(double) format;
  final ValueChanged<double>? onChanged;
  final double min;
  final double max;
  final int divisions;

  @override
  State<_AudioSlider> createState() => _AudioSliderState();
}

class _AudioSliderState extends State<_AudioSlider> {
  double? _draft;

  @override
  Widget build(BuildContext context) {
    final value = _draft ?? widget.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: Wrap(
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(widget.label,
                  style: Theme.of(context).textTheme.titleMedium),
              Text(widget.format(value)),
            ],
          ),
        ),
        Semantics(
          label: widget.label,
          slider: true,
          child: Slider(
            min: widget.min,
            max: widget.max,
            divisions: widget.divisions,
            value: value,
            label: widget.format(value),
            semanticFormatterCallback: widget.format,
            onChanged: widget.onChanged == null
                ? null
                : (value) => setState(() => _draft = value),
            onChangeEnd: (value) {
              setState(() => _draft = null);
              if (value != widget.value) widget.onChanged?.call(value);
            },
          ),
        ),
      ],
    );
  }
}
