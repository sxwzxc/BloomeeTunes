import 'package:Bloomee/core/models/song_playback_stats.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/song_library_labels.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/widgets/scroll_edge.dart';
import 'package:Bloomee/screens/widgets/sign_board_widget.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class PlaybackStatsView extends StatefulWidget {
  const PlaybackStatsView({super.key, required this.watch});

  final Stream<List<SongPlaybackStats>> Function() watch;

  @override
  State<PlaybackStatsView> createState() => _PlaybackStatsViewState();
}

class _PlaybackStatsViewState extends State<PlaybackStatsView> {
  late var _stream = widget.watch();

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colors = AppTheme.colorsOf(context);
    return Scaffold(
      backgroundColor: colors.surface,
      extendBodyBehindAppBar: true,
      appBar: ScrollEdgeAppBar(context, title: Text(labels.playbackStats)),
      body: ScrollEdgeBody(
          builder: (context) => SafeArea(
                top: false,
                bottom: false,
                child: StreamBuilder<List<SongPlaybackStats>>(
                  stream: _stream,
                  builder: (context, snapshot) {
                    final rows = snapshot.data?.toList() ?? [];
                    rows.sort((a, b) {
                      final byPlays = b.plays.compareTo(a.plays);
                      if (byPlays != 0) return byPlays;
                      return songIdentityKey(a.song)
                          .compareTo(songIdentityKey(b.song));
                    });
                    final count =
                        rows.fold<int>(0, (sum, row) => sum + row.plays);
                    final ms =
                        rows.fold<int>(0, (sum, row) => sum + row.listenedMs);
                    final number =
                        NumberFormat.decimalPattern(labels.localeName);
                    final percent = NumberFormat.decimalPercentPattern(
                        locale: labels.localeName, decimalDigits: 1);
                    return CustomScrollView(slivers: [
                      SliverPadding(
                        padding: settingsPagePadding(context).copyWith(
                          top: ScrollEdgeBody.topInsetOf(context) + 8,
                          bottom: 8,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: rows.isEmpty
                              ? null
                              : Wrap(
                                  spacing: 24,
                                  runSpacing: 8,
                                  children: [
                                    _Stat(
                                        label: labels.playbackStatsTotalPlays,
                                        value: number.format(count)),
                                    _Stat(
                                        label: labels.playbackStatsDuration,
                                        value: _duration(ms)),
                                  ],
                                ),
                        ),
                      ),
                      if (snapshot.hasError || rows.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Center(
                                child: snapshot.hasError
                                    ? Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                            SignBoardWidget(
                                                message: labels
                                                    .playbackStatsUnavailable,
                                                icon: Icons
                                                    .error_outline_rounded),
                                            TextButton(
                                                onPressed: () => setState(() =>
                                                    _stream = widget.watch()),
                                                child: Text(
                                                    labels.playbackStatsRetry)),
                                          ])
                                    : snapshot.connectionState ==
                                            ConnectionState.waiting
                                        ? const CircularProgressIndicator()
                                        : SignBoardWidget(
                                            message: labels.playbackStatsEmpty,
                                            icon: Icons.bar_chart_rounded)),
                          ),
                        )
                      else
                        SliverPadding(
                          padding: settingsPagePadding(context).copyWith(
                              top: 0,
                              bottom:
                                  16 + MediaQuery.paddingOf(context).bottom),
                          sliver: SliverList.builder(
                            itemCount: rows.length,
                            itemBuilder: (context, index) {
                              final row = rows[index];
                              final share = percent
                                  .format(count == 0 ? 0 : row.plays / count);
                              return ExpansionTile(
                                key: PageStorageKey(songIdentityKey(row.song)),
                                tilePadding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                                childrenPadding:
                                    const EdgeInsets.fromLTRB(8, 0, 8, 16),
                                textColor: colors.onSurface,
                                collapsedTextColor: colors.onSurface,
                                iconColor: colors.primary,
                                collapsedIconColor: colors.onSurfaceVariant,
                                title: Text(row.song.title,
                                    style: theme.textTheme.titleMedium),
                                subtitle: Text(
                                    [
                                      if (row.song.artist.isNotEmpty)
                                        row.song.artist,
                                      labels.playbackStatsPlays(
                                          number.format(row.plays)),
                                      share,
                                    ].join(' · '),
                                    style: TextStyle(
                                        color: colors.onSurfaceVariant)),
                                children: [
                                  for (final (label, value) in [
                                    (
                                      labels.playbackStatsShuffled,
                                      number.format(row.shuffled)
                                    ),
                                    (
                                      labels.playbackStatsCompleted,
                                      number.format(row.completed)
                                    ),
                                    (
                                      labels.playbackStatsSelected,
                                      number.format(row.selected)
                                    ),
                                    (
                                      labels.playbackStatsSkipped,
                                      number.format(row.skipped)
                                    ),
                                    (
                                      labels.playbackStatsDuration,
                                      _duration(row.listenedMs)
                                    ),
                                    (labels.playbackStatsShare, share),
                                  ])
                                    Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Row(children: [
                                        Expanded(
                                            child: Text(label,
                                                style: TextStyle(
                                                    color: colors
                                                        .onSurfaceVariant))),
                                        const SizedBox(width: 8),
                                        Text(value,
                                            style: TextStyle(
                                                color: colors.onSurface)),
                                      ]),
                                    ),
                                ],
                              );
                            },
                          ),
                        ),
                    ]);
                  },
                ),
              )),
    );
  }

  static String _duration(int ms) {
    final seconds = ms ~/ 1000;
    final minutes = (seconds ~/ 60 % 60).toString().padLeft(2, '0');
    return '${seconds ~/ 3600}:$minutes:${(seconds % 60).toString().padLeft(2, '0')}';
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label, value;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: TextStyle(
                  color: AppTheme.colorsOf(context).onSurfaceVariant)),
          Text(value, style: Theme.of(context).textTheme.titleLarge),
        ],
      );
}
