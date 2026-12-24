import 'dart:io';

import 'package:Bloomee/blocs/local_music/cubit/local_music_cubit.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/desktop_labels.dart';
import 'package:Bloomee/screens/widgets/catalog_scan_status.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/services/local_music_service.dart';
import 'package:Bloomee/services/ios_music_library.dart';
import 'package:flutter/material.dart';
import 'package:Bloomee/screens/widgets/scroll_edge.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:path/path.dart' as p;

class LocalMusicSettings extends StatefulWidget {
  const LocalMusicSettings({super.key});

  @override
  State<LocalMusicSettings> createState() => _LocalMusicSettingsState();
}

class _LocalMusicSettingsState extends State<LocalMusicSettings> {
  bool _autoScan = false;
  bool _watchFolders = false;
  String _lastScan = '';
  List<String> _folders = [];
  List<String> _excludedFolders = [];
  bool _scanning = false;

  LocalMusicCubit get _cubit => context.read<LocalMusicCubit>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cubit = _cubit;
    final autoScan = await cubit.getAutoScan();
    final watchFolders = await cubit.getWatchDesktopFolders();
    final lastScan = await cubit.getLastScan();
    final folders = await cubit.getFolders();
    final excludedFolders = await cubit.getExcludedFolders();
    if (!mounted) return;
    setState(() {
      _autoScan = autoScan;
      _watchFolders = watchFolders;
      _lastScan = lastScan;
      _folders = folders;
      _excludedFolders = excludedFolders;
    });
  }

  Future<void> _scanNow() async {
    final cubit = _cubit;
    setState(() => _scanning = true);
    try {
      await cubit.scan();
      final lastScan = await cubit.getLastScan();
      if (mounted) setState(() => _lastScan = lastScan);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _refreshFolders() async {
    final cubit = _cubit;
    final folders = await cubit.getFolders();
    final excludedFolders = await cubit.getExcludedFolders();
    if (!mounted) return;
    setState(() {
      _folders = folders;
      _excludedFolders = excludedFolders;
    });
  }

  Future<void> _editFolder({required bool excluded, String? path}) async {
    final cubit = _cubit;
    if (path == null) {
      await cubit.addFolderViaPicker(excluded: excluded);
    } else {
      await cubit.removeFolder(path, excluded: excluded);
    }
    if (mounted) await _refreshFolders();
  }

  Widget _folderList({
    required List<String> folders,
    required bool excluded,
    required String emptyLabel,
    required String addLabel,
    required String removeLabel,
    required bool enabled,
  }) {
    return SettingCard(
      children: [
        if (folders.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(emptyLabel),
          ),
        for (final folder in folders) ...[
          ListTile(
            leading: const SettingIconBox(icon: MingCute.folder_open_line),
            title: Text(Platform.isIOS
                ? IosMusicLibrary.folderName(folder)
                : p.basename(folder)),
            subtitle: Platform.isIOS
                ? null
                : Tooltip(
                    message: folder,
                    child: Text(folder,
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                  ),
            trailing: IconButton(
              tooltip: removeLabel,
              icon: const Icon(Icons.remove_circle_outline),
              onPressed: enabled
                  ? () => _editFolder(excluded: excluded, path: folder)
                  : null,
            ),
          ),
          const SettingDivider(),
        ],
        ListTile(
          leading: const SettingIconBox(icon: Icons.create_new_folder_outlined),
          title: Text(addLabel),
          onTap: enabled ? () => _editFolder(excluded: excluded) : null,
        ),
      ],
    );
  }

  String _formatLastScan(String iso, String neverLabel) {
    if (iso.isEmpty) return neverLabel;
    try {
      final dt = DateTime.parse(iso).toLocal();
      return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
          '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return iso;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final scanning = context.select(
          (LocalMusicCubit cubit) => cubit.state is LocalMusicScanning,
        ) ||
        _scanning;
    return Scaffold(
      extendBodyBehindAppBar: SettingsPane.maybeOf(context) == null,
      backgroundColor: AppTheme.colorsOf(context).surface,
      appBar: SettingsPane.appBar(context, l10n.localSettingTitle) ??
          ScrollEdgeAppBar(
            context,
            leadingWidth: 64,
            leading: Padding(
              padding: const EdgeInsets.only(left: 12.0),
              child: Center(
                child: IconButton(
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
              l10n.localSettingTitle,
              style: TextStyle(
                color: AppTheme.colorsOf(context).onSurface,
                fontSize: 22,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.5,
              ).merge(Default_Theme.secondoryTextStyleMedium),
            ),
          ),
      body: ScrollEdgeBody(
          builder: (context) => BlocListener<LocalMusicCubit, LocalMusicState>(
                listener: (context, state) {
                  if (state is LocalMusicError) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(l10n.localMusicScanFailed(state.message)),
                    ));
                  } else if (state is LocalMusicNoPermission) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(l10n.localMusicStorageAccessRequired),
                    ));
                  }
                },
                child: ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: settingsPagePadding(context),
                  children: [
                    SettingSectionHeader(label: l10n.settingsScanning),
                    SettingCard(
                      children: [
                        SettingToggleTile(
                          icon: MingCute.refresh_2_line,
                          title: l10n.localSettingAutoScan,
                          subtitle: l10n.localSettingAutoScanSubtitle,
                          value: _autoScan,
                          onChanged: (v) async {
                            setState(() => _autoScan = v);
                            await _cubit.setAutoScan(v);
                          },
                        ),
                        const SettingDivider(),
                        if (Platform.isWindows) ...[
                          SettingToggleTile(
                              icon: Icons.folder_open_rounded,
                              title: l10n.desktopWatchFolders,
                              value: _watchFolders,
                              optimistic: false,
                              onChanged: (value) async {
                                try {
                                  await _cubit.setWatchDesktopFolders(value);
                                  if (mounted)
                                    setState(() => _watchFolders = value);
                                } catch (_) {
                                  if (context.mounted)
                                    ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                            content:
                                                Text(l10n.desktopFileFailed)));
                                }
                              }),
                          if (scanning) const CatalogScanStatus(),
                          const SettingDivider(),
                        ],
                        SettingNavTile(
                          icon: MingCute.time_line,
                          title: l10n.localSettingLastScan,
                          subtitle: _formatLastScan(
                              _lastScan, l10n.localSettingNeverScanned),
                          onTap: () {},
                        ),
                        const SettingDivider(),
                        Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: scanning ? null : _scanNow,
                            borderRadius: const BorderRadius.vertical(
                                bottom: Radius.circular(20)),
                            highlightColor: AppTheme.colorsOf(context)
                                .onSurfaceVariant
                                .withValues(alpha: 0.05),
                            splashColor: AppTheme.colorsOf(context)
                                .onSurfaceVariant
                                .withValues(alpha: 0.05),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 16),
                              child: Row(
                                children: [
                                  SettingIconBox(
                                    icon: scanning
                                        ? Icons.hourglass_empty_rounded
                                        : MingCute.search_line,
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          l10n.localMusicScanNow,
                                          style: TextStyle(
                                            color: AppTheme.colorsOf(context)
                                                .onSurfaceVariant,
                                            fontSize: 16,
                                            fontWeight: FontWeight.w600,
                                            letterSpacing: -0.2,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          scanning
                                              ? l10n.localSettingScanInProgress
                                              : l10n
                                                  .localSettingScanNowSubtitle,
                                          style: TextStyle(
                                            color: AppTheme.colorsOf(context)
                                                .onSurfaceVariant
                                                .withValues(alpha: 0.5),
                                            fontSize: 13,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (scanning)
                                    SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color:
                                            AppTheme.colorsOf(context).primary,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (LocalMusicService.supportsFolderPicker) ...[
                      const SizedBox(height: 28),
                      SettingSectionHeader(label: l10n.settingsMusicFolders),
                      _folderList(
                        folders: _folders,
                        excluded: false,
                        emptyLabel: LocalMusicService.isMobile
                            ? l10n.localSettingAndroidAllFolders
                            : l10n.localSettingNoFolders,
                        addLabel: Platform.isIOS
                            ? l10n.iosMusicLinkFolder
                            : l10n.localSettingAddFolder,
                        removeLabel: l10n.localMusicRemoveFolder,
                        enabled: !scanning,
                      ),
                    ],
                    if (LocalMusicService.supportsExcludedFolders) ...[
                      const SizedBox(height: 28),
                      SettingSectionHeader(
                          label: l10n.localSettingExcludedFolders),
                      _folderList(
                        folders: _excludedFolders,
                        excluded: true,
                        emptyLabel: l10n.localSettingNoExcludedFolders,
                        addLabel: l10n.localSettingAddExcludedFolder,
                        removeLabel: l10n.localMusicRemoveFolder,
                        enabled: !scanning,
                      ),
                    ],
                    const SizedBox(height: 40),
                  ],
                ),
              )),
    );
  }
}
