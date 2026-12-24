import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/utils/app_distribution.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/player_views/visualizer_settings_sheet.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/services/desktop_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'setting_views/about.dart';
import 'setting_views/audio_effects_setting.dart';
import 'setting_views/check_update_view.dart';
import 'setting_views/country_setting.dart';
import 'setting_views/local_music_setting.dart';
import 'setting_views/player_setting.dart';
import 'setting_views/setting_shared_widgets.dart';
import 'setting_views/storage_setting.dart';
import 'setting_views/window_setting.dart';

enum _Section {
  appearance(Icons.brightness_6_outlined, 0),
  player(Icons.headphones_rounded, 1),
  effects(Icons.graphic_eq_rounded, 1),
  visualizer(Icons.equalizer_rounded, 1),
  library(Icons.library_music_outlined, 1),
  language(Icons.language_rounded, 2),
  storage(Icons.storage_rounded, 2),
  window(Icons.desktop_windows_outlined, 2),
  updates(Icons.system_update_alt_rounded, 3),
  about(Icons.info_outline_rounded, 3);

  const _Section(this.icon, this.group);
  final IconData icon;
  final int group;

  String label(AppLocalizations l) => switch (this) {
        appearance => l.playerThemeTone,
        player => l.settingsPlayer,
        effects => l.audioSettingsTitle,
        visualizer => l.visualizerTitle,
        library => l.settingsLocalTracks,
        language => l.countrySettingLanguageLabel,
        storage => l.storageSettingTitle,
        window => l.settingsWindow,
        updates => l.updateCheckForUpdates,
        about => l.settingsAbout,
      };

  Widget build(BuildContext context) => switch (this) {
        appearance => const _AppearanceSettings(),
        player => const PlayerSettings(),
        effects => AudioEffectsSettings(
            player: context.read<BloomeePlayerCubit>().bloomeePlayer),
        visualizer => const VisualizerSettingsPane(),
        library => const LocalMusicSettings(),
        language => const CountrySettings(),
        storage => const StorageSettings(),
        window => const WindowSettings(),
        updates => const CheckUpdateView(),
        about => const About(),
      };
}

/// The category list and detail navigator keep their identities on resize.
/// Switching categories replaces only the detail stack, including subpages.
class WindowsSettingsView extends StatefulWidget {
  const WindowsSettingsView({super.key});

  @override
  State<WindowsSettingsView> createState() => _WindowsSettingsViewState();
}

class _WindowsSettingsViewState extends State<WindowsSettingsView> {
  _Section _section = _Section.appearance;
  bool _compactDetail = false;
  bool _detailCanPop = false;
  var _details = GlobalKey<NavigatorState>();
  final _categories = ScrollController();
  final _detailFocus = FocusScopeNode(debugLabel: 'Settings detail');
  final _entries = {
    for (final section in _Section.values)
      section: FocusNode(debugLabel: section.name)
  };

