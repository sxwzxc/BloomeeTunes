import 'dart:async';
import 'dart:math' as math;

import 'package:Bloomee/blocs/lyrics/lyrics_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/utils/lyrics_timing.dart';
import 'package:flutter/material.dart';
import 'package:Bloomee/screens/widgets/scroll_edge.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import 'lyrics_layout.dart';
import 'lyrics_readings.dart';
import 'synced_lyric_text.dart';

const _anchor = 0.31;
const _rowTravelMs = 480;
const _rowDelayMs = 44;
const _staggerRows = 5;
const _settleMs = _rowTravelMs + _rowDelayMs * _staggerRows;
const _followDuration = Duration(milliseconds: _settleMs);
const _interludeMinimum = Duration(seconds: 4);
const _followCurve =
    Interval(0, _rowTravelMs / _settleMs, curve: Curves.easeOutCubic);

class FullscreenSyncedLyrics extends StatefulWidget {
  const FullscreenSyncedLyrics({
    super.key,
    required this.state,
    required this.lyricOffset,
    this.isDesktop = false,
    this.showFollowButton = true,
    this.minimalTransport = false,
    this.inline = false,
    this.windowsStyle = false,
    this.wordByWord = true,
    this.textScale = 1,
  });

  final LyricsLoaded state;
  final Duration lyricOffset;
  final bool isDesktop;
  final bool showFollowButton;
  final bool minimalTransport;
  final bool inline;

  /// Apple Music-inspired presentation for the Windows inline player.
  ///
  /// This stays separate from [inline] so the compositing/layout behavior can
  /// remain stable without changing other inline lyric surfaces in the future.
  final bool windowsStyle;
  final bool wordByWord;
  final double textScale;

  @override
  State<FullscreenSyncedLyrics> createState() => _FullscreenSyncedLyricsState();
}

