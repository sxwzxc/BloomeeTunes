import 'dart:async';
import 'dart:math' as math;
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/utils/artwork_glow_color.dart';
import 'package:Bloomee/core/adapters/track_adapter.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:Bloomee/core/models/exported.dart' hide MediaItem;
import 'package:Bloomee/screens/widgets/media_metadata_links.dart';
import 'package:Bloomee/utils/load_image.dart';

import 'more_bottom_sheet.dart';
import 'interaction_motion.dart';
import 'panel_scroll_handoff.dart';
import 'reorder_motion_proxy.dart';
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

class _QueueUpdates extends InheritedWidget {
  const _QueueUpdates(
      {required this.demand, required this.count, required super.child});

  final ValueNotifier<bool> demand;
  final Stream<int> count;

  static _QueueUpdates of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_QueueUpdates>()!;

  static Stream<T> whileVisible<T>(
          ValueNotifier<bool> demand, Stream<T> source) =>
      Stream.multi((output) {
        StreamSubscription<T>? upstream;

        // Lifecycle changes can arrive when Flutter will not produce a frame.
        void sync() {
          if (demand.value) {
            upstream ??= source.listen(output.add, onError: output.addError);
          } else {
            unawaited(upstream?.cancel());
            upstream = null;
          }
        }

        demand.addListener(sync);
        output.onCancel = () async {
          demand.removeListener(sync);
          await upstream?.cancel();
        };
        sync();
      }, isBroadcast: true);

  @override
  bool updateShouldNotify(_QueueUpdates oldWidget) =>
      demand != oldWidget.demand;
}

class UpNextPanelController extends ChangeNotifier {
  VoidCallback? _toggleListener;
  VoidCallback? _expandListener;
  VoidCallback? _collapseListener;
  bool Function()? _isExpandedGetter;
  bool Function()? _isCoveringGetter;
  MotionDrag? Function()? _openDrag;

  bool get isExpanded => _isExpandedGetter?.call() ?? false;
  bool get isCovering => _isCoveringGetter?.call() ?? false;
  MotionDrag? beginOpening() => _openDrag?.call();

  void toggle() => _toggleListener?.call();

  void expand() => _expandListener?.call();

  void _expansionChanged() => notifyListeners();

  bool collapse() {
    if (isCovering) {
      _collapseListener?.call();
      return true;
    }
    return false;
  }

  void _attach(
      {required VoidCallback toggle,
      required VoidCallback expand,
      required VoidCallback collapse,
      required bool Function() isExpanded,
      required bool Function() isCovering,
      required MotionDrag? Function() openDrag}) {
    _toggleListener = toggle;
    _expandListener = expand;
    _collapseListener = collapse;
    _isExpandedGetter = isExpanded;
    _isCoveringGetter = isCovering;
    _openDrag = openDrag;
  }

  void _detach() {
    _toggleListener = null;
    _expandListener = null;
    _collapseListener = null;
    _isExpandedGetter = null;
    _isCoveringGetter = null;
    _openDrag = null;
  }
}

