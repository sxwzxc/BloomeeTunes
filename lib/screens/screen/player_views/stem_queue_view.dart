import 'dart:async';

import 'package:Bloomee/core/adapters/track_adapter.dart';
import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/screens/widgets/stem_cache_actions.dart';
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/local_music_service.dart';
import 'package:Bloomee/services/stems/stem_exporter.dart';
import 'package:Bloomee/services/stems/stem_models.dart';
import 'package:Bloomee/services/stems/stem_service.dart';
import 'package:flutter/material.dart';
import 'package:rxdart/rxdart.dart';

import 'stem_playback_control.dart';

Future<void> openStemQueue(
    BuildContext context, BloomeeMusicPlayer player) async {
  final service = player.stemService;
  if (service == null) return;
  await Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => StemQueueView(player: player, service: service),
  ));
}

class StemQueueView extends StatefulWidget {
  final BloomeeMusicPlayer player;
  final StemService service;
  final Future<List<Track>> Function()? loadTracks;
  final Future<Map<String, Track>> Function(Iterable<String>)? findTracks;

  const StemQueueView({
    super.key,
    required this.player,
    required this.service,
    this.loadTracks,
    this.findTracks,
  });

  @override
  State<StemQueueView> createState() => _StemQueueViewState();
}

typedef _Result = ({StemBundle bundle, String? title, String subtitle});

class _StemQueueViewState extends State<StemQueueView> {
  late Future<List<_Result>> _results;
  late final StreamSubscription<void> _changes;
  bool _adding = false;
  bool _saving = false;

  StemService get _service => widget.service;

  @override
  void initState() {
    super.initState();
    _results = _readResults();
    _changes = _service.cacheChanges
        .debounceTime(const Duration(milliseconds: 80))
        .listen((_) {
      if (mounted) {
        setState(() {
          _results = _readResults();
        });
      }
    });
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    super.dispose();
  }

  Future<List<_Result>> _readResults() async {
    final bundles = await _service.cachedBundles();
    if (bundles.isEmpty) return [];
    final Map<String, Track> tracks;
    try {
      final find =
          widget.findTracks ?? TrackDAO(DBProvider.db).getTracksByMediaIds;
      tracks = await find(bundles.map((bundle) => bundle.trackId));
    } catch (_) {
      // Older results may have lost their library record. They remain usable.
      return [for (final bundle in bundles) _result(bundle, null)];
    }
    final results = [
      for (final bundle in bundles) _result(bundle, tracks[bundle.trackId]),
    ];
    results.sort((a, b) =>
        (a.title ?? '').toLowerCase().compareTo((b.title ?? '').toLowerCase()));
    return results;
  }

  _Result _result(StemBundle bundle, Track? track) => (
        bundle: bundle,
        title: [
          track?.title,
          bundle.trackTitle,
          IosMusicReference.fromMediaId(bundle.trackId)?.path.lastOrNull,
        ]
            .whereType<String>()
            .where((title) => title.trim().isNotEmpty)
            .firstOrNull,
        subtitle: track == null ? '' : _artists(track),
      );

