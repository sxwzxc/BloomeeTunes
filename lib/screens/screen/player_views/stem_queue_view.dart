import 'dart:async';
import 'dart:math' as math;

import 'package:Bloomee/core/adapters/track_adapter.dart';
import 'package:Bloomee/routes/direct_back_route.dart';
import 'package:Bloomee/screens/widgets/interaction_motion.dart';
import 'package:Bloomee/screens/widgets/reorder_motion_proxy.dart';
import 'package:Bloomee/core/models/exported.dart'
    show Artwork, ImageLayout, Track;
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/desktop_labels.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/screens/widgets/stem_cache_actions.dart';
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:Bloomee/services/player/player_engine.dart' show EngineFailure;
import 'package:Bloomee/services/stems/stem_exporter.dart';
import 'package:Bloomee/services/stems/stem_library.dart';
import 'package:Bloomee/services/stems/stem_models.dart';
import 'package:Bloomee/services/stems/stem_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:rxdart/rxdart.dart';

import 'stem_playback_control.dart';
import 'stem_track_tile.dart';

Future<void> openStemQueue(
    BuildContext context, BloomeeMusicPlayer player) async {
  final service = player.stemService;
  if (service == null) return;
  await Navigator.of(context).push(DirectBackRoute<void>(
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

typedef _Result = ({
  StemBundle bundle,
  Track? track,
  String? title,
  String subtitle,
  Artwork? artwork,
});

class _StemQueueViewState extends State<StemQueueView> {
  late Future<List<_Result>> _results;
  late final StreamSubscription<void> _changes;
  bool _adding = false;
  bool _saving = false;
  bool _startingPlayback = false;
  bool _clearingResults = false;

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
      final find = widget.findTracks ?? StemLibrary.findTracks;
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
        track: track,
        title: [
          track?.title,
          bundle.trackTitle,
          IosMusicReference.fromMediaId(bundle.trackId)?.path.lastOrNull,
        ]
            .whereType<String>()
            .where((title) => title.trim().isNotEmpty)
            .firstOrNull,
        subtitle: track == null ? '' : _artists(track),
        artwork: track?.thumbnail,
      );

  Future<void> _playResult(_Result result, StemMode mode) async {
    if (_startingPlayback || _clearingResults) return;
    final l10n = AppLocalizations.of(context)!;
    final track = result.track ??
        Track(
          id: result.bundle.trackId,
          title: result.title ?? l10n.stemQueueUnknownTrack,
          artists: const [],
          thumbnail: const Artwork(url: '', layout: ImageLayout.square),
          isExplicit: false,
        );
    setState(() => _startingPlayback = true);
    try {
      final played = await widget.player.playStemResult(
          track, result.bundle, mode,
          queueTitle: l10n.stemQueueReady);
      if (mounted && played is EngineFailure) {
        SnackbarService.showMessage(mode == StemMode.original
            ? l10n.stemSourceError
            : l10n.stemSwitchError);
      }
    } finally {
      if (mounted) setState(() => _startingPlayback = false);
    }
  }

  Future<void> _addTracks() async {
    if (_adding) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() => _adding = true);
    try {
      final load = widget.loadTracks ?? StemLibrary.localTracks;
      if ((await _service.inferenceModes()).isEmpty) {
        if (mounted) SnackbarService.showMessage(l10n.stemUnavailableDevice);
        return;
      }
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
        DirectBackRoute(builder: (_) => _TrackPicker(tracks: sorted)),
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

  Future<void> _exportBatch(List<_Result> results, StemMode mode) async {
    if (_saving || _clearingResults || results.isEmpty) return;
    final labels = AppLocalizations.of(context)!;
    setState(() => _saving = true);
    try {
      final result = await const StemExporter().saveWindowsBatch(
          _service,
          [
            for (final row in results)
              (
                bundle: row.bundle,
                title: row.title ?? labels.stemQueueUnknownTrack
              ),
          ],
          mode,
          modeLabel: mode == StemMode.vocals
              ? labels.stemModeVocals
              : labels.stemModeInstrumental);
      if (mounted && result != null)
        SnackbarService.showMessage(
            labels.desktopStemExported(result.saved, result.failed));
    } catch (_) {
      if (mounted) SnackbarService.showMessage(labels.desktopFileFailed);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _manageResult(_Result result, _ResultAction action) async {
    if (_clearingResults) return;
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

  Future<void> _clearResults() async {
    if (_clearingResults || _saving || _startingPlayback) return;
    setState(() => _clearingResults = true);
    try {
      await confirmStemCacheClear(context, widget.player, cancelJobs: false);
    } finally {
      if (mounted) setState(() => _clearingResults = false);
    }
  }

  Widget _clearResultsAction(AppLocalizations l10n) => Builder(
        builder: (context) {
          final tabs = DefaultTabController.of(context);
          return ListenableBuilder(
            listenable: tabs,
            builder: (context, _) {
              if (tabs.index != 1) return const SizedBox.shrink();
              return FutureBuilder<List<_Result>>(
                future: _results,
                builder: (context, snapshot) {
                  final enabled =
                      snapshot.connectionState == ConnectionState.done &&
                          snapshot.data?.isNotEmpty == true &&
                          !_clearingResults &&
                          !_saving &&
                          !_startingPlayback;
                  return IconButton(
                    icon: const Icon(Icons.delete_sweep_rounded),
                    tooltip: l10n.stemQueueDeleteAll,
                    style: IconButton.styleFrom(
                      foregroundColor: AppTheme.colorsOf(context).error,
                      fixedSize: const Size.square(48),
                      visualDensity: VisualDensity.standard,
                      animationDuration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : null,
                    ),
                    onPressed: enabled ? _clearResults : null,
                  );
                },
              );
            },
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return DefaultTabController(
      length: 2,
      animationDuration:
          MediaQuery.disableAnimationsOf(context) ? Duration.zero : null,
      child: Scaffold(
        backgroundColor: AppTheme.colorsOf(context).surface,
        appBar: _queueAppBar(
          context,
          l10n.stemQueueTitle,
          actions: [
            IconButton(
              icon: _adding && !MediaQuery.disableAnimationsOf(context)
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.playlist_add_rounded),
              tooltip: l10n.stemQueueAdd,
              onPressed: _adding ? null : _addTracks,
            ),
            _clearResultsAction(l10n),
          ],
        ),
        body: _queueBody(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _QueueTabs(
                  waiting: l10n.stemQueueWaiting, ready: l10n.stemQueueReady),
              Expanded(
                child: MotionBoundary(
                    horizontal: true,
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
                    ])),
              ),
            ],
          ),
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
          if (results.isEmpty) {
            return _Empty(Icons.graphic_eq_rounded, l10n.stemQueueReadyEmpty);
          }
          final windows = Theme.of(context).platform == TargetPlatform.windows;
          return ListView.separated(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.only(top: 12, bottom: 24),
            itemCount: results.length + (windows ? 1 : 0),
            separatorBuilder: (_, __) => const SettingDivider(),
            itemBuilder: (context, index) {
              if (windows && index == 0) {
                return ListTile(
                  leading: const Icon(Icons.download_rounded),
                  title: Text(l10n.desktopStemExportBatch),
                  trailing: PopupMenuButton<StemMode>(
                    enabled: !_saving && !_clearingResults,
                    onSelected: (mode) => _exportBatch(results, mode),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                          value: StemMode.vocals,
                          child: Text(l10n.stemExportVocals)),
                      PopupMenuItem(
                          value: StemMode.instrumental,
                          child: Text(l10n.stemExportInstrumental)),
                    ],
                  ),
                );
              }
              final result = results[index - (windows ? 1 : 0)];
              return StemTrackTile(
                key: ValueKey(result.bundle.trackId),
                title: result.title ?? l10n.stemQueueUnknownTrack,
                subtitle: result.subtitle,
                artwork: result.artwork,
                fallbackIcon: Icons.graphic_eq_rounded,
                onTap: _startingPlayback || _clearingResults
                    ? null
                    : () => _playResult(result, StemMode.original),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                    icon: const Icon(Icons.mic_none_rounded, size: 22),
                    tooltip: l10n.stemModeVocals,
                    constraints:
                        const BoxConstraints.tightFor(width: 48, height: 48),
                    visualDensity: VisualDensity.standard,
                    onPressed: _startingPlayback || _clearingResults
                        ? null
                        : () => _playResult(result, StemMode.vocals),
                  ),
                  IconButton(
                    icon: const Icon(Icons.piano_rounded, size: 22),
                    tooltip: l10n.stemModeInstrumental,
                    constraints:
                        const BoxConstraints.tightFor(width: 48, height: 48),
                    visualDensity: VisualDensity.standard,
                    onPressed: _startingPlayback || _clearingResults
                        ? null
                        : () => _playResult(result, StemMode.instrumental),
                  ),
                  PopupMenuButton<_ResultAction>(
                    icon: const Icon(Icons.more_horiz_rounded),
                    tooltip:
                        MaterialLocalizations.of(context).moreButtonTooltip,
                    enabled: !_saving && !_clearingResults,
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
                ]),
              );
            },
          );
        },
      );
}

enum _ResultAction { vocals, instrumental, delete }

enum _WaitingAction { up, down, remove }

class _WaitingList extends StatefulWidget {
  final StemQueueState state;
  final StemService service;
  final VoidCallback? onAdd;

  const _WaitingList({required this.state, required this.service, this.onAdd});

  @override
  State<_WaitingList> createState() => _WaitingListState();
}

class _WaitingListState extends State<_WaitingList> {
  final _drag = ReorderSnapshot<String>();
  StemQueueState get state => widget.state;
  StemService get service => widget.service;

  Iterable<String> _order(StemQueueState state) => state.waiting
      .where((item) =>
          item.track.id != state.currentTrackId &&
          item.job.priority == StemPriority.manual)
      .map((item) => item.job.id);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final active = state.active;
    final current = state.currentTrackId;
    final waiting = state.waiting;
    if (active == null && waiting.isEmpty && state.retryable.isEmpty) {
      return _Empty(
        Icons.playlist_play_rounded,
        l10n.stemQueueWaitingEmpty,
        action: FilledButton.icon(
          style: _queueActionStyle,
          onPressed: widget.onAdd,
          icon: const Icon(Icons.playlist_add_rounded),
          label: Text(l10n.stemQueueAdd),
        ),
      );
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

    void move(int from, int to, {bool drag = false}) {
      final live = service.queueState.value;
      if (drag
          ? !_drag.accept(from, _order(live))
          : !listEquals(_order(state).toList(), _order(live).toList())) return;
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

    Widget waitingRow(StemQueueItem item, String status,
            {bool selected = false, Widget? trailing}) =>
        StemTrackTile(
          key: ValueKey(item.job.id),
          title: item.track.title,
          subtitle: _withStatus(item.track, status),
          artwork: item.track.thumbnail,
          selected: selected,
          trailing: trailing ??
              IconButton(
                icon: const Icon(Icons.close_rounded),
                tooltip: l10n.buttonCancel,
                onPressed: () => service.cancel(item.track.id),
              ),
        );

    return ReorderableListView.builder(
      proxyDecorator: reorderMotionProxy,
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.only(top: 12, bottom: 24),
      buildDefaultDragHandles: false,
      onReorderStart: (index) => _drag.begin(index, _order(state)),
      onReorderItem: (from, to) => move(from, to, drag: true),
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (active != null) ...[
            SettingCard(children: [
              StemTrackTile(
                title: active.track.title,
                subtitle: active.track.id == current
                    ? _withStatus(active.track, l10n.stemQueueCurrent)
                    : _artists(active.track),
                artwork: active.track.thumbnail,
                fallbackIcon: Icons.graphic_eq_rounded,
              ),
              const SettingDivider(),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 12),
                child: StemJobProgress(
                  job: active.job,
                  cancel: () => unawaited(service.cancel(active.track.id)),
                ),
              ),
            ]),
            const SizedBox(height: 12),
          ],
          for (final item in pinned)
            waitingRow(item, l10n.stemQueueCurrent, selected: true),
        ],
      ),
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final item in automatic)
            waitingRow(item, l10n.stemAutoLookahead),
          if (state.retryable.isNotEmpty) ...[
            if (active != null || waiting.isNotEmpty)
              const SizedBox(height: 16),
            SettingSectionHeader(label: l10n.stemRetry),
            for (final item in state.retryable)
              waitingRow(item, stemIssueLabel(l10n, item.job.issue),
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
                  ])),
          ],
        ],
      ),
      itemCount: manual.length,
      itemBuilder: (context, index) {
        final item = manual[index];
        return waitingRow(item, l10n.stemQueued,
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              PopupMenuButton<_WaitingAction>(
                icon: const Icon(Icons.more_horiz_rounded),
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
                  child: ExcludeSemantics(
                    child: SizedBox.square(
                      dimension: 48,
                      child: Icon(Icons.drag_handle_rounded,
                          color: AppTheme.colorsOf(context)
                              .onSurfaceVariant
                              .withValues(alpha: 0.48)),
                    ),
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
    final searchBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(
          color: AppTheme.colorsOf(context)
              .onSurfaceVariant
              .withValues(alpha: 0.12)),
    );
    return Scaffold(
      backgroundColor: AppTheme.colorsOf(context).surface,
      appBar: _queueAppBar(context, l10n.stemQueueAdd),
      body: _queueBody(Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: TextField(
              style:
                  TextStyle(color: AppTheme.colorsOf(context).onSurfaceVariant),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                prefixIconColor: AppTheme.colorsOf(context)
                    .onSurfaceVariant
                    .withValues(alpha: 0.68),
                labelText: l10n.searchHintLibrary,
                labelStyle: TextStyle(
                  color: AppTheme.colorsOf(context).onSurfaceVariant,
                ),
                filled: true,
                fillColor: AppTheme.colorsOf(context)
                    .onSurfaceVariant
                    .withValues(alpha: 0.04),
                enabledBorder: searchBorder,
                focusedBorder: searchBorder.copyWith(
                  borderSide:
                      BorderSide(color: AppTheme.colorsOf(context).primary),
                ),
              ),
              textInputAction: TextInputAction.search,
              onChanged: (value) =>
                  setState(() => _needle = value.trim().toLowerCase()),
            ),
          ),
          Expanded(
            child: visible.isEmpty
                ? _Empty(Icons.search_rounded, l10n.emptyNoResults)
                : ListView.separated(
                    physics: const BouncingScrollPhysics(),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: visible.length,
                    separatorBuilder: (_, __) => const SettingDivider(),
                    itemBuilder: (context, index) {
                      final track = visible[index];
                      final artists = _artists(track);
                      return CheckboxListTile(
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 8),
                        secondary: StemTrackArtwork(artwork: track.thumbnail),
                        activeColor: AppTheme.colorsOf(context).primary,
                        title: Text(track.title,
                            style: AppTheme.secondoryTextStyleMedium.copyWith(
                                color: AppTheme.colorsOf(context)
                                    .onSurfaceVariant)),
                        subtitle: artists.isEmpty
                            ? null
                            : Text(artists,
                                style: TextStyle(
                                  color: AppTheme.colorsOf(context)
                                      .onSurfaceVariant,
                                )),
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
                  ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: FilledButton.icon(
              style: _queueActionStyle,
              icon: const Icon(Icons.playlist_add_rounded),
              onPressed: _selected.isEmpty
                  ? null
                  : () => Navigator.pop(context, _selected.values.toList()),
              label: Text(l10n.stemQueueAddSelected(_selected.length),
                  textAlign: TextAlign.center),
            ),
          ),
        ],
      )),
    );
  }
}

