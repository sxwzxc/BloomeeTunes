import 'dart:async';
import 'dart:math' as math;
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/utils/artwork_glow_color.dart';
import 'package:Bloomee/core/adapters/track_adapter.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:Bloomee/core/models/exported.dart' hide MediaItem;
import 'package:Bloomee/screens/widgets/media_metadata_links.dart';
import 'package:Bloomee/utils/load_image.dart';

import 'more_bottom_sheet.dart';
import 'player_view_activity.dart';

class _UpNextStyles {
  static TextStyle headerTextStyle(ColorScheme colors) =>
      AppTheme.secondoryTextStyleMedium.merge(
        TextStyle(
            color: colors.onSurface, fontSize: 14, fontWeight: FontWeight.w600),
      );
  static TextStyle queueCountStyle(ColorScheme colors) =>
      AppTheme.secondoryTextStyleMedium.merge(
        TextStyle(
            color: colors.onSurfaceVariant,
            fontSize: 13,
            fontWeight: FontWeight.w500),
      );
  static const panelBorderRadius =
      BorderRadius.vertical(top: Radius.circular(32));
}

class UpNextPanelController extends ChangeNotifier {
  VoidCallback? _toggleListener;
  VoidCallback? _expandListener;
  VoidCallback? _collapseListener;
  bool Function()? _isExpandedGetter;

  bool get isExpanded => _isExpandedGetter?.call() ?? false;

  void toggle() => _toggleListener?.call();

  void expand() => _expandListener?.call();

  void _expansionChanged() => notifyListeners();

  bool collapse() {
    if (isExpanded) {
      _collapseListener?.call();
      return true;
    }
    return false;
  }

  void _attach(
      {required VoidCallback toggle,
      required VoidCallback expand,
      required VoidCallback collapse,
      required bool Function() isExpanded}) {
    _toggleListener = toggle;
    _expandListener = expand;
    _collapseListener = collapse;
    _isExpandedGetter = isExpanded;
  }

  void _detach() {
    _toggleListener = null;
    _expandListener = null;
    _collapseListener = null;
    _isExpandedGetter = null;
  }
}

class UpNextPanel extends StatefulWidget {
  const UpNextPanel({
    super.key,
    required this.peekHeight,
    required this.parentHeight,
    this.isDesktopMode = false,
    this.desktopVisible = true,
    this.startExpanded = false,
    this.canBeHidden = false,
    this.fillAvailableHeight = false,
    this.controller,
    this.onDesktopCollapse,
  });

  final double peekHeight;
  final double parentHeight;
  final bool isDesktopMode;
  final bool desktopVisible;
  final bool startExpanded;
  final bool canBeHidden;
  final bool fillAvailableHeight;
  final UpNextPanelController? controller;
  final VoidCallback? onDesktopCollapse;

  @override
  State<UpNextPanel> createState() => _UpNextPanelState();
}

class _UpNextPanelState extends State<UpNextPanel> {
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();
  late bool _isExpanded;
  double _minSheetSize = 0.1;
  double _maxSheetSize = 0.9;
  late final BloomeePlayerCubit _playerCubit;

  @override
  void initState() {
    super.initState();
    _playerCubit = context.read<BloomeePlayerCubit>();
    _isExpanded = widget.startExpanded;

    widget.controller?._attach(
      toggle: _toggleSheet,
      expand: _expandSheet,
      collapse: _collapseSheet,
      isExpanded: () => _isExpanded,
    );

    _sheetController.addListener(_updateExpandedState);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateSheetSizes();
  }