class UpNextPanel extends StatefulWidget {
  const UpNextPanel({
    super.key,
    required this.peekHeight,
    required this.parentHeight,
    this.isDesktopMode = false,
    this.adaptiveDesktopRows = false,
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
  final bool adaptiveDesktopRows;
  final bool desktopVisible;
  final bool startExpanded;
  final bool canBeHidden;
  final bool fillAvailableHeight;
  final UpNextPanelController? controller;
  final VoidCallback? onDesktopCollapse;

  @override
  State<UpNextPanel> createState() => _UpNextPanelState();
}

class _UpNextPanelState extends State<UpNextPanel>
    with SingleTickerProviderStateMixin {
  late final MotionPosition _position;
  late final PanelScrollController _scroll;
  late final AppLifecycleListener _lifecycle;
  final _focus = FocusScopeNode(debugLabel: 'Playback queue');
  FocusNode? _sourceFocus;
  FocusNode? _previewFocus;
  late bool _isExpanded;
  bool _onScreen = false;
  final _demand = ValueNotifier(false);
  late final _count = _QueueUpdates.whileVisible(_demand,
      _playerCubit.bloomeePlayer.queue.map((items) => items.length).distinct());
  bool _moving = false;
  bool _desktopRetain = false;
  Timer? _desktopReleaseTimer;
  double _height = 0;
  double _travel = 0;
  Size? _window;
  late final BloomeePlayerCubit _playerCubit;
  bool get _covering => !widget.isDesktopMode && (_isExpanded || _moving);

  bool get _queueVisible =>
      !widget.isDesktopMode ||
      widget.desktopVisible ||
      _desktopRetain ||
      _moving;

  @override
  void initState() {
    super.initState();
    _playerCubit = context.read<BloomeePlayerCubit>();
    _isExpanded = widget.startExpanded;
    _position = MotionPosition(this);
    _scroll = PanelScrollController(
      panelOffset: () => _position.value,
      startPanelDrag: () => _isExpanded && !_moving ? _beginDrag(false) : null,
    );
    _lifecycle = AppLifecycleListener(
        onInactive: _abort, onStateChange: (_) => _syncDemand());
    _attach();
  }

  void _syncDemand() {
    _demand.value = _onScreen && PlayerViewActivity.windowVisible;
  }

  void _attach() => widget.controller?._attach(
        toggle: _toggleSheet,
        expand: _expandSheet,
        collapse: _collapseSheet,
        isExpanded: () => _isExpanded,
        isCovering: () => _covering,
        openDrag: () => _isExpanded || _moving ? null : _beginDrag(true),
      );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateSheetSizes();
    if (_moving && ModalRoute.isCurrentOf(context) == false) _abortLater();
  }

  @override
  void didUpdateWidget(UpNextPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?._detach();
      _attach();
    }
    if (widget.isDesktopMode &&
        oldWidget.desktopVisible != widget.desktopVisible) {
      _desktopReleaseTimer?.cancel();
      if (!widget.desktopVisible) {
        _desktopRetain = true;
        _desktopReleaseTimer = Timer(const Duration(milliseconds: 320), () {
          if (mounted && !widget.desktopVisible && !_moving) {
            setState(() => _desktopRetain = false);
          }
        });
      } else {
        _desktopRetain = false;
      }
    }
    _updateSheetSizes();
  }

  void _updateSheetSizes() {
    final window = MediaQuery.sizeOf(context);
    final parent = math.max(0.0, widget.parentHeight);
    final peek = widget.canBeHidden ? 0.0 : math.min(widget.peekHeight, parent);
    final height = widget.fillAvailableHeight
        ? parent
        : math.max(peek, parent - MediaQuery.paddingOf(context).top - 8);
    if (_height == height && _travel == height - peek && _window == window)
      return;
    _window = window;
    _height = height;
    _travel = height - peek;
    if (_moving)
      _abortLater();
    else
      _position.reset(_isExpanded ? 0 : _travel);
  }

