// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/screens/screen/player_views/visualizer_settings_sheet.dart';
import 'package:Bloomee/core/utils/app_distribution.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/about.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/audio_effects_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/local_music_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/storage_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/country_setting.dart';
import 'package:Bloomee/services/desktop_window.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/window_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/player_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/check_update_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/screens/widgets/scroll_edge.dart';
import 'package:icons_plus/icons_plus.dart';

class SettingsView extends StatelessWidget {
  const SettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colorsOf(context);
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: ScrollEdgeAppBar(
        context,
        automaticallyImplyLeading: false,
        centerTitle: true,
        iconTheme: IconThemeData(color: colors.onSurface),
        title: Text(
          AppLocalizations.of(context)!.settingsTitle,
          style: TextStyle(
            color: colors.onSurface,
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
          ),
        ),
      ),
      body: ScrollEdgeBody(
          builder: (context) => Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                      maxWidth: 640), // Desktop & tablet responsive
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(
                        16,
                        16 + ScrollEdgeBody.topInsetOf(context),
                        16,
                        8 + MediaQuery.paddingOf(context).bottom),
                    children: [
                      const _SettingsSection(children: [_AppearanceTile()]),
                      // ── Group 2: Playback & Media ──
                      _SettingsSection(
                        children: [
                          _SettingsTile(
                            title: AppLocalizations.of(context)!.settingsPlayer,
                            subtitle: AppLocalizations.of(context)!
                                .settingsPlayerSubtitle,
                            icon: MingCute.airpods_fill,
                            iconColor: AppTheme.colorsOf(context).primary,
                            onTap: () =>
                                _navigate(context, const PlayerSettings()),
                          ),
                          _SettingsTile(
                            title: AppLocalizations.of(context)!
                                .audioSettingsTitle,
                            subtitle: 'DaisySP / Airwindows',
                            icon: Icons.graphic_eq_rounded,
                            iconColor: AppTheme.colorsOf(context).primary,
                            onTap: () => _navigate(
                                context,
                                AudioEffectsSettings(
                                  player: context
                                      .read<BloomeePlayerCubit>()
                                      .bloomeePlayer,
                                )),
                          ),
                          _SettingsTile(
                            title:
                                AppLocalizations.of(context)!.visualizerTitle,
                            subtitle: AppLocalizations.of(context)!
                                .visualizerPlayerSubtitle,
                            icon: Icons.equalizer_rounded,
                            iconColor: AppTheme.colorsOf(context).primary,
                            onTap: () => showVisualizerSettings(
                                context, VisualSurface.player),
                          ),
                          _SettingsTile(
                            title: AppLocalizations.of(context)!
                                .settingsLocalTracks,
                            subtitle: AppLocalizations.of(context)!
                                .settingsLocalTracksSubtitle,
                            icon: MingCute.music_2_fill,
                            iconColor: AppTheme.colorsOf(context).primary,
                            onTap: () =>
                                _navigate(context, const LocalMusicSettings()),
                          ),
                        ],
                      ),

                      // ── Group 3: Preferences & Integrations ──
                      _SettingsSection(
                        children: [
                          _SettingsTile(
                            title: AppLocalizations.of(context)!
                                .countrySettingLanguageLabel,
                            subtitle: '',
                            icon: MingCute.globe_fill,
                            iconColor: AppTheme.colorsOf(context).primary,
                            onTap: () =>
                                _navigate(context, const CountrySettings()),
                          ),
                          _SettingsTile(
                            title:
                                AppLocalizations.of(context)!.settingsStorage,
                            subtitle: AppLocalizations.of(context)!
                                .settingsStorageSubtitle,
                            icon: MingCute.coin_2_fill,
                            iconColor: AppTheme.colorsOf(context).primary,
                            onTap: () =>
                                _navigate(context, const BackupSettings()),
                          ),
                          if (DesktopWindow.isCustomFrame)
                            _SettingsTile(
                              title:
                                  AppLocalizations.of(context)!.settingsWindow,
                              subtitle: AppLocalizations.of(context)!
                                  .settingsWindowSubtitle,
                              icon: MingCute.computer_fill,
                              iconColor: AppTheme.colorsOf(context).primary,
                              onTap: () =>
                                  _navigate(context, const WindowSettings()),
                            ),
                        ],
                      ),

                      // ── Group 4: Info ──
                      _SettingsSection(
                        children: [
                          if (!AppDistribution.updatesManagedExternally)
                            _SettingsTile(
                              title: AppLocalizations.of(context)!
                                  .updateCheckForUpdates,
                              subtitle: AppLocalizations.of(context)!
                                  .updateCheckSubtitle,
                              icon: MingCute.download_3_fill,
                              iconColor: AppTheme.colorsOf(context).primary,
                              onTap: () =>
                                  _navigate(context, const CheckUpdateView()),
                            ),
                          _SettingsTile(
                            title: AppLocalizations.of(context)!.settingsAbout,
                            subtitle: AppLocalizations.of(context)!
                                .settingsAboutSubtitle,
                            icon: MingCute.github_fill,
                            iconColor: AppTheme.colorsOf(context).primary,
                            onTap: () => _navigate(context, const About()),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              )),
    );
  }