class _FullscreenSyncedLyricsState extends State<FullscreenSyncedLyrics>
    with TickerProviderStateMixin {
  final _scrollController = ItemScrollController();
  final _itemPositions = ItemPositionsListener.create();
  late final _wave =
      AnimationController(vsync: this, duration: _followDuration, value: 1);
  late final AnimationController _clock;
  late final AppLifecycleListener _lifecycle;
  bool _visible = false;
  StreamSubscription<Duration>? _positionSubscription;
  StreamSubscription<bool>? _playingSubscription;
  late List<ParsedLyric> _lines;
  List<ParsedLyric>? _visibleLines;
  late Duration _rawPosition;
  Duration? _trackEnd;
  late int _currentIndex;
  bool _following = true;
  bool _playing = false;
  bool _reducedMotion = false;
  bool _suspendFollow = false;
  bool _scrollScheduled = false;
  bool _pendingJump = false;
  bool _pendingWave = false;
  Size? _viewport;
  double _protectedTop = 0;
  double _focusY = 0;
  double _estimatedRowHeight = 0;
  int? _awaitingExtent;
  double _waveDistance = 0;
  int _waveAnchor = 0;

  int get _target => math.max(0, _currentIndex);
  // Reserve index zero for the leading spacer, so even the first actual
  // lyric can use the same item alignment as the rest of the list.
  int get _targetItem => _target + 1;

  @override
  void initState() {
    super.initState();
    final player = context.read<BloomeePlayerCubit>();
    _lines = _displayLines(widget.state.lyrics.parsedLyrics!.lyrics);
    _rawPosition = player.position;
    _trackEnd = _readTrackEnd(player);
    final position = _rawPosition + widget.lyricOffset;
    _currentIndex = lyricIndexAt(_lines, position);
    _clock = AnimationController.unbounded(
      vsync: this,
      value: _milliseconds(position),
    );
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycleState);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = PlayerViewActivity.canUpdate(context);
    _syncPlayback();
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    if (reducedMotion == _reducedMotion) return;
    _reducedMotion = reducedMotion;
    if (reducedMotion) {
      _clock.value = _milliseconds(_rawPosition + widget.lyricOffset);
      _scheduleScroll(jump: true);
    }
  }

  void _syncPlayback() {
    if (_visible && PlayerViewActivity.windowVisible) {
      final player = context.read<BloomeePlayerCubit>();
      if (_positionSubscription == null) {
        _playing = player.playing;
        _onPosition(player.position, snap: true);
        _positionSubscription = player.positionStream.listen(_onPosition);
        _playingSubscription =
            player.playingStream.distinct().listen((playing) {
          _playing = playing;
          if (!playing) {
            _clock.value = _milliseconds(_rawPosition + widget.lyricOffset);
          }
        });
      }
    } else {
      _disconnectPlayback();
    }
  }

  void _onLifecycleState(AppLifecycleState state) {
    final suspended = switch (state) {
      AppLifecycleState.inactive ||
      AppLifecycleState.hidden ||
      AppLifecycleState.paused ||
      AppLifecycleState.detached =>
        true,
      AppLifecycleState.resumed => false,
    };
    if (suspended) {
      // A ScrollablePositionedList animation can be paused mid-tick while a
      // Windows window is minimized.  Leave the current row mounted, stop the
      // decorative wave, and finish the pending follow from the latest clock
      // after restore instead of resuming an old partial transform.
      _suspendFollow = true;
      _pendingJump = _pendingWave = false;
      _wave.stop();
    } else if (_suspendFollow) {
      _suspendFollow = false;
      _syncPlayback();
      if (_following) _scheduleScroll(jump: true);
      return;
    }
    _syncPlayback();
  }

  @override
  void didUpdateWidget(FullscreenSyncedLyrics oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changedDocument = oldWidget.state.track.id != widget.state.track.id ||
        oldWidget.state.lyrics.lyricsSynced != widget.state.lyrics.lyricsSynced;
    if (changedDocument) {
      _lines = _displayLines(widget.state.lyrics.parsedLyrics!.lyrics);
      _following = true;
      _awaitingExtent = null;
    }
    if (changedDocument || oldWidget.lyricOffset != widget.lyricOffset) {
      _onPosition(_rawPosition, snap: true);
      if (changedDocument) _scheduleScroll(jump: true);
    } else if (oldWidget.wordByWord != widget.wordByWord) {
      _clock.value = _milliseconds(_rawPosition + widget.lyricOffset);
    }
  }

  void _onPosition(Duration rawPosition, {bool snap = false}) {
    final delta = rawPosition - _rawPosition;
    _rawPosition = rawPosition;
    final position = rawPosition + widget.lyricOffset;
    final next = lyricIndexAt(_lines, position);
    final previous = _currentIndex;
    final interpolation = lyricClockInterpolationDuration(delta);
    if (next >= 0 && next == _lines.length - 1 && widget.wordByWord) {
      final end = _readTrackEnd(context.read<BloomeePlayerCubit>());
      if (end != _trackEnd) setState(() => _trackEnd = end);
    }
    final time = _milliseconds(position);
    if (widget.inline) {
      // Keep the desktop surface geometrically stable while still repainting
      // the active line for word timing.
      if (snap || time != _clock.value) _clock.value = time;
    } else if (next == previous &&
        !snap &&
        interpolation != null &&
        _playing &&
        !_reducedMotion &&
        next >= 0 &&
        ((widget.wordByWord && _lines[next].text.isNotEmpty) ||
            _pauseEnd(next) != null)) {
      // Ease between actual player samples without leaving a gap before the
      // next sample arrives.
      _clock.animateTo(time, duration: interpolation);
    } else if (snap || time != _clock.value) {
      _clock.value = time;
    }
    if (next == previous) return;
    setState(() => _currentIndex = next);
    if (_following) {
      _scheduleScroll(
          jump: snap,
          wave: !snap && interpolation != null && next == previous + 1);
    }
  }

  Duration? _readTrackEnd(BloomeePlayerCubit player) {
    final playback = player.bloomeePlayer;
    if (playback.currentTrackInfo.id != widget.state.track.id) return null;
    final duration = playback.mediaItem.valueOrNull?.duration;
    if (duration != null && duration > Duration.zero) return duration;
    return player.duration > Duration.zero ? player.duration : null;
  }

  void _scheduleScroll({bool jump = false, bool wave = false}) {
    _pendingJump |= jump;
    _pendingWave = wave;
    if (_scrollScheduled) return;
    _scrollScheduled = true;
    unawaited(_followAfterLayout());
  }

  Future<void> _followAfterLayout() async {
    // Use the item offsets reported after the new active row is laid out.
    await WidgetsBinding.instance.endOfFrame;
    _scrollScheduled = false;
    final jump = _pendingJump;
    final wave = _pendingWave;
    _pendingJump = _pendingWave = false;
    if (!mounted ||
        _positionSubscription == null ||
        !_following ||
        _suspendFollow ||
        !_scrollController.isAttached) {
      return;
    }
    _follow(jump: jump || _reducedMotion, wave: wave);
  }

  void _follow({required bool jump, required bool wave}) {
    final target = _target;
    final wasMoving = _wave.isAnimating;
    _wave.value = 1;
    final position = _itemPositions.itemPositions.value
        .where((item) => item.index == _targetItem)
        .firstOrNull;
    final alignment = _leadingAlignment(position);
    if (position == null) {
      _scrollController.jumpTo(index: _targetItem, alignment: alignment);
      if (_awaitingExtent != target) {
        _awaitingExtent = target;
        _scheduleScroll(jump: true);
      }
      return;
    }
    _awaitingExtent = null;
    final distance = (position.itemLeadingEdge - alignment) * _viewport!.height;
    if (distance.abs() < 1) return;
    // The Windows player keeps lyrics inside a fixed composited slot. A
    // scrolling animation here competes with the artwork/visualizer layers
    // and produces a visible page-wide shimmer on Impeller/OpenGL. Inline
    // lyrics only need to land on the new row after its layout is known.
    if (widget.inline && jump) {
      _scrollController.jumpTo(index: _targetItem, alignment: alignment);
      return;
    }
    if (widget.inline) {
      // Inline Windows lyrics live in a fixed viewport. A line transition is
      // a discrete content change, so move that viewport once over a short,
      // deterministic interval instead of teleporting the whole list. The
      // lyric clock remains local to the active row, so word highlighting can
      // repaint without moving the surrounding Windows player layers.
      unawaited(_scrollController.scrollTo(
        index: _targetItem,
        alignment: alignment,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      ));
      return;
    }
    if (!widget.inline &&
        wave &&
        !wasMoving &&
        distance > 0 &&
        distance <= 240) {
      _waveAnchor = target;
      _waveDistance = distance;
      _wave.forward(from: 0);
    }
    final staggered = _wave.isAnimating;
    unawaited(_scrollController.scrollTo(
      index: _targetItem,
      alignment: alignment,
      duration: staggered ? _followDuration : const Duration(milliseconds: 360),
      curve: staggered ? _followCurve : Curves.easeOutCubic,
    ));
  }

  double _leadingAlignment(ItemPosition? position) {
    final height = _viewport?.height ?? 0;
    if (height <= 0) return 0;
    final extent = position == null
        ? _estimatedRowHeight
        : (position.itemTrailingEdge - position.itemLeadingEdge) * height;
    // Center the lyric group itself, even when its two gaps differ.
    final gapOffset = (_gapBefore(_target) - _gapBefore(_target + 1)) / 4;
    final lastTop = math.max(_protectedTop, height - extent);
    return (_focusY - extent / 2 - gapOffset).clamp(_protectedTop, lastTop) /
        height;
  }

  double _gapBefore(int index) {
    final rowGap = widget.windowsStyle ? 26.0 : SyncedLyricLine.rowGap;
    final translatedRowGap =
        widget.windowsStyle ? 34.0 : SyncedLyricLine.translatedRowGap;
    if (index <= 0 || index >= _lines.length) return rowGap;
    final previous = _lines[index - 1];
    final next = _lines[index];
    if (previous.text.isEmpty || next.text.isEmpty) return rowGap;
    bool translated(ParsedLyric line) => line.supplements
        .any((entry) => entry.kind == LyricSupplementKind.translation);
    return translated(previous) || translated(next) ? translatedRowGap : rowGap;
  }

  double _lineLag(int index) {
    final t = _wave.value;
    final delay = (index - _waveAnchor).clamp(0, _staggerRows) * _rowDelayMs;
    if (t == 0 || t == 1 || delay == 0) return 0;
    final delayed = ((t * _settleMs - delay) / _rowTravelMs).clamp(0.0, 1.0);
    // Offset the same scroll position differently for each upcoming row.
    return _waveDistance *
        (_followCurve.transform(t) - Curves.easeOutCubic.transform(delayed));
  }

  void _resume() {
    if (_following) return;
    setState(() => _following = true);
    if (!_scrollController.isAttached || _viewport == null) return;
    final anchor = _itemPositions.itemPositions.value
        .where((item) => item.index == _targetItem)
        .firstOrNull;
    final nearby = anchor != null &&
        anchor.itemTrailingEdge >= -.25 &&
        anchor.itemLeadingEdge <= 1.25;
    if (_reducedMotion || !nearby) {
      _follow(jump: true, wave: false);
    } else {
      final alignment = _leadingAlignment(anchor);
      if ((anchor.itemLeadingEdge - alignment).abs() * _viewport!.height >= 1) {
        unawaited(_scrollController.scrollTo(
            index: _targetItem,
            alignment: alignment,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic));
      }
    }
  }

  IconData _followIcon(Iterable<ItemPosition> positions) {
    if (_currentIndex < 0) return Icons.my_location_rounded;
    final visible = positions.where((item) =>
        item.index > 0 &&
        item.itemTrailingEdge > 0 &&
        item.itemLeadingEdge < 1);
    if (visible.isEmpty) return Icons.my_location_rounded;
    if (visible.every((item) => item.index > _targetItem)) {
      return Icons.arrow_upward_rounded;
    }
    if (visible.every((item) => item.index < _targetItem)) {
      return Icons.arrow_downward_rounded;
    }
    return Icons.my_location_rounded;
  }

  Future<void> _seek(int index) async {
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    final taggedDuration = player.mediaItem.valueOrNull?.duration;
    final duration = taggedDuration != null && taggedDuration > Duration.zero
        ? taggedDuration
        : player.engine.duration;
    if (player.currentTrackInfo.id != widget.state.track.id ||
        player.seekSource == null ||
        duration <= Duration.zero) {
      return;
    }
    final position = lyricSeekPosition(
      _lines[index].start,
      widget.lyricOffset,
      duration,
    );
    await player.seek(position);
  }

  Future<void> _copyLyrics() {
    final lyrics = widget.state.lyrics;
    final lines = lyrics.parsedLyrics!.lyrics;
    final plain = lyrics.lyricsPlain.trim();
    final text = plain.isNotEmpty &&
            lines.every((line) => line.supplements.isEmpty && line.ruby.isEmpty)
        ? plain
        : lines.map((line) => line.textWithSupplements).join('\n').trim();
    return SnackbarService.copyText(context, text);
  }

  Duration? _pauseEnd(int index) {
    if (index + 1 >= _lines.length || _lines[index].text.isNotEmpty) {
      return null;
    }
    final end = _lines[index + 1].start;
    return end - _lines[index].start >= _interludeMinimum ? end : null;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _disconnectPlayback();
    _clock.dispose();
    _wave.dispose();
    super.dispose();
  }

  void _disconnectPlayback() {
    _positionSubscription?.cancel();
    _playingSubscription?.cancel();
    _positionSubscription = null;
    _playingSubscription = null;
    _clock.stop();
    _wave.value = 1;
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0 || !_following) return false;
    final directDrag = notification is ScrollStartNotification &&
        notification.dragDetails != null;
    final userScroll = notification is UserScrollNotification &&
        notification.direction != ScrollDirection.idle;
    if (directDrag || userScroll) {
      _wave.value = 1;
      _pendingJump = _pendingWave = false;
      setState(() => _following = false);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => LyricsReadings(
        lines: _lines,
        cacheOwner: widget.state.lyrics.parsedLyrics,
        builder: _buildLyrics,
      );

  Widget _buildLyrics(BuildContext context, List<ParsedLyric> lines) {
    if (!identical(lines, _visibleLines)) {
      _visibleLines = lines;
      _awaitingExtent = null;
      _scheduleScroll(jump: true);
    }
    final l10n = AppLocalizations.of(context)!;
    final highContrast = MediaQuery.highContrastOf(context);
    final edgeInset = ScrollEdgeBody.topInsetOf(context);
    return LayoutBuilder(builder: (context, constraints) {
      final size = constraints.biggest;
      final protected = math.min(edgeInset, size.height);
      final focusY = protected +
          (size.height - protected) * (widget.windowsStyle ? .36 : _anchor);
      final fontSize = (widget.windowsStyle
              ? (size.width < 380
                  ? 24.0
                  : size.width < 560
                      ? 28.0
                      : 32.0)
              : widget.inline
                  ? (size.width < 380 ? 22.0 : 28.0)
                  : widget.isDesktop
                      ? 40.0
                      : 30.0) *
          widget.textScale;
      final estimatedHeight =
          MediaQuery.textScalerOf(context).scale(fontSize) * 1.2 +
              SyncedLyricLine.rowGap;
      if (size != _viewport ||
          protected != _protectedTop ||
          estimatedHeight != _estimatedRowHeight) {
        _viewport = size;
        _protectedTop = protected;
        _focusY = focusY;
        _estimatedRowHeight = estimatedHeight;
        _awaitingExtent = null;
        _scheduleScroll(jump: true);
      }
      final horizontal = widget.minimalTransport
          ? MinimalLyricsLayout.textInset(size.width) -
              SyncedLyricLine.horizontalPadding
          : math.max(size.width < 480 ? 16.0 : 24.0, (size.width - 800) / 2);
      // Reserve room for the leading-edge scale without rewrapping on focus.
      final leadingInset = horizontal + SyncedLyricLine.horizontalPadding;
      final scaledTextWidth =
          (size.width - leadingInset - 4) / SyncedLyricLine.activeScale;
      final trailingPadding = widget.inline
          ? SyncedLyricLine.horizontalPadding
          : math.max(SyncedLyricLine.horizontalPadding,
              size.width - leadingInset - horizontal - scaledTextWidth);
      final focusFade = _following && !_reducedMotion && !highContrast;
      final edgeFade = !widget.inline || widget.windowsStyle;
      final topFade = !highContrast && (focusFade || widget.windowsStyle);
      final bottomFade = !highContrast &&
          (focusFade || widget.minimalTransport || widget.windowsStyle);
      final list = ScrollablePositionedList.builder(
        itemScrollController: _scrollController,
        itemPositionsListener: _itemPositions,
        initialScrollIndex: _targetItem,
        initialAlignment: _leadingAlignment(null),
        itemCount: _lines.length + 1,
        padding: EdgeInsets.fromLTRB(
          horizontal,
          0,
          horizontal,
          size.height - focusY,
        ),
        itemBuilder: (context, item) {
          if (item == 0) return SizedBox(height: focusY);
          final index = item - 1;
          final line = lines[index];
          final active = index == _currentIndex;
          final distance = (index - _target).abs();
          final next =
              index + 1 < _lines.length ? _lines[index + 1].start : null;
          final pauseEnd = _pauseEnd(index);
          final child = line.text.isEmpty
              ? SizedBox(
                  height: pauseEnd == null ? 28 : 48,
                  child: active && pauseEnd != null
                      ? LyricInterludeDots(
                          clock: _clock,
                          start: line.start,
                          end: pauseEnd,
                          reducedMotion: _reducedMotion,
                        )
                      : null,
                )
              : SyncedLyricLine(
                  key: ValueKey('${line.start.inMicroseconds}:${line.text}'),
                  line: line,
                  clock: _clock,
                  nextStart: next,
                  trackEnd: _trackEnd == null
                      ? null
                      : _trackEnd! + widget.lyricOffset,
                  textStyle: AppTheme.secondoryTextStyle.copyWith(
                    fontSize: fontSize,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                  ),
                  active: active,
                  distance: distance,
                  following: _following,
                  gapBefore: _gapBefore(index),
                  gapAfter: _gapBefore(index + 1),
                  trailingPadding: trailingPadding,
                  wordByWord: widget.wordByWord,
                  reducedMotion: _reducedMotion,
                  depthEffects: widget.windowsStyle || !widget.inline,
                  inactiveScale: widget.windowsStyle ? .93 : 1,
                  highContrast: highContrast,
                  onSeek: () => _seek(index),
                  onCopy: _copyLyrics,
                  copyHint: l10n.tooltipCopyToClipboard,
                );
          if (_reducedMotion || widget.inline) return child;
          return AnimatedBuilder(
            animation: _wave,
            child: child,
            builder: (context, child) => Transform.translate(
              offset: Offset(0, _following ? _lineLag(index) : 0),
              child: child,
            ),
          );
        },
      );
      return Stack(
        fit: StackFit.expand,
        children: [
          NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: !edgeFade
                ? list
                : ShaderMask(
                    blendMode: focusFade || bottomFade
                        ? BlendMode.dstIn
                        : BlendMode.dst,
                    shaderCallback: (rect) => LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        topFade && edgeInset <= 0
                            ? Colors.transparent
                            : Colors.white,
                        Colors.white,
                        Colors.white,
                        bottomFade ? Colors.transparent : Colors.white,
                      ],
                      stops: [
                        0,
                        widget.windowsStyle ? .10 : .12,
                        widget.minimalTransport
                            ? MinimalLyricsLayout.fadeStart(rect.height)
                            : .86,
                        1
                      ],
                    ).createShader(rect),
                    child: list,
                  ),
          ),
          if (!_following && widget.showFollowButton)
            PositionedDirectional(
              end: 24,
              bottom: 16,
              child: ValueListenableBuilder<Iterable<ItemPosition>>(
                  valueListenable: _itemPositions.itemPositions,
                  builder: (context, positions, _) => IconButton.filledTonal(
                        onPressed: _resume,
                        icon: Icon(_followIcon(positions), size: 18),
                        tooltip: l10n.lyricsFollowPlayback,
                      )),
            ),
        ],
      );
    });
  }
}

double _milliseconds(Duration time) => time.inMicroseconds / 1000;

List<ParsedLyric> _displayLines(List<ParsedLyric> lines) {
  final firstLyric = lines.firstWhere((line) => line.text.isNotEmpty);
  final result = <ParsedLyric>[
    if (firstLyric.start >= _interludeMinimum &&
        lines.first.start > Duration.zero)
      const ParsedLyric(text: '', start: Duration.zero),
  ];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.text.isEmpty && result.lastOrNull?.text.isEmpty == true) continue;
    result.add(line);
    // Ordinary LRC has no line end: only infer a pause from an explicit word end.
    final end = line.words.lastOrNull?.end;
    if (end != null &&
        end > line.start &&
        i + 1 < lines.length &&
        lines[i + 1].text.isNotEmpty &&
        lines[i + 1].start - end >= _interludeMinimum) {
      result.add(ParsedLyric(text: '', start: end));
    }
  }
  return result;
}