  @override
  void didUpdateWidget(UpNextPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.parentHeight != widget.parentHeight ||
        oldWidget.peekHeight != widget.peekHeight ||
        oldWidget.fillAvailableHeight != widget.fillAvailableHeight) {
      _updateSheetSizes();
    }
  }

  void _updateSheetSizes() {
    final minSize = widget.canBeHidden
        ? 0.0
        : (widget.parentHeight > 0
            ? (widget.peekHeight / widget.parentHeight)
            : 0.1);

    final safeTopOffset = MediaQuery.of(context).padding.top + 8.0;
    final maxSize = widget.fillAvailableHeight
        ? 1.0
        : widget.parentHeight > 0
            ? ((widget.parentHeight - safeTopOffset) / widget.parentHeight)
                .clamp(minSize + 0.1, math.max<double>(0.98, minSize + 0.15))
            : 0.95;

    if (minSize != _minSheetSize || maxSize != _maxSheetSize) {
      setState(() {
        _minSheetSize = minSize;
        _maxSheetSize = maxSize;
      });
    }
  }

  void _updateExpandedState() {
    final nowExpanded = _sheetController.size > _minSheetSize + 0.1;
    if (nowExpanded != _isExpanded) {
      setState(() => _isExpanded = nowExpanded);
      widget.controller?._expansionChanged();
    }
  }

  @override
  void dispose() {
    widget.controller?._detach();
    _sheetController.removeListener(_updateExpandedState);
    _sheetController.dispose();
    super.dispose();
  }

  void _toggleSheet() {
    if (!_sheetController.isAttached) return;
    if (_sheetController.size < _minSheetSize + 0.1) {
      _expandSheet();
    } else {
      _collapseSheet();
    }
  }

  void _expandSheet() => _moveSheet(_maxSheetSize);

  void _collapseSheet() => _moveSheet(_minSheetSize);

  void _moveSheet(double size) {
    if (!_sheetController.isAttached) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _sheetController.jumpTo(size);
    } else {
      _sheetController.animateTo(size,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutExpo);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isDesktopMode) {
      return _DesktopLayout(
        playerCubit: _playerCubit,
        visible: widget.desktopVisible && PlayerViewActivity.isActive(context),
        onCollapse: widget.onDesktopCollapse,
      );
    }

    return MediaQuery.removeViewInsets(
      context: context,
      removeBottom: true,
      child: DraggableScrollableSheet(
        controller: _sheetController,
        initialChildSize: widget.startExpanded ? _maxSheetSize : _minSheetSize,
        minChildSize: _minSheetSize,
        maxChildSize: _maxSheetSize,
        snap: true,
        snapAnimationDuration: const Duration(milliseconds: 250),
        builder: (context, scrollController) {
          return _PanelContent(
            peekHeight: widget.peekHeight,
            isExpanded: _isExpanded,
            onHeaderTap: _toggleSheet,
            onHeaderExpand: _expandSheet,
            onHeaderCollapse: _collapseSheet,
            scrollController: scrollController,
            playerCubit: _playerCubit,
          );
        },
      ),
    );
  }
}

class _PanelContent extends StatelessWidget {
  final double peekHeight;
  final bool isExpanded;
  final VoidCallback onHeaderTap;
  final VoidCallback onHeaderExpand;
  final VoidCallback onHeaderCollapse;
  final ScrollController scrollController;
  final BloomeePlayerCubit playerCubit;