  void _navigate(BuildContext context, Widget screen) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SafeArea(
          top: false,
          left: false,
          right: false,
          child: screen,
        ),
      ),
    );
  }
}

class _AppearanceTile extends StatelessWidget {
  const _AppearanceTile();

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context)!;
    final mode = context.select((SettingsCubit cubit) => cubit.state.themeMode);
    String label(ThemeMode value) => switch (value) {
          ThemeMode.system => labels.playerThemeSystem,
          ThemeMode.light => labels.playerThemeLight,
          ThemeMode.dark => labels.playerThemeDark,
        };
    return _SettingsTile(
      title: labels.playerThemeTone,
      subtitle: label(mode),
      icon: Icons.brightness_6_rounded,
      iconColor: AppTheme.colorsOf(context).primary,
      onTap: () async {
        final settings = context.read<SettingsCubit>();
        final choice = await showDialog<ThemeMode>(
          context: context,
          builder: (dialogContext) => SimpleDialog(
            title: Text(labels.playerThemeTone),
            children: [
              RadioGroup<ThemeMode>(
                groupValue: mode,
                onChanged: (value) => Navigator.pop(dialogContext, value),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final value in ThemeMode.values)
                      RadioListTile<ThemeMode>(
                        value: value,
                        title: Text(label(value)),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
        if (choice == null || !context.mounted) return;
        try {
          await settings.setThemeMode(choice);
        } catch (_) {
          if (context.mounted) {
            SnackbarService.showMessage(labels.playerThemeSaveError);
          }
        }
      },
    );
  }
}

// ── Custom Widgets for Modern Settings UI ───────────────────────────────────

/// Wraps a list of settings tiles in a beautifully rounded, borderless card.
class _SettingsSection extends StatelessWidget {
  final List<Widget> children;
  const _SettingsSection({required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 24),
      decoration: BoxDecoration(
        color: AppTheme.colorsOf(context).surfaceContainerLow,
        borderRadius: BorderRadius.circular(20),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Material(
          color: Colors
              .transparent, // Required to let the InkWell splash render correctly inside
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _buildChildrenWithDividers(context),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildChildrenWithDividers(BuildContext context) {
    final List<Widget> result = [];
    for (int i = 0; i < children.length; i++) {
      result.add(children[i]);
      // Add a very subtle divider after every item except the last one
      if (i < children.length - 1) {
        result.add(
          Divider(
            height: 1,
            color: AppTheme.colorsOf(context)
                .onSurface
                .withValues(alpha: 0.04), // Very faint line
            indent: 66, // Aligns perfectly with the text start
            endIndent: 16,
          ),
        );
      }
    }
    return result;
  }
}

/// A highly polished, readable individual settings row with custom soft touch effects.
class _SettingsTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color iconColor;
  final VoidCallback onTap;

  const _SettingsTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.iconColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      // Overriding the default harsh white/blue splash with a subtle, cohesive dark tint
      splashColor: AppTheme.colorsOf(context).onSurface.withValues(alpha: 0.06),
      highlightColor:
          AppTheme.colorsOf(context).onSurface.withValues(alpha: 0.04),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            // Icon wrapped in a soft, rounded square
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppTheme.colorsOf(context)
                    .onSurface
                    .withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                icon,
                size: 20,
                color: iconColor.withValues(alpha: 0.85),
              ),
            ),
            const SizedBox(width: 14),
            // Main text content
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: AppTheme.colorsOf(context).onSurface,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (subtitle.isNotEmpty) const SizedBox(height: 3),
                  if (subtitle.isNotEmpty)
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: AppTheme.colorsOf(context).onSurfaceVariant,
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            // Dimmed right chevron hint
            Icon(
              Icons.chevron_right_rounded,
              color: AppTheme.colorsOf(context)
                  .onSurfaceVariant
                  .withValues(alpha: 0.3),
              size: 22,
            ),
          ],
        ),
      ),
    );
  }
}
