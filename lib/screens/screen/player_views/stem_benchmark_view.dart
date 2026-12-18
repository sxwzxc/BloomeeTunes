import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/db/mappers/media_item_mapper.dart';
import 'package:Bloomee/services/local_music_service.dart';
import 'package:Bloomee/services/stems/stem_benchmark.dart';
import 'package:Bloomee/services/stems/stem_models.dart';
import 'package:Bloomee/services/stems/stem_service.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import 'stem_playback_control.dart' show stemIssueLabel;

typedef StemBenchmarkPlaylist = ({
  String title,
  Future<List<Track>> Function() load
});

class StemBenchmarkView extends StatefulWidget {
  final StemService service;
  final bool Function() isPlaying;
  final Future<List<StemBenchmarkPlaylist>> Function()? loadPlaylists;

  const StemBenchmarkView(
      {super.key,
      required this.service,
      required this.isPlaying,
      this.loadPlaylists});

  @override
  State<StemBenchmarkView> createState() => _StemBenchmarkViewState();
}

class _StemBenchmarkViewState extends State<StemBenchmarkView> {
  final _selected = {StemBenchmarkMode.cpu2, StemBenchmarkMode.cpu4};
  Set<StemBenchmarkMode> _qnn = const {};
  List<StemBenchmarkMode> get _modes =>
      StemBenchmarkMode.forPlatform(ios: Platform.isIOS, qnn: _qnn);
  Track? _track;
  int _passes = 1;
  bool _running = false;
  bool _cancelling = false;
  bool _exporting = false;
  String? _error;
  StemBenchmarkProgress? _progress;
  StemBenchmarkReport? _report;

  @override
  void initState() {
    super.initState();
    _report = widget.service.lastBenchmarkReport;
    unawaited(StemBenchmark.qnnModes().then((modes) {
      if (mounted && modes.isNotEmpty) setState(() => _qnn = modes);
    }));
  }

  @override
  void dispose() {
    if (_running) unawaited(widget.service.cancelBenchmark());
    super.dispose();
  }

  Future<void> _pickTrack() async {
    final l10n = AppLocalizations.of(context)!;
    final result = await Navigator.of(context).push<Track>(MaterialPageRoute(
      builder: (_) => _PlaylistPicker(
        load: widget.loadPlaylists ?? () => _playlists(l10n),
        eligible: widget.service.supports,
      ),
    ));
    if (mounted && result != null) {
      setState(() {
        _track = result;
        _error = null;
      });
    }
  }

  Future<void> _start() async {
    final track = _track;
    if (_running || track == null || _selected.isEmpty) return;
    final ordered = _modes.where(_selected.contains).toSet();
    setState(() {
      _running = true;
      _progress = null;
      _error = null;
    });
    try {
      final report = await widget.service.runBenchmark(track,
          modes: ordered, passes: _passes, progress: (value) {
        if (mounted) setState(() => _progress = value);
      }, isPlaying: widget.isPlaying);
      if (mounted) setState(() => _report = report);
    } on StemBenchmarkFailure catch (failure) {
      if (mounted) setState(() => _error = failure.code);
    } finally {
      if (mounted) {
        setState(() {
          _running = false;
          _cancelling = false;
        });
      }
    }
  }

  void _cancel() {
    if (_cancelling) return;
    setState(() => _cancelling = true);
    unawaited(widget.service.cancelBenchmark());
  }