  void _abortLater() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _abort();
      });

  void _abort() {
    if (!_moving) return;
    _position.reset(_isExpanded ? 0 : _travel);
    _finish(_isExpanded);
  }

  @override
  void dispose() {
    _desktopReleaseTimer?.cancel();
    widget.controller?._detach();
    _position.dispose();
    _scroll.dispose();
    _lifecycle.dispose();
    _demand.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _toggleSheet() => _isExpanded ? _collapseSheet() : _expandSheet();
  void _expandSheet() => _moveSheet(true);
  void _collapseSheet() => _moving ? _abort() : _moveSheet(false);

  void _begin() {
    if (_moving) return;
    _previewFocus = FocusManager.instance.primaryFocus;
    if (!_isExpanded) _sourceFocus = _previewFocus;
    setState(() => _moving = true);
    widget.controller?._expansionChanged();
  }

  void _finish(bool open) {
    final changed = open != _isExpanded;
    final destination = !changed
        ? _previewFocus
        : open
            ? _focus
            : _sourceFocus;
    _previewFocus = null;
    setState(() {
      _moving = false;
      _isExpanded = open;
    });
    widget.controller?._expansionChanged();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _moving ||
          _isExpanded != open ||
          ModalRoute.isCurrentOf(context) == false) return;
      if (destination?.context != null) destination?.requestFocus();
    });
  }

  void _moveSheet(bool open) {
    if (_travel <= 0 || open == _isExpanded) return;
    _begin();
    _position.settle(open ? 0 : _travel,
        reduced: MediaQuery.disableAnimationsOf(context),
        onDone: () => _finish(open));
  }

  MotionDrag? _beginDrag(bool opening) {
    if (opening == _isExpanded ||
        _travel <= 0 ||
        ModalRoute.isCurrentOf(context) == false) return null;
    _begin();
    return _position.drag(
        source: opening ? _travel : 0,
        target: opening ? 0 : _travel,
        direction: opening ? -1 : 1,
        rule: MotionRule.panel,
        reduced: MediaQuery.disableAnimationsOf(context),
        commit: () => _finish(opening),
        restored: () => _finish(!opening),
        valid: () => mounted && ModalRoute.isCurrentOf(context) != false);
  }

  @override
  Widget build(BuildContext context) {
    final hidden = !widget.isDesktopMode && !_covering && widget.canBeHidden;
    _onScreen = !hidden &&
        _queueVisible &&
        PlayerViewActivity.canUpdate(context) &&
        ModalRoute.isCurrentOf(context) != false;
    _syncDemand();
    return _QueueUpdates(
      demand: _demand,
      count: _count,
      child: widget.isDesktopMode
          ? _DesktopLayout(
              playerCubit: _playerCubit,
              adaptiveRows: widget.adaptiveDesktopRows,
              visible: widget.desktopVisible && _onScreen,
              onCollapse: widget.onDesktopCollapse,
            )
          : _buildMobile(context, hidden),
    );
  }

  Widget _buildMobile(BuildContext context, bool hidden) {
    return MediaQuery.removeViewInsets(
      context: context,
      removeBottom: true,
      child: Offstage(
        offstage: hidden,
        child: ClipRect(
            child: Stack(fit: StackFit.expand, children: [
          // Full-height sheets leave the player untouched outside their clip.
          if (_covering && !widget.fillAvailableHeight)
            IgnorePointer(
                child: ListenableBuilder(
              listenable: _position,
              builder: (context, _) => ColoredBox(
                  color: Colors.black.withValues(
                      alpha: _travel == 0
                          ? 0
                          : .20 *
                              (1 -
                                  (_position.value / _travel)
                                      .clamp(0.0, 1.0)))),
            )),
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            height: _height,
            child: ListenableBuilder(
                listenable: _position,
                builder: (context, child) => Transform.translate(
                    offset: Offset(0, _position.value.clamp(0.0, _travel)),
                    child: child),
                child: ExcludeSemantics(
                    excluding: !_isExpanded || _moving,
                    child: ExcludeFocus(
                        excluding: !_isExpanded || _moving,
                        child: FocusScope(
                            node: _focus,
                            child: _PanelContent(
                              peekHeight: widget.peekHeight,
                              isExpanded: _isExpanded,
                              position: _position,
                              travel: _travel,
                              onHeaderTap: _toggleSheet,
                              onHeaderDrag: (delta) =>
                                  delta.sign == (_isExpanded ? 1 : -1)
                                      ? _beginDrag(!_isExpanded)
                                      : null,
                              scrollController: _scroll,
                              playerCubit: _playerCubit,
                            ))))),
          ),
          if (_moving)
            Positioned.fill(
                child: MotionRegion(
              vertical: true,
              axisOnHold: Axis.vertical,
              hold: () => _position.settling ? _beginDrag(!_isExpanded) : null,
              start: (_, __) => null,
              behavior: HitTestBehavior.opaque,
              child: const SizedBox.expand(),
            )),
        ])),
      ),
    );
  }
}

class _PanelContent extends StatelessWidget {
  final double peekHeight;
  final bool isExpanded;
  final VoidCallback onHeaderTap;
  final MotionDrag? Function(double) onHeaderDrag;
  final ScrollController scrollController;
  final BloomeePlayerCubit playerCubit;
  final MotionPosition position;
  final double travel;

