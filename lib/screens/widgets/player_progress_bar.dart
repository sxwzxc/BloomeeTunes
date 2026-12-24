import 'dart:async';

import 'package:Bloomee/blocs/lyrics/lyrics_cubit.dart';
import 'package:Bloomee/utils/lyrics_timing.dart';

import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'gradient_progress_bar.dart';
import 'interaction_motion.dart';
import 'player_lift_presentation.dart';
import 'scrub_preview.dart';
import 'player_view_activity.dart';

/// A scrubber for local playback; decoder read-ahead isn't download progress.
class PlayerProgressBar extends StatefulWidget {
  const PlayerProgressBar(
      {super.key,
      this.stage = false,
      this.compact = false,
      this.liftAnchor = false,
      this.windowsRail = false,
      this.minimalLyrics = false});

  final bool stage;
  final bool compact;
  final bool liftAnchor;
  final bool windowsRail;
  final bool minimalLyrics;

  @override
  State<PlayerProgressBar> createState() => _PlayerProgressBarState();
}

class _PendingSeek {
  const _PendingSeek(this.key, this.origin, this.target);

  final Key key;
  final Duration origin;
  final Duration target;

  bool reachedBy(Duration position) {
    final distance = (position - target).abs();
    return distance == Duration.zero ||
        (distance <= const Duration(milliseconds: 250) &&
            distance < (position - origin).abs());
  }
}

class _PlayerProgressBarState extends State<PlayerProgressBar> {
  _PendingSeek? _pendingSeek;
  Timer? _seekTimeout;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onInactive: () {
      if (_pendingSeek != null) setState(_clearPendingSeek);
    });
  }

  void _clearPendingSeek() {
    _seekTimeout?.cancel();
    _seekTimeout = null;
    _pendingSeek = null;
  }

  void _commitSeek(BloomeePlayerCubit cubit, _PendingSeek request) {
    _seekTimeout?.cancel();
    setState(() => _pendingSeek = request);
    void restoreIfCurrent() {
      if (mounted && identical(_pendingSeek, request)) {
        setState(_clearPendingSeek);
      }
    }

    // Completion can precede the position event. Keep the target visible
    // until that event arrives, but fall back if the engine never reports it.
    _seekTimeout = Timer(const Duration(seconds: 2), restoreIfCurrent);
    unawaited(
        cubit.bloomeePlayer.seek(request.target).catchError((Object error) {
      debugPrint('Playback seek: $error');
      restoreIfCurrent();
    }));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _clearPendingSeek();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final playerCubit = context.read<BloomeePlayerCubit>();
    final player = playerCubit.bloomeePlayer;
    final active = PlayerViewActivity.canUpdate(context);
    return RepaintBoundary(
      child: StreamBuilder<MediaItem?>(
          stream: active ? player.mediaItem : null,
          initialData: player.mediaItem.valueOrNull,
          builder: (context, media) => StreamBuilder<ProgressBarStreams>(
                stream: active ? playerCubit.progressStreams : null,
                initialData: playerCubit.progressSnapshot,
                builder: (context, snapshot) {
                  final data = snapshot.data;
                  final source = player.seekSource;
                  final total = data?.duration ?? Duration.zero;
                  final key = ValueKey((source, total));
                  final enabled = active &&
                      source != null &&
                      total > Duration.zero &&
                      ModalRoute.isCurrentOf(context) != false;
                  final pending = _pendingSeek;
                  if (pending != null &&
                      (!enabled ||
                          pending.key != key ||
                          (data != null && pending.reachedBy(data.position)))) {
                    _clearPendingSeek();
                  }
                  String? lyricAt(Duration candidate) {
                    final lyric = context.read<LyricsCubit?>()?.state;
                    if (lyric is! LyricsLoaded ||
                        lyric.track.id != player.currentTrackInfo.id)
                      return null;
                    final lines = lyric.lyrics.parsedLyrics?.lyrics;
                    if (lines == null || lines.isEmpty) return null;
                    final index = lyricIndexAt(
                        lines,
                        candidate +
                            Duration(milliseconds: lyric.lyrics.offset ?? 0));
                    return index < 0 ? null : lines[index].text;
                  }

                  void seek(Duration value) {
                    final current = playerCubit.progressSnapshot;
                    if (!enabled ||
                        player.seekSource != source ||
                        current.duration != total ||
                        ModalRoute.isCurrentOf(context) == false) return;
                    _commitSeek(playerCubit,
                        _PendingSeek(key, current.position, value));
                  }

                  if (widget.stage) {
                    return _StageScrubber(
                      key: key,
                      data: data ?? playerCubit.progressSnapshot,
                      pendingPosition: _pendingSeek?.target,
                      onSeek: enabled ? seek : null,
                      lyricAt: lyricAt,
                    );
                  }
                  final colors = PlayerColors.of(context);
                  final labelSize = widget.compact ? 14.0 : 15.0;
                  final inlineTimes = widget.windowsRail ||
                      (widget.compact &&
                          MediaQuery.textScalerOf(context).scale(labelSize) <=
                              18);
                  final bar = GradientProgressBar(
                    key: key,
                    progress: data?.position ?? Duration.zero,
                    pendingPosition: _pendingSeek?.target,
                    total: data?.duration ?? Duration.zero,
                    onSeek: enabled ? seek : null,
                    previewLyricAt: lyricAt,
                    semanticLabel:
                        AppLocalizations.of(context)!.discordShowProgress,
                    isPlaying: data?.isPlaying ?? false,
                    understated: widget.minimalLyrics,
                    activeGradientColors: [
                      colors.accent,
                      Color.lerp(colors.accent, colors.ink, .25)!
                    ],
                    inactiveGradientColors: [
                      colors.rose,
                      Color.lerp(colors.rose, colors.ink, .25)!
                    ],
                    trackHeight:
                        widget.minimalLyrics || widget.windowsRail ? 3 : 6,
                    thumbRadius:
                        widget.minimalLyrics || widget.windowsRail ? 4 : 8,
                    showTimeLabels: !widget.minimalLyrics,
                    timeLabelPadding: inlineTimes ? 8 : 5,
                    timeLabelStyle:
                        Default_Theme.secondoryTextStyle.merge(TextStyle(
                      fontSize: labelSize,
                      color: colors.secondary,
                    )),
                    timeLabelLocation: inlineTimes
                        ? TimeLabelLocation.sides
                        : TimeLabelLocation.above,
                    inactiveTrackColor: colors.ink.withValues(alpha: .19),
                    animationDuration: const Duration(milliseconds: 200),
                    animationCurve: Curves.easeOutCubic,
                  );
                  return widget.liftAnchor
                      ? PlayerLiftPhase(
                          anchor: PlayerLiftPart.fullTime,
                          alpha: (t) => motionInterval(t, .84, .99),
                          child: bar)
                      : bar;
                },
              )),
    );
  }
}

