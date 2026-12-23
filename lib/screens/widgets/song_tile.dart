// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'package:flutter/material.dart';
import 'package:Bloomee/routes/direct_back_route.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:Bloomee/l10n/app_localizations.dart';

import 'package:Bloomee/screens/screen/common_views/song_info_screen.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/blocs/downloader/cubit/downloader_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/exported.dart' hide MediaItem;
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/widgets/interaction_sheet.dart';
import 'package:Bloomee/core/theme/astertune_theme.dart';
import 'package:Bloomee/screens/widgets/media_metadata_links.dart';
import 'package:Bloomee/utils/load_image.dart';

class SongCardWidget extends StatelessWidget {
  final Track song;
  final int? index;
  final bool showOptions;
  final bool showInfoBtn;
  final bool showPlayBtn;
  final bool showCopyBtn;
  final bool delDownBtn;
  final bool isWide;
  final bool growToFitText;
  final String? subtitleOverride;
  final VoidCallback? onOptionsTap;
  final VoidCallback? onInfoTap;
  final VoidCallback? onPlayTap;
  final VoidCallback? onDelDownTap;
  final VoidCallback? onTap;
  final Widget? trailing;

  /// Queue views already observe the active track once for the whole list.
  final bool? isCurrentTrack;

  const SongCardWidget({
    super.key,
    required this.song,
    this.index,
    this.showOptions = true,
    this.showInfoBtn = false,
    this.showPlayBtn = false,
    this.delDownBtn = false,
    this.onOptionsTap,
    this.onInfoTap,
    this.onPlayTap,
    this.onTap,
    this.onDelDownTap,
    this.showCopyBtn = false,
    this.isWide = false,
    this.growToFitText = false,
    this.subtitleOverride,
    this.trailing,
    this.isCurrentTrack,
  });

  @override
  Widget build(BuildContext context) {
    final playerCubit = context.read<BloomeePlayerCubit>();

    if (isCurrentTrack != null) {
      return _buildCard(context, playerCubit, isCurrentTrack!);
    }
    return _CurrentSongMark(
      key: ValueKey((playerCubit, song.id)),
      player: playerCubit,
      id: song.id,
      builder: (context, current) => _buildCard(context, playerCubit, current),
    );
  }