  const _PanelContent({
    required this.peekHeight,
    required this.isExpanded,
    required this.onHeaderTap,
    required this.onHeaderDrag,
    required this.scrollController,
    required this.playerCubit,
    required this.position,
    required this.travel,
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
                    MotionRegion(
                      vertical: true,
                      enabled: mobileMotionPlatform,
                      start: (_, delta) => onHeaderDrag(delta),
                      child: InkWell(
                          onTap: onHeaderTap,
                          child: Semantics(
                            button: true,
                            expanded: isExpanded,
                            child: SizedBox(
                              height: headerHeight,
                              child: _CompactHeader(
                                  isExpanded: isExpanded,
                                  position: position,
                                  travel: travel,
                                  playerCubit: playerCubit),
                            ),
                          )),
                    ),
                    Expanded(
                      child: RepaintBoundary(
                        child: CustomScrollView(
                          controller: scrollController,
                          physics: const AlwaysScrollableScrollPhysics(
                              parent: ClampingScrollPhysics()),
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

class _CompactHeader extends StatelessWidget {
  final bool isExpanded;
  final MotionPosition position;
  final double travel;
  final BloomeePlayerCubit playerCubit;
  const _CompactHeader(
      {required this.isExpanded,
      required this.position,
      required this.travel,
      required this.playerCubit});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = AppTheme.colorsOf(context);
    final queue = playerCubit.bloomeePlayer.queue;
    return Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      Container(
          width: 32,
          height: 4,
          decoration: BoxDecoration(
              color: colors.onSurfaceVariant,
              borderRadius: BorderRadius.circular(2))),
      const SizedBox(height: 4),
      Flexible(
          child: Center(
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
                  style: _UpNextStyles.headerTextStyle(
                      AppTheme.colorsOf(context))),
            ),
            const SizedBox(width: 6),
            StreamBuilder<int>(
                stream: _QueueUpdates.of(context).count,
                builder: (context, _) => ExcludeSemantics(
                    child: Text('${queue.valueOrNull?.length ?? 0}',
                        style: _UpNextStyles.queueCountStyle(colors)))),
            ListenableBuilder(
              listenable: position,
              builder: (context, icon) => Transform.rotate(
                  angle: math.pi *
                      ((travel <= 0 || MediaQuery.disableAnimationsOf(context))
                          ? (isExpanded ? 1 : 0)
                          : (1 - position.value / travel).clamp(0.0, 1.0)),
                  child: icon),
              child: Icon(Icons.keyboard_arrow_up_rounded,
                  color: AppTheme.colorsOf(context)
                      .onSurfaceVariant
                      .withValues(alpha: 0.5),
                  size: 20),
            ),
          ],
        ),
      ))
    ]);
  }
}

