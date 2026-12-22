import 'dart:developer';

import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/core/models/viper_audio_settings.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/player_views/viper_audio_controls.dart';
import 'package:Bloomee/screens/widgets/bloomee_ui_kit/bloomee_dialog.dart';
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:flutter/material.dart';

import 'audio_effects_scaffold.dart';
import 'setting_shared_widgets.dart';

class ViperAudioView extends StatefulWidget {
  const ViperAudioView({super.key, required this.player});

  final BloomeeMusicPlayer player;

  @override
  State<ViperAudioView> createState() => _ViperAudioViewState();
}

class _ViperAudioViewState extends State<ViperAudioView> {
  bool _saving = false;
  bool _failed = false;

  Future<void> _apply(ViperAudioSettings viper) async {
    final engine = widget.player.engine;
    if (_saving || !engine.audioEffectsAvailable) return;
    final current = engine.playbackAudioSettings;
    if (viper == current.viper) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await widget.player
          .setPlaybackAudioSettings(current.copyWith(viper: viper));
    } catch (error, stack) {
      log('Could not save ViPER effects',
          name: 'ViperAudioView', error: error, stackTrace: stack);
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _confirmReset(AppLocalizations l10n) => showBloomeeDialog<void>(
        context: context,
        icon: Icons.restart_alt_rounded,
        title: l10n.audioEffectResetAll,
        subtitle: l10n.audioEffectResetLibraryConfirm(l10n.viperGroup),
        actions: [
          BloomeeDialogAction.text(l10n.buttonCancel),
          BloomeeDialogAction.filled(l10n.storageResetButton,
              isDestructive: true, onPressed: () {
            if (mounted) _apply(ViperAudioSettings.defaults);
          }),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final engine = widget.player.engine;
    return StreamBuilder<PlaybackAudioSettings>(
      stream: engine.playbackAudioSettingsStream,
      initialData: engine.playbackAudioSettings,
      builder: (context, settings) => StreamBuilder<bool>(
        stream: engine.audioEffectsAvailableStream,
        initialData: engine.audioEffectsAvailable,
        builder: (context, availability) {
          final viper = settings.requireData.viper;
          final available = availability.requireData;
          final editable = available && !_saving;
          return AudioEffectsScaffold(
            title: l10n.viperGroup,
            actions: [
              IconButton(
                tooltip: l10n.audioEffectResetAll,
                icon: const Icon(Icons.restart_alt_rounded),
                style: IconButton.styleFrom(minimumSize: const Size.square(48)),
                onPressed: editable && viper != ViperAudioSettings.defaults
                    ? () => _confirmReset(l10n)
                    : null,
              ),
            ],
            body: Builder(
              builder: (context) => ListView(
                padding: settingsPagePadding(context),
                children: [
                  if (!available)
                    SettingInfoText(text: l10n.audioEffectsUnavailable),
                  if (_failed)
                    Semantics(
                      liveRegion: true,
                      child: SettingInfoText(
                        text: l10n.audioApplyFailed,
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ViperAudioControls(
                    settings: viper,
                    expanded: engine.expandedViperAvailable,
                    onChanged: editable ? _apply : null,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