  Future<void> _export(_Export action, BuildContext origin) async {
    final report = _report;
    if (_exporting || report == null) return;
    final l10n = AppLocalizations.of(context)!;
    final bounds = origin.findRenderObject() as RenderBox?;
    final rect =
        bounds == null ? null : bounds.localToGlobal(Offset.zero) & bounds.size;
    setState(() => _exporting = true);
    try {
      final data = report.toJson();
      final name =
          'bloomee-stem-benchmark-${DateTime.now().toUtc().millisecondsSinceEpoch}.json';
      switch (action) {
        case _Export.copy:
          await Clipboard.setData(ClipboardData(text: data));
          if (mounted) _notice(l10n.stemBenchmarkCopied);
        case _Export.save:
          final target = await FilePicker.platform.saveFile(
              fileName: name,
              type: FileType.custom,
              allowedExtensions: const ['json'],
              bytes: Uint8List.fromList(utf8.encode(data)));
          if (mounted && target != null) _notice(l10n.stemBenchmarkSaved);
        case _Export.share:
          await SharePlus.instance.share(ShareParams(
            files: [
              XFile.fromData(Uint8List.fromList(utf8.encode(data)),
                  mimeType: 'application/json')
            ],
            fileNameOverrides: [name],
            sharePositionOrigin: rect,
          ));
      }
    } catch (_) {
      if (mounted) _notice(l10n.stemBenchmarkExportError);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _notice(String message) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final track = _track;
    final progress = _progress;
    final report = _report;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
          title: Text(l10n.stemBenchmarkTitle,
              maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: _Width(
          child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          ListTile(
            key: const ValueKey('stem-benchmark-track'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.library_music_outlined),
            title: Text(track?.title ?? l10n.stemBenchmarkChooseTrack,
                maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: track == null
                ? null
                : Text(_artists(track),
                    maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: _running ? null : _pickTrack,
          ),
          const Divider(),
          _Heading(l10n.stemBenchmarkModes),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final mode in _modes)
              FilterChip(
                key: ValueKey('stem-benchmark-${mode.name}'),
                label: Text(_modeLabel(l10n, mode)),
                selected: _selected.contains(mode),
                onSelected: _running
                    ? null
                    : (selected) => setState(() {
                          if (selected) {
                            _selected.add(mode);
                          } else {
                            _selected.remove(mode);
                          }
                        }),
              ),
          ]),
          _Heading(l10n.stemBenchmarkPasses),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: SegmentedButton<int>(
              segments: [
                for (final count in [1, 2, 3])
                  ButtonSegment(value: count, label: Text('$count'))
              ],
              selected: {_passes},
              showSelectedIcon: false,
              onSelectionChanged: _running
                  ? null
                  : (selection) => setState(() => _passes = selection.single),
            ),
          ),
          const SizedBox(height: 16),
          Align(
              alignment: AlignmentDirectional.centerStart,
              child: _running
                  ? OutlinedButton.icon(
                      onPressed: _cancelling ? null : _cancel,
                      icon: const Icon(Icons.stop_rounded),
                      label: Text(l10n.buttonCancel))
                  : FilledButton.icon(
                      key: const ValueKey('stem-benchmark-start'),
                      onPressed:
                          track == null || _selected.isEmpty || _exporting
                              ? null
                              : _start,
                      icon: const Icon(Icons.speed_rounded),
                      label: Text(l10n.stemBenchmarkStart))),
          if (_running) ...[
            const SizedBox(height: 12),
            Semantics(
                liveRegion: true,
                child: Text(_cancelling
                    ? l10n.stemCancelling
                    : [
                        if (progress?.mode case final mode?)
                          _modeLabel(l10n, mode),
                        if (progress?.mode != null)
                          l10n.stemBenchmarkPass(progress!.pass, _passes),
                        switch (progress?.phase) {
                          StemPhase.separating => l10n.stemSeparating,
                          StemPhase.encoding => l10n.stemEncoding,
                          _ => l10n.stemPreparing,
                        }
                      ].join(' \u00b7 '))),
            const SizedBox(height: 8),
            LinearProgressIndicator(
                value: _cancelling ? null : progress?.fraction),
          ],
          if (_error case final error?)
            Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_status(l10n, error),
                    style: TextStyle(color: theme.colorScheme.error))),
          if (report != null && !_running) ...[
            const SizedBox(height: 16),
            const Divider(),
            _Heading(l10n.stemBenchmarkReport),
            Text(_status(l10n, report.status),
                style: theme.textTheme.bodyMedium),
            for (final result in report.results) _ModeResult(result: result),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final action in _Export.values)
                Builder(
                    builder: (context) => OutlinedButton.icon(
                          onPressed: _exporting
                              ? null
                              : () => _export(action, context),
                          icon: Icon(switch (action) {
                            _Export.save => Icons.download_rounded,
                            _Export.share => Icons.share_outlined,
                            _Export.copy => Icons.copy_rounded,
                          }),
                          label: Text(switch (action) {
                            _Export.save => l10n.stemBenchmarkSave,
                            _Export.share => l10n.stemBenchmarkShare,
                            _Export.copy => l10n.stemBenchmarkCopy,
                          }),
                        )),
            ]),
          ],
        ],
      )),
    );
  }
}

