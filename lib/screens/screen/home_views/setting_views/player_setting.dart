// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'dart:io';

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/routes/direct_back_route.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/di/service_locator.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/desktop_labels.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/audio_output_settings.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/player_theme_settings.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/stem_expert_setting.dart';
import 'package:Bloomee/screens/screen/player_views/music_haptics_view.dart';
import 'package:Bloomee/screens/screen/player_views/stem_queue_view.dart';
import 'package:Bloomee/services/player/music_haptics.dart';
import 'package:Bloomee/services/player/playback_session.dart';
import 'package:Bloomee/services/stems/stem_inference.dart';
import 'package:Bloomee/services/stems/stem_service.dart';
import 'package:Bloomee/screens/widgets/scroll_edge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:icons_plus/icons_plus.dart';

class PlayerSettings extends StatelessWidget {
  const PlayerSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final stemService = ServiceLocator.stemService;
    return Scaffold(
      extendBodyBehindAppBar: SettingsPane.maybeOf(context) == null,
      backgroundColor: AppTheme.colorsOf(context).surface,
      appBar: SettingsPane.appBar(context, l10n.playerSettingTitle) ??
          ScrollEdgeAppBar(
            context,
            leadingWidth: 64,
            leading: Padding(
              padding: const EdgeInsets.only(left: 12.0),
              child: Center(
                child: IconButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  icon: Icon(
                    Icons.arrow_back_rounded,
                    color: AppTheme.colorsOf(context).onSurface,
                    size: 24,
                  ),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
            ),
            title: Text(
              l10n.playerSettingTitle,
              style: TextStyle(
                color: AppTheme.colorsOf(context).onSurface,
                fontSize: 22,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.5,
              ).merge(Default_Theme.secondoryTextStyleMedium),
            ),
          ),
      body: ScrollEdgeBody(
          builder: (_) => FutureBuilder<bool>(
                future: MusicHaptics.isMobile ? MusicHaptics.available : null,
                builder: (context, snapshot) {
                  final showHaptics = snapshot.data == true;
                  return ListView(
                    physics: const BouncingScrollPhysics(),
                    padding: settingsPagePadding(context),
                    children: [
                      SettingSectionHeader(label: l10n.discordSectionCard),
                      SettingCard(children: [
                        SettingNavTile(
                          icon: Icons.palette_outlined,
                          title: l10n.playerThemeTitle,
                          subtitle: l10n.playerThemeSummary,
                          onTap: () => Navigator.of(context).push<void>(
                            DirectBackRoute(
                              builder: (_) => const PlayerThemeSettings(),
                            ),
                          ),
                        ),
                      ]),
                      const SizedBox(height: 20),
                      if (Platform.isWindows) ...[
                        SettingSectionHeader(label: l10n.audioOutputTitle),
                        const AudioOutputSettings(),
                        const SizedBox(height: 20),
                        SettingSectionHeader(label: l10n.playbackResumeTitle),
                        const _ResumeSettings(),
                        const SizedBox(height: 20),
                      ],
                      if (showHaptics) ...[
                        SettingSectionHeader(
                            label: l10n.playerSettingPlaybackHeader),
                        BlocSelector<SettingsCubit, SettingsState,
                            MusicHapticsConfig>(
                          selector: (state) => state.musicHapticsConfig,
                          builder: (context, haptics) {
                            final feelLabel =
                                haptics.feelMode == MusicHapticsFeelMode.melody
                                    ? l10n.hapticsFeelMelody
                                    : l10n.hapticsFeelBeat;
                            return SettingCard(children: [
                              SettingNavTile(
                                icon: MingCute.cellphone_vibration_line,
                                title: l10n.playerSettingMusicHaptics,
                                subtitle: haptics.enabled
                                    ? l10n
                                        .playerSettingMusicHapticsActiveSummary(
                                            feelLabel, haptics.strengthPercent)
                                    : l10n.playerSettingMusicHapticsSubtitle,
                                badge: haptics.enabled
                                    ? l10n.playerSettingMusicHapticsActive
                                    : null,
                                onTap: () => Navigator.of(context).push<void>(
                                  DirectBackRoute(
                                    builder: (_) => const MusicHapticsView(),
                                  ),
                                ),
                              ),
                            ]);
                          },
                        ),
                      ],
                      if (stemService case final service?) ...[
                        if (showHaptics) const SizedBox(height: 20),
                        SettingSectionHeader(label: l10n.stemSeparate),
                        FutureBuilder<List<StemInferenceMode>>(
                          future: Platform.isWindows
                              ? service.inferenceModes()
                              : null,
                          builder: (context, capabilities) {
                            final ready = !Platform.isWindows ||
                                capabilities.data?.isNotEmpty == true;
                            return SettingCard(children: [
                              SettingNavTile(
                                icon: Icons.playlist_play_rounded,
                                title: l10n.stemQueueTitle,
                                subtitle:
                                    '${l10n.stemQueueWaiting} \u00b7 ${l10n.stemQueueReady}',
                                onTap: () => openStemQueue(
                                    context,
                                    context
                                        .read<BloomeePlayerCubit>()
                                        .bloomeePlayer),
                              ),
                              if (ready) ...[
                                const SettingDivider(),
                                _StemAutomationControls(service: service),
                                const SettingDivider(),
                                SettingNavTile(
                                  icon: Icons.tune_rounded,
                                  title: l10n.stemExpertSettings,
                                  subtitle: l10n.stemInferenceEngine,
                                  onTap: () {
                                    final player = context
                                        .read<BloomeePlayerCubit>()
                                        .bloomeePlayer;
                                    Navigator.push<void>(
                                        context,
                                        DirectBackRoute(
                                            builder: (_) => StemExpertSettings(
                                                service: service,
                                                isPlaying: () => player
                                                    .playbackState
                                                    .value
                                                    .playing)));
                                  },
                                ),
                              ] else if (capabilities.connectionState ==
                                  ConnectionState.waiting)
                                const LinearProgressIndicator()
                              else
                                Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: SettingInfoText(
                                        text: l10n.stemUnavailableDevice)),
                            ]);
                          },
                        ),
                      ],
                      if (snapshot.connectionState == ConnectionState.waiting)
                        const LinearProgressIndicator(),
                      const SizedBox(height: 40),
                    ],
                  );
                },
              )),
    );
  }
}

