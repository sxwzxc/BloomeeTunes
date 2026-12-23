import 'dart:async';
import 'dart:developer';

import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/core/models/steam_audio_settings.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/player_views/steam_audio_editor.dart';
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'audio_effects_scaffold.dart';
import 'setting_shared_widgets.dart';
import 'setting_slider_tile.dart';
import 'steam_audio_hrtf_controls.dart';

String? steamAudioUnavailableReason(
        AppLocalizations l10n, SteamAudioAvailability availability) =>
    switch (availability) {
      SteamAudioAvailability.checking => l10n.audioSteamChecking,
      SteamAudioAvailability.unsupportedRuntime => l10n.audioSteamUnavailable,
      SteamAudioAvailability.systemMusic => l10n.audioSteamSystemMusic,
      SteamAudioAvailability.bypassedOutput => l10n.audioSteamOutputBypass,
      SteamAudioAvailability.available => null,
    };

class SteamAudioView extends StatefulWidget {
  const SteamAudioView({super.key, required this.player});

  final BloomeeMusicPlayer player;

  @override
  State<SteamAudioView> createState() => _SteamAudioViewState();
}

class _SteamAudioViewState extends State<SteamAudioView> {
  bool _saving = false;
  bool _failed = false;

  Future<bool> _apply(
      SteamAudioSettings Function(SteamAudioSettings) update) async {
    final engine = widget.player.engine;
    if (_saving || !engine.steamAudioAvailable) return false;
    final current = engine.playbackAudioSettings;
    final next = update(current.steamAudio);
    if (next == current.steamAudio) return true;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await widget.player
          .setPlaybackAudioSettings(current.copyWith(steamAudio: next));
      return true;
    } catch (error, stack) {
      log('Could not save Steam Audio settings',
          name: 'SteamAudioView', error: error, stackTrace: stack);
      if (mounted) setState(() => _failed = true);
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _render(SteamAudioRendering Function(SteamAudioRendering) update) {
    if (!widget.player.engine.steamAudioAdvancedAvailable) return;
    _apply((current) => current.copyWith(rendering: update(current.rendering)));
  }

  Future<void> _editPath(SteamAudioSettings settings) async {
    final engine = widget.player.engine;
    try {
      final edited = await showDialog<SteamAudioSettings>(
        context: context,
        builder: (context) => SteamAudioEditor(
          settings: settings,
          advancedAvailable: engine.steamAudioAdvancedAvailable,
          onPreviewPoint: (point) => unawaited(_preview(engine, point)),
        ),
      );
      if (!mounted || edited == null || engine != widget.player.engine) return;
      await _apply((current) => current.copyWith(
            mode: edited.mode,
            periodSeconds: edited.periodSeconds,
            fixedPoint: edited.fixedPoint,
            customPoints: edited.customPoints,
          ));
    } finally {
      await _preview(engine, null);
    }
  }

  Future<void> _preview(PlayerEngine engine, SteamAudioPoint? point) async {
    try {
      await engine.setSteamAudioPreviewPoint(point);
    } catch (error, stack) {
      log('Could not preview Steam Audio position',
          name: 'SteamAudioView', error: error, stackTrace: stack);
    }
  }

  @override
  Widget build(BuildContext context) {
    final engine = widget.player.engine;
    return StreamBuilder<SteamAudioAvailability>(
      stream: engine.steamAudioAvailabilityStream,
      initialData: engine.steamAudioAvailability,
      builder: (context, availability) => StreamBuilder<PlaybackAudioSettings>(
        stream: engine.playbackAudioSettingsStream,
        initialData: engine.playbackAudioSettings,
        builder: (context, settings) => _buildPage(
          AppLocalizations.of(context)!,
          settings.requireData.steamAudio,
          availability.requireData,
          engine.steamAudioAdvancedAvailable,
          engine.steamAudioSourceControlsAvailable,
        ),
      ),
    );
  }

  Widget _buildPage(AppLocalizations l10n, SteamAudioSettings steam,
      SteamAudioAvailability availability, bool advanced, bool sourceControls) {
    final reason = steamAudioUnavailableReason(l10n, availability);
    final editable = reason == null && !_saving;
    final proEditable = editable && advanced;
    final sourcesEditable = editable && sourceControls;
    final usesAmbisonics =
        steam.usesAmbisonics(stereoSourcesAvailable: sourceControls);
    final options = steam.rendering;
    const defaults = SteamAudioRendering.defaults;
    final reset = sourceControls
        ? defaults
        : defaults.copyWith(
            stereoSources: options.stereoSources,
            stereoAngle: options.stereoAngle,
            hrtfProfileId: options.hrtfProfileId,
          );
    final number = NumberFormat.decimalPattern(l10n.localeName);
    final percent = NumberFormat.percentPattern(l10n.localeName);
    String percentage(double value) => percent.format(value / 100);

    return AudioEffectsScaffold(
      title: 'Steam Audio 360',
      actions: [
        IconButton(
          tooltip: l10n.audioEffectResetParameters,
          style: IconButton.styleFrom(minimumSize: const Size.square(48)),
          icon: const Icon(Icons.restart_alt_rounded),
          onPressed: proEditable && options != reset
              ? () => _render((_) => reset)
              : null,
        ),
      ],
      body: Builder(
        builder: (context) => ListView(
          padding: settingsPagePadding(context),
          children: [
            SettingCard(children: [
              SettingToggleTile(
                key: const Key('steam-audio-toggle'),
                icon: Icons.headphones_rounded,
                title: l10n.audioEffectEnable,
                value: reason == null && steam.enabled,
                optimistic: false,
                onChanged: editable
                    ? (value) =>
                        _apply((current) => current.copyWith(enabled: value))
                    : null,
              ),
              const SettingDivider(),
              Material(
                type: MaterialType.transparency,
                child: ListTile(
                  key: const Key('steam-audio-editor'),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  leading: const SettingIconBox(icon: Icons.route_outlined),
                  title: Text(l10n.audioSteamPositionPath),
                  subtitle: Text(steamAudioModeLabel(l10n, steam.mode)),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  enabled: editable,
                  onTap: editable ? () => _editPath(steam) : null,
                ),
              ),
            ]),
            if (reason != null || !sourceControls)
              Semantics(
                liveRegion: true,
                child: SettingInfoText(
                    text: reason ??
                        (advanced
                            ? l10n.audioSteamSourcesUnavailable
                            : l10n.audioSteamAdvancedUnavailable)),
              ),
            if (_failed)
              Semantics(
                liveRegion: true,
                child: SettingInfoText(
                  text: l10n.audioApplyFailed,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            const SizedBox(height: 24),
            SettingSectionHeader(label: l10n.audioSteamHrtfGroup),
            SteamAudioHrtfControls(
              key: const Key('steam-audio-hrtf-controls'),
              library: sourceControls
                  ? widget.player.engine.steamAudioHrtfLibrary
                  : null,
              selected: options.hrtfProfileId,
              onChanged: sourcesEditable
                  ? (id) => _apply((steam) => steam.copyWith(
                      rendering: steam.rendering.copyWith(hrtfProfileId: id)))
                  : null,
            ),
            const SizedBox(height: 24),
            SettingSectionHeader(label: l10n.audioSteamPropagation),
            SettingCard(children: [
              SteamAudioDistanceSlider(
                key: const Key('steam-audio-distance'),
                title: l10n.audioSteamDistance,
                value: options.distanceCm,
                onChanged: proEditable
                    ? (value) => _render((o) => o.copyWith(distanceCm: value))
                    : null,
              ),
              const SettingDivider(),
              SettingToggleTile(
                key: const Key('steam-audio-attenuation'),
                icon: Icons.volume_down_outlined,
                title: l10n.audioSteamDistanceAttenuation,
                value: options.distanceAttenuation,
                optimistic: false,
                onChanged: proEditable
                    ? (value) =>
                        _render((o) => o.copyWith(distanceAttenuation: value))
                    : null,
              ),
              if (options.distanceAttenuation)
                SteamAudioDistanceSlider(
                  key: const Key('steam-audio-reference'),
                  title: l10n.audioSteamReferenceDistance,
                  value: options.referenceDistanceCm,
                  onChanged: proEditable
                      ? (value) =>
                          _render((o) => o.copyWith(referenceDistanceCm: value))
                      : null,
                ),
              const SettingDivider(),
              SettingSliderTile(
                key: const Key('steam-audio-air'),
                title: l10n.audioSteamAirAbsorption,
                sliderHeight: 48,
                value: options.airAbsorption.toDouble(),
                divisions: 100,
                format: percentage,
                onChanged: proEditable
                    ? (value) =>
                        _render((o) => o.copyWith(airAbsorption: value.round()))
                    : null,
              ),
              if (advanced && !options.hasDistanceModel)
                SettingInfoText(text: l10n.audioSteamDistanceInactive),
            ]),
            const SizedBox(height: 24),
            SettingSectionHeader(label: l10n.audioSteamRendering),
            SettingCard(children: [
              SettingToggleTile(
                key: const Key('steam-audio-stereo-sources'),
                icon: Icons.surround_sound_rounded,
                title: l10n.audioSteamStereoSources,
                value: options.stereoSources,
                optimistic: false,
                onChanged: sourcesEditable
                    ? (value) =>
                        _render((o) => o.copyWith(stereoSources: value))
                    : null,
              ),
              if (options.stereoSources)
                SettingSliderTile(
                  key: const Key('steam-audio-stereo-angle'),
                  title: l10n.audioSteamStereoAngle,
                  sliderHeight: 48,
                  value: options.stereoAngle.toDouble(),
                  min: SteamAudioRendering.minStereoAngle.toDouble(),
                  max: SteamAudioRendering.maxStereoAngle.toDouble(),
                  divisions: (SteamAudioRendering.maxStereoAngle -
                          SteamAudioRendering.minStereoAngle) ~/
                      5,
                  format: (value) => '${number.format(value)}\u00b0',
                  onChanged: sourcesEditable
                      ? (value) =>
                          _render((o) => o.copyWith(stereoAngle: value.round()))
                      : null,
                ),
              const SettingDivider(),
              SettingSliderTile(
                key: const Key('steam-audio-spread'),
                title: l10n.audioSteamSpread,
                sliderHeight: 48,
                value: options.spreadDegrees.toDouble(),
                max: SteamAudioRendering.maxSpreadDegrees.toDouble(),
                divisions: SteamAudioRendering.maxSpreadDegrees ~/ 5,
                format: (value) => '${number.format(value)}\u00b0',
                onChanged: proEditable
                    ? (value) =>
                        _render((o) => o.copyWith(spreadDegrees: value.round()))
                    : null,
              ),
              const SettingDivider(),
              SettingDropdownTile<int>(
                key: const Key('steam-audio-order'),
                icon: Icons.multiline_chart_rounded,
                title: l10n.audioSteamAmbisonicOrder,
                subtitle: !usesAmbisonics ? l10n.audioSteamOrderInactive : null,
                value: options.ambisonicOrder,
                items: [
                  for (var order = 1;
                      order <= SteamAudioRendering.maxAmbisonicOrder;
                      order++)
                    SettingDropdownItem(
                        value: order, label: number.format(order)),
                ],
                onChanged: proEditable && usesAmbisonics
                    ? (value) =>
                        _render((o) => o.copyWith(ambisonicOrder: value))
                    : null,
              ),
              const SettingDivider(),
              SettingSliderTile(
                key: const Key('steam-audio-mix'),
                title: l10n.audioSteamSpatialMix,
                sliderHeight: 48,
                value: options.spatialMix.toDouble(),
                divisions: 100,
                format: percentage,
                onChanged: proEditable
                    ? (value) =>
                        _render((o) => o.copyWith(spatialMix: value.round()))
                    : null,
              ),
              const SettingDivider(),
              SettingSliderTile(
                key: const Key('steam-audio-gain'),
                title: l10n.audioSteamWetGain,
                sliderHeight: 48,
                value: options.wetGainDb.toDouble(),
                min: SteamAudioRendering.minGainDb.toDouble(),
                max: SteamAudioRendering.maxGainDb.toDouble(),
                divisions: SteamAudioRendering.maxGainDb -
                    SteamAudioRendering.minGainDb,
                format: (value) =>
                    '${value > 0 ? '+' : ''}${number.format(value)} dB',
                onChanged: proEditable
                    ? (value) =>
                        _render((o) => o.copyWith(wetGainDb: value.round()))
                    : null,
              ),
            ]),
          ],
        ),
      ),
    );
  }
}