  Future<void> _addTracks() async {
    if (_adding) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() => _adding = true);
    try {
      final load =
          widget.loadTracks ?? LocalMusicService.create().getLocalTracks;
      final library = await load();
      final cached = await _service.cachedBundles();
      if (!mounted) return;
      final state = _service.queueState.value;
      final excluded = {
        for (final bundle in cached) bundle.trackId,
        for (final item in [
          if (state.active != null) state.active!,
          ...state.waiting
        ])
          if (item.job.priority == StemPriority.manual) item.track.id,
      };
      final current = widget.player.currentTrackInfo;
      final byId = <String, Track>{
        for (final track in [
          ...?widget.player.queue.valueOrNull?.map(mediaItemToTrack),
          ...library,
          current,
        ])
          if (_service.supports(track) && !excluded.contains(track.id))
            track.id: track,
      };
      final sorted = byId.values.toList()
        ..sort((a, b) {
          final priority = (a.id == current.id ? 0 : 1)
              .compareTo(b.id == current.id ? 0 : 1);
          if (priority != 0) return priority;
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        });
      final selection = await Navigator.of(context).push<List<Track>>(
        MaterialPageRoute(builder: (_) => _TrackPicker(tracks: sorted)),
      );
      if (selection != null && selection.isNotEmpty) {
        await _service.requestBatch(selection, notice: _notice(l10n));
      }
    } catch (_) {
      if (mounted) SnackbarService.showMessage(l10n.stemQueueLoadError);
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _manageResult(_Result result, _ResultAction action) async {
    if (action == _ResultAction.delete) {
      await confirmStemCacheClear(context, widget.player,
          trackId: result.bundle.trackId);
      return;
    }
    if (_saving) return;
    final l10n = AppLocalizations.of(context)!;
    final vocals = action == _ResultAction.vocals;
    setState(() => _saving = true);
    try {
      await reportStemExport(
          context,
          const StemExporter().saveBundleAs(
            _service,
            result.bundle,
            vocals ? StemMode.vocals : StemMode.instrumental,
            title: result.title ?? l10n.stemQueueUnknownTrack,
            modeLabel: vocals ? l10n.stemModeVocals : l10n.stemModeInstrumental,
          ));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return DefaultTabController(
      length: 2,
      animationDuration:
          MediaQuery.disableAnimationsOf(context) ? Duration.zero : null,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.stemQueueTitle,
              maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: [
            IconButton(
              icon: const Icon(Icons.playlist_add_rounded),
              tooltip: l10n.stemQueueAdd,
              onPressed: _adding ? null : _addTracks,
            ),
          ],
          bottom: TabBar(tabs: [
            Tab(
                child: FittedBox(
                    fit: BoxFit.scaleDown, child: Text(l10n.stemQueueWaiting))),
            Tab(
                child: FittedBox(
                    fit: BoxFit.scaleDown, child: Text(l10n.stemQueueReady))),
          ]),
        ),
        body: SafeArea(
          top: false,
          child: Center(
              child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: TabBarView(children: [
              StreamBuilder<StemQueueState>(
                stream: _service.queueState,
                initialData: _service.queueState.value,
                builder: (context, snapshot) => _WaitingList(
                  state: snapshot.requireData,
                  service: _service,
                  onAdd: _adding ? null : _addTracks,
                ),
              ),
              _buildResults(l10n),
            ]),
          )),
        ),
      ),
    );
  }

  Widget _buildResults(AppLocalizations l10n) => FutureBuilder<List<_Result>>(
        future: _results,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
                child: TextButton.icon(
              onPressed: () => setState(() {
                _results = _readResults();
              }),
              icon: const Icon(Icons.refresh_rounded),
              label: Text(l10n.stemQueueLoadError),
            ));
          }
          final results = snapshot.data;
          if (results == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (results.isEmpty) return _Empty(l10n.stemQueueReadyEmpty);
          return ListView.separated(
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: results.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final result = results[index];
              return ListTile(
                leading: const Icon(Icons.graphic_eq_rounded),
                title: Text(result.title ?? l10n.stemQueueUnknownTrack),
                subtitle:
                    result.subtitle.isEmpty ? null : Text(result.subtitle),
                trailing: PopupMenuButton<_ResultAction>(
                  tooltip: MaterialLocalizations.of(context).moreButtonTooltip,
                  enabled: !_saving,
                  onSelected: (action) => _manageResult(result, action),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                        value: _ResultAction.vocals,
                        child: Text(l10n.stemExportVocals)),
                    PopupMenuItem(
                        value: _ResultAction.instrumental,
                        child: Text(l10n.stemExportInstrumental)),
                    PopupMenuItem(
                        value: _ResultAction.delete,
                        child: Text(l10n.stemClearTrack,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error))),
                  ],
                ),
              );
            },
          );
        },
      );
}

enum _ResultAction { vocals, instrumental, delete }

enum _WaitingAction { up, down, remove }

class _WaitingList extends StatelessWidget {
  final StemQueueState state;
  final StemService service;
  final VoidCallback? onAdd;

