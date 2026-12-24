import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/desktop_labels.dart';
import 'package:Bloomee/services/bloomee_updater_tools.dart';
import 'package:Bloomee/utils/url_launcher.dart';
import 'package:flutter/material.dart';

import 'setting_shared_widgets.dart';

class CheckUpdateView extends StatefulWidget {
  const CheckUpdateView({super.key});

  @override
  State<CheckUpdateView> createState() => _CheckUpdateViewState();
}

class _CheckUpdateViewState extends State<CheckUpdateView> {
  late Future<Map<String, dynamic>> _check = getAppUpdates(force: true);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      backgroundColor: AppTheme.colorsOf(context).surface,
      appBar: SettingsPane.appBar(context, l10n.updateCheckTitle) ??
          AppBar(
            backgroundColor: AppTheme.colorsOf(context).surface,
            surfaceTintColor: Colors.transparent,
            title: Text(l10n.updateCheckTitle),
          ),
      body: SafeArea(
        child: FutureBuilder<Map<String, dynamic>>(
          future: _check,
          builder: (context, snapshot) {
            final data = snapshot.data;
            final loading = snapshot.connectionState != ConnectionState.done;
            final available = !loading && data?['results'] == true;
            final source = data?['source'];
            final failed = !loading &&
                (snapshot.hasError ||
                    data == null ||
                    source == 'none' ||
                    data['error'] != null);
            final title = loading
                ? l10n.updateChecking
                : switch (source) {
                    'store' => l10n.desktopUpdateStore,
                    'unconfigured' => l10n.desktopUpdateUnconfigured,
                    _ when failed => l10n.desktopUpdateFailed,
                    _ when available && data?['prerelease'] == true =>
                      l10n.desktopUpdatePreview,
                    _ when available => l10n.updateNewVersionAvailable,
                    _ => l10n.updateUpToDate,
                  };
            final action = data?[available ? 'download_url' : 'releases_url'];
            final url = action is String ? Uri.tryParse(action) : null;
            return ListView(
              padding: settingsPagePadding(context),
              children: [
                SettingSectionHeader(label: l10n.updateCheckTitle),
                SettingCard(children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: SettingControlHeader(
                      icon: available
                          ? Icons.download_rounded
                          : Icons.system_update_alt_rounded,
                      title: title,
                      subtitle: available
                          ? l10n.updateVersion('${data?['newVer'] ?? ''}',
                              '${data?['newBuild'] ?? ''}')
                          : null,
                    ),
                  ),
                  if (loading) const LinearProgressIndicator(),
                  if (!loading && (failed || url?.scheme == 'https')) ...[
                    const SettingDivider(),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: FilledButton.icon(
                        onPressed: failed
                            ? () => setState(
                                () => _check = getAppUpdates(force: true))
                            : () => launch_Url(url!),
                        icon: Icon(failed
                            ? Icons.refresh_rounded
                            : Icons.open_in_new_rounded),
                        label: Text(failed
                            ? l10n.updateCheckForUpdates
                            : available
                                ? l10n.updateDownloadNow
                                : l10n.updateViewPreRelease),
                      ),
                    ),
                  ],
                ]),
                if (data?['currVer'] != null) ...[
                  const SizedBox(height: 16),
                  SettingInfoText(
                      text: l10n.updateCurrentVersion('${data?['currVer']}',
                          '${data?['currBuild'] ?? ''}')),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