  const _PanelContent({
    required this.peekHeight,
    required this.isExpanded,
    required this.onHeaderTap,
    required this.onHeaderExpand,
    required this.onHeaderCollapse,
    required this.scrollController,
    required this.playerCubit,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colorsOf(context);
    const borderRadius = _UpNextStyles.panelBorderRadius;
    return RepaintBoundary(
      child: Material(
        color: Colors.transparent,
        child: ClipRRect(
          borderRadius: borderRadius,
          child: Container(
            key: const ValueKey('up-next-surface'),
            decoration: BoxDecoration(
              // A tinted gradient keeps depth without filtering the moving
              // player behind the sheet on every drag and scroll frame.
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [colors.surfaceContainerHigh, colors.surface],
              ),
              borderRadius: borderRadius,
              border: Border(
                  top: BorderSide(color: colors.outlineVariant, width: 0.5)),
            ),
            child: SafeArea(
              top: false,
              bottom: false,
              child: LayoutBuilder(builder: (context, constraints) {
                final headerHeight =
                    math.min(peekHeight - 0.5, constraints.maxHeight);
                return Column(
                  children: [
                    _QueueHeaderGesture(
                      onTap: onHeaderTap,
                      onExpand: isExpanded ? null : onHeaderExpand,
                      onCollapse: isExpanded ? onHeaderCollapse : null,
                      child: Semantics(
                        button: true,
                        expanded: isExpanded,
                        child: SizedBox(
                          height: headerHeight,
                          child: _CompactHeader(isExpanded: isExpanded),
                        ),
                      ),
                    ),
                    Expanded(
                      child: RepaintBoundary(
                        child: CustomScrollView(
                          controller: scrollController,
                          physics: const ClampingScrollPhysics(),
                          slivers: [
                            SliverToBoxAdapter(
                                child: _QueueInfoRow(playerCubit: playerCubit)),
                            _SongListSliver(
                                playerCubit: playerCubit,
                                scrollController: scrollController,
                                isExpanded: isExpanded),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              }),
            ),
          ),
        ),
      ),
    );
  }
}

class _QueueHeaderGesture extends StatefulWidget {
  const _QueueHeaderGesture({
    required this.child,
    this.onTap,
    this.onExpand,
    this.onCollapse,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onExpand;
  final VoidCallback? onCollapse;

  @override
  State<_QueueHeaderGesture> createState() => _QueueHeaderGestureState();
}

class _QueueHeaderGestureState extends State<_QueueHeaderGesture> {
  Offset? _origin;

  void _onDragEnd(DragEndDetails details) {
    final origin = _origin;
    _origin = null;
    if (origin == null) return;
    final delta = details.globalPosition - origin;
    if (delta.dy.abs() < 40 || delta.dy.abs() <= delta.dx.abs()) return;
    if (delta.dy < 0) {
      widget.onExpand?.call();
    } else {
      widget.onCollapse?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final canSwipe = widget.onExpand != null || widget.onCollapse != null;
    return Listener(
      onPointerCancel: (_) => _origin = null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragStart:
            canSwipe ? (details) => _origin = details.globalPosition : null,
        onVerticalDragEnd: canSwipe ? _onDragEnd : null,
        onVerticalDragCancel: canSwipe ? () => _origin = null : null,
        child: widget.onTap == null
            ? widget.child
            : InkWell(onTap: widget.onTap, child: widget.child),
      ),
    );
  }
}

class _CompactHeader extends StatelessWidget {
  final bool isExpanded;
  const _CompactHeader({required this.isExpanded});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.queue_music_rounded,
              color: AppTheme.colorsOf(context)
                  .onSurfaceVariant
                  .withValues(alpha: 0.8),
              size: 18),
          const SizedBox(width: 8),
          Flexible(
            child: Text(l10n.upNextTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    _UpNextStyles.headerTextStyle(AppTheme.colorsOf(context))),
          ),
          const SizedBox(width: 6),
          AnimatedRotation(
            turns: isExpanded ? 0.5 : 0,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 200),
            child: Icon(Icons.keyboard_arrow_up_rounded,
                color: AppTheme.colorsOf(context)
                    .onSurfaceVariant
                    .withValues(alpha: 0.5),
                size: 20),
          ),
        ],
      ),
    );
  }
}

class _QueueInfoRow extends StatelessWidget {
  final BloomeePlayerCubit playerCubit;
  const _QueueInfoRow({required this.playerCubit});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: StreamBuilder<List<MediaItem>>(
              stream: playerCubit.bloomeePlayer.queue,
              initialData: playerCubit.bloomeePlayer.queue.valueOrNull,
              builder: (context, snapshot) {
                return Text(l10n.upNextItemsInQueue(snapshot.data?.length ?? 0),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _UpNextStyles.queueCountStyle(
                        AppTheme.colorsOf(context)));
              },
            ),
          ),
          const SizedBox(width: 8),
          _ClearQueueButton(playerCubit: playerCubit),
        ],
      ),
    );
  }
}