enum _Export { save, share, copy }

class _Heading extends StatelessWidget {
  final String title;
  const _Heading(this.title);

  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: Semantics(
          header: true,
          child: Text(title, style: Theme.of(context).textTheme.titleMedium)));
}

class _ModeResult extends StatelessWidget {
  final StemBenchmarkResult result;
  const _ModeResult({required this.result});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final samples = result.samples;
    final placements = samples.firstOrNull?['firstWindowExecution'] as Map?;
    final hasRequestedPlacement = placements == null || placements.isEmpty
        ? null
        : placements.keys.any((key) => key != 'CPUExecutionProvider');
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(_modeLabel(l10n, result.mode)),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (result.status != 'ok') Text(_status(l10n, result.status)),
        if (!result.mode.isCpu && samples.isNotEmpty)
          Text(switch (hasRequestedPlacement) {
            true => placements!.keys.join(' + '),
            false => l10n.stemBenchmarkCpuOnly,
            null => l10n.stemBenchmarkPlacementUnknown,
          }),
        for (final sample in samples)
          Text(l10n.stemBenchmarkTiming(
              sample['reusedSession'] == true
                  ? l10n.stemBenchmarkReusedSession
                  : l10n.stemBenchmarkNewSession,
              ((sample['nativeElapsedUs'] as int) / 1000000).toStringAsFixed(2),
              (sample['realTimeFactor'] as num).toStringAsFixed(3))),
      ]),
    );
  }
}

String _modeLabel(AppLocalizations l10n, StemBenchmarkMode mode) =>
    switch (mode) {
      StemBenchmarkMode.webGpu => 'WebGPU (Vulkan)',
      StemBenchmarkMode.qnnGpu => 'QNN (Adreno GPU)',
      StemBenchmarkMode.qnnHtp => 'QNN (Hexagon HTP)',
      StemBenchmarkMode.coreMlAll => l10n.stemBenchmarkCoreMlAuto,
      StemBenchmarkMode.coreMlGpu => 'Core ML (CPU + GPU)',
      StemBenchmarkMode.coreMlAne => 'Core ML (CPU + ANE)',
      _ =>
        l10n.stemBenchmarkThreads(mode.isCpu ? 'CPU' : 'XNNPACK', mode.threads),
    };

String _status(AppLocalizations l10n, String status) => switch (status) {
      'completed' || 'ok' => l10n.stemBenchmarkCompleted,
      'partial' || 'incomplete' => l10n.stemBenchmarkPartial,
      'busy' => l10n.stemBenchmarkBusy,
      'backend' => l10n.stemBenchmarkBackendError,
      'unavailable' => l10n.stemBenchmarkUnavailable,
      'cancelled' => l10n.stemCancelled,
      _ => stemIssueLabel(
          l10n, StemIssue.values.where((e) => e.name == status).firstOrNull),
    };

Future<List<StemBenchmarkPlaylist>> _playlists(AppLocalizations l10n) async {
  final dao = PlaylistDAO(DBProvider.db, TrackDAO(DBProvider.db));
  return [
    (
      title: l10n.localMusicTitle,
      load: LocalMusicService.create().getLocalTracks
    ),
    for (final playlist in await dao.getAllPlaylists())
      if (!playlist.name.startsWith('_') && playlist.name != 'recently_played')
        (
          title: playlist.name,
          load: () async => (await dao.getPlaylistTracks(playlist.id))
              .map(trackDBToTrack)
              .toList()
        ),
  ];
}

class _Width extends StatelessWidget {
  final Widget child;
  const _Width({required this.child});

