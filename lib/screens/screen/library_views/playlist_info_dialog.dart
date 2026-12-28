part of 'playlist_options_sheet.dart';

Future<void> showPlaylistInfo(
  BuildContext context,
  CurrentPlaylistState state,
) async {
  final playlist = state.playlist;
  final artists = _summarizeArtists(playlist);
  final description = playlist.description?.trim();
  final updatedAt = playlist.updatedAt?.toLocal();
  final url = playlist.permaURL?.trim();
  await _showPlaylistSheet<void>(
    context: context,
    builder: (context) {
      final labels = AppLocalizations.of(context)!;
      final material = MaterialLocalizations.of(context);
      final updatedTime = updatedAt == null
          ? null
          : material.formatTimeOfDay(
              TimeOfDay.fromDateTime(updatedAt),
              alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
            );
      return _PlaylistSheet(
        surfaceKey: const ValueKey('playlist-info-surface'),
        title: playlist.title,
        coverUrl: _playlistSheetCover(playlist),
        subtitle: labels.playlistSongCount(state.totalTracks),
        children: [
          if (artists.isNotEmpty)
            _PlaylistInfoTile(
              label: labels.searchArtists,
              value: artists,
              icon: MingCute.group_line,
            ),
          if (description != null && description.isNotEmpty)
            _PlaylistInfoTile(
              label: labels.playlistDescription,
              value: description,
              icon: MingCute.document_2_line,
            ),
          if (updatedAt != null)
            _PlaylistInfoTile(
              label: labels.pluginManagerDetailLastUpdated,
              value: '${material.formatCompactDate(updatedAt)} $updatedTime',
              icon: MingCute.history_line,
            ),
          if (url != null && url.isNotEmpty)
            _PlaylistInfoTile(
              label: labels.playlistOriginalUrl,
              value: url,
              icon: MingCute.external_link_line,
              trailing: IconButton(
                tooltip: labels.songInfoCopyLink,
                icon: const Icon(Icons.content_copy_rounded),
                visualDensity: VisualDensity.standard,
                constraints: const BoxConstraints.tightFor(width: 48, height: 48),
                onPressed: () => SnackbarService.copyText(context, url),
              ),
            ),
        ],
      );
    },
  );
}

String _summarizeArtists(Playlist playlist) {
  final declared = playlist.artists;
  if (declared != null && declared.isNotEmpty) {
    return declared.map((artist) => artist.name).join(', ');
  }
  const limit = 4;
  final names = <String>{};
  for (final track in playlist.tracks) {
    for (final artist in track.artists) {
      final name = artist.name.trim();
      if (name.isNotEmpty) names.add(name);
      if (names.length > limit) return '${names.take(limit).join(', ')} +';
    }
  }
  return names.join(', ');
}

class _PlaylistInfoTile extends StatelessWidget {
  const _PlaylistInfoTile({
    required this.label,
    required this.value,
    required this.icon,
    this.trailing,
  });

  final String label;
  final String value;
  final IconData icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colorsOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox.square(
            dimension: 32,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.primaryContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, size: 18, color: colors.onPrimaryContainer),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: AppTheme.secondoryTextStyleMedium.copyWith(
                    color: colors.onSurfaceVariant,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 4),
                SelectableText(
                  value,
                  style: AppTheme.secondoryTextStyle.copyWith(
                    color: colors.onSurface,
                    fontSize: 15,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ],
        ],
      ),
    );
  }
}
