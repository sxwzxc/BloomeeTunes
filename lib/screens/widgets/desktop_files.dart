import 'dart:async';
import 'dart:io';

import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/local_music/cubit/local_music_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/desktop_labels.dart';
import 'package:Bloomee/routes/app_router.dart';
import 'package:Bloomee/services/backup/serial_executor.dart';
import 'package:Bloomee/services/desktop_files.dart';
import 'package:Bloomee/services/desktop_window.dart';
import 'package:Bloomee/services/local_music_service.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:path/path.dart' as p;

import 'backup_import_flow.dart';
import 'snackbar.dart';

class DesktopFilesHost extends StatefulWidget {
  const DesktopFilesHost({super.key, required this.initialFiles, required this.child});

  final List<String> initialFiles;
  final Widget child;
  static final _operations = SerialExecutor();

  static Future<void> pickAudio(BuildContext context) => _operations.run(() async {
        if (!context.mounted) return;
        await _report(context, () async {
          final result = await FilePicker.platform.pickFiles(
              allowMultiple: true, type: FileType.custom,
              allowedExtensions: [...LocalMusicService.desktopAudioExtensions, 'cue']);
          if (result == null || !context.mounted) return;
          await _open(context, result.paths.whereType<String>().toList());
        });
      });

  static Future<void> importPlaylist(BuildContext context) => _operations.run(() async {
        if (!context.mounted) return;
        await _report(context, () async {
          final pick = await FilePicker.platform.pickFiles(type: FileType.custom,
              allowedExtensions: [...DesktopFiles.playlistExtensions, 'cue']);
          final path = pick?.files.single.path;
          if (path == null || !context.mounted) return;
          final local = context.read<LocalMusicCubit>();
          final library = context.read<LibraryItemsCubit>();
          final tracks = await _readTracks(local, path);
          if (!context.mounted) return;
          final labels = AppLocalizations.of(context)!;
          if (tracks.isEmpty) {
            SnackbarService.showMessage(labels.desktopNoAudio);
            return;
          }
          final name = await library.importLocalPlaylist(p.basenameWithoutExtension(path), tracks);
          if (context.mounted) SnackbarService.showMessage(labels.desktopPlaylistImported(name, tracks.length));
        });
      });

  static Future<void> exportPlaylist(BuildContext context, String title) => _operations.run(() async {
        if (!context.mounted) return;
        await _report(context, () async {
          final local = context.read<LocalMusicCubit>();
          final tracks = await context.read<LibraryItemsCubit>().getPlaylistTracks(title) ?? const <Track>[];
          final paths = await local.desktopPaths(tracks.map((track) => track.id));
          if (!context.mounted) return;
          final labels = AppLocalizations.of(context)!;
          if (paths.isEmpty) {
            SnackbarService.showMessage(labels.desktopNoAudio);
            return;
          }
          final name = title.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_').trim();
          final target = await FilePicker.platform.saveFile(
            fileName: '${name.isEmpty ? 'Playlist' : name}.m3u8', type: FileType.custom,
            allowedExtensions: const ['m3u8'],
          );
          if (target == null || !context.mounted) return;
          if (DesktopFiles.extension(target) != 'm3u8') throw const FormatException('Choose an .m3u8 filename');
          await DesktopFiles.writePlaylist(target, paths);
          if (context.mounted) SnackbarService.showMessage(labels.desktopPlaylistExported(paths.length));
        });
      });

  static Future<List<Track>> _readTracks(LocalMusicCubit local, String path) async =>
      DesktopFiles.extension(path) == 'cue'
          ? DesktopFiles.readCue(path, local.importDesktopFiles)
          : local.importDesktopFiles(await DesktopFiles.readPlaylist(path));

  static Future<void> _report(BuildContext context, Future<void> Function() work) async {
    try {
      await work();
    } catch (error) {
      debugPrint('Desktop file operation failed: $error');
      if (context.mounted) {
        SnackbarService.showMessage(AppLocalizations.of(context)!.desktopFileFailed);
      }
    }
  }

  static Future<void> _open(BuildContext context, List<String> arguments) async {
    final local = context.read<LocalMusicCubit>();
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    final enqueue = arguments.contains('--enqueue');
    final paths = arguments.map((arg) => DesktopFiles.pathOf(arg)).whereType<String>().toList();
    final tracks = <String, Track>{};
    final pendingAudio = <String>[];
    final backups = <String>[];
    Future<void> add(List<Track> batch) async {
      for (final track in batch) {
        tracks[track.id] = track;
      }
    }
    Future<void> flush() async {
      if (pendingAudio.isEmpty) return;
      await add(await local.importDesktopFiles(pendingAudio));
      pendingAudio.clear();
    }
    for (final path in paths) {
      if (!context.mounted) return;
      final extension = DesktopFiles.extension(path);
      final exists = await FileSystemEntity.type(path, followLinks: false);
      if (exists == FileSystemEntityType.directory) {
        pendingAudio.add(path);
      } else if (exists == FileSystemEntityType.file) {
        if (DesktopFiles.backupExtensions.contains(extension)) {
          backups.add(path);
        } else if (DesktopFiles.playlistExtensions.contains(extension) || extension == 'cue') {
          await flush();
          await add(await _readTracks(local, path));
        } else {
          pendingAudio.add(path);
        }
      }
    }
    await flush();
    if (!context.mounted) return;
    if (tracks.isNotEmpty) {
      final list = Playlist(title: AppLocalizations.of(context)!.desktopOpenedFiles,
          tracks: tracks.values.toList());
      if (enqueue) {
        await player.addPlaylistToQueue(list);
      } else {
        await player.loadPlaylist(list, doPlay: true);
      }
    } else if (paths.isNotEmpty && backups.isEmpty) {
      SnackbarService.showMessage(AppLocalizations.of(context)!.desktopNoAudio);
    }
    for (final backup in backups) {
      final route = GlobalRoutes.globalRouterKey.currentContext;
      if (route == null || !route.mounted || !context.mounted) return;
      await BackupImportFlow.show(route, backup);
    }
  }

  @override
  State<DesktopFilesHost> createState() => _DesktopFilesHostState();
}

class _DesktopFilesHostState extends State<DesktopFilesHost> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !DesktopWindow.isSupported) return;
      if (Platform.isWindows) {
        LocalMusicService.windowsShell.setMethodCallHandler((call) async {
          if (call.method == 'files' && call.arguments is List) {
            _submit((call.arguments as List).whereType<String>().toList());
          }
        });
      }
      _submit(widget.initialFiles);
      if (Platform.isWindows) unawaited(_ready());
    });
  }

  Future<void> _ready() async {
    try {
      await LocalMusicService.windowsShell.invokeMethod<void>('ready');
    } on MissingPluginException {
      // Existing runners can still handle startup arguments and file pickers.
    } on PlatformException catch (error) {
      debugPrint('Windows file channel unavailable: $error');
    }
  }

  void _submit(List<String> files) {
    if (files.isEmpty) return;
    unawaited(DesktopFilesHost._operations.run(() async {
      if (mounted) await DesktopFilesHost._report(context, () => DesktopFilesHost._open(context, files));
    }));
  }

  @override
  void dispose() {
    if (Platform.isWindows) LocalMusicService.windowsShell.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