  @override
  Widget build(BuildContext context) => SafeArea(
      top: false,
      child: Center(
          child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720), child: child)));
}

class _PlaylistPicker extends StatefulWidget {
  final Future<List<StemBenchmarkPlaylist>> Function() load;
  final bool Function(Track) eligible;
  const _PlaylistPicker({required this.load, required this.eligible});

  @override
  State<_PlaylistPicker> createState() => _PlaylistPickerState();
}

class _PlaylistPickerState extends State<_PlaylistPicker> {
  late Future<List<StemBenchmarkPlaylist>> _lists = widget.load();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.stemBenchmarkChooseTrack)),
      body: _Width(
          child: FutureBuilder(
              future: _lists,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return _LoadError(
                      retry: () => setState(() => _lists = widget.load()));
                }
                final data = snapshot.data;
                if (data == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (data.isEmpty) {
                  return Center(child: Text(l10n.emptyNoResults));
                }
                return ListView.builder(
                    itemCount: data.length,
                    itemBuilder: (context, index) {
                      final list = data[index];
                      return ListTile(
                          leading: const Icon(Icons.queue_music_rounded),
                          title: Text(list.title),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () async {
                            final track = await Navigator.of(context)
                                .push<Track>(MaterialPageRoute(
                                    builder: (_) => _SongPicker(
                                        list: list,
                                        eligible: widget.eligible)));
                            if (context.mounted && track != null) {
                              Navigator.pop(context, track);
                            }
                          });
                    });
              })),
    );
  }
}

class _SongPicker extends StatefulWidget {
  final StemBenchmarkPlaylist list;
  final bool Function(Track) eligible;
  const _SongPicker({required this.list, required this.eligible});

  @override
  State<_SongPicker> createState() => _SongPickerState();
}

class _SongPickerState extends State<_SongPicker> {
  late Future<List<Track>> _songs = _load();
  String _query = '';

  Future<List<Track>> _load() async =>
      (await widget.list.load()).where(widget.eligible).toList();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(
          title: Text(widget.list.title,
              maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: _Width(
          child: FutureBuilder(
              future: _songs,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return _LoadError(
                      retry: () => setState(() => _songs = _load()));
                }
                final songs = snapshot.data;
                if (songs == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (songs.isEmpty) {
                  return Padding(
                      padding: const EdgeInsets.all(16),
                      child: Center(
                          child: Text(l10n.stemBenchmarkNoTracks,
                              textAlign: TextAlign.center)));
                }
                final visible = _query.isEmpty
                    ? songs
                    : songs
                        .where((track) => '${track.title} ${_artists(track)}'
                            .toLowerCase()
                            .contains(_query))
                        .toList();
                return Column(children: [
                  Padding(
                      padding: const EdgeInsets.all(12),
                      child: TextField(
                          decoration: InputDecoration(
                              labelText: l10n.searchHintLibrary,
                              prefixIcon: const Icon(Icons.search_rounded)),
                          onChanged: (query) => setState(
                              () => _query = query.trim().toLowerCase()))),
                  Expanded(
                      child: visible.isEmpty
                          ? Center(child: Text(l10n.emptyNoResults))
                          : ListView.builder(
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              itemCount: visible.length,
                              itemBuilder: (context, index) {
                                final track = visible[index];
                                return ListTile(
                                    title: Text(track.title),
                                    subtitle: _artists(track).isEmpty
                                        ? null
                                        : Text(_artists(track)),
                                    onTap: () => Navigator.pop(context, track));
                              })),
                ]);
              })),
    );
  }
}

class _LoadError extends StatelessWidget {
  final VoidCallback retry;
  const _LoadError({required this.retry});

  @override
  Widget build(BuildContext context) => Center(
      child: Padding(
          padding: const EdgeInsets.all(16),
          child: TextButton.icon(
              onPressed: retry,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(AppLocalizations.of(context)!.stemQueueLoadError,
                  textAlign: TextAlign.center))));
}

String _artists(Track track) =>
    track.artists.map((artist) => artist.name).join(', ');
