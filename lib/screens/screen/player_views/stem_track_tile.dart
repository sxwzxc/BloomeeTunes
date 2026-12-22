import 'package:Bloomee/core/models/exported.dart' show Artwork;
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/utils/load_image.dart';
import 'package:flutter/material.dart';

class StemTrackTile extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Artwork? artwork;
  final IconData fallbackIcon;
  final Widget? trailing;
  final bool selected;
  final VoidCallback? onTap;

  const StemTrackTile({
    super.key,
    required this.title,
    this.subtitle,
    this.artwork,
    this.fallbackIcon = Icons.music_note_rounded,
    this.trailing,
    this.selected = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final details = subtitle;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      minVerticalPadding: 8,
      horizontalTitleGap: 12,
      minLeadingWidth: 40,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      selected: selected,
      onTap: onTap,
      selectedTileColor:
          AppTheme.colorsOf(context).primary.withValues(alpha: 0.09),
      iconColor:
          AppTheme.colorsOf(context).onSurfaceVariant.withValues(alpha: 0.72),
      selectedColor: AppTheme.colorsOf(context).onSurfaceVariant,
      leading: StemTrackArtwork(artwork: artwork, fallbackIcon: fallbackIcon),
      title: Text(
        title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: AppTheme.secondoryTextStyleMedium.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: AppTheme.colorsOf(context).onSurfaceVariant,
        ),
      ),
      subtitle: details == null || details.isEmpty
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                details,
                style: AppTheme.secondoryTextStyle.copyWith(
                  fontSize: 13,
                  color: AppTheme.colorsOf(context).onSurfaceVariant,
                ),
              ),
            ),
      trailing: trailing,
    );
  }
}

class StemTrackArtwork extends StatelessWidget {
  final Artwork? artwork;
  final IconData fallbackIcon;

  const StemTrackArtwork({
    super.key,
    this.artwork,
    this.fallbackIcon = Icons.music_note_rounded,
  });

  @override
  Widget build(BuildContext context) {
    final image = artwork;
    final url = image?.urlLow ?? image?.url;
    return ExcludeSemantics(
      child: url == null || url.isEmpty
          ? SettingIconBox(icon: fallbackIcon)
          : LoadImageCached(
              imageUrl: url,
              fallbackUrl: image?.url,
              width: 40,
              height: 40,
              borderRadius: BorderRadius.circular(10),
            ),
    );
  }
}