/// Pill-styled "Clear Queue" button that keeps only the currently
/// playing track and removes everything else from the queue.
class _ClearQueueButton extends StatelessWidget {
  final BloomeePlayerCubit playerCubit;
  const _ClearQueueButton({required this.playerCubit});

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colorsOf(context);
    return GestureDetector(
      onTap: () => playerCubit.bloomeePlayer.clearQueue(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: colors.outlineVariant,
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.playlist_remove_rounded,
              size: 15,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Text(
              'Clear',
              style: Default_Theme.secondoryTextStyleMedium.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: AppTheme.colorsOf(context).onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DesktopLayout extends StatelessWidget {
  final BloomeePlayerCubit playerCubit;
  final bool visible;
  final VoidCallback? onCollapse;
  const _DesktopLayout(
      {required this.playerCubit, required this.visible, this.onCollapse});

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: _GlassQueueSurface(
        playerCubit: playerCubit,
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            children: [
              _DesktopHeader(playerCubit: playerCubit, onCollapse: onCollapse),
              const _HairlineDivider(),
              Expanded(
                  child: _DesktopSongList(
                      playerCubit: playerCubit, visible: visible)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Dark, see-through glass with a rim light tinted by the current cover.
///
/// The ambient artwork behind the panel is already a pre-blurred texture, so
/// a translucent tint reads as frosted glass without a BackdropFilter (which
/// would re-blur the window on every scroll and transition frame). The light
/// is painted on its own layer and only repaints when the cover changes.
class _GlassQueueSurface extends StatefulWidget {
  final BloomeePlayerCubit playerCubit;
  final Widget child;
  const _GlassQueueSurface({required this.playerCubit, required this.child});

  static const radius = 22.0;

  @override
  State<_GlassQueueSurface> createState() => _GlassQueueSurfaceState();
}

class _GlassQueueSurfaceState extends State<_GlassQueueSurface> {
  static const _neutralLight = Color(0xFFDDE4F0);
  StreamSubscription<String>? _artSub;
  Color _light = _neutralLight;
  String _artUrl = '';

  @override
  void initState() {
    super.initState();
    _artSub = widget.playerCubit.bloomeePlayer.mediaItem
        .map((item) {
          if (item == null) return '';
          final thumb = mediaItemToTrack(item).thumbnail;
          return thumb.urlLow ?? thumb.url;
        })
        .distinct()
        .listen(_onArtwork);
  }

  void _onArtwork(String url) {
    _artUrl = url;
    final cached = ArtworkGlowColor.cached(url);
    if (cached != null) {
      _setLight(cached);
      return;
    }
    ArtworkGlowColor.resolve(url).then((color) {
      if (mounted && url == _artUrl) _setLight(color ?? _neutralLight);
    });
  }

  void _setLight(Color color) {
    if (color != _light) setState(() => _light = color);
  }

  @override
  void dispose() {
    _artSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final colors = AppTheme.colorsOf(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(_GlassQueueSurface.radius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(
            key: const ValueKey('up-next-surface'),
            color: colors.surfaceContainerLow,
          ),
          RepaintBoundary(
            child: TweenAnimationBuilder<Color?>(
              tween: ColorTween(end: _light),
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 700),
              curve: Curves.easeOutCubic,
              builder: (context, color, _) => CustomPaint(
                painter: _GlassLightPainter(color ?? _neutralLight, colors),
              ),
            ),
          ),
          widget.child,
        ],
      ),
    );
  }
}

class _GlassLightPainter extends CustomPainter {
  final Color light;
  final ColorScheme colors;
  const _GlassLightPainter(this.light, this.colors);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final shortest = size.shortestSide;
    final isLight = colors.brightness == Brightness.light;

    // Light spilling in from the top-left corner.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          colors: [
            light.withValues(alpha: isLight ? 0.10 : 0.16),
            light.withValues(alpha: 0.06),
            light.withValues(alpha: 0),
          ],
          stops: const [0, 0.45, 1],
        ).createShader(
            Rect.fromCircle(center: Offset.zero, radius: shortest * 0.95)),
    );

    // A faint counter-reflection in the opposite corner.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          colors: [light.withValues(alpha: 0.07), light.withValues(alpha: 0)],
        ).createShader(
            Rect.fromCircle(center: rect.bottomRight, radius: shortest * 0.7)),
    );

    // Soft top sheen, like the upper face of a glass pane.
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, 140),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: 0.05),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromLTWH(0, 0, size.width, 140)),
    );

    final rim = RRect.fromRectAndRadius(
      rect.deflate(0.5),
      const Radius.circular(_GlassQueueSurface.radius - 0.5),
    );

    // Edge: lit at the top-left, fading to a hairline, catching a little
    // light again at the bottom-right.
    canvas.drawRRect(
      rim,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            light.withValues(alpha: 0.75),
            light.withValues(alpha: 0.22),
            colors.outlineVariant,
            colors.outlineVariant,
            light.withValues(alpha: 0.25),
          ],
          stops: const [0, 0.16, 0.38, 0.82, 1],
        ).createShader(rect),
    );

    // Specular hot spot on the corner itself.
    canvas.drawRRect(
      rim,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..shader = RadialGradient(
          colors: [
            Colors.white.withValues(alpha: 0.85),
            light.withValues(alpha: 0.55),
            light.withValues(alpha: 0),
          ],
          stops: const [0, 0.3, 1],
        ).createShader(Rect.fromCircle(
            center: const Offset(_GlassQueueSurface.radius * 0.6,
                _GlassQueueSurface.radius * 0.6),
            radius: 120)),
    );
  }

  @override
  bool shouldRepaint(_GlassLightPainter oldDelegate) =>
      oldDelegate.light != light || oldDelegate.colors != colors;
}

