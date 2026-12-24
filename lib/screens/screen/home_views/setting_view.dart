// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/routes/direct_back_route.dart';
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
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/screens/widgets/scroll_edge.dart';
import 'package:icons_plus/icons_plus.dart';

import 'windows_settings_view.dart';

class SettingsView extends StatelessWidget {
  const SettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      return const WindowsSettingsView();
    }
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
            letterSpacing: 0,
          ),
        ),
      ),
      body: ScrollEdgeBody(
          ambientBackground: true,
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
                            title: AppLocalizations.of(context)!
                                .storageSettingTitle,
                            subtitle: '',
                            icon: MingCute.coin_2_fill,
                            iconColor: AppTheme.colorsOf(context).primary,
                            onTap: () =>
                                _navigate(context, const StorageSettings()),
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
      DirectBackRoute(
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

class _SettingsSection extends StatelessWidget {
  final List<Widget> children;
  const _SettingsSection({required this.children});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: SettingCard(
        children: [
          for (final (index, child) in children.indexed) ...[
            if (index != 0) const Divider(height: 1, indent: 66, endIndent: 16),
            child,
          ],
        ],
      ),
    );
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
    final colors = AppTheme.colorsOf(context);
    return InkWell(
      onTap: onTap,
      splashColor: colors.primary.withValues(alpha: .12),
      highlightColor: colors.primary.withValues(alpha: .07),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            SettingIconBox(icon: icon, color: iconColor),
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
                      color: colors.onSurface,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (subtitle.isNotEmpty) const SizedBox(height: 3),
                  if (subtitle.isNotEmpty)
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            // Dimmed right chevron hint
            Icon(
              Icons.chevron_right_rounded,
              color: colors.outline,
              size: 22,
            ),
          ],
        ),
      ),
    );
  }
}