  const _WaitingList({required this.state, required this.service, this.onAdd});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final active = state.active;
    final current = state.currentTrackId;
    final waiting = state.waiting;
    if (active == null && waiting.isEmpty && state.retryable.isEmpty) {
      return _Empty(l10n.stemQueueWaitingEmpty,
          action: FilledButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.playlist_add_rounded),
            label: Text(l10n.stemQueueAdd),
          ));
    }
    final pinned = waiting.where((item) => item.track.id == current);
    final manual = waiting
        .where((item) =>
            item.track.id != current &&
            item.job.priority == StemPriority.manual)
        .toList();
    final automatic = waiting.where((item) =>
        item.track.id != current &&
        item.job.priority == StemPriority.lookahead);

    void move(int from, int to) {
      if (from == to ||
          from < 0 ||
          to < 0 ||
          from >= manual.length ||
          to >= manual.length) {
        return;
      }
      final others = [...manual];
      final item = others.removeAt(from);
      service.movePending(item.track.id,
          beforeTrackId: others.elementAtOrNull(to)?.track.id);
    }

    Widget waitingRow(StemQueueItem item, String status, {Widget? trailing}) =>
        ListTile(
          key: ValueKey(item.job.id),
          title: Text(item.track.title),
          subtitle: Text(status),
          trailing: trailing ??
              IconButton(
                icon: const Icon(Icons.close_rounded),
                tooltip: l10n.buttonCancel,
                onPressed: () => service.cancel(item.track.id),
              ),
        );

    return ReorderableListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 8),
      buildDefaultDragHandles: false,
      onReorderItem: move,
      header: Column(children: [
        if (active != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(active.track.title,
                      style: Theme.of(context).textTheme.titleMedium),
                  if (active.track.id == current) Text(l10n.stemQueueCurrent),
                  StemJobProgress(
                      job: active.job,
                      cancel: () => service.cancel(active.track.id)),
                  const Divider(height: 1),
                ]),
          ),
        for (final item in pinned) waitingRow(item, l10n.stemQueueCurrent),
      ]),
      footer: Column(children: [
        for (final item in automatic) waitingRow(item, l10n.stemAutoLookahead),
        for (final item in state.retryable)
          ListTile(
            title: Text(item.track.title),
            subtitle: Text(stemIssueLabel(l10n, item.job.issue)),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                icon: const Icon(Icons.refresh_rounded),
                tooltip: l10n.stemRetry,
                onPressed: () => service.request(
                    item.track, StemPriority.manual,
                    notice: _notice(l10n)),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded),
                tooltip: l10n.buttonCancel,
                onPressed: () => service.cancel(item.track.id),
              ),
            ]),
          ),
      ]),
      itemCount: manual.length,
      itemBuilder: (context, index) {
        final item = manual[index];
        return waitingRow(item, l10n.stemQueued,
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              PopupMenuButton<_WaitingAction>(
                tooltip: MaterialLocalizations.of(context).moreButtonTooltip,
                onSelected: (action) {
                  switch (action) {
                    case _WaitingAction.up:
                      move(index, index - 1);
                    case _WaitingAction.down:
                      move(index, index + 1);
                    case _WaitingAction.remove:
                      unawaited(service.cancel(item.track.id));
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                      value: _WaitingAction.up,
                      enabled: index > 0,
                      child: Text(l10n.stemQueueMoveUp)),
                  PopupMenuItem(
                      value: _WaitingAction.down,
                      enabled: index + 1 < manual.length,
                      child: Text(l10n.stemQueueMoveDown)),
                  PopupMenuItem(
                      value: _WaitingAction.remove,
                      child: Text(l10n.stemQueueRemove)),
                ],
              ),
              ReorderableDragStartListener(
                  index: index,
                  child: const SizedBox.square(
                    dimension: 48,
                    child: Icon(Icons.drag_handle_rounded),
                  )),
            ]));
      },
    );
  }
}

class _TrackPicker extends StatefulWidget {
  final List<Track> tracks;
  const _TrackPicker({required this.tracks});

  @override
  State<_TrackPicker> createState() => _TrackPickerState();
}

class _TrackPickerState extends State<_TrackPicker> {
  final _selected = <String, Track>{};
  String _needle = '';

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final visible = _needle.isEmpty
        ? widget.tracks
        : widget.tracks
            .where((track) => '${track.title} ${_artists(track)}'
                .toLowerCase()
                .contains(_needle))
            .toList();
    return Scaffold(
      appBar: AppBar(title: Text(l10n.stemQueueAdd)),
      body: SafeArea(
          top: false,
          child: Center(
              child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(children: [
              Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: TextField(
                    decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded),
                        labelText: l10n.searchHintLibrary),
                    textInputAction: TextInputAction.search,
                    onChanged: (value) =>
                        setState(() => _needle = value.trim().toLowerCase()),
                  )),
              Expanded(
                  child: visible.isEmpty
                      ? _Empty(l10n.emptyNoResults)
                      : ListView.builder(
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          itemCount: visible.length,
                          itemBuilder: (context, index) {
                            final track = visible[index];
                            final artists = _artists(track);
                            return CheckboxListTile(
                              title: Text(track.title),
                              subtitle: artists.isEmpty ? null : Text(artists),
                              value: _selected.containsKey(track.id),
                              onChanged: (value) => setState(() {
                                if (value == true) {
                                  _selected[track.id] = track;
                                } else {
                                  _selected.remove(track.id);
                                }
                              }),
                            );
                          },
                        )),
              Padding(
                  padding: const EdgeInsets.all(16),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      icon: const Icon(Icons.playlist_add_rounded),
                      onPressed: _selected.isEmpty
                          ? null
                          : () =>
                              Navigator.pop(context, _selected.values.toList()),
                      label: Text(l10n.stemQueueAddSelected(_selected.length),
                          textAlign: TextAlign.center),
                    ),
                  )),
            ]),
          ))),
    );
  }
}

class _Empty extends StatelessWidget {
  final String label;
  final Widget? action;
  const _Empty(this.label, {this.action});

  @override
  Widget build(BuildContext context) => Center(
          child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(label, textAlign: TextAlign.center),
          if (action case final child?) ...[const SizedBox(height: 16), child],
        ]),
      ));
}

String _artists(Track track) =>
    track.artists.map((artist) => artist.name).join(', ');

StemNotice _notice(AppLocalizations l10n) =>
    StemNotice(title: l10n.stemSeparate, cancel: l10n.buttonCancel);
