import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'gradient_progress_bar.dart';
import 'player_view_activity.dart';

/// A scrubber for local playback; decoder read-ahead isn't download progress.
class PlayerProgressBar extends StatelessWidget {
  const PlayerProgressBar(
      {super.key, this.stage = false, this.compact = false});

  final bool stage;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final playerCubit = context.read<BloomeePlayerCubit>();
    return RepaintBoundary(
      child: StreamBuilder<ProgressBarStreams>(
        stream: PlayerViewActivity.isActive(context)
            ? playerCubit.progressStreams
            : null,
        builder: (context, snapshot) {
          final data = snapshot.data;
          if (stage) {
            return _StageScrubber(
              data: data ?? playerCubit.progressStreams.value,
              onSeek: playerCubit.bloomeePlayer.seek,
            );
          }
          final colors = PlayerColors.of(context);
          final labelSize = compact ? 14.0 : 15.0;
          final inlineTimes = compact &&
              MediaQuery.textScalerOf(context).scale(labelSize) <= 18;
          return GradientProgressBar(
            progress: data?.position ?? Duration.zero,
            total: data?.duration ?? Duration.zero,
            onSeek: playerCubit.bloomeePlayer.seek,
            isPlaying: data?.isPlaying ?? false,
            activeGradientColors: [
              colors.accent,
              Color.lerp(colors.accent, colors.ink, .25)!
            ],
            inactiveGradientColors: [
              colors.rose,
              Color.lerp(colors.rose, colors.ink, .25)!
            ],
            trackHeight: 6.0,
            thumbRadius: 8.0,
            timeLabelPadding: inlineTimes ? 8 : 5,
            timeLabelStyle: Default_Theme.secondoryTextStyle.merge(TextStyle(
              fontSize: labelSize,
              color: colors.secondary,
            )),
            timeLabelLocation:
                inlineTimes ? TimeLabelLocation.sides : TimeLabelLocation.above,
            inactiveTrackColor: colors.ink.withValues(alpha: .19),
            animationDuration: const Duration(milliseconds: 200),
            animationCurve: Curves.easeOutCubic,
          );
        },
      ),
    );
  }
}

class _StageScrubber extends StatefulWidget {
  const _StageScrubber({required this.data, required this.onSeek});
  final ProgressBarStreams data;
  final ValueChanged<Duration> onSeek;

  @override
  State<_StageScrubber> createState() => _StageScrubberState();
}

class _StageScrubberState extends State<_StageScrubber> {
  double? _draft;

  String _time(double milliseconds) {
    final t = Duration(milliseconds: milliseconds.round());
    return '${t.inMinutes}:${(t.inSeconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final total =
        data.duration.inMilliseconds.toDouble().clamp(0.0, double.infinity);
    final position =
        (_draft ?? data.position.inMilliseconds.toDouble()).clamp(0.0, total);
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
        child: Slider(
          label: AppLocalizations.of(context)!.discordShowProgress,
          value: position,
          max: total,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          activeColor:
              data.isPlaying ? AppTheme.accentColor1 : AppTheme.accentColor2,
          semanticFormatterCallback: (value) =>
              '${_time(value)} / ${_time(total)}',
          onChanged: total > 0 ? (v) => setState(() => _draft = v) : null,
          onChangeEnd: (v) {
            setState(() => _draft = null);
            widget.onSeek(Duration(milliseconds: v.round()));
          },
        ),
      ),
    ]);
  }
}