  @override
  void dispose() {
    _categories.dispose();
    _detailFocus.dispose();
    for (final node in _entries.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _select(_Section value, {required bool compact}) {
    setState(() {
      if (_section != value) {
        _section = value;
        _details = GlobalKey<NavigatorState>();
        _detailCanPop = false;
      }
      _compactDetail = true;
    });
    if (compact) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _compactDetail) _detailFocus.requestFocus();
      });
    }
  }

  void _showCategories() {
    setState(() => _compactDetail = false);
    final focus = _entries[_section]!;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_compactDetail) focus.requestFocus();
    });
  }

  void _back(bool compact) {
    final navigator = _details.currentState;
    if (navigator?.canPop() == true) {
      navigator!.maybePop();
    } else if (compact) {
      _showCategories();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colorsOf(context);
    return ColoredBox(
      color: colors.surface,
      child: LayoutBuilder(builder: (context, constraints) {
        final width = constraints.maxWidth;
        final split = width >= 720;
        final sidebarWidth = split ? (width * .25).clamp(208.0, 248.0) : width;
        final showDetail = split || _compactDetail;
        final canGoBack = showDetail && (_detailCanPop || !split);
        final media = MediaQuery.of(context);
        final navigatorKey = _details;
        final section = _section;
        return PopScope<void>(
          canPop: !canGoBack,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && canGoBack) _back(!split);
          },
          child: CallbackShortcuts(
            bindings: {
              if (canGoBack)
                const SingleActivator(LogicalKeyboardKey.escape,
                    includeRepeats: false): () => _back(!split),
            },
            child: Stack(fit: StackFit.expand, children: [
              PositionedDirectional(
                start: split ? sidebarWidth : 0,
                end: 0,
                top: 0,
                bottom: 0,
                child: Visibility(
                  visible: showDetail,
                  maintainState: true,
                  child: FocusScope(
                    node: _detailFocus,
                    child: SettingsPane(
                      onShowCategories: split ? null : _showCategories,
                      // Existing controls size themselves against their pane,
                      // not the width of the outer app and sidebar together.
                      child: MediaQuery(
                        data: media.copyWith(
                            size: Size(split ? width - sidebarWidth : width,
                                constraints.maxHeight)),
                        child: NotificationListener<NavigationNotification>(
                          onNotification: (notification) {
                            if (navigatorKey == _details &&
                                _detailCanPop != notification.canHandlePop) {
                              setState(() =>
                                  _detailCanPop = notification.canHandlePop);
                            }
                            return true;
                          },
                          child: Navigator(
                            key: navigatorKey,
                            requestFocus: false,
                            onGenerateRoute: (settings) =>
                                PageRouteBuilder<void>(
                              settings: settings,
                              transitionDuration: Duration.zero,
                              reverseTransitionDuration: Duration.zero,
                              pageBuilder: (context, _, __) =>
                                  section.build(context),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              PositionedDirectional(
                start: 0,
                width: sidebarWidth,
                top: 0,
                bottom: 0,
                child: Visibility(
                  visible: split || !showDetail,
                  maintainState: true,
                  child: _sidebar(context, split),
                ),
              ),
            ]),
          ),
        );
      }),
    );
  }

  Widget _sidebar(BuildContext context, bool split) {
    final colors = AppTheme.colorsOf(context);
    final l = AppLocalizations.of(context)!;
    final sections = _Section.values
        .where((s) => switch (s) {
              _Section.window => DesktopWindow.isCustomFrame,
              _Section.updates => !AppDistribution.updatesManagedExternally,
              _ => true,
            })
        .toList(growable: false);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: split ? colors.surfaceContainerLow : colors.surface,
        border: split
            ? BorderDirectional(end: BorderSide(color: colors.outlineVariant))
            : null,
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 20, 12),
          child: Semantics(
            header: true,
            child: Text(l.settingsTitle,
                style: AppTheme.secondoryTextStyleMedium.copyWith(
                    color: colors.onSurface,
                    fontSize: 22,
                    fontWeight: FontWeight.w700)),
          ),
        ),
        Expanded(
          child: Scrollbar(
            controller: _categories,
            child: ListView(
              controller: _categories,
              padding: EdgeInsets.fromLTRB(
                  12, 0, 12, 16 + MediaQuery.paddingOf(context).bottom),
              children: [
                for (final (index, section) in sections.indexed) ...[
                  if (index > 0 && sections[index - 1].group != section.group)
                    Divider(
                        height: 17,
                        indent: 10,
                        endIndent: 10,
                        color: colors.outlineVariant),
                  _CategoryRow(
                    key: ValueKey(section.name),
                    section: section,
                    split: split,
                    selected: split && section == _section,
                    focus: _entries[section]!,
                    onPressed: () => _select(section, compact: !split),
                  ),
                ],
              ],
            ),
          ),
        ),
      ]),
    );
  }
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow(
      {super.key,
      required this.section,
      required this.split,
      required this.selected,
      required this.focus,
      required this.onPressed});

  final _Section section;
  final bool split, selected;
  final FocusNode focus;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colorsOf(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: selected ? colors.surfaceContainerHigh : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            focusNode: focus,
            borderRadius: BorderRadius.circular(8),
            focusColor: colors.primary.withValues(alpha: .16),
            onTap: onPressed,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(0, 8, 12, 8),
                child: Row(children: [
                  SizedBox(
                      width: 3,
                      height: 22,
                      child:
                          selected ? ColoredBox(color: colors.primary) : null),
                  const SizedBox(width: 9),
                  Icon(section.icon,
                      size: 20,
                      color:
                          selected ? colors.primary : colors.onSurfaceVariant),
                  const SizedBox(width: 12),
                  Expanded(
                      child: Text(section.label(AppLocalizations.of(context)!),
                          style: AppTheme.secondoryTextStyleMedium.copyWith(
                              fontSize: 15,
                              fontWeight:
                                  selected ? FontWeight.w700 : FontWeight.w500,
                              color: colors.onSurface))),
                  if (!split)
                    Icon(Icons.chevron_right_rounded,
                        size: 18, color: colors.onSurfaceVariant),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AppearanceSettings extends StatelessWidget {
  const _AppearanceSettings();

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context)!;
    final settings = context.read<SettingsCubit>();
    final mode = context.select((SettingsCubit cubit) => cubit.state.themeMode);
    String label(ThemeMode value) => switch (value) {
          ThemeMode.system => labels.playerThemeSystem,
          ThemeMode.light => labels.playerThemeLight,
          ThemeMode.dark => labels.playerThemeDark,
        };
    return Scaffold(
      backgroundColor: AppTheme.colorsOf(context).surface,
      appBar: SettingsPane.appBar(context, labels.playerThemeTone),
      body: ListView(
        padding: settingsPagePadding(context),
        children: [
          RadioGroup<ThemeMode>(
            groupValue: mode,
            onChanged: (choice) async {
              if (choice == null || choice == mode) return;
              try {
                await settings.setThemeMode(choice);
              } catch (_) {
                if (context.mounted) {
                  SnackbarService.showMessage(labels.playerThemeSaveError);
                }
              }
            },
            child: SettingCard(children: [
              for (final (index, value) in ThemeMode.values.indexed) ...[
                if (index != 0) const SettingDivider(),
                RadioListTile<ThemeMode>(
                  value: value,
                  title: Text(label(value)),
                  visualDensity: VisualDensity.standard,
                ),
              ],
            ]),
          ),
        ],
      ),
    );
  }
}
