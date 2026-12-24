import 'dart:async';

import 'package:Bloomee/blocs/backup/backup_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/di/service_locator.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/screens/widgets/stem_cache_actions.dart';
import 'package:Bloomee/services/stems/stem_models.dart';
import 'package:Bloomee/services/stems/stem_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class StorageSettings extends StatelessWidget {
  const StorageSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      backgroundColor: AppTheme.colorsOf(context).surface,
      appBar: SettingsPane.appBar(context, l10n.storageSettingTitle) ??
          AppBar(title: Text(l10n.storageSettingTitle)),
      body: BlocBuilder<BackupCubit, BackupState>(
        builder: (context, operation) =>
            BlocBuilder<SettingsCubit, SettingsState>(
          builder: (context, state) => Column(children: [
            if (operation.resetPending)
              MaterialBanner(
                content: Text(l10n.backupResetPending),
                actions: [
                  TextButton(
                      onPressed: () =>
                          context.read<BackupCubit>().cancelReset(),
                      child: Text(l10n.backupCancelReset))
                ],
              ),
            if (operation.busy) const LinearProgressIndicator(),
            Expanded(
                child: AbsorbPointer(
                    absorbing: operation.busy,
                    child: ListView(
                      padding: settingsPagePadding(context, minHorizontal: 16),
                      children: [
                        SettingSectionHeader(label: l10n.settingsHistory),
                        SettingCard(children: [
                          SettingDropdownTile<String>(
                            icon: Icons.history,
                            title: l10n.storageClearHistoryEvery,
                            subtitle: l10n.storageClearHistorySubtitle,
                            value: state.historyClearTime,
                            items: [
                              '3',
                              '7',
                              '14',
                              '30',
                              '60',
                              '90',
                              '180',
                              '365'
                            ]
                                .map((v) => SettingDropdownItem(
                                    value: v,
                                    label: l10n.storageDays(int.parse(v))))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) {
                                context
                                    .read<SettingsCubit>()
                                    .setHistoryClearTime(v);
                              }
                            },
                          )
                        ]),
                        if (ServiceLocator.stemService case final service?) ...[
                          const SizedBox(height: 20),
                          _StemCacheSection(service: service),
                        ],
                        const SizedBox(height: 20),
                        SettingSectionHeader(label: l10n.settingsDangerZone),
                        SettingCard(children: [
                          SettingDestructiveTile(
                            icon: Icons.delete_outline,
                            title: l10n.storageResetApp,
                            subtitle: l10n.backupResetDetails,
                            onTap: () async {
                              final confirmed = await showDialog<bool>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                        title:
                                            Text(l10n.storageResetConfirmTitle),
                                        content: Text(l10n.backupResetDetails),
                                        actions: [
                                          TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(ctx, false),
                                              child: Text(l10n.buttonCancel)),
                                          FilledButton(
                                              onPressed: () =>
                                                  Navigator.pop(ctx, true),
                                              child: Text(
                                                  l10n.storageResetButton)),
                                        ],
                                      ));
                              if (confirmed != true || !context.mounted) return;
                              try {
                                await context
                                    .read<BackupCubit>()
                                    .requestReset();
                                SnackbarService.showMessage(
                                    l10n.backupResetPending);
                              } catch (error) {
                                SnackbarService.showMessage(
                                    l10n.storageBackupShareFailed('$error'));
                              }
                            },
                          )
                        ]),
                      ],
                    ))),
          ]),
        ),
      ),
    );
  }
}

class _StemCacheSection extends StatefulWidget {
  final StemService service;
  const _StemCacheSection({required this.service});

  @override
  State<_StemCacheSection> createState() => _StemCacheSectionState();
}

class _StemCacheSectionState extends State<_StemCacheSection> {
  late Future<StemCacheStats> _stats;
  late final StreamSubscription<void> _changes;
  Timer? _refresh;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    _stats = widget.service.stats();
    _changes = widget.service.cacheChanges.listen((_) {
      _refresh?.cancel();
      _refresh = Timer(const Duration(milliseconds: 180), () {
        if (mounted) setState(() => _stats = widget.service.stats());
      });
    });
  }

  @override
  void dispose() {
    _refresh?.cancel();
    unawaited(_changes.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SettingSectionHeader(label: l10n.stemCacheTitle),
      SettingCard(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: FutureBuilder<StemCacheStats>(
            future: _stats,
            builder: (context, snapshot) {
              final stats = snapshot.data;
              if (stats == null && !snapshot.hasError) {
                return const LinearProgressIndicator();
              }
              return Semantics(
                  liveRegion: true,
                  child: Text(snapshot.hasError
                      ? l10n.stemCacheError
                      : l10n.stemCacheSummary(stats!.tracks,
                          formatStemBytes(stats.bytes, l10n.localeName))));
            },
          ),
        ),
        const SettingDivider(),
        SettingDestructiveTile(
          icon: Icons.delete_outline_rounded,
          title: l10n.stemClearAll,
          onTap: _clearing
              ? null
              : () async {
                  final player =
                      context.read<BloomeePlayerCubit>().bloomeePlayer;
                  setState(() => _clearing = true);
                  try {
                    await confirmStemCacheClear(context, player);
                  } finally {
                    if (mounted) {
                      setState(() {
                        _clearing = false;
                        _stats = widget.service.stats();
                      });
                    }
                  }
                },
        ),
        if (_clearing) const LinearProgressIndicator(),
      ]),
    ]);
  }
}