class _StemAutomationControls extends StatelessWidget {
  const _StemAutomationControls({required this.service});

  final StemService service;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return StreamBuilder<StemAutomationSettings>(
      stream: service.automation,
      initialData: service.automation.value,
      builder: (context, snapshot) {
        final settings = snapshot.requireData;
        return Column(children: [
          SettingToggleTile(
            icon: Icons.graphic_eq_rounded,
            title: l10n.stemAutoSeparate,
            subtitle: l10n.stemAutoSeparateDescription,
            value: settings.enabled,
            onChanged: service.setAutoSeparateEnabled,
          ),
          if (settings.enabled) ...[
            const SettingDivider(),
            SettingToggleTile(
              icon: Icons.skip_next_rounded,
              title: l10n.stemAutoLookahead,
              subtitle: l10n.stemAutoLookaheadDescription,
              value: settings.next,
              onChanged: service.setLookaheadEnabled,
            ),
          ],
        ]);
      },
    );
  }
}

class _ResumeSettings extends StatelessWidget {
  const _ResumeSettings();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    return StreamBuilder<ResumeOptions>(
      stream: player.resumeOptions,
      initialData: player.resumeOptions.value,
      builder: (context, snapshot) {
        final options = snapshot.requireData;
        return SettingCard(children: [
          SettingToggleTile(
            icon: Icons.history_rounded,
            title: l10n.playbackRememberPosition,
            value: options.position,
            onChanged: (value) => player.setResumeOptions((
              position: value,
              volume: player.resumeOptions.value.volume,
            )),
          ),
          const SettingDivider(),
          SettingToggleTile(
            icon: Icons.volume_up_rounded,
            title: l10n.playbackRememberVolume,
            value: options.volume,
            onChanged: (value) => player.setResumeOptions((
              position: player.resumeOptions.value.position,
              volume: value,
            )),
          ),
        ]);
      },
    );
  }
}
