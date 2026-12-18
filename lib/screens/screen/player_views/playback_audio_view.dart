import 'dart:async';
import 'dart:developer';

import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/core/models/steam_audio_settings.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_slider_tile.dart';
import 'package:Bloomee/screens/screen/player_views/steam_audio_editor.dart';
import 'package:Bloomee/screens/screen/player_views/viper_audio_controls.dart';
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:Bloomee/services/player/player_engine.dart';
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

  Future<void> _editSteamAudio(SteamAudioSettings settings) async {
    final engine = widget.player.engine;
    try {
      final edited = await showDialog<SteamAudioSettings>(
        context: context,
        builder: (context) => SteamAudioEditor(
          settings: settings,
          onPreviewPoint: (point) =>
              unawaited(_previewSteamAudio(engine, point)),
        ),
      );
      if (!mounted ||
          edited == null ||
          engine != widget.player.engine ||
          !engine.steamAudioAvailable) {
        return;
      }
      final current = engine.playbackAudioSettings;
      await _apply(current.copyWith(
          steamAudio: edited.copyWith(enabled: current.steamAudio.enabled)));
    } finally {
      await _previewSteamAudio(engine, null);
    }
  }

  Future<void> _previewSteamAudio(
      PlayerEngine engine, SteamAudioPoint? point) async {
    try {
      await engine.setSteamAudioPreviewPoint(point);
    } catch (error, stack) {
      log('Could not preview Steam Audio position',
          name: 'PlaybackAudioControls', error: error, stackTrace: stack);
    }
  }

  @override
  Widget build(BuildContext context) {
    final engine = widget.player.engine;
    return StreamBuilder<PlaybackAudioSettings>(
      stream: engine.playbackAudioSettingsStream,
      initialData: engine.playbackAudioSettings,
      builder: (context, snapshot) => StreamBuilder<bool>(
        stream: engine.audioEffectsAvailableStream,
        initialData: engine.audioEffectsAvailable,
        builder: (context, availability) =>
            StreamBuilder<SteamAudioAvailability>(
          stream: engine.steamAudioAvailabilityStream,
          initialData: engine.steamAudioAvailability,
          builder: (context, steam) => _buildSettings(
            context,
            snapshot.requireData,
            effectsAvailable: availability.requireData,
            preGainAvailable: engine.preGainAvailable,
            floatProcessingAvailable: engine.floatProcessingAvailable,
            oversamplingAvailable: engine.oversamplingAvailable,
            steamAudioAvailability: steam.requireData,
          ),
        ),
      ),
    );
  }

  Widget _buildSettings(BuildContext context, PlaybackAudioSettings settings,
      {required bool effectsAvailable,
      required bool preGainAvailable,
      required bool floatProcessingAvailable,
      required bool oversamplingAvailable,
      required SteamAudioAvailability steamAudioAvailability}) {
    final l10n = AppLocalizations.of(context)!;
    final decimals = NumberFormat('0.##', l10n.localeName);
    final percent = NumberFormat.percentPattern(l10n.localeName);
    final steamAudioReason = switch (steamAudioAvailability) {
      SteamAudioAvailability.checking => l10n.audioSteamChecking,
      SteamAudioAvailability.unsupportedRuntime => l10n.audioSteamUnavailable,
      SteamAudioAvailability.systemMusic => l10n.audioSteamSystemMusic,
      SteamAudioAvailability.available => null,
    };
    final steamAudioAvailable = steamAudioReason == null;
    final steamAudioEditable = steamAudioAvailable && !_saving;
    final reset = (effectsAvailable
            ? PlaybackAudioSettings.defaults
            : settings.copyWith(speed: 1))
        .copyWith(
      catalog: settings.catalog,
      preGainDb: preGainAvailable ? 0 : settings.preGainDb,
      floatProcessing: !floatProcessingAvailable && settings.floatProcessing,
      oversampling:
          oversamplingAvailable ? AudioOversampling.off : settings.oversampling,
      steamAudio: steamAudioAvailable
          ? SteamAudioSettings.defaults
          : settings.steamAudio,
    );

    String rate(double value) => '${decimals.format(value)}\u00d7';
    String percentage(double value) => percent.format(value / 100);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 12),
                child: SettingSectionHeader(label: l10n.audioEffectsTitle),
              ),
            ),
            IconButton(
              tooltip: l10n.audioReset,
              onPressed:
                  _saving || settings == reset ? null : () => _apply(reset),
              icon: const Icon(Icons.restart_alt_rounded),
              style: IconButton.styleFrom(minimumSize: const Size.square(48)),
            ),
          ],
        ),
        if (_failed)
          Semantics(
            liveRegion: true,
            child: SettingInfoText(
              text: l10n.audioApplyFailed,
              color: Theme.of(context).colorScheme.error,
            ),
          ),
        SettingCard(children: [
          if (floatProcessingAvailable) ...[
            SettingToggleTile(
              key: const Key('audio-float-processing'),
              icon: Icons.high_quality_outlined,
              title: l10n.audioFloatProcessing,
              value: settings.floatProcessing,
              optimistic: false,
              onChanged: _saving
                  ? null
                  : (enabled) =>
                      _apply(settings.copyWith(floatProcessing: enabled)),
            ),
            const SettingDivider(),
          ],
          if (oversamplingAvailable) ...[
            SettingDropdownTile<AudioOversampling>(
              key: const Key('audio-oversampling'),
              icon: Icons.multiline_chart_rounded,
              title: l10n.audioOversampling,
              value: settings.oversampling,
              items: [
                for (final mode in AudioOversampling.values)
                  SettingDropdownItem(
                    value: mode,
                    label: mode == AudioOversampling.off
                        ? l10n.audioOff
                        : '${mode.factor}\u00d7',
                  ),
              ],
              onChanged: _saving
                  ? null
                  : (value) => _apply(settings.copyWith(oversampling: value)),
            ),
            const SettingDivider(),
          ],
          if (preGainAvailable) ...[
            SettingSliderTile(
              key: const Key('audio-pre-gain'),
              icon: Icons.volume_down_outlined,
              title: l10n.audioPreGain,
              value: settings.preGainDb.toDouble(),
              min: PlaybackAudioSettings.minPreGainDb.toDouble(),
              max: PlaybackAudioSettings.maxPreGainDb.toDouble(),
              divisions: PlaybackAudioSettings.maxPreGainDb -
                  PlaybackAudioSettings.minPreGainDb,
              ticks: const [-30, -15, 0],
              format: (value) => '${decimals.format(value)} dB',
              onChanged: _saving
                  ? null
                  : (value) =>
                      _apply(settings.copyWith(preGainDb: value.round())),
            ),
            const SettingDivider(),
          ],
          SettingSliderTile(
            key: const Key('audio-speed'),
            icon: Icons.speed_rounded,
            title: l10n.audioSpeed,
            value: settings.speed,
            min: PlaybackAudioSettings.minSpeed,
            max: PlaybackAudioSettings.maxSpeed,
            divisions: 30,
            ticks: const [0.5, 1, 1.5, 2],
            format: rate,
            onChanged: _saving
                ? null
                : (value) => _apply(settings.copyWith(speed: value)),
          ),
          if (!effectsAvailable && !steamAudioAvailable) ...[
            const SettingDivider(),
            SettingInfoText(text: l10n.audioEffectsUnavailable),
          ],
        ]),
        const SizedBox(height: 24),
        SettingSectionHeader(label: l10n.audioSpatialGroup),
        SettingCard(children: [
          SettingToggleTile(
            key: const Key('steam-audio-toggle'),
            icon: Icons.headphones_rounded,
            title: l10n.audioSteamAudio,
            value: steamAudioAvailable && settings.steamAudio.enabled,
            optimistic: false,
            onChanged: steamAudioEditable
                ? (enabled) => _apply(settings.copyWith(
                    steamAudio: settings.steamAudio.copyWith(enabled: enabled)))
                : null,
          ),
          const SettingDivider(),
          Material(
            type: MaterialType.transparency,
            child: ListTile(
              key: const Key('steam-audio-editor'),
              leading: const Icon(Icons.route_outlined),
              title: Text(l10n.audioSteamPositionPath),
              subtitle:
                  Text(steamAudioModeLabel(l10n, settings.steamAudio.mode)),
              trailing: const Icon(Icons.chevron_right_rounded),
              enabled: steamAudioEditable,
              onTap: steamAudioEditable
                  ? () => _editSteamAudio(settings.steamAudio)
                  : null,
            ),
          ),
          if (steamAudioReason != null)
            Semantics(
              liveRegion: true,
              child: SettingInfoText(
                text: steamAudioReason,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          if (effectsAvailable) ...[
            const SettingDivider(),
            SettingDropdownTile<ReverbPreset>(
              key: const Key('audio-reverb-preset'),
              icon: Icons.waves_rounded,
              title: l10n.audioReverb,
              value: settings.reverb,
              items: [
                for (final preset in ReverbPreset.values)
                  SettingDropdownItem(
                      value: preset, label: _reverbLabel(l10n, preset)),
              ],
              onChanged: _saving
                  ? null
                  : (value) => _apply(settings.copyWith(reverb: value)),
            ),
            if (settings.reverb == ReverbPreset.custom) ...[
              SettingSliderTile(
                title: l10n.audioReverbMix,
                value: settings.reverbMix.toDouble(),
                format: percentage,
                onChanged: _saving
                    ? null
                    : (value) =>
                        _apply(settings.copyWith(reverbMix: value.round())),
              ),
              SettingSliderTile(
                title: l10n.audioRoomSize,
                value: settings.roomSize.toDouble(),
                format: percentage,
                onChanged: _saving
                    ? null
                    : (value) =>
                        _apply(settings.copyWith(roomSize: value.round())),
              ),
            ],
            const SettingDivider(),
            SettingToggleTile(
              key: const Key('audio-stereo-width-toggle'),
              icon: Icons.swap_horiz_rounded,
              title: l10n.audioStereoWidth,
              value: settings.stereoWidthEnabled,
              optimistic: false,
              onChanged: _saving
                  ? null
                  : (value) =>
                      _apply(settings.copyWith(stereoWidthEnabled: value)),
            ),
            if (settings.stereoWidthEnabled)
              SettingSliderTile(
                key: const Key('audio-stereo-width'),
                title: l10n.audioWidthValue,
                value: settings.stereoWidth.toDouble(),
                min: PlaybackAudioSettings.minWidth.toDouble(),
                max: PlaybackAudioSettings.maxWidth.toDouble(),
                divisions: PlaybackAudioSettings.maxWidth -
                    PlaybackAudioSettings.minWidth,
                format: decimals.format,
                onChanged: _saving
                    ? null
                    : (value) =>
                        _apply(settings.copyWith(stereoWidth: value.round())),
              ),
            const SettingDivider(),
            SettingDropdownTile<CrossfeedPreset>(
              key: const Key('audio-crossfeed-preset'),
              icon: Icons.headphones_rounded,
              title: l10n.audioCrossfeed,
              value: settings.crossfeed,
              items: [
                for (final (preset, label) in [
                  (CrossfeedPreset.off, l10n.audioOff),
                  (CrossfeedPreset.bs2bWeak, l10n.audioCrossfeedWeak),
                  (CrossfeedPreset.bs2bStrong, l10n.audioCrossfeedStrong),
                ])
                  SettingDropdownItem(value: preset, label: label),
              ],
              onChanged: _saving
                  ? null
                  : (value) => _apply(settings.copyWith(crossfeed: value)),
            ),
          ],
        ]),
        if (effectsAvailable) ...[
          const SizedBox(height: 24),
          SettingSectionHeader(label: l10n.audioDynamicsGroup),
          SettingCard(children: [
            SettingToggleTile(
              icon: Icons.graphic_eq_rounded,
              title: l10n.audioDynamicBass,
              value: settings.dynamicBass,
              optimistic: false,
              onChanged: _saving
                  ? null
                  : (value) => _apply(settings.copyWith(dynamicBass: value)),
            ),
            if (settings.dynamicBass)
              SettingSliderTile(
                title: l10n.audioBassMaxGain,
                value: settings.bassGainDb.toDouble(),
                min: 3,
                max: 15,
                divisions: 12,
                format: (value) => '+${decimals.format(value)} dB',
                onChanged: _saving
                    ? null
                    : (value) =>
                        _apply(settings.copyWith(bassGainDb: value.round())),
              ),
            const SettingDivider(),
            SettingToggleTile(
              icon: Icons.compress_rounded,
              title: l10n.audioCompressor,
              value: settings.compressor,
              optimistic: false,
              onChanged: _saving
                  ? null
                  : (value) => _apply(settings.copyWith(compressor: value)),
            ),
            if (settings.compressor) ...[
              SettingSliderTile(
                title: l10n.audioCompressionAmount,
                value: settings.compressionAmount.toDouble(),
                format: percentage,
                onChanged: _saving
                    ? null
                    : (value) => _apply(
                        settings.copyWith(compressionAmount: value.round())),
              ),
              SettingSliderTile(
                title: l10n.audioCompressionResponse,
                value: settings.compressionTimeMs.toDouble(),
                min: 60,
                max: 300,
                divisions: 24,
                format: (value) => '${decimals.format(value)} ms',
                onChanged: _saving
                    ? null
                    : (value) => _apply(
                        settings.copyWith(compressionTimeMs: value.round())),
              ),
            ],
          ]),
          const SizedBox(height: 24),
          ViperAudioControls(
            settings: settings.viper,
            expanded: widget.player.engine.expandedViperAvailable,
            onChanged: _saving
                ? null
                : (value) => _apply(settings.copyWith(viper: value)),
          ),
        ],
      ],
    );
  }
}

String _reverbLabel(AppLocalizations l10n, ReverbPreset preset) =>
    switch (preset) {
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