class _StageScrubber extends StatefulWidget {
  const _StageScrubber(
      {super.key,
      required this.data,
      required this.pendingPosition,
      required this.onSeek,
      required this.lyricAt});
  final ProgressBarStreams data;
  final Duration? pendingPosition;
  final ValueChanged<Duration>? onSeek;
  final String? Function(Duration) lyricAt;

  @override
  State<_StageScrubber> createState() => _StageScrubberState();
}

class _StageScrubberState extends State<_StageScrubber> {
  double? _draft;
  int? _pointer;
  bool _cancelled = false;
  late final AppLifecycleListener _lifecycle;
  Size? _window;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onInactive: _cancel);
  }

  void _cancel() {
    _cancelled = true;
    _pointer = null;
    if (_draft != null) setState(() => _draft = null);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    if ((_window != null && _window != size) ||
        ModalRoute.isCurrentOf(context) == false) _cancel();
    _window = size;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  String _time(double milliseconds) {
    final t = Duration(milliseconds: milliseconds.round());
    return '${t.inMinutes}:${(t.inSeconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final total =
        data.duration.inMilliseconds.toDouble().clamp(0.0, double.infinity);
    final display = widget.pendingPosition ?? data.position;
    final position =
        (_draft ?? display.inMilliseconds.toDouble()).clamp(0.0, total);
    final labelStyle = AppTheme.secondoryTextStyle.copyWith(
        fontSize: 15, color: AppTheme.primaryColor1.withValues(alpha: .7));
    return Column(mainAxisSize: MainAxisSize.min, children: [
      ExcludeSemantics(
        child:
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Flexible(
              child: Text(_time(position), maxLines: 1, style: labelStyle)),
          Flexible(child: Text(_time(total), maxLines: 1, style: labelStyle)),
        ]),
      ),
      SizedBox(
        height: 48,
        child: ScrubPreviewBadge(
            position: _draft == null || total <= 0 ? null : position / total,
            time: _time(position),
            lyric: _draft == null
                ? null
                : widget.lyricAt(Duration(milliseconds: position.round())),
            child: Stack(fit: StackFit.expand, children: [
              MotionBoundary(
                  horizontal: true,
                  vertical: true,
                  child: Listener(
                      onPointerDown: (event) => _pointer ??= event.pointer,
                      onPointerUp: (event) {
                        if (_pointer == event.pointer) _pointer = null;
                      },
                      onPointerCancel: (event) {
                        if (_pointer == event.pointer) _cancel();
                      },
                      child: Slider(
                        label:
                            AppLocalizations.of(context)!.discordShowProgress,
                        value: position,
                        max: total,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        activeColor: data.isPlaying
                            ? AppTheme.accentColor1
                            : AppTheme.accentColor2,
                        semanticFormatterCallback: (value) =>
                            '${_time(value)} / ${_time(total)}',
                        onChangeStart: (_) => _cancelled = false,
                        onChanged: widget.onSeek == null
                            ? null
                            : (v) {
                                if (!_cancelled) setState(() => _draft = v);
                              },
                        onChangeEnd: (v) {
                          if (_cancelled || _draft == null) return;
                          setState(() => _draft = null);
                          widget.onSeek
                              ?.call(Duration(milliseconds: v.round()));
                        },
                      ))),
              if (_draft != null && total > 0)
                Positioned.fill(
                    child: IgnorePointer(
                        child: CustomPaint(
                  painter: ScrubPositionTick(
                      fraction: data.position.inMilliseconds / total,
                      color: AppTheme.primaryColor1.withValues(alpha: .55),
                      inset: 16),
                ))),
            ])),
      ),
    ]);
  }
}