class _DesktopHeader extends StatelessWidget {
  final BloomeePlayerCubit playerCubit;
  final VoidCallback? onCollapse;
  const _DesktopHeader({required this.playerCubit, this.onCollapse});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 10, 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  l10n.upNextTitle,
                  maxLines: 1,
                  style: Default_Theme.secondoryTextStyleMedium.copyWith(
                    color: AppTheme.colorsOf(context).onSurface,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 2),
                StreamBuilder<int>(
                  stream: playerCubit.bloomeePlayer.queue
                      .map((q) => q.length)
                      .distinct(),
                  initialData:
                      playerCubit.bloomeePlayer.queue.valueOrNull?.length ?? 0,
                  builder: (context, snapshot) => Text(
                    l10n.upNextItemsInQueue(snapshot.data ?? 0),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Default_Theme.secondoryTextStyleMedium.copyWith(
                      color: AppTheme.colorsOf(context).onSurfaceVariant,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
          _GlassPillButton(
            icon: Icons.playlist_remove_rounded,
            label: 'Clear',
            onTap: playerCubit.bloomeePlayer.clearQueue,
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            onPressed: onCollapse,
            iconSize: 20,
            splashRadius: 18,
            color: AppTheme.colorsOf(context).onSurfaceVariant,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
    return _QueueHeaderGesture(onCollapse: onCollapse, child: header);
  }
}

class _GlassPillButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _GlassPillButton(
      {required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colorsOf(context);
    final fg = colors.onSurfaceVariant;
    return Material(
      color: colors.surfaceContainerHighest,
      shape: StadiumBorder(side: BorderSide(color: colors.outlineVariant)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        hoverColor: colors.onSurface.withValues(alpha: 0.08),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 6),
              Text(
                label,
                style: Default_Theme.secondoryTextStyleMedium.copyWith(
                    fontSize: 12, fontWeight: FontWeight.w600, color: fg),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HairlineDivider extends StatelessWidget {
  const _HairlineDivider();

  @override
  Widget build(BuildContext context) {
    final border = AppTheme.colorsOf(context).outlineVariant;
    return Container(
      height: 1,
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [
          border.withValues(alpha: 0),
          border,
          border.withValues(alpha: 0),
        ]),
      ),
    );
  }
}

class _DesktopSongList extends StatefulWidget {
  final BloomeePlayerCubit playerCubit;
  final bool visible;
  const _DesktopSongList({required this.playerCubit, required this.visible});

  @override
  State<_DesktopSongList> createState() => _DesktopSongListState();
}

class _DesktopSongListState extends State<_DesktopSongList> {
  final ScrollController _scrollController = ScrollController();
  String? _lastAnchorId;
  bool _alignOnOpen = true;

  late final _player = widget.playerCubit.bloomeePlayer;

  // Ignore metadata refreshes, but rebuild when a temporary song becomes
  // the actual queue entry with the same id.
  late final _selection = _player.mediaItem
      .map((item) => (item?.id, _player.temporaryQueueAnchorIndex != null))
      .distinct();

  @override
  void didUpdateWidget(_DesktopSongList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.visible && widget.visible) _alignOnOpen = true;
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<MediaItem>>(
      stream: widget.playerCubit.bloomeePlayer.queue,
      initialData: widget.playerCubit.bloomeePlayer.queue.valueOrNull,
      builder: (context, queueSnapshot) {
        if (!queueSnapshot.hasData) {
          return Center(
              child: CircularProgressIndicator(
                  color: AppTheme.colorsOf(context).onSurfaceVariant));
        }
        final queue = queueSnapshot.data!;

        return StreamBuilder<(String?, bool)>(
          stream: _selection,
          initialData: (
            _player.mediaItem.valueOrNull?.id,
            _player.temporaryQueueAnchorIndex != null,
          ),
          builder: (context, selection) {
            final temporaryIndex = _player.temporaryQueueAnchorIndex;
            final currentId =
                temporaryIndex == null ? selection.data?.$1 : null;
            final anchor = temporaryIndex ??
                queue.indexWhere((item) => item.id == currentId);
            final anchorId = _queueAnchorId(queue, anchor);
            const top = 6.0;
            if (widget.visible && (_alignOnOpen || anchorId != _lastAnchorId)) {
              final jump = _alignOnOpen;
              _alignOnOpen = false;
              _lastAnchorId = anchorId;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted || !widget.visible) return;
                if (anchorId == null && !jump) return;
                _positionQueue(context, _scrollController,
                    anchorId == null ? 0 : top + anchor * _queueItemHeight,
                    opening: jump);
              });
            }

            final keys = _queueKeys(queue);
            return LayoutBuilder(builder: (context, constraints) {
              return ReorderableListView.builder(
                scrollController: _scrollController,
                padding: EdgeInsets.fromLTRB(
                    6,
                    top,
                    6,
                    _queueBottomSpace(
                        constraints.maxHeight, queue.length, anchor, 12)),
                itemCount: queue.length,
                itemExtent: _queueItemHeight,
                onReorder: widget.playerCubit.bloomeePlayer.moveQueueItem,
                buildDefaultDragHandles: false,
                proxyDecorator: _queueProxyDecorator,
                itemBuilder: (context, index) {
                  return _QueueItem(
                    key: keys[index],
                    mediaItem: queue[index],
                    index: index,
                    queueLength: queue.length,
                    nextIndex: anchor + 1,
                    playerCubit: widget.playerCubit,
                    isDesktop: true,
                    isPlaying: queue[index].id == currentId,
                  );
                },
              );
            });
          },
        );
      },
    );
  }
}

class _SongListSliver extends StatefulWidget {
  final BloomeePlayerCubit playerCubit;
  final ScrollController scrollController;
  final bool isExpanded;
  const _SongListSliver(
      {required this.playerCubit,
      required this.scrollController,
      required this.isExpanded});

