import 'dart:async';

import 'package:Bloomee/blocs/local_music/cubit/local_music_cubit.dart';
import 'package:Bloomee/routes/direct_back_route.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/desktop_labels.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/services/library_tools/library_catalog.dart';
import 'package:Bloomee/services/library_tools/library_query.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'file_tools.dart';

class MusicTools extends StatefulWidget {
  const MusicTools({super.key});

  @override
  State<MusicTools> createState() => _MusicToolsState();
}

class _MusicToolsState extends State<MusicTools> {
  final _search = TextEditingController();
  final _store = SmartLists.local();
  final _selected = <String>{};
  List<LibrarySong> _songs = const [];
  List<LibrarySong> _results = const [];
  Map<String, LibraryQuery> _lists = {};
  LibraryQuery _query = const LibraryQuery();
  LibraryMatches? _summary;
  StreamSubscription<LocalMusicState>? _library;
  Timer? _debounce;
  int _read = 0;
  int _match = 0;
  int _duplicateRequest = 0;
  bool _reading = true;
  bool _failed = false;
  bool _tags = false;
  bool _findingDuplicates = false;

  @override
  void initState() {
    super.initState();
    _library = context.read<LocalMusicCubit>().stream.listen((state) {
      if (state is LocalMusicLoaded) unawaited(_load());
    });
    unawaited(_load());
    unawaited(_store.read().then((lists) {
      if (mounted) setState(() => _lists = lists);
    }).catchError((Object error) { debugPrint('Could not load smart lists: $error'); }));
  }

  Future<void> _load() async {
    final request = ++_read;
    ++_match;
    setState(() { _reading = true; _failed = false; });
    try {
      final songs = await context.read<LocalMusicCubit>().desktopSongs(readTags: _tags);
      if (!mounted || request != _read) return;
      _songs = songs;
      _selected.retainAll(songs.map((song) => song.track.id));
      await _refresh();
    } catch (error) {
      debugPrint('Could not read the desktop catalog: $error');
      if (mounted && request == _read) setState(() => _failed = true);
    } finally {
      if (mounted && request == _read) setState(() => _reading = false);
    }
  }

  Future<void> _refresh() async {
    final request = ++_match;
    final songs = _songs;
    try {
      final result = await LibraryCatalog.match(songs, _query);
      if (!mounted || request != _match) return;
      setState(() {
        _results = [for (final position in result.positions) songs[position]];
        _summary = result;
      });
    } catch (error) {
      if (mounted && request == _match) setState(() => _failed = true);
    }
  }

  void _setQuery(LibraryQuery query, {bool debounce = false}) {
    ++_match;
    setState(() => _query = query);
    _debounce?.cancel();
    if (debounce) {
      _debounce = Timer(const Duration(milliseconds: 200), () => unawaited(_refresh()));
    } else {
      unawaited(_refresh());
    }
  }