class _Empty extends StatelessWidget {
  final IconData icon;
  final String label;
  final Widget? action;
  const _Empty(this.icon, this.label, {this.action});

  @override
  Widget build(BuildContext context) => Center(
          child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ExcludeSemantics(child: SettingIconBox(icon: icon)),
          const SizedBox(height: 12),
          Text(label,
              textAlign: TextAlign.center,
              style: AppTheme.secondoryTextStyle.copyWith(
                fontSize: 15,
                color: AppTheme.colorsOf(context).onSurfaceVariant,
              )),
          if (action case final child?) ...[const SizedBox(height: 16), child],
        ]),
      ));
}

class _QueueTabs extends StatelessWidget {
  final String waiting;
  final String ready;

  const _QueueTabs({required this.waiting, required this.ready});

  @override
  Widget build(BuildContext context) {
    final height =
        math.max(48.0, MediaQuery.textScalerOf(context).scale(14) * 2 + 12);
    final style = AppTheme.secondoryTextStyleMedium.copyWith(
      fontSize: 14,
      letterSpacing: 0,
    );
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color:
            AppTheme.colorsOf(context).onSurfaceVariant.withValues(alpha: 0.03),
        border: Border.all(
            color: AppTheme.colorsOf(context)
                .onSurfaceVariant
                .withValues(alpha: 0.08)),
      ),
      child: TabBar(
        dividerHeight: 0,
        indicatorSize: TabBarIndicatorSize.tab,
        indicator: BoxDecoration(
          color: AppTheme.colorsOf(context).primary.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
              color:
                  AppTheme.colorsOf(context).primary.withValues(alpha: 0.35)),
        ),
        labelColor: AppTheme.colorsOf(context).onSurfaceVariant,
        unselectedLabelColor:
            AppTheme.colorsOf(context).onSurfaceVariant.withValues(alpha: 0.68),
        labelStyle: style,
        unselectedLabelStyle: style.copyWith(fontWeight: FontWeight.w500),
        labelPadding: const EdgeInsets.symmetric(horizontal: 8),
        splashBorderRadius: BorderRadius.circular(10),
        tabs: [
          for (final label in [waiting, ready])
            Tab(
              height: height,
              child: Text(label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis),
            ),
        ],
      ),
    );
  }
}

