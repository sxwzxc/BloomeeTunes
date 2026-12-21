import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/audio_output_profile.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/desktop_labels.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:media_kit/media_kit.dart';

import 'setting_shared_widgets.dart';

class AudioOutputSettings extends StatefulWidget {
  const AudioOutputSettings({super.key});

  @override
  State<AudioOutputSettings> createState() => _AudioOutputSettingsState();
}

class _AudioOutputSettingsState extends State<AudioOutputSettings> {
  bool _busy = false;

  Future<void> _apply(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      debugPrint('Audio output change failed: $error');
      if (mounted) {
        SnackbarService.showMessage(AppLocalizations.of(context)!.audioOutputRejected);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    return StreamBuilder<PlayerEngine>(
      stream: player.engines,
      initialData: player.engine,
      builder: (context, engineSnapshot) {
        final engine = engineSnapshot.requireData;
        final output = engine.audioOutput;
        if (!output.available) {
          return SettingInfoText(text: l10n.audioOutputUnavailable);
        }
        return StreamBuilder<void>(
          stream: engine.outputChanges,
          builder: (context, _) => StreamBuilder<List<AudioDevice>>(
            stream: output.deviceChanges,
            builder: (context, _) {
              final devices = {
                'auto': l10n.audioOutputDefault,
                for (final device in output.devices)
                  if (device.name != 'auto' && device.name.startsWith('wasapi/'))
                    device.name: device.description.isEmpty ? device.name : device.description,
              };
              return StreamBuilder<EngineState>(
                stream: engine.stateStream,
                initialData: engine.state,
                builder: (context, snapshot) {
                  final idle = !_busy && snapshot.data == EngineState.idle;
                  final profile = output.profile;
                  SettingDropdownTile<T> format<T>(String title, T current,
                      List<T> choices, String Function(T) label,
                      AudioOutputProfile Function(T) change) => SettingDropdownTile<T>(
                    icon: Icons.tune_rounded, title: title, value: current,
                    items: [for (final choice in choices)
                      SettingDropdownItem(value: choice, label: label(choice))],
                    onChanged: idle ? (value) {
                      if (value != null) _apply(() => output.setProfile(change(value)));
                    } : null,
                  );
                  return SettingCard(children: [
                  SettingDropdownTile<String>(
                    icon: Icons.speaker_rounded,
                    title: l10n.audioOutputDevice,
                    value: devices.containsKey(output.device) ? output.device : 'auto',
                    items: [for (final item in devices.entries)
                      SettingDropdownItem(value: item.key, label: item.value)],
                    onChanged: _busy ? null : (value) {
                      if (value != null) _apply(() => output.selectDevice(value));
                    },
                  ),
                  if (output.exclusiveSupported) ...[
                    const SettingDivider(),
                    SettingToggleTile(
                    icon: Icons.headphones_rounded,
                    title: l10n.audioOutputExclusive,
                    subtitle: l10n.audioOutputExclusiveSummary,
                    value: output.exclusive,
                    optimistic: false,
                    onChanged: idle ? (value) => _apply(() => output.setExclusive(value)) : null,
                    ),
                  ],
                  if (output.supports('audio-samplerate')) ...[
                    const SettingDivider(),
                    format(l10n.audioOutputRate, profile.rate,
                        AudioOutputProfile.rates, (v) => v == 0 ? l10n.audioOutputDefault : '$v Hz',
                        (v) => profile.copyWith(rate: v)),
                  ],
                  if (output.supports('audio-format')) ...[
                    const SettingDivider(),
                    format(l10n.audioOutputFormat, profile.format,
                        AudioOutputProfile.formats, (v) => switch (v) {
                          's16' => '16-bit PCM', 's32' => '32-bit PCM', 'float' => '32-bit float',
                          _ => l10n.audioOutputDefault,
                        }, (v) => profile.copyWith(format: v)),
                  ],
                  if (output.supports('audio-buffer')) ...[
                    const SettingDivider(),
                    format(l10n.audioOutputBuffer, profile.bufferMs,
                        AudioOutputProfile.buffers, (v) => v == 0 ? l10n.audioOutputDefault : '$v ms',
                        (v) => profile.copyWith(bufferMs: v)),
                  ],
                  if (output.supports('replaygain') && !profile.bypass) ...[
                    const SettingDivider(),
                    format('ReplayGain', profile.replayGain,
                        AudioOutputProfile.gains, l10n.audioOutputGain,
                        (v) => profile.copyWith(replayGain: v)),
                  ],
                  const SettingDivider(),
                  SettingToggleTile(
                    icon: Icons.graphic_eq_rounded, title: l10n.audioOutputBypass,
                    subtitle: l10n.audioOutputBypassSummary, value: profile.bypass,
                    optimistic: false,
                    onChanged: idle ? (value) => _apply(() => output.setProfile(profile.copyWith(bypass: value))) : null,
                  ),
                  if (snapshot.data == EngineState.ready)
                    FutureBuilder<String>(
                      future: output.linkDescription(),
                      builder: (context, link) => link.data?.isNotEmpty == true
                          ? SettingInfoText(text: '${l10n.audioOutputLink}: ${link.data!}')
                          : const SizedBox.shrink(),
                    ),
                  if (snapshot.data != EngineState.idle) ...[
                    const SettingDivider(),
                    SettingNavTile(
                      icon: Icons.stop_rounded,
                      title: l10n.audioOutputStop,
                      onTap: () => _apply(player.stop),
                    ),
                  ],
                  ]);
                },
              );
            },
          ),
        );
      },
    );
  }
}