class _QueueInfoRow extends StatelessWidget {
  final BloomeePlayerCubit playerCubit;
  const _QueueInfoRow({required this.playerCubit});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final queue = playerCubit.bloomeePlayer.queue;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: StreamBuilder<int>(
              stream: _QueueUpdates.of(context).count,
              builder: (context, _) {
                return Text(
                    l10n.upNextItemsInQueue(queue.valueOrNull?.length ?? 0),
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
  final bool adaptiveRows;
  final VoidCallback? onCollapse;
  const _DesktopLayout(
      {required this.playerCubit,
      required this.visible,
      required this.adaptiveRows,
      this.onCollapse});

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
                      playerCubit: playerCubit,
                      visible: visible,
                      adaptiveRows: adaptiveRows)),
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
  late final _demand = _QueueUpdates.of(context).demand;
  StreamSubscription<String>? _artSub;
  Color _light = _neutralLight;
  String _artUrl = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _artSub ??= _QueueUpdates.whileVisible(
            _demand,
            widget.playerCubit.bloomeePlayer.mediaItem.map((item) {
              if (item == null) return '';
              final thumb = mediaItemToTrack(item).thumbnail;
              return thumb.urlLow ?? thumb.url;
            }).distinct())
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
      if (mounted && _demand.value && url == _artUrl) {
        _setLight(color ?? _neutralLight);
      }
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
    final queue = playerCubit.bloomeePlayer.queue;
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
                  stream: _QueueUpdates.of(context).count,
                  builder: (context, _) => Text(
                    l10n.upNextItemsInQueue(queue.valueOrNull?.length ?? 0),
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
    if (onCollapse == null) return header;
    return MotionRegion(
      vertical: true,
      direction: (_, delta) => delta > 0,
      start: (_, __) {
        final decision = MotionDecision(40);
        return MotionDrag(
          (dy) => decision.update(math.max(0, decision.distance + dy)),
          (velocity) {
            if (decision.completes(velocity, fling: false)) onCollapse?.call();
          },
          () {},
        );
      },
      child: header,
    );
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
  final bool adaptiveRows;
  const _DesktopSongList(
      {required this.playerCubit,
      required this.visible,
      required this.adaptiveRows});

  @override
  State<_DesktopSongList> createState() => _DesktopSongListState();
}

class _DesktopSongListState extends State<_DesktopSongList> {
  final ScrollController _scrollController = ScrollController();
  String? _lastAnchorId;
  bool _alignOnOpen = true;

  late final _player = widget.playerCubit.bloomeePlayer;
  late final _reorder = _QueueReorderSession(widget.playerCubit);

  // Ignore metadata refreshes, but keep changes to the temporary anchor.
  late final _selection = _player.mediaItem
      .map((item) => (item?.id, _player.temporaryQueueAnchorIndex))
      .distinct();
  late final _demand = _QueueUpdates.of(context).demand;
  late final _queueUpdates = _QueueUpdates.whileVisible(_demand, _player.queue);
  late final _selectionUpdates =
      _QueueUpdates.whileVisible(_demand, _selection);

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final itemHeight = widget.adaptiveRows
        ? math.max(_queueItemHeight,
            (scaler.scale(14.5) + scaler.scale(12.5)) * 1.5 + 10)
        : _queueItemHeight;
    return StreamBuilder<List<MediaItem>>(
      stream: _queueUpdates,
      builder: (context, _) {
        final queue = _player.queue.valueOrNull;
        if (queue == null) {
          return Center(
              child: CircularProgressIndicator(
                  color: AppTheme.colorsOf(context).onSurfaceVariant));
        }
        final keys = _queueKeys(queue);
        return StreamBuilder<(String?, int?)>(
          stream: _selectionUpdates,
          builder: (context, _) {
            final temporaryIndex = _player.temporaryQueueAnchorIndex;
            final currentId = temporaryIndex == null
                ? _player.mediaItem.valueOrNull?.id
                : null;
            final anchor = temporaryIndex ??
                queue.indexWhere((item) => item.id == currentId);
            final anchorId = _queueAnchorId(queue, anchor);
            const top = 6.0;
            if (_demand.value &&
                widget.visible &&
                (_alignOnOpen || anchorId != _lastAnchorId)) {
              final jump = _alignOnOpen;
              _alignOnOpen = false;
              _lastAnchorId = anchorId;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted || !widget.visible || !_demand.value) return;
                if (anchorId == null && !jump) return;
                _positionQueue(context, _scrollController,
                    anchorId == null ? 0 : top + anchor * itemHeight,
                    opening: jump);
              });
            }

            return LayoutBuilder(builder: (context, constraints) {
              return ReorderableListView.builder(
                scrollController: _scrollController,
                padding: EdgeInsets.fromLTRB(
                    6,
                    top,
                    6,
                    _queueBottomSpace(constraints.maxHeight, queue.length,
                        anchor, 12, itemHeight)),
                itemCount: queue.length,
                itemExtent: itemHeight,
                onReorderStart: (index) => _reorder.begin(index, queue),
                onReorderItem: _reorder.move,
                buildDefaultDragHandles: false,
                proxyDecorator: reorderMotionProxy,
                itemBuilder: (context, index) {
                  return _QueueItem(
                    key: keys[index],
                    mediaItem: queue[index],
                    index: index,
                    queueLength: queue.length,
                    nextIndex: anchor + 1,
                    playerCubit: widget.playerCubit,
                    isDesktop: true,
                    compactActions:
                        widget.adaptiveRows && constraints.maxWidth < 340,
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
  late final _reorder = _QueueReorderSession(widget.playerCubit);
  final _reorderKey = GlobalKey<SliverReorderableListState>();
  late final _player = widget.playerCubit.bloomeePlayer;
  late final _selection = _player.mediaItem
      .map((item) => (item?.id, _player.temporaryQueueAnchorIndex))
      .distinct();
  late final _demand = _QueueUpdates.of(context).demand;
  late final _queueUpdates = _QueueUpdates.whileVisible(_demand, _player.queue);
  late final _selectionUpdates =
      _QueueUpdates.whileVisible(_demand, _selection);

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<MediaItem>>(
      stream: _queueUpdates,
      builder: (context, _) {
        final queue = _player.queue.valueOrNull;
        if (queue == null) {
          return const SliverToBoxAdapter(child: SizedBox.shrink());
        }
        // Read the current subject value on reopen, before its replay arrives.
        final keys = _queueKeys(queue);
        return StreamBuilder<(String?, int?)>(
          stream: _selectionUpdates,
          builder: (context, _) {
            final temporaryIndex = _player.temporaryQueueAnchorIndex;
            final currentId = temporaryIndex == null
                ? _player.mediaItem.valueOrNull?.id
                : null;
            final anchor = temporaryIndex ??
                queue.indexWhere((item) => item.id == currentId);
            final anchorId = _queueAnchorId(queue, anchor);
            final bottom = MediaQuery.paddingOf(context).bottom + 20;
            final rows = SliverReorderableList(
              key: _reorderKey,
              itemCount: queue.length,
              itemExtent: _queueItemHeight,
              onReorderStart: (index) => _reorder.begin(index, queue),
              onReorderItem: _reorder.move,
              proxyDecorator: reorderMotionProxy,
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
              if (_demand.value &&
                  (_alignOnOpen ||
                      (widget.isExpanded && anchorId != _lastAnchorId))) {
                final jump = _alignOnOpen;
                _alignOnOpen = false;
                _lastAnchorId = anchorId;
                final target = anchorId == null
                    ? 0.0
                    : constraints.precedingScrollExtent +
                        anchor * _queueItemHeight;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted ||
                      !_demand.value ||
                      (!jump && !widget.isExpanded)) return;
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

class _QueueReorderSession {
  _QueueReorderSession(this.cubit);
  final BloomeePlayerCubit cubit;
  List<MediaItem>? _snapshot;
  int? _origin;

  void begin(int index, List<MediaItem> renderedQueue) {
    _snapshot = identical(renderedQueue, cubit.bloomeePlayer.queue.valueOrNull)
        ? renderedQueue
        : null;
    _origin = index;
  }

  void move(int from, int to) {
    final queue = _snapshot;
    final origin = _origin;
    _snapshot = null;
    _origin = null;
    final player = cubit.bloomeePlayer;
    if (queue == null ||
        from != origin ||
        !identical(queue, player.queue.valueOrNull) ||
        from < 0 ||
        from >= queue.length ||
        to < 0 ||
        to >= queue.length) return;
    unawaited(player.moveQueueItem(from, to > from ? to + 1 : to));
  }
}

const _queueItemHeight = 70.0;

double _queueBottomSpace(double viewport, int count, int index, double minimum,
    [double itemHeight = _queueItemHeight]) {
  if (index < 0 || index >= count) return minimum;
  // Even the last row must be able to reach the top of the viewport.
  return math.max(minimum, viewport - (count - index) * itemHeight);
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
  final bool compactActions;

  const _QueueItem({
    super.key,
    required this.mediaItem,
    required this.index,
    required this.queueLength,
    required this.nextIndex,
    required this.playerCubit,
    required this.isDesktop,
    required this.isPlaying,
    this.compactActions = false,
  });

  @override
  State<_QueueItem> createState() => _QueueItemState();
}

class _QueueItemState extends State<_QueueItem>
    with SingleTickerProviderStateMixin {
  bool _hovered = false;
  MotionPosition? _position;
  int _swipe = 0;
  Size? _size;
  bool _removing = false;
  bool _removeSent = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    if ((_size != null && _size != size) ||
        ModalRoute.isCurrentOf(context) == false) _cancelSwipe();
    _size = size;
  }

  @override
  void didUpdateWidget(covariant _QueueItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.mediaItem, widget.mediaItem) ||
        oldWidget.nextIndex != widget.nextIndex ||
        oldWidget.isPlaying != widget.isPlaying) {
      _cancelSwipe();
    }
  }

  void _cancelSwipe() {
    _swipe++;
    _removeSent = false;
    if (_position?.value != 0) _position?.reset(0);
  }

  @override
  void dispose() {
    _position?.dispose();
    super.dispose();
  }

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

  Future<void> _remove({List<MediaItem>? expected}) async {
    final player = widget.playerCubit.bloomeePlayer;
    final queue = player.queue.valueOrNull;
    if (_removing ||
        queue == null ||
        (expected != null && !identical(queue, expected))) return;
    final index = _liveIndex(queue);
    if (index < 0 ||
        index == player.temporaryQueueAnchorIndex ||
        (player.temporaryQueueAnchorIndex == null &&
            queue[index].id == player.mediaItem.valueOrNull?.id)) return;
    _removing = true;
    try {
      await player.removeQueueItemAt(index);
    } catch (error) {
      debugPrint('Queue removal: $error');
    } finally {
      _removing = false;
    }
  }

  int _liveIndex(List<MediaItem> queue) {
    final index = widget.index;
    if (index < queue.length && identical(queue[index], widget.mediaItem)) {
      return index;
    }
    final exact = queue.indexWhere((item) => identical(item, widget.mediaItem));
    if (exact >= 0) return exact;
    final first = queue.indexWhere((item) => item.id == widget.mediaItem.id);
    return first ==
            queue.lastIndexWhere((item) => item.id == widget.mediaItem.id)
        ? first
        : -1;
  }

  MotionDrag? _beginRemove(double sign, double width) {
    final position = _position;
    if (position == null || width <= 0 || _removing || _removeSent) return null;
    final player = widget.playerCubit.bloomeePlayer;
    final queue = player.queue.valueOrNull;
    if (queue == null || _liveIndex(queue) < 0) return null;
    final epoch = ++_swipe;
    final decision = MotionDecision(
        MotionRule.remove.threshold(width), position.value.abs());
    position.reset(position.value);
    void finish(double velocity, {required bool commit}) {
      if (epoch != _swipe || !mounted) return;
      if (commit &&
          decision.completes(velocity * sign, fling: false) &&
          ModalRoute.isCurrentOf(context) != false) {
        _removeSent = true;
        unawaited(_remove(expected: queue));
      }
      position.settle(0,
          reduced: MediaQuery.disableAnimationsOf(context),
          onDone: () => _removeSent = false);
    }

    return MotionDrag((delta) {
      if (epoch != _swipe) return;
      decision.update((decision.distance + delta * sign).clamp(0.0, width));
      position.reset(sign * decision.distance);
    }, (velocity) => finish(velocity, commit: true),
        () => finish(0, commit: false));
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
    final canMoveNext = canRemove && widget.index != widget.nextIndex;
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
          onTap: () {
            final player = widget.playerCubit.bloomeePlayer;
            final queue = player.queue.valueOrNull;
            final index = queue == null ? -1 : _liveIndex(queue);
            if (index >= 0) unawaited(player.skipToQueueItem(index));
          },
          onSecondaryTap: () => _openOptions(track),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 4, 0),
            child: Row(
              children: [
                _QueueArtwork(track: track, playing: playing),
                const SizedBox(width: 12),
                Expanded(child: _QueueText(track: track, playing: playing)),
                const SizedBox(width: 4),
                if (desktop && !widget.compactActions)
                  AnimatedOpacity(
                    duration: duration,
                    opacity: _hovered && canRemove ? 1 : 0,
                    child: IgnorePointer(
                      ignoring: !_hovered || !canRemove,
                      child: _QueueAction(
                        icon: Icons.close_rounded,
                        tooltip: l10n.tooltipRemoveFromQueue,
                        onTap: () => unawaited(_remove()),
                      ),
                    ),
                  ),
                _QueueAction(
                  icon: Icons.more_horiz_rounded,
                  tooltip: l10n.tooltipMoreOptions,
                  onTap: () => _openOptions(track),
                ),
                if (!widget.compactActions)
                  SizedBox.square(
                    dimension: 48,
                    child: IconButton(
                      tooltip: l10n.playerPlayNext,
                      color: colors.onSurfaceVariant,
                      onPressed: canMoveNext ? _moveNext : null,
                      icon: const Icon(Icons.vertical_align_top_rounded,
                          size: 20),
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
                        onSelected: (action) => switch (action) {
                          0 => unawaited(_remove()),
                          2 => _moveNext(),
                          _ => _moveBy(action),
                        },
                        itemBuilder: (context) => [
                          if (widget.compactActions && canMoveNext)
                            PopupMenuItem(
                                value: 2, child: Text(l10n.playerPlayNext)),
                          if (widget.index > 0)
                            PopupMenuItem(
                                value: -1, child: Text(l10n.stemQueueMoveUp)),
                          if (widget.index + 1 < widget.queueLength)
                            PopupMenuItem(
                                value: 1, child: Text(l10n.stemQueueMoveDown)),
                          if (canRemove)
                            PopupMenuItem(
                                value: 0,
                                child: Text(l10n.tooltipRemoveFromQueue)),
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

    if (!canRemove || !mobileMotionPlatform) return row;
    final position = _position ??= MotionPosition(this);
    final sign = Directionality.of(context) == TextDirection.ltr ? 1.0 : -1.0;
    Widget background(bool armed) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Container(
            alignment: AlignmentDirectional.centerStart,
            padding: const EdgeInsetsDirectional.only(start: 20, end: 12),
            decoration: BoxDecoration(
              color: armed
                  ? colors.errorContainer
                  : colors.errorContainer.withValues(alpha: .54),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(
                  armed
                      ? Icons.remove_circle_rounded
                      : Icons.remove_circle_outline_rounded,
                  size: 20,
                  color: colors.onErrorContainer),
              const SizedBox(width: 8),
              Flexible(
                  child: Text(l10n.tooltipRemoveFromQueue,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: colors.onErrorContainer,
                          fontWeight:
                              armed ? FontWeight.w700 : FontWeight.w500))),
            ]),
          ),
        );
    return LayoutBuilder(
        builder: (context, box) => MotionRegion(
              horizontal: true,
              axisOnHold: Axis.horizontal,
              canStart: () =>
                  !_removeSent && ModalRoute.isCurrentOf(context) != false,
              positionAllowed: (global) {
                final render = context.findRenderObject()! as RenderBox;
                final x = render.globalToLocal(global).dx;
                return (sign > 0 ? x : box.maxWidth - x) < box.maxWidth - 148;
              },
              direction: (_, delta) => delta.sign == sign,
              hold: () =>
                  position.settling ? _beginRemove(sign, box.maxWidth) : null,
              start: (_, __) => _beginRemove(sign, box.maxWidth),
              child: ClipRect(
                  child: ListenableBuilder(
                listenable: position,
                child: row,
                builder: (context, child) =>
                    Stack(fit: StackFit.passthrough, children: [
                  if (position.value != 0)
                    Positioned.fill(
                        child: IgnorePointer(
                            child: ExcludeSemantics(
                      child: ClipRect(
                          clipper: _RemovalReveal(position.value),
                          child: background(position.value.abs() >=
                              MotionRule.remove.threshold(box.maxWidth))),
                    ))),
                  Transform.translate(
                      offset: Offset(position.value, 0),
                      transformHitTests: false,
                      child: child),
                ]),
              )),
            ));
  }
}

class _RemovalReveal extends CustomClipper<Rect> {
  const _RemovalReveal(this.offset);
  final double offset;
  @override
  Rect getClip(Size size) => offset >= 0
      ? Rect.fromLTWH(0, 0, offset, size.height)
      : Rect.fromLTWH(size.width + offset, 0, -offset, size.height);
  @override
  bool shouldReclip(_RemovalReveal oldClipper) => oldClipper.offset != offset;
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