  @override
  State<_SongListSliver> createState() => _SongListSliverState();
}

class _SongListSliverState extends State<_SongListSliver> {
  String? _lastAnchorId;
  bool _alignOnOpen = true;

  @override
  void didUpdateWidget(_SongListSliver oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isExpanded && widget.isExpanded) _alignOnOpen = true;
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<MediaItem>>(
      stream: widget.playerCubit.bloomeePlayer.queue,
      initialData: widget.playerCubit.bloomeePlayer.queue.valueOrNull,
      builder: (context, queueSnapshot) {
        if (!queueSnapshot.hasData) {
          return const SliverToBoxAdapter(child: SizedBox.shrink());
        }
        final queue = queueSnapshot.data!;

        return StreamBuilder<MediaItem?>(
          stream: widget.playerCubit.bloomeePlayer.mediaItem,
          initialData: widget.playerCubit.bloomeePlayer.mediaItem.valueOrNull,
          builder: (context, mediaSnapshot) {
            final temporaryIndex =
                widget.playerCubit.bloomeePlayer.temporaryQueueAnchorIndex;
            final currentId =
                temporaryIndex == null ? mediaSnapshot.data?.id : null;
            final anchor = temporaryIndex ??
                queue.indexWhere((item) => item.id == currentId);
            final anchorId = _queueAnchorId(queue, anchor);
            final keys = _queueKeys(queue);
            final bottom = MediaQuery.paddingOf(context).bottom + 20;
            final rows = SliverReorderableList(
              itemCount: queue.length,
              itemExtent: _queueItemHeight,
              onReorder: widget.playerCubit.bloomeePlayer.moveQueueItem,
              proxyDecorator: _queueProxyDecorator,
              itemBuilder: (context, index) {
                return _QueueItem(
                  key: keys[index],
                  mediaItem: queue[index],
                  index: index,
                  queueLength: queue.length,
                  nextIndex: anchor + 1,
                  playerCubit: widget.playerCubit,
                  isDesktop: false,
                  isPlaying: queue[index].id == currentId,
                );
              },
            );
            return SliverLayoutBuilder(builder: (context, constraints) {
              if (widget.isExpanded &&
                  (_alignOnOpen || anchorId != _lastAnchorId)) {
                final jump = _alignOnOpen;
                _alignOnOpen = false;
                _lastAnchorId = anchorId;
                final target = anchorId == null
                    ? 0.0
                    : constraints.precedingScrollExtent +
                        anchor * _queueItemHeight;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted || !widget.isExpanded) return;
                  if (anchorId == null && !jump) return;
                  _positionQueue(context, widget.scrollController, target,
                      opening: jump);
                });
              }
              return SliverMainAxisGroup(slivers: [
                rows,
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: _queueBottomSpace(
                        constraints.viewportMainAxisExtent,
                        queue.length,
                        anchor,
                        bottom),
                  ),
                ),
              ]);
            });
          },
        );
      },
    );
  }
}

const _queueItemHeight = 70.0;

double _queueBottomSpace(
    double viewport, int count, int index, double minimum) {
  if (index < 0 || index >= count) return minimum;
  // Even the last row must be able to reach the top of the viewport.
  return math.max(minimum, viewport - (count - index) * _queueItemHeight);
}

void _positionQueue(
    BuildContext context, ScrollController controller, double offset,
    {required bool opening}) {
  if (!controller.hasClients) return;
  final position = controller.position;
  final target =
      offset.clamp(position.minScrollExtent, position.maxScrollExtent);
  // Skip intervening thumbnails when opening a long queue.
  if (opening || MediaQuery.disableAnimationsOf(context)) {
    controller.jumpTo(target);
  } else {
    unawaited(controller.animateTo(target,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic));
  }
}

String? _queueAnchorId(List<MediaItem> queue, int index) =>
    index >= 0 && index < queue.length ? queue[index].id : null;