  Future<void> _choose(LibraryFacet facet) async {
    if (!_tags && (facet == LibraryFacet.genre || facet == LibraryFacet.year)) {
      _tags = true;
      await _load();
    }
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    final choice = await showDialog<({String? value})>(context: context,
        builder: (_) => _FacetPicker(title: l10n.desktopLibraryField(facet.name),
          choices: LibraryCatalog.choices(_songs, facet), tree: facet == LibraryFacet.folder));
    if (mounted && choice != null) _setQuery(_query.choose(facet, choice.value));
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context)!;
    var name = '';
    final selected = await showDialog<String>(context: context, builder: (dialog) => AlertDialog(
      title: Text(l10n.desktopSaveSmartList),
      content: TextField(autofocus: true, maxLength: 80, onChanged: (text) => name = text.trim()),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog), child: Text(MaterialLocalizations.of(dialog).cancelButtonLabel)),
        FilledButton(onPressed: () => Navigator.pop(dialog, name), child: Text(MaterialLocalizations.of(dialog).saveButtonLabel)),
      ],
    ));
    if (!mounted || selected == null || selected.isEmpty) return;
    final lists = {..._lists};
    var unique = selected;
    for (var i = 2; lists.keys.any((item) => item.toLowerCase() == unique.toLowerCase()); i++) {
      unique = '$selected ($i)';
    }
    lists[unique] = _query;
    await _writeLists(lists);
  }

  Future<void> _writeLists(Map<String, LibraryQuery> updated) async {
    try {
      await _store.write(updated);
      if (mounted) setState(() => _lists = updated);
    } catch (_) {
      if (mounted) SnackbarService.showMessage(AppLocalizations.of(context)!.desktopFileFailed);
    }
  }

  Future<void> _showLists() async {
    final l10n = AppLocalizations.of(context)!;
    final action = await showDialog<({String name, bool remove})>(context: context, builder: (dialog) => AlertDialog(
      title: Text(l10n.desktopSmartLists),
      content: SizedBox(width: 450, height: MediaQuery.sizeOf(dialog).height * .42,
        child: ListView(children: [
        for (final name in _lists.keys) ListTile(title: Text(name),
          onTap: () => Navigator.pop(dialog, (name: name, remove: false)),
          trailing: IconButton(tooltip: l10n.playlistDelete, icon: const Icon(Icons.delete_outline_rounded),
            onPressed: () => Navigator.pop(dialog, (name: name, remove: true)))),
      ])),
    ));
    if (!mounted || action == null) return;
    if (action.remove) {
      await _writeLists({..._lists}..remove(action.name));
      return;
    }
    final query = _lists[action.name];
    if (query != null) {
      _search.text = query.text;
      _setQuery(query);
      if (!_tags && (query.filters.containsKey(LibraryFacet.genre) || query.filters.containsKey(LibraryFacet.year))) {
        _tags = true;
        await _load();
      }
    }
  }

  Future<void> _duplicates() async {
    if (_findingDuplicates) {
      ++_duplicateRequest;
      setState(() => _findingDuplicates = false);
      return;
    }
    final request = ++_duplicateRequest;
    setState(() => _findingDuplicates = true);
    final l10n = AppLocalizations.of(context)!;
    try {
      final groups = await LibraryCatalog.duplicates(_results,
          cancelled: () => !mounted || request != _duplicateRequest);
      if (!mounted || request != _duplicateRequest) return;
      await showDialog<void>(context: context, builder: (dialog) => AlertDialog(
        title: Text(l10n.desktopDuplicates),
        content: groups.isEmpty ? Text(l10n.emptyNoResults) : SizedBox(width: 520,
          height: MediaQuery.sizeOf(dialog).height * .42,
          child: ListView.builder(itemCount: groups.length,
            itemBuilder: (context, index) => ListTile(
              title: Text(groups[index].first.track.title),
              subtitle: Text(groups[index].map((song) => song.path).join('\n')),
            )),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(dialog),
          child: Text(MaterialLocalizations.of(dialog).closeButtonLabel))],
      ));
    } finally {
      if (mounted && request == _duplicateRequest) setState(() => _findingDuplicates = false);
    }
  }

  List<Track> get _activeTracks => [for (final song in _results)
    if (_selected.isEmpty || _selected.contains(song.track.id)) song.track];

  Future<void> _play({required bool enqueue}) async {
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    final labels = AppLocalizations.of(context)!;
    final tracks = _activeTracks;
    if (tracks.isEmpty) return;
    final playlist = Playlist(tracks: tracks, title: labels.desktopMusicTools);
    if (enqueue) {
      await player.addPlaylistToQueue(playlist);
      if (mounted) SnackbarService.showMessage(labels.snackbarPlaylistAddedToQueue(playlist.title));
    } else {
      await player.loadPlaylist(playlist, doPlay: true);
    }
  }

  @override
  void dispose() {
    _library?.cancel();
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final selectedInResults = _results.where((song) => _selected.contains(song.track.id)).length;
    final hasTracks = _results.isNotEmpty && (_selected.isEmpty || selectedInResults > 0);
    return Scaffold(
      backgroundColor: AppTheme.colorsOf(context).surface,
      appBar: AppBar(title: Text(l10n.desktopMusicTools), surfaceTintColor: Colors.transparent,
        actions: [
          IconButton(tooltip: l10n.desktopSmartLists, icon: const Icon(Icons.playlist_play_rounded),
            onPressed: _lists.isEmpty ? null : _showLists),
          IconButton(tooltip: l10n.desktopSaveSmartList, icon: const Icon(Icons.bookmark_add_outlined),
            onPressed: _save),
        ]),
      body: SafeArea(child: CustomScrollView(slivers: [
        SliverPadding(padding: settingsPagePadding(context).copyWith(bottom: 0),
          sliver: SliverToBoxAdapter(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(controller: _search, onChanged: (value) => _setQuery(_query.search(value), debounce: true),
              decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), labelText: l10n.localMusicSearchHint)),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final facet in LibraryFacet.values)
                ActionChip(label: Text(_query.filters[facet] ?? l10n.desktopLibraryField(facet.name),
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                  onPressed: _reading ? null : () => _choose(facet)),
              if (_query.filtered)
                IconButton(tooltip: l10n.desktopClearFilters, icon: const Icon(Icons.filter_alt_off_rounded),
                  onPressed: () { _search.clear(); _setQuery(_query.clearFilters()); }),
            ]),
            const SizedBox(height: 12),
            SettingDropdownTile<LibraryOrder>(icon: Icons.sort_rounded, title: l10n.desktopSort,
              value: _query.order, items: [for (final order in LibraryOrder.values)
                SettingDropdownItem(value: order, label: l10n.desktopLibraryField(order.name))],
              onChanged: (value) {
                if (value != null) {
                  _setQuery(_query.sort(value, descending: _query.descending));
                  if (!_tags && (value == LibraryOrder.year || value == LibraryOrder.genre)) {
                    _tags = true;
                    unawaited(_load());
                  }
                }
              }),
            Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              IconButton(tooltip: l10n.desktopSortDirection, onPressed: () => _setQuery(_query.sort(_query.order,
                  descending: !_query.descending)), icon: Icon(_query.descending ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded)),
              IconButton(tooltip: l10n.desktopSelectResults, icon: const Icon(Icons.select_all_rounded),
                onPressed: _results.isEmpty ? null : () => setState(() {
                  if (selectedInResults == _results.length) {
                    _selected.removeAll(_results.map((song) => song.track.id));
                  } else {
                    _selected.addAll(_results.map((song) => song.track.id));
                  }
                })),
              FilledButton.icon(onPressed: hasTracks ? () => _play(enqueue: false) : null,
                icon: const Icon(Icons.play_arrow_rounded), label: Text(l10n.trayPlay)),
              OutlinedButton.icon(onPressed: hasTracks ? () => _play(enqueue: true) : null,
                icon: const Icon(Icons.playlist_add_rounded), label: Text(l10n.playlistAddToQueue)),
              IconButton(tooltip: _findingDuplicates ? MaterialLocalizations.of(context).cancelButtonLabel : l10n.desktopDuplicates,
                icon: Icon(_findingDuplicates ? Icons.close_rounded : Icons.file_copy_outlined),
                onPressed: _results.isEmpty ? null : _duplicates),
              IconButton(tooltip: l10n.desktopFileTools, icon: const Icon(Icons.edit_outlined),
                onPressed: selectedInResults == 0 ? null : () {
                  final selected = _activeTracks;
                  Navigator.of(context).push<void>(DirectBackRoute(builder: (_) => FileTools(selection: selected)));
                }),
            ]),
            if (_reading || _findingDuplicates) const LinearProgressIndicator(),
            if (_failed) SettingInfoText(text: l10n.desktopFileFailed)
            else if (_summary case final summary?)
              SettingInfoText(text: l10n.desktopCatalogSummary(_results.length, summary.artists,
                summary.albums, summary.folders, summary.durationMs ~/ 60000, selectedInResults)),
            if (!_reading && !_failed && _results.isEmpty) SettingInfoText(text: l10n.emptyNoResults),
          ]))),
        SliverPadding(padding: settingsPagePadding(context).copyWith(top: 0),
          sliver: SliverList.builder(itemCount: _results.length, itemBuilder: (context, index) {
            final song = _results[index];
            final id = song.track.id;
            return CheckboxListTile(key: ValueKey(id), controlAffinity: ListTileControlAffinity.leading,
              title: Text(song.track.title), subtitle: Text(song.path, maxLines: 1, overflow: TextOverflow.ellipsis),
              value: _selected.contains(id), onChanged: (value) => setState(() {
                if (value == true) { _selected.add(id); } else { _selected.remove(id); }
              }));
          })),
      ])),
    );
  }
}

