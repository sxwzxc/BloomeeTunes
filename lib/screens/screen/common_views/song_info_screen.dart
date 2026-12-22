// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'dart:ui';

import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/services/local_audio_details_service.dart';
import 'package:flutter/material.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/widgets/media_metadata_links.dart';
import 'package:Bloomee/utils/load_image.dart';
import 'package:flutter/services.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:intl/intl.dart' show NumberFormat;

class SongInfoScreen extends StatefulWidget {
  final Track song;
  final bool localPlayback;
  final LocalAudioDetailsLoader? loadLocalAudioDetails;

  const SongInfoScreen({
    Key? key,
    required this.song,
    this.localPlayback = false,
    this.loadLocalAudioDetails,
  }) : super(key: key);

  @override
  State<SongInfoScreen> createState() => _SongInfoScreenState();
}

class _SongInfoScreenState extends State<SongInfoScreen> {
  Track get song => widget.song;
  bool get _isLocal => widget.localPlayback || isLocalMediaId(song.id);

  late Future<LocalAudioDetails?>? _fileDetails = _loadFileDetails();

  Future<LocalAudioDetails?>? _loadFileDetails() => _isLocal
      ? Future.sync(() => (widget.loadLocalAudioDetails ??
          const LocalAudioDetailsService().load)(song.id))
      : null;

