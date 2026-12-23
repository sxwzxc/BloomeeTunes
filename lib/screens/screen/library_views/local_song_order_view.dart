import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/song_library_labels.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/widgets/interaction_motion.dart';
import 'package:Bloomee/screens/widgets/reorder_motion_proxy.dart';
import 'package:Bloomee/screens/widgets/scroll_edge.dart';
import 'package:Bloomee/src/rust/api/plugin/models.dart';
import 'package:flutter/material.dart';

class LocalSongOrderView extends StatefulWidget {
  const LocalSongOrderView({super.key, required this.tracks});

  final List<Track> tracks;

  @override
  State<LocalSongOrderView> createState() => _LocalSongOrderViewState();
}

class _LocalSongOrderViewState extends State<LocalSongOrderView> {
  late final _tracks = widget.tracks.toList();
  final _drag = ReorderSnapshot<String>();
  late final AppLifecycleListener _lifecycle;
  Iterable<String> get _order => _tracks.map((track) => track.id);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onInactive: _drag.cancel);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _move(int from, int to) {
    if (from < 0 ||
        to < 0 ||
        from >= _tracks.length ||
        to >= _tracks.length ||
        from == to) return;
    setState(() => _tracks.insert(to, _tracks.removeAt(from)));
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context)!;
    return Scaffold(
      backgroundColor: AppTheme.colorsOf(context).surface,
      extendBodyBehindAppBar: true,
      appBar: ScrollEdgeAppBar(
        context,
        title: Text(labels.songEditOrder),
        actions: [
          IconButton(
            tooltip: labels.songSaveOrder,
            icon: const Icon(Icons.check_rounded),
            onPressed: () {
              _drag.cancel();
              Navigator.pop(context, _order.toList());
            },
          ),
        ],
      ),
      body: ScrollEdgeBody(
          builder: (context) => SafeArea(
                top: false,
                child: ReorderableListView.builder(
                  buildDefaultDragHandles: false,
                  proxyDecorator: reorderMotionProxy,
                  padding: settingsPagePadding(context)
                      .copyWith(top: ScrollEdgeBody.topInsetOf(context) + 8),
                  itemCount: _tracks.length,
                  onReorderStart: (index) => _drag.begin(index, _order),
                  onReorderItem: (from, to) {
                    if (_drag.accept(from, _order)) _move(from, to);
                  },
                  itemBuilder: (context, index) {
                    final track = _tracks[index];
                    final artist =
                        track.artists.map((artist) => artist.name).join(', ');
                    return ListTile(
                      key: ValueKey(track.id),
                      leading: MotionBoundary(
                          horizontal: true,
                          child: ReorderableDragStartListener(
                            index: index,
                            child: const SizedBox.square(
                                dimension: 48,
                                child: Icon(Icons.drag_handle_rounded)),
                          )),
                      title: Text(track.title),
                      subtitle: artist.isEmpty ? null : Text(artist),
                      trailing: PopupMenuButton<int>(
                        tooltip: labels.songReorder,
                        onSelected: (to) => _move(_tracks.indexOf(track), to),
                        itemBuilder: (_) => [
                          PopupMenuItem(
                              value: index - 1,
                              enabled: index > 0,
                              child: Text(labels.songMoveUp)),
                          PopupMenuItem(
                              value: index + 1,
                              enabled: index < _tracks.length - 1,
                              child: Text(labels.songMoveDown)),
                        ],
                      ),
                    );
                  },
                ),
              )),
    );
  }
}