AppBar _queueAppBar(BuildContext context, String title,
        {List<Widget>? actions}) =>
    AppBar(
      backgroundColor: AppTheme.colorsOf(context).surface,
      foregroundColor: AppTheme.colorsOf(context).onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      leadingWidth: 64,
      actionsPadding: const EdgeInsetsDirectional.only(end: 12),
      toolbarHeight: math.max(
          kToolbarHeight, MediaQuery.textScalerOf(context).scale(22) + 20),
      titleTextStyle: AppTheme.secondoryTextStyleMedium.copyWith(
        color: AppTheme.colorsOf(context).onSurface,
        fontSize: 22,
        letterSpacing: 0,
      ),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      actions: actions,
    );

Widget _queueBody(Widget child) => SafeArea(
      top: false,
      minimum: const EdgeInsets.symmetric(horizontal: 20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kSettingsContentMaxWidth),
          child: child,
        ),
      ),
    );

final _queueActionStyle = FilledButton.styleFrom(
  minimumSize: const Size.square(48),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
);

String _artists(Track track) =>
    track.artists.map((artist) => artist.name).join(', ');

String _withStatus(Track track, String status) {
  final artists = _artists(track);
  return artists.isEmpty ? status : '$artists \u00b7 $status';
}

StemNotice _notice(AppLocalizations l10n) =>
    StemNotice(title: l10n.stemSeparate, cancel: l10n.buttonCancel);