class _FacetPicker extends StatefulWidget {
  const _FacetPicker({required this.title, required this.choices, required this.tree});
  final String title;
  final List<LibraryChoice> choices;
  final bool tree;

  @override
  State<_FacetPicker> createState() => _FacetPickerState();
}

class _FacetPickerState extends State<_FacetPicker> {
  String? _parent;
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context)!;
    final items = widget.choices.where((choice) => widget.tree
        ? choice.parent == _parent : choice.value.toLowerCase().contains(_search)).toList();
    return AlertDialog(title: Text(widget.title), content: SizedBox(width: 460,
      height: MediaQuery.sizeOf(context).height * .5,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (!widget.tree) TextField(decoration: InputDecoration(labelText: labels.localMusicSearchHint),
          onChanged: (value) => setState(() => _search = value.toLowerCase())),
        ListTile(title: Text(labels.desktopClearFilter), onTap: () => Navigator.pop(context, (value: null))),
        if (_parent case final parent?) ListTile(title: Text(parent, maxLines: 2),
          leading: IconButton(tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            icon: const Icon(Icons.arrow_back_rounded), onPressed: () => setState(() => _parent =
              widget.choices.firstWhere((item) => item.value == parent).parent)),
          onTap: () => Navigator.pop(context, (value: parent))),
        Flexible(child: ListView.builder(shrinkWrap: true, itemCount: items.length,
          itemBuilder: (context, index) {
            final choice = items[index];
            return ListTile(title: Text(choice.value.isEmpty ? labels.desktopUnknown
                : (choice.basename?.isNotEmpty == true ? choice.basename! : choice.value)),
              subtitle: Text('${choice.count}'),
              trailing: choice.hasChildren ? const Icon(Icons.chevron_right_rounded) : null,
              onTap: () {
                if (choice.hasChildren) { setState(() => _parent = choice.value); }
                else { Navigator.pop(context, (value: choice.value)); }
              });
          })),
      ]),
    ));
  }
}