  Widget _buildCard(
      BuildContext context, BloomeePlayerCubit playerCubit, bool isPlaying) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context).extension<AsterTuneTheme>();
    final colors = AppTheme.colorsOf(context);
    final supportingInk = theme == null
        ? colors.onSurfaceVariant.withValues(alpha: .65)
        : colors.onSurfaceVariant;
    final reducedMotion =
        theme != null && MediaQuery.disableAnimationsOf(context);

    return AnimatedContainer(
      duration:
          reducedMotion ? Duration.zero : const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
      height: growToFitText ? null : 66,
      constraints: const BoxConstraints(minHeight: 66),
      margin: const EdgeInsets.symmetric(vertical: 2),
      decoration: BoxDecoration(
        color: isPlaying
            ? theme?.selectionFill ?? colors.primary.withValues(alpha: .08)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
      ),
      foregroundDecoration: isPlaying && theme != null
          ? BoxDecoration(
              border: Border.all(color: theme.selectionEdge),
              borderRadius: BorderRadius.circular(14),
            )
          : null,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          splashColor:
              AppTheme.colorsOf(context).onSurface.withValues(alpha: 0.06),
          highlightColor:
              AppTheme.colorsOf(context).onSurface.withValues(alpha: 0.03),
          onTap: onTap,
          onLongPress: onOptionsTap,
          onSecondaryTap: onOptionsTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
            child: Row(
              children: [
                if (index != null || isPlaying)
                  SizedBox(
                    width: 36,
                    child: Center(
                      child: AnimatedSwitcher(
                        duration: reducedMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 300),
                        switchInCurve: Curves.easeOutBack,
                        switchOutCurve: Curves.easeIn,
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child:
                              ScaleTransition(scale: animation, child: child),
                        ),
                        child: isPlaying
                            ? Icon(
                                MingCute.right_fill,
                                key: const ValueKey('playing_icon'),
                                color: AppTheme.colorsOf(context).primary,
                                size: 18,
                              )
                            : Text(
                                index.toString(),
                                key: const ValueKey('index_text'),
                                style: TextStyle(
                                  color: theme == null
                                      ? colors.onSurfaceVariant
                                          .withValues(alpha: .5)
                                      : colors.onSurfaceVariant,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                      ),
                    ),
                  ),

                // ── Thumbnail ──
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: isWide ? 86 : 50,
                    height: 50,
                    child: LoadImageCached(
                      imageUrl: song.thumbnail.urlLow ?? song.thumbnail.url,
                      fallbackUrl: song.thumbnail.urlLow ?? song.thumbnail.url,
                      fit: BoxFit.cover,
                      width: isWide ? 86 : 50,
                      height: 50,
                    ),
                  ),
                ),
                const SizedBox(width: 14),

                // ── Animated Title & Subtitle ──
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AnimatedDefaultTextStyle(
                        duration: reducedMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 300),
                        curve: Curves.easeOutCubic,
                        style: TextStyle(
                          color: isPlaying
                              ? AppTheme.colorsOf(context).primary
                              : AppTheme.colorsOf(context).onSurfaceVariant,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          letterSpacing: theme == null ? -.2 : 0,
                          fontFamily:
                              Default_Theme.secondoryTextStyle.fontFamily,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        child: Text(song.title),
                      ),
                      const SizedBox(height: 3),
                      if (subtitleOverride != null)
                        Text(
                          subtitleOverride!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: supportingInk,
                            fontSize: 13,
                            fontWeight: FontWeight.w400,
                          ),
                        )
                      else
                        TrackMetadataLinks(
                          track: song,
                          style: TextStyle(
                            color: supportingInk,
                            fontSize: 13,
                            fontWeight: FontWeight.w400,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),

                // ── Actions ──
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (showPlayBtn)
                      _ActionButton(
                        icon: MingCute.play_circle_fill,
                        onTap: onPlayTap,
                        iconSize: 24,
                      ),
                    if (showCopyBtn)
                      _ActionButton(
                        icon: MingCute.copy_2_line,
                        tooltip: l10n.tooltipCopyToClipboard,
                        onTap: () {
                          Clipboard.setData(ClipboardData(
                              text:
                                  "${song.title} by ${song.artists.map((a) => a.name).join(', ')}"));
                          SnackbarService.showMessage(
                              l10n.snackbarCopiedToClipboard);
                        },
                      ),
                    if (showInfoBtn)
                      _ActionButton(
                        icon: MingCute.information_line,
                        tooltip: l10n.tooltipSongInfo,
                        onTap: () {
                          if (onInfoTap != null) {
                            onInfoTap!();
                          } else {
                            Navigator.push(
                                context,
                                DirectBackRoute(
                                    builder: (context) =>
                                        SongInfoScreen(song: song)));
                          }
                        },
                      ),
                    if (delDownBtn)
                      _ActionButton(
                        icon: MingCute.delete_2_line,
                        iconColor: Colors.redAccent.withValues(alpha: 0.9),
                        onTap: () {
                          try {
                            if (playerCubit.bloomeePlayer.currentMedia.id !=
                                song.id) {
                              context
                                  .read<DownloaderCubit>()
                                  .removeDownload(song);
                              SnackbarService.showMessage(
                                  l10n.snackbarDeletedTrack(song.title));
                            } else {
                              SnackbarService.showMessage(
                                  l10n.snackbarCannotDeletePlayingSong);
                            }
                          } catch (e) {
                            context
                                .read<DownloaderCubit>()
                                .removeDownload(song);
                            SnackbarService.showMessage(
                                l10n.snackbarDeletedTrack(song.title));
                          }
                        },
                      ),
                    if (showOptions)
                      _ActionButton(
                        icon: MingCute.more_2_fill,
                        onTap: onOptionsTap,
                        sheetTrigger: true,
                      ),
                    if (trailing != null) trailing!,
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CurrentSongMark extends StatefulWidget {
  const _CurrentSongMark({super.key, required this.player, required this.id,
    required this.builder});

  final BloomeePlayerCubit player;
  final String id;
  final Widget Function(BuildContext, bool) builder;

  @override
  State<_CurrentSongMark> createState() => _CurrentSongMarkState();
}

class _CurrentSongMarkState extends State<_CurrentSongMark> {
  late final _media = widget.player.bloomeePlayer.mediaItem;
  late final _current = _media
      .map((item) => item?.id == widget.id)
      .distinct();

  @override
  Widget build(BuildContext context) => StreamBuilder<bool>(
        stream: _current,
        initialData: _media.valueOrNull?.id == widget.id,
        builder: (context, snapshot) => widget.builder(context, snapshot.data!),
      );
}

class _ActionButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  final Color? iconColor;
  final double iconSize;
  final bool sheetTrigger;

  const _ActionButton({
    required this.icon,
    this.onTap,
    this.tooltip,
    this.iconColor,
    this.iconSize = 20,
    this.sheetTrigger = false,
  });

  @override
  Widget build(BuildContext context) {
    final glyph = Icon(icon,
        size: iconSize,
        color: iconColor ??
            AppTheme.colorsOf(context).onSurface.withValues(alpha: 0.65));
    Widget action(VoidCallback? callback, Widget glyph) => Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.hardEdge,
          child: InkWell(
            onTap: callback,
            splashColor:
                AppTheme.colorsOf(context).onSurface.withValues(alpha: 0.1),
            highlightColor:
                AppTheme.colorsOf(context).onSurface.withValues(alpha: 0.05),
            child: Padding(
              padding: const EdgeInsets.all(8.0),
              child: glyph,
            ),
          ),
        );
    final button = sheetTrigger
        ? SheetTrigger(activate: onTap, glyph: glyph, builder: action)
        : action(onTap, glyph);

    if (tooltip != null) {
      return Tooltip(
        message: tooltip,
        textStyle: const TextStyle(
            fontSize: 12, color: Colors.white, fontWeight: FontWeight.w500),
        decoration: BoxDecoration(
            color: Colors.black87, borderRadius: BorderRadius.circular(6)),
        child: button,
      );
    }
    return button;
  }
}
