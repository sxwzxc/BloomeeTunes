import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/desktop_labels.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/services/desktop_surfaces.dart';
import 'package:flutter/material.dart';

import 'setting_shared_widgets.dart';

class DesktopSurfacesSetting extends StatelessWidget {
  const DesktopSurfacesSetting({super.key});

  Future<void> _apply(BuildContext context, Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (context.mounted) SnackbarService.showMessage(AppLocalizations.of(context)!.desktopWindowFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AnimatedBuilder(
      animation: Listenable.merge([DesktopSurfaces.available, DesktopSurfaces.options,
        DesktopSurfaces.visible, DesktopSurfaces.displays]),
      builder: (context, _) {
        final ready = DesktopSurfaces.available.value;
        final options = DesktopSurfaces.options.value;
        final visible = DesktopSurfaces.visible.value;
        final displays = DesktopSurfaces.displays.value;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SettingSectionHeader(label: l10n.desktopSurfacesTitle),
          if (!ready) SettingInfoText(text: l10n.desktopWindowFailed) else
            SettingCard(children: [
              for (final (index, name) in DesktopSurfaces.kinds.indexed) ...[
                if (index > 0) const SettingDivider(),
                SettingToggleTile(
                  icon: switch (name) {
                    'lyrics' => Icons.lyrics_outlined,
                    'mini' => Icons.picture_in_picture_alt_rounded,
                    _ => Icons.graphic_eq_rounded,
                  },
                  title: l10n.desktopAction(name),
                  value: visible.contains(name), optimistic: false,
                  onChanged: (_) => _apply(context, () => DesktopSurfaces.toggle(name)),
                ),
              ],
              const SettingDivider(),
              SettingToggleTile(
                icon: Icons.lock_outline_rounded, title: l10n.desktopLyricsLock,
                value: options.locked, optimistic: false,
                onChanged: (value) => _apply(context, () => DesktopSurfaces.configure(locked: value)),
              ),
              const SettingDivider(),
              SettingToggleTile(
                icon: Icons.mouse_outlined, title: l10n.desktopLyricsClickThrough,
                value: options.clickThrough, optimistic: false,
                onChanged: (value) => _apply(context, () => DesktopSurfaces.configure(clickThrough: value)),
              ),
              const SettingDivider(),
              SettingDropdownTile<String>(
                icon: Icons.monitor_rounded, title: l10n.desktopStageMonitor,
                value: displays.contains(options.display) ? options.display : '',
                items: [SettingDropdownItem(value: '', label: l10n.desktopStageCurrentMonitor),
                  for (final (index, display) in displays.indexed)
                    SettingDropdownItem(value: display, label: l10n.desktopDisplay(index + 1))],
                onChanged: (value) {
                  if (value != null) _apply(context, () => DesktopSurfaces.configure(display: value));
                },
              ),
              const SettingDivider(),
              SettingToggleTile(
                icon: Icons.fullscreen_rounded, title: l10n.desktopStageFullscreen,
                value: options.fullscreen, optimistic: false,
                onChanged: (value) => _apply(context, () => DesktopSurfaces.configure(fullscreen: value)),
              ),
            ]),
        ]);
      },
    );
  }
}