/// Keys that survive reorders and removals: the track id plus which copy of
/// it this is. Index-based keys remounted every row (and re-decoded every
/// thumbnail) on each move.
List<Key> _queueKeys(List<MediaItem> queue) {
  final seen = <String, int>{};
  return [
    for (final item in queue)
      ValueKey(
          '${item.id}#${seen.update(item.id, (n) => n + 1, ifAbsent: () => 0)}'),
  ];
}

/// The row being dragged: lifted onto a slightly lighter surface with a
/// soft neutral shadow, no accent outline.
Widget _queueProxyDecorator(
    Widget child, int index, Animation<double> animation) {
  return AnimatedBuilder(
    animation: animation,
    builder: (context, child) {
      final t = Curves.easeOutCubic.transform(animation.value);
      return Transform.scale(
        scale: 1 + 0.02 * t,
        child: Material(
          elevation: 10 * t,
          color: AppTheme.colorsOf(context)
              .surfaceContainerHighest
              .withValues(alpha: t),
          shadowColor: Colors.black,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
      );
    },
    child: child,
  );
}

/// One queue row.
///
/// The trailing handle owns drag gestures; the rest of the row can scroll,
/// play the song, or swipe to remove on touch.
class _QueueItem extends StatefulWidget {
  final MediaItem mediaItem;
  final int index;
  final int queueLength;
  final int nextIndex;
  final BloomeePlayerCubit playerCubit;
  final bool isDesktop;
  final bool isPlaying;

  const _QueueItem({
    super.key,
    required this.mediaItem,
    required this.index,
    required this.queueLength,
    required this.nextIndex,
    required this.playerCubit,
    required this.isDesktop,
    required this.isPlaying,
  });

  @override
  State<_QueueItem> createState() => _QueueItemState();
}

class _QueueItemState extends State<_QueueItem> {
  bool _hovered = false;

  void _setHovered(bool value) {
    if (_hovered != value) setState(() => _hovered = value);
  }

  void _openOptions(Track track) => showMoreBottomSheet(
        context,
        track,
        showAddToQueue: false,
        showPlayNext: false,
        showSinglePlay: true,
      );

  void _remove() =>
      widget.playerCubit.bloomeePlayer.removeQueueItemAt(widget.index);

  int _liveIndex(List<MediaItem> queue) {
    final index = widget.index;
    if (index < queue.length && queue[index].id == widget.mediaItem.id) {
      return index;
    }
    return queue.indexWhere((item) => item.id == widget.mediaItem.id);
  }

  void _moveNext() {
    final player = widget.playerCubit.bloomeePlayer;
    final queue = player.queue.valueOrNull;
    if (queue == null) return;
    final index = _liveIndex(queue);
    final currentId = player.mediaItem.valueOrNull?.id;
    final current = player.temporaryQueueAnchorIndex ??
        queue.indexWhere((item) => item.id == currentId);
    if (index < 0 || index == current || index == current + 1) return;
    // Queue moves take an insertion slot before removing the original row.
    unawaited(player.moveQueueItem(index, current + 1));
  }

  void _moveBy(int offset) {
    final player = widget.playerCubit.bloomeePlayer;
    final queue = player.queue.valueOrNull;
    if (queue == null) return;
    final index = _liveIndex(queue);
    final to = index + offset;
    if (index < 0 || to < 0 || to >= queue.length) return;
    unawaited(player.moveQueueItem(index, offset > 0 ? to + 1 : to));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final track = mediaItemToTrack(widget.mediaItem);
    final playing = widget.isPlaying;
    final isAnchor = widget.index == widget.nextIndex - 1;
    final canRemove = !playing && !isAnchor;
    final desktop = widget.isDesktop;
    final colors = AppTheme.colorsOf(context);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 120);
    final canReorder = widget.queueLength > 1;

    final fill = playing
        ? AppTheme.colorsOf(context)
            .primary
            .withValues(alpha: _hovered ? 0.11 : 0.08)
        : _hovered
            ? AppTheme.colorsOf(context).onSurface.withValues(alpha: 0.06)
            : Colors.transparent;

    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: AnimatedContainer(
        duration: duration,
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(12),
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () =>
              widget.playerCubit.bloomeePlayer.skipToQueueItem(widget.index),
          onSecondaryTap: () => _openOptions(track),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 4, 0),
            child: Row(
              children: [
                _QueueArtwork(track: track, playing: playing),
                const SizedBox(width: 12),
                Expanded(child: _QueueText(track: track, playing: playing)),
                const SizedBox(width: 4),
                if (desktop)
                  AnimatedOpacity(
                    duration: duration,
                    opacity: _hovered && canRemove ? 1 : 0,
                    child: IgnorePointer(
                      ignoring: !_hovered || !canRemove,
                      child: _QueueAction(
                        icon: Icons.close_rounded,
                        tooltip: l10n.tooltipRemoveFromQueue,
                        onTap: _remove,
                      ),
                    ),
                  ),
                _QueueAction(
                  icon: Icons.more_horiz_rounded,
                  tooltip: l10n.tooltipMoreOptions,
                  onTap: () => _openOptions(track),
                ),
                SizedBox.square(
                  dimension: 48,
                  child: IconButton(
                    tooltip: l10n.playerPlayNext,
                    color: colors.onSurfaceVariant,
                    onPressed: !canRemove || widget.index == widget.nextIndex
                        ? null
                        : _moveNext,
                    icon:
                        const Icon(Icons.vertical_align_top_rounded, size: 20),
                  ),
                ),
                SizedBox.square(
                  dimension: 48,
                  child: ReorderableDragStartListener(
                    index: widget.index,
                    enabled: canReorder,
                    child: Tooltip(
                      message: l10n.libraryReorderHint,
                      // A touch long-press tooltip would consume the drag.
                      triggerMode: TooltipTriggerMode.manual,
                      child: PopupMenuButton<int>(
                        enabled: canReorder,
                        tooltip: '',
                        icon: Icon(Icons.drag_handle_rounded,
                            size: 20, color: colors.onSurfaceVariant),
                        onSelected: _moveBy,
                        itemBuilder: (context) => [
                          if (widget.index > 0)
                            PopupMenuItem(
                                value: -1, child: Text(l10n.stemQueueMoveUp)),
                          if (widget.index + 1 < widget.queueLength)
                            PopupMenuItem(
                                value: 1, child: Text(l10n.stemQueueMoveDown)),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (desktop) {
      return MouseRegion(
        onEnter: (_) => _setHovered(true),
        onExit: (_) => _setHovered(false),
        child: row,
      );
    }

    return Dismissible(
      key: ValueKey('dismiss_${widget.key}'),
      direction:
          canRemove ? DismissDirection.startToEnd : DismissDirection.none,
      onDismissed: (_) => _remove(),
      background: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Container(
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.only(left: 20),
          decoration: BoxDecoration(
            color: AppTheme.colorsOf(context).primary.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(
            Icons.remove_circle_outline_rounded,
            size: 20,
            color: AppTheme.colorsOf(context).primary.withValues(alpha: 0.9),
          ),
        ),
      ),
      child: row,
    );
  }
}

class _QueueArtwork extends StatelessWidget {
  final Track track;
  final bool playing;
  const _QueueArtwork({required this.track, required this.playing});

  @override
  Widget build(BuildContext context) {
    final url = track.thumbnail.urlLow ?? track.thumbnail.url;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox.square(
        dimension: 48,
        child: Stack(
          fit: StackFit.expand,
          children: [
            LoadImageCached(
              imageUrl: url,
              fallbackUrl: url,
              fit: BoxFit.cover,
              width: 48,
              height: 48,
            ),
            if (playing)
              ColoredBox(
                color: Colors.black.withValues(alpha: 0.45),
                child: const Icon(
                  FontAwesome.chart_simple_solid,
                  size: 14,
                  color: Colors.white,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _QueueText extends StatelessWidget {
  final Track track;
  final bool playing;
  const _QueueText({required this.track, required this.playing});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          track.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Default_Theme.secondoryTextStyle.merge(TextStyle(
            color: playing
                ? AppTheme.colorsOf(context).primary
                : AppTheme.colorsOf(context).onSurface,
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.1,
          )),
        ),
        const SizedBox(height: 3),
        TrackMetadataLinks(
          track: track,
          style: Default_Theme.secondoryTextStyle.merge(TextStyle(
            color: AppTheme.colorsOf(context).onSurfaceVariant,
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
          )),
        ),
      ],
    );
  }
}

/// Small icon button: the icon brightens on hover; no circular splash.
class _QueueAction extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _QueueAction(
      {required this.icon, required this.tooltip, required this.onTap});

  @override
  State<_QueueAction> createState() => _QueueActionState();
}

class _QueueActionState extends State<_QueueAction> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: SizedBox(
            width: 34,
            height: 40,
            child: Icon(
              widget.icon,
              size: 19,
              color: AppTheme.colorsOf(context)
                  .onSurfaceVariant
                  .withValues(alpha: _hovered ? 0.95 : 0.55),
            ),
          ),
        ),
      ),
    );
  }
}
