// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/di/service_locator.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/stem_expert_setting.dart';
import 'package:Bloomee/screens/screen/player_views/music_haptics_view.dart';
import 'package:Bloomee/screens/screen/player_views/stem_benchmark_view.dart';
import 'package:Bloomee/screens/screen/player_views/stem_queue_view.dart';
import 'package:Bloomee/services/player/music_haptics.dart';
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
      backgroundColor: Default_Theme.themeColor,
      appBar: AppBar(
        backgroundColor: Default_Theme.themeColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leadingWidth: 64,
        leading: Padding(
          padding: const EdgeInsets.only(left: 12.0),
          child: Center(
            child: IconButton(
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              icon: const Icon(
                Icons.arrow_back_rounded,
                color: Default_Theme.primaryColor1,
                size: 24,
              ),
              onPressed: () => Navigator.pop(context),
            ),
          ),
        ),
        title: Text(
          l10n.playerSettingTitle,
          style: const TextStyle(
            color: Default_Theme.primaryColor1,
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
          ).merge(Default_Theme.secondoryTextStyleMedium),
        ),
      ),
      body: FutureBuilder<bool>(
        future: MusicHaptics.isMobile ? MusicHaptics.available : null,
        builder: (context, snapshot) {
          final showHaptics = snapshot.data == true;
          return ListView(
            physics: const BouncingScrollPhysics(),
            padding: settingsPagePadding(context),
            children: [
              if (showHaptics) ...[
                SettingSectionHeader(label: l10n.playerSettingPlaybackHeader),
                BlocSelector<SettingsCubit, SettingsState, MusicHapticsConfig>(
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
                            ? l10n.playerSettingMusicHapticsActiveSummary(
                                feelLabel, haptics.strengthPercent)
                            : l10n.playerSettingMusicHapticsSubtitle,
                        badge: haptics.enabled
                            ? l10n.playerSettingMusicHapticsActive
                            : null,
                        onTap: () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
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
                SettingCard(children: [
                  SettingNavTile(
                    icon: Icons.playlist_play_rounded,
                    title: l10n.stemQueueTitle,
                    subtitle:
                        '${l10n.stemQueueWaiting} \u00b7 ${l10n.stemQueueReady}',
                    onTap: () => openStemQueue(context,
                        context.read<BloomeePlayerCubit>().bloomeePlayer),
                  ),
                  if (service.supportsBenchmark) ...[
                    const SettingDivider(),
                    SettingNavTile(
                      icon: Icons.speed_rounded,
                      title: l10n.stemBenchmarkTitle,
                      subtitle: l10n.stemBenchmarkReport,
                      onTap: () {
                        final player =
                            context.read<BloomeePlayerCubit>().bloomeePlayer;
                        Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                                builder: (_) => StemBenchmarkView(
                                    service: service,
                                    isPlaying: () =>
                                        player.playbackState.value.playing)));
                      },
                    ),
                  ],
                  const SettingDivider(),
                  SettingNavTile(
                    icon: Icons.tune_rounded,
                    title: l10n.stemExpertSettings,
                    subtitle: l10n.stemInferenceEngine,
                    onTap: () => Navigator.push<void>(
                        context,
                        MaterialPageRoute(
                            builder: (_) =>
                                StemExpertSettings(service: service))),
                  ),
                  const SettingDivider(),
                  StreamBuilder<bool>(
                    stream: service.lookahead,
                    initialData: service.lookahead.value,
                    builder: (context, snapshot) => SettingToggleTile(
                      icon: Icons.graphic_eq_rounded,
                      title: l10n.stemAutoLookahead,
                      value: snapshot.data ?? true,
                      onChanged: service.setLookaheadEnabled,
                    ),
                  ),
                ]),
              ],
              if (!showHaptics && stemService == null)
                if (snapshot.connectionState == ConnectionState.waiting)
                  const LinearProgressIndicator()
                else
                  SettingInfoText(text: l10n.playerSettingNoOptions),
              const SizedBox(height: 40),
            ],
          );
        },
      ),
    );
  }
}
