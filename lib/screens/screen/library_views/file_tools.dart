import 'package:Bloomee/blocs/local_music/cubit/local_music_cubit.dart';
import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/desktop_labels.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/services/file_tools/windows_file_tools.dart';
import 'package:Bloomee/services/library_tools/library_query.dart';
import 'package:Bloomee/services/local_music_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:path/path.dart' as p;

class FileTools extends StatefulWidget {
  const FileTools({super.key, this.track, this.selection = const []});
  final Track? track;
  final List<Track> selection;

  @override
  State<FileTools> createState() => _FileToolsState();
}

class _FileToolsState extends State<FileTools> {
  late Future<List<LibrarySong>> _recordings = _read();
  bool _busy = false;

  Future<List<LibrarySong>> _read() => context.read<LocalMusicCubit>().inspectDesktopTracks(
      widget.track == null ? widget.selection : [widget.track!]);

  Future<void> _execute(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      debugPrint('Local file operation failed: $error');
      if (mounted) SnackbarService.showMessage(AppLocalizations.of(context)!.desktopFileFailed);
    } finally {
      if (mounted) setState(() { _busy = false; _recordings = _read(); });
    }
  }

  Future<void> _rename(LibrarySong song) async {
    final labels = AppLocalizations.of(context)!;
    var name = p.basenameWithoutExtension(song.path);
    final result = await showDialog<String>(context: context, builder: (dialog) => AlertDialog(
      title: Text(labels.desktopRenameFile),
      content: TextFormField(initialValue: name, autofocus: true, maxLength: 160,
        decoration: InputDecoration(labelText: labels.desktopFileName, suffixText: p.extension(song.path)),
        onChanged: (value) => name = value),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog), child: Text(MaterialLocalizations.of(dialog).cancelButtonLabel)),
        FilledButton(onPressed: () => Navigator.pop(dialog, name), child: Text(labels.desktopRenameFile)),
      ],
    ));
    if (!mounted || result == null) return;
    await _execute(() => context.read<LocalMusicCubit>().renameDesktopTrack(song.track, result));
  }

  Future<void> _edit(List<LibrarySong> songs) async {
    final labels = AppLocalizations.of(context)!;
    final song = songs.length == 1 ? songs.single : null;
    final initial = {
      'TITLE': song?.track.title ?? '',
      'ARTIST': song?.track.artists.map((artist) => artist.name).join('; ') ?? '',
      'ALBUM': song?.track.album?.title ?? '',
      'GENRE': song?.genre ?? '',
      'DATE': song == null || song.year == 0 ? '' : '${song.year}',
    };
    final fieldLabels = {'TITLE': 'title', 'ARTIST': 'artist', 'ALBUM': 'album',
      'GENRE': 'genre', 'DATE': 'year'};
    final edits = <String, String>{};
    final values = await showDialog<Map<String, String>>(context: context, builder: (dialog) => AlertDialog(
      title: Text(labels.desktopEditTags(songs.length)),
      scrollable: true,
      content: SizedBox(width: 440, child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final field in initial.entries)
          TextFormField(initialValue: field.value, maxLength: 200,
            decoration: InputDecoration(labelText: labels.desktopLibraryField(fieldLabels[field.key]!)),
            onChanged: (value) {
              if (value.trim() == field.value || (song == null && value.trim().isEmpty)) {
                edits.remove(field.key);
              } else {
                edits[field.key] = value.trim();
              }
            }),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog), child: Text(MaterialLocalizations.of(dialog).cancelButtonLabel)),
        FilledButton(onPressed: () => Navigator.pop(dialog, edits), child: Text(MaterialLocalizations.of(dialog).saveButtonLabel)),
      ],
    ));
    if (!mounted || values == null || values.isEmpty) return;
    await _execute(() async {
      final result = await context.read<LocalMusicCubit>().updateDesktopTags(
          songs.map((song) => song.track).toList(), values);
      if (mounted) SnackbarService.showMessage(labels.desktopTagsSaved(result.saved, result.failed));
    });
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context)!;
    return Scaffold(backgroundColor: AppTheme.colorsOf(context).surface,
      appBar: AppBar(title: Text(labels.desktopFileTools), surfaceTintColor: Colors.transparent),
      body: SafeArea(child: FutureBuilder<List<LibrarySong>>(
        future: _recordings,
        builder: (context, snapshot) {
          final songs = snapshot.data ?? const <LibrarySong>[];
          final song = songs.length == 1 ? songs.single : null;
          final eligible = songs.where((song) => WindowsFileTools.supportsTags(song.path)).toList();
          return ListView(padding: settingsPagePadding(context), children: [
            if (_busy || snapshot.connectionState == ConnectionState.waiting) const LinearProgressIndicator(),
            if (snapshot.hasError) SettingInfoText(text: labels.desktopFileFailed),
            if (song != null) ...[
              SettingSectionHeader(label: song.track.title),
              SettingInfoText(text: song.path.isEmpty ? labels.desktopNoAudio : song.path),
              if (song.path.isNotEmpty && !_busy) SettingCard(children: [
                SettingNavTile(icon: Icons.folder_open_rounded, title: labels.desktopRevealTrack,
                    onTap: () => _execute(() async {
                      if (await LocalMusicService.windowsShell.invokeMethod<bool>('reveal', song.path) != true) {
                        throw StateError('File Explorer could not open the path');
                      }
                    })),
                const SettingDivider(),
                SettingNavTile(icon: Icons.drive_file_rename_outline_rounded, title: labels.desktopRenameFile,
                    onTap: () => _rename(song)),
              ]),
            ],
            const SizedBox(height: 16),
            if (eligible.isNotEmpty && !_busy) SettingCard(children: [
              SettingNavTile(icon: Icons.sell_outlined, title: labels.desktopEditTags(eligible.length),
                subtitle: labels.desktopFlacTags, onTap: () => _edit(eligible)),
            ]) else if (!_busy && snapshot.connectionState == ConnectionState.done && !snapshot.hasError)
              SettingInfoText(text: labels.desktopFlacTags),
          ]);
        },
      )),
    );
  }
}