  @override
  void didUpdateWidget(SongInfoScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.song.id != song.id ||
        oldWidget.localPlayback != widget.localPlayback ||
        oldWidget.loadLocalAudioDetails != widget.loadLocalAudioDetails) {
      _fileDetails = _loadFileDetails();
    }
  }

  String _formatDuration(BigInt durationMs) {
    final totalSeconds = durationMs.toInt() ~/ 1000;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return "$minutes:${seconds.toString().padLeft(2, '0')}";
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final imageUrl = song.thumbnail.urlHigh ?? song.thumbnail.url;

    return Scaffold(
      backgroundColor: AppTheme.colorsOf(context).surface,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: BackButton(
          style: IconButton.styleFrom(
            minimumSize: const Size.square(48),
            visualDensity: VisualDensity.standard,
          ),
        ),
        title: Text(l10n.tooltipSongInfo),
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Ambient Background
          // Blur the image itself (cacheable) instead of a full-screen
          // BackdropFilter, which re-blurs on every scroll frame.
          Positioned.fill(
            child: RepaintBoundary(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 90, sigmaY: 90),
                child: LoadImageCached(
                  imageUrl: imageUrl,
                  fallbackUrl: song.thumbnail.urlLow ?? song.thumbnail.url,
                  fit: BoxFit.cover,
                ),
              ),
            ),
          ),
          // 2. Darkening Gradient Overlay
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      AppTheme.colorsOf(context)
                          .surface
                          .withValues(alpha: 0.75),
                      AppTheme.colorsOf(context).surface.withValues(alpha: 0.9),
                      AppTheme.colorsOf(context).surface,
                    ],
                  ),
                ),
              ),
            ),
          ),

          // 3. True Constraint-Based Responsive Layout
          SafeArea(
            bottom: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                // Switch to mobile layout if available width is less than 750px.
                // This completely fixes the squished sidebar issue.
                final bool isMobileView = constraints.maxWidth < 750;

                if (isMobileView) {
                  return _buildMobileLayout(context, imageUrl);
                } else {
                  return _buildDesktopLayout(context, constraints, imageUrl);
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileLayout(BuildContext context, String imageUrl) {
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _buildAlbumArt(context, imageUrl, isMobileView: true),
            const SizedBox(height: 32),
            _buildSongTitles(isCentered: true),
            const SizedBox(height: 24),
            _buildDetailsContent(context, isMobileView: true),
            const SizedBox(height: 100), // Bottom padding
          ],
        ),
      ),
    );
  }

  Widget _buildDesktopLayout(
      BuildContext context, BoxConstraints constraints, String imageUrl) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 48.0, vertical: 24.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Left Pane: Sticky Album Art
          Expanded(
            flex: 4,
            child: Container(
              alignment: Alignment.topCenter,
              padding: const EdgeInsets.only(top: 24),
              child: _buildAlbumArt(context, imageUrl, isMobileView: false),
            ),
          ),
          const SizedBox(width: 48),
          // Right Pane: Scrollable Details
          Expanded(
            flex: 6,
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 24),
                  _buildSongTitles(isCentered: false),
                  const SizedBox(height: 32),
                  _buildDetailsContent(context, isMobileView: false),
                  const SizedBox(height: 80), // Bottom padding
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAlbumArt(BuildContext context, String imageUrl,
      {required bool isMobileView}) {
    return LayoutBuilder(builder: (context, constraints) {
      // Calculate a beautiful size that never overblows
      double size = isMobileView
          ? constraints.maxWidth * 0.85 // 85% of available width on mobile
          : constraints.maxWidth * 0.9; // 90% of its pane on desktop

      // Cap the maximum size so it never looks absurdly large on ultrawides
      size = size.clamp(200.0, 500.0);

      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(isMobileView ? 24 : 32),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.1),
              blurRadius: 40,
              offset: const Offset(0, 20),
            ),
            // Subtle top highlight for 3D feel
            BoxShadow(
              color: AppTheme.colorsOf(context)
                  .onSurfaceVariant
                  .withValues(alpha: 0.02),
              blurRadius: 1,
              offset: const Offset(0, -1),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(isMobileView ? 24 : 32),
          child: SizedBox.square(
            child: LoadImageCached(
              imageUrl: imageUrl,
              fallbackUrl: song.thumbnail.urlHigh ?? song.thumbnail.url,
              fit: BoxFit.fitWidth,
            ),
          ),
        ),
      );
    });
  }

  Widget _buildSongTitles({required bool isCentered}) {
    return Column(
      crossAxisAlignment:
          isCentered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Text(
          song.title,
          textAlign: isCentered ? TextAlign.center : TextAlign.left,
          style: TextStyle(
            color: AppTheme.colorsOf(context).onSurfaceVariant,
            fontSize: isCentered ? 28 : 42,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 12),
        TrackMetadataLinks(
          track: song,
          showAlbum: song.album != null,
          textAlign: isCentered ? TextAlign.center : TextAlign.left,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Default_Theme.secondoryTextStyleMedium.merge(
            TextStyle(
              color: AppTheme.colorsOf(context).onSurfaceVariant,
              fontSize: isCentered ? 18 : 22,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDetailsContent(BuildContext context,
      {required bool isMobileView}) {
    final l10n = AppLocalizations.of(context)!;
    final isLocal = _isLocal;
    final pluginId = isLocal ? null : pluginIdOf(song.id);
    final duration = song.durationMs;
    final fileDetails = _fileDetails;
    return Column(
      crossAxisAlignment:
          isMobileView ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        // Song Details Section
        _SectionHeader(title: l10n.songInfoSectionDetails),
        const SizedBox(height: 16),
        _GlassCard(
          children: [
            _DetailRow(
              icon: MingCute.music_2_fill,
              label: l10n.songInfoLabelTitle,
              value: song.title,
            ),
            const _DetailDivider(),
            _DetailRow(
              icon: MingCute.microphone_fill,
              label: l10n.songInfoLabelArtist,
              value: song.artists.map((a) => a.name).join(', '),
              valueWidget: ArtistListLinks(
                artists: song.artists,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                emptyText: l10n.playerUnknownQueue,
                style: Default_Theme.secondoryTextStyle.merge(
                  TextStyle(
                    color: AppTheme.colorsOf(context).onSurfaceVariant,
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    height: 1.4,
                  ),
                ),
              ),
            ),
            if (song.album?.title != null) ...[
              const _DetailDivider(),
              _DetailRow(
                icon: MingCute.album_fill,
                label: l10n.songInfoLabelAlbum,
                value: song.album!.title,
                valueWidget: AlbumLinkText(
                  album: song.album!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Default_Theme.secondoryTextStyle.merge(
                    TextStyle(
                      color: AppTheme.colorsOf(context).onSurfaceVariant,
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
            ],
            if (duration != null && duration > BigInt.zero) ...[
              const _DetailDivider(),
              _DetailRow(
                icon: MingCute.time_fill,
                label: l10n.songInfoLabelDuration,
                value: _formatDuration(duration),
              ),
            ],
            const _DetailDivider(),
            _DetailRow(
              icon: isLocal ? MingCute.file_music_fill : MingCute.plugin_2_fill,
              label: l10n.songInfoLabelSource,
              value: isLocal
                  ? l10n.localMusicTitle
                  : pluginId ?? l10n.playerUnknownQueue,
            ),
          ],
        ),

        const SizedBox(height: 28),

        // Technical Info Section
        _SectionHeader(title: l10n.songInfoSectionTechnical),
        const SizedBox(height: 16),
        _GlassCard(
          children: [
            if (fileDetails != null) _FileAndAudioDetails(future: fileDetails),
            _DetailRow(
              icon: MingCute.IDcard_fill,
              label: l10n.songInfoLabelMediaId,
              value: song.id,
              isMonospace: true,
              maxLines: 1,
            ),
            if (pluginId != null) ...[
              const _DetailDivider(),
              _DetailRow(
                icon: MingCute.plugin_2_fill,
                label: l10n.songInfoLabelPluginId,
                value: pluginId,
                isMonospace: true,
                maxLines: 1,
              ),
            ],
          ],
        ),

        const SizedBox(height: 28),

        // Actions Section
        _SectionHeader(title: l10n.songInfoSectionActions),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          icon: const Icon(MingCute.copy_2_fill),
          label: Text(l10n.songInfoCopyId),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: song.id));
            SnackbarService.showMessage(l10n.songInfoIdCopied);
          },
        ),
      ],
    );
  }
}

class _FileAndAudioDetails extends StatelessWidget {
  const _FileAndAudioDetails({required this.future});

  final Future<LocalAudioDetails?> future;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final decimal = NumberFormat('0.###', l10n.localeName);
    final integer = NumberFormat.decimalPattern(l10n.localeName);

    return FutureBuilder<LocalAudioDetails?>(
      future: future,
      builder: (context, snapshot) {
        final info = snapshot.data;
        final audio = info?.audio;
        final format = audio?.format;
        final codec = audio?.codec;
        final bitrate = audio?.audioBitrateKbps;
        final totalBitrate = audio?.totalBitrateKbps;
        final rate = audio?.sampleRateHz;
        final depth = audio?.bitDepth;
        final channels = audio?.channels;
        final name = info?.fileName;
        final location = info?.location;
        final size = info?.sizeBytes;

        final audioRows = <Widget>[
          if (format != null) _TechnicalValue(l10n.songInfoLabelFormat, format),
          if (codec != null && codec != format)
            _TechnicalValue(l10n.songInfoLabelCodec, codec),
          if (bitrate != null)
            _TechnicalValue(l10n.songInfoLabelAudioBitrate,
                '${integer.format(bitrate)} kbps'),
          if (totalBitrate != null && totalBitrate != bitrate)
            _TechnicalValue(l10n.songInfoLabelTotalBitrate,
                '${integer.format(totalBitrate)} kbps'),
          if (rate != null)
            _TechnicalValue(l10n.songInfoLabelSampleRate,
                '${decimal.format(rate / 1000)} kHz'),
          if (depth != null)
            _TechnicalValue(
                l10n.songInfoLabelBitDepth, '${integer.format(depth)} bit'),
          if (channels != null)
            _TechnicalValue(
                l10n.songInfoLabelChannels, integer.format(channels)),
        ];
        final List<Widget> rows;
        if (snapshot.connectionState != ConnectionState.done) {
          rows = [
            Padding(
              padding: const EdgeInsets.all(16),
              child: LinearProgressIndicator(
                semanticsLabel: l10n.songInfoReadingFileDetails,
              ),
            ),
          ];
        } else if (name == null &&
            location == null &&
            size == null &&
            audioRows.isEmpty) {
          rows = [_TechnicalNote(l10n.songInfoFileDetailsUnavailable)];
        } else {
          rows = [
            if (name != null) _TechnicalValue(l10n.songInfoLabelFileName, name),
            if (location != null)
              _TechnicalValue(l10n.songInfoLabelFileLocation, location,
                  copyable: true),
            if (size != null)
              _TechnicalValue(l10n.songInfoLabelFileSize,
                  _formatFileSize(size, NumberFormat('0.##', l10n.localeName))),
            ...audioRows,
            if (audioRows.isEmpty)
              _TechnicalNote(l10n.songInfoAudioPropertiesUnavailable),
          ];
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final row in rows) ...[
              row,
              const Divider(height: 1, indent: 16, endIndent: 16)
            ],
          ],
        );
      },
    );
  }

  String _formatFileSize(int bytes, NumberFormat number) {
    const units = ['B', 'KiB', 'MiB', 'GiB', 'TiB'];
    var value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${number.format(value)} ${units[unit]}';
  }
}

class _TechnicalNote extends StatelessWidget {
  const _TechnicalNote(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(16),
        child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
      );
}

class _TechnicalValue extends StatelessWidget {
  const _TechnicalValue(this.label, this.value, {this.copyable = false});

  final String label;
  final String value;
  final bool copyable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: theme.textTheme.labelLarge),
                const SizedBox(height: 4),
                Text(
                  value,
                  style: theme.textTheme.bodyLarge,
                  textDirection: copyable ? TextDirection.ltr : null,
                ),
              ],
            ),
          ),
          if (copyable) ...[
            const SizedBox(width: 8),
            IconButton(
              tooltip: l10n.tooltipCopyToClipboard,
              icon: const Icon(MingCute.copy_2_line),
              style: IconButton.styleFrom(
                minimumSize: const Size.square(48),
                visualDensity: VisualDensity.standard,
              ),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: value));
                if (context.mounted) {
                  SnackbarService.showMessage(l10n.snackbarCopiedToClipboard);
                }
              },
            ),
          ],
        ],
      ),
    );
  }
}

