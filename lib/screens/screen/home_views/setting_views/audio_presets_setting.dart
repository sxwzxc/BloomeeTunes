import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/desktop_labels.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/services/backup/audio_presets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'setting_shared_widgets.dart';

class AudioPresetsSetting extends StatefulWidget {
  const AudioPresetsSetting({super.key});

  @override
  State<AudioPresetsSetting> createState() => _AudioPresetsSettingState();
}

enum _Action { apply, export, share, delete }

class _AudioPresetsSettingState extends State<AudioPresetsSetting> {
  final _presets = AudioPresets.local();
  late Future<List<AudioPreset>> _load = _presets.read();
  bool _busy = false;

  Future<void> _execute(Future<void> Function() action,
      {bool reload = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      debugPrint('Audio preset operation failed: $error');
      if (mounted)
        SnackbarService.showMessage(
            AppLocalizations.of(context)!.desktopPresetFailed);
    } finally {
      if (mounted)
        setState(() {
          _busy = false;
          if (reload) _load = _presets.read();
        });
    }
  }

  Future<bool> _confirm(
          String title, String description, String button) async =>
      await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
                title: Text(title),
                content: Text(description),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialog),
                      child: Text(
                          MaterialLocalizations.of(dialog).cancelButtonLabel)),
                  FilledButton(
                      onPressed: () => Navigator.pop(dialog, true),
                      child: Text(button)),
                ],
              )) ==
      true;

  Future<void> _save(AudioPreset preset) async {
    if (await _presets.save(preset) || !mounted) return;
    final labels = AppLocalizations.of(context)!;
    if (await _confirm(labels.desktopPresetReplace, preset.name,
        MaterialLocalizations.of(context).saveButtonLabel)) {
      await _presets.save(preset, replace: true);
    }
  }

  Future<void> _capture() async {
    final labels = AppLocalizations.of(context)!;
    var name = '';
    final picked = await showDialog<String>(
        context: context,
        builder: (dialog) => AlertDialog(
              title: Text(labels.desktopPresetCapture),
              content: TextField(
                  autofocus: true,
                  maxLength: 80,
                  decoration:
                      InputDecoration(labelText: labels.desktopPresetName),
                  onChanged: (value) => name = value.trim()),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialog),
                    child: Text(
                        MaterialLocalizations.of(dialog).cancelButtonLabel)),
                FilledButton(
                    onPressed: () => Navigator.pop(dialog, name),
                    child:
                        Text(MaterialLocalizations.of(dialog).saveButtonLabel)),
              ],
            ));
    if (!mounted || picked == null || picked.isEmpty) return;
    final settings = context.read<SettingsCubit>().state;
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    await _execute(
        () => _save(AudioPreset(picked, player.engine.playbackAudioSettings,
            settings.eqEnabled, settings.eqBandGains)),
        reload: true);
  }

  Future<void> _perform(_Action action, AudioPreset preset) =>
      _execute(() async {
        final labels = AppLocalizations.of(context)!;
        switch (action) {
          case _Action.apply:
            final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
            final settings = context.read<SettingsCubit>();
            await player.setPlaybackAudioSettings(preset.effects);
            if (!settings.isClosed)
              await settings.applyEqualizerPreset(preset.gains, preset.enabled);
            if (mounted)
              SnackbarService.showMessage(
                  labels.desktopPresetApplied(preset.name));
          case _Action.export:
            await _presets.export(preset);
          case _Action.share:
            await _presets.export(preset, share: true);
          case _Action.delete:
            if (await _confirm(
                labels.playlistDelete, preset.name, labels.playlistDelete)) {
              await _presets.remove(preset.name);
            }
        }
      }, reload: action == _Action.delete);

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context)!;
    return Scaffold(
      backgroundColor: AppTheme.colorsOf(context).surface,
      appBar: AppBar(
          title: Text(labels.desktopAudioPresets),
          surfaceTintColor: Colors.transparent,
          actions: [
            IconButton(
                tooltip: labels.desktopPresetCapture,
                icon: const Icon(Icons.bookmark_add_outlined),
                onPressed: _busy ? null : _capture),
            IconButton(
                tooltip: labels.importTitle,
                icon: const Icon(Icons.file_open_outlined),
                onPressed: _busy
                    ? null
                    : () => _execute(() async {
                          final preset = await _presets.pick();
                          if (mounted && preset != null) await _save(preset);
                        }, reload: true)),
          ]),
      body: SafeArea(
        child: FutureBuilder<List<AudioPreset>>(
            future: _load,
            builder: (context, snapshot) =>
                ListView(padding: settingsPagePadding(context), children: [
                  if (_busy ||
                      snapshot.connectionState == ConnectionState.waiting)
                    const LinearProgressIndicator(),
                  if (snapshot.hasError)
                    SettingInfoText(text: labels.desktopPresetFailed)
                  else if (snapshot.data?.isEmpty == true)
                    SettingInfoText(text: labels.desktopPresetEmpty),
                  for (final preset in snapshot.data ?? const <AudioPreset>[])
                    ListTile(
                        title: Text(preset.name),
                        leading: const Icon(Icons.tune_rounded),
                        onTap: _busy
                            ? null
                            : () => _perform(_Action.apply, preset),
                        trailing: PopupMenuButton<_Action>(
                            enabled: !_busy,
                            onSelected: (action) => _perform(action, preset),
                            itemBuilder: (_) => [
                                  PopupMenuItem(
                                      value: _Action.apply,
                                      child: Text(labels.desktopPresetApply)),
                                  PopupMenuItem(
                                      value: _Action.export,
                                      child: Text(labels.playlistExportFile)),
                                  if (_presets.canShare)
                                    PopupMenuItem(
                                        value: _Action.share,
                                        child: Text(labels.playlistShareFile)),
                                  PopupMenuItem(
                                      value: _Action.delete,
                                      child: Text(labels.playlistDelete)),
                                ])),
                ])),
      ),
    );
  }
}
