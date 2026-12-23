// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/widgets/artwork_flight.dart';
import 'package:Bloomee/screens/widgets/interaction_sheet.dart';
import 'package:Bloomee/utils/load_image.dart';
import 'package:flutter/material.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:icons_plus/icons_plus.dart';

enum LibItemTypes {
  userPlaylist,
  onlPlaylist,
  artist,
  album,
}

class LibItemCard extends StatelessWidget {
  final String title;
  final String coverArt;
  final String subtitle;
  final LibItemTypes type;
  final VoidCallback? onTap;
  final VoidCallback? onSecondaryTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMenuTap;
  final bool showMenuButton;
  final bool isPinned;
  final Object? artworkTag;
  const LibItemCard({
    Key? key,
    required this.title,
    required this.coverArt,
    required this.subtitle,
    this.type = LibItemTypes.userPlaylist,
    this.onTap,
    this.onSecondaryTap,
    this.onLongPress,
    this.onMenuTap,
    this.showMenuButton = false,
    this.isPinned = false,
    this.artworkTag,
  }) : super(key: key);

  Widget _cover() => LoadImageCached(
        imageUrl: coverArt,
        fallbackUrl: coverArt,
        width: 70,
        height: 70,
      );

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 8, right: 8),
      child: InkWell(
        splashColor:
            AppTheme.colorsOf(context).onSurfaceVariant.withValues(alpha: 0.1),
        hoverColor:
            AppTheme.colorsOf(context).onSurface.withValues(alpha: 0.05),
        highlightColor:
            AppTheme.colorsOf(context).onSurfaceVariant.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        onTap: onTap ?? () {},
        onSecondaryTap: onSecondaryTap ?? () {},
        onLongPress: onLongPress ?? () {},
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 80),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                type == LibItemTypes.userPlaylist
                    ? StreamBuilder<String>(
                        stream: context
                            .watch<BloomeePlayerCubit>()
                            .bloomeePlayer
                            .queueTitle,
                        builder: (context, snapshot) {
                          if (snapshot.hasData && snapshot.data == title) {
                            return Padding(
                              padding: const EdgeInsets.only(left: 8),
                              child: Icon(
                                FontAwesome.chart_simple_solid,
                                color: AppTheme.colorsOf(context)
                                    .onSurfaceVariant
                                    .withValues(alpha: 1),
                                size: 15,
                              ),
                            );
                          }
                          return const SizedBox.shrink();
                        })
                    : const SizedBox.shrink(),
                Padding(
                  padding: const EdgeInsets.only(left: 10, right: 10),
                  child: SizedBox.square(
                    dimension: 70,
                    child: ArtworkFlight(
                        tag: artworkTag,
                        imageUrl: coverArt,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: type == LibItemTypes.artist
                              ? ClipOval(child: _cover())
                              : _cover(),
                        )),
                  ),
                ),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        overflow: TextOverflow.ellipsis,
                        maxLines: 2,
                        style: Default_Theme.secondoryTextStyle.merge(TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.colorsOf(context).onSurface)),
                      ),
                      Row(
                        children: [
                          if (isPinned) ...[
                            Icon(
                              MingCute.pin_2_fill,
                              size: 12,
                              color: AppTheme.colorsOf(context)
                                  .primary
                                  .withValues(alpha: 0.85),
                            ),
                            const SizedBox(width: 4),
                          ],
                          Expanded(
                            child: Text(
                              subtitle,
                              maxLines: 1,
                              style: Default_Theme.secondoryTextStyle.merge(
                                  TextStyle(
                                      fontSize: 14,
                                      overflow: TextOverflow.fade,
                                      fontWeight: FontWeight.w500,
                                      color: AppTheme.colorsOf(context)
                                          .onSurface)),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (showMenuButton)
                  Padding(
                    padding: const EdgeInsets.only(right: 2),
                    child: SheetTrigger(
                        activate: onMenuTap,
                        glyph: Icon(Icons.more_vert_rounded,
                            size: 20,
                            color: AppTheme.colorsOf(context)
                                .onSurface
                                .withValues(alpha: 0.72)),
                        builder: (activate, glyph) => IconButton(
                              tooltip: AppLocalizations.of(context)?.buttonMore,
                              onPressed: activate,
                              visualDensity: VisualDensity.standard,
                              constraints: const BoxConstraints.tightFor(
                                  width: 48, height: 48),
                              splashRadius: 20,
                              icon: glyph,
                            )),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