// ============================================================================
// BEAUTIFUL SUB-WIDGETS (Updated with your custom theme colors)
// ============================================================================

class _SectionHeader extends StatelessWidget {
  final String title;
  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        title.toUpperCase(),
        style: Default_Theme.secondoryTextStyleMedium.merge(
          TextStyle(
            color: AppTheme.colorsOf(context).onSurfaceVariant,
            fontSize: 12,
            letterSpacing: 1.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _GlassCard extends StatelessWidget {
  final List<Widget> children;
  const _GlassCard({required this.children});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: Container(
        decoration: BoxDecoration(
          color: AppTheme.colorsOf(context).primary.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: AppTheme.colorsOf(context)
                .onSurfaceVariant
                .withValues(alpha: 0.05),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}

class _DetailDivider extends StatelessWidget {
  const _DetailDivider();

  @override
  Widget build(BuildContext context) {
    return Divider(
      height: 1,
      thickness: 1,
      color:
          AppTheme.colorsOf(context).onSurfaceVariant.withValues(alpha: 0.05),
      indent: 64,
    );
  }
}

class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Widget? valueWidget;
  final bool isMonospace;
  final int maxLines;

  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
    this.valueWidget,
    this.isMonospace = false,
    this.maxLines = 2,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: AppTheme.colorsOf(context).primary.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              icon,
              size: 20,
              color: AppTheme.colorsOf(context).primary,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: Default_Theme.secondoryTextStyle.merge(
                    TextStyle(
                      color: AppTheme.colorsOf(context).onSurfaceVariant,
                      fontSize: 13,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                valueWidget ??
                    Text(
                      value,
                      maxLines: maxLines,
                      overflow: TextOverflow.ellipsis,
                      style: (isMonospace
                              ? const TextStyle(fontFamily: 'CodePro')
                              : const TextStyle())
                          .merge(
                        Default_Theme.secondoryTextStyle.merge(
                          TextStyle(
                            color: AppTheme.colorsOf(context).onSurfaceVariant,
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
