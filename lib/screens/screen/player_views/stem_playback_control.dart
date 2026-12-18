import 'dart:async';

import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/screens/widgets/stem_cache_actions.dart';
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/services/stems/stem_models.dart';
import 'package:Bloomee/services/stems/stem_service.dart';
import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter/material.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:intl/intl.dart';

class StemPlaybackButton extends StatelessWidget {
  final BloomeeMusicPlayer player;

  const StemPlaybackButton({super.key, required this.player});

  void _showOptions(BuildContext context, StemService? service) {
    final l10n = AppLocalizations.of(context)!;
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 520),
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (context) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 8, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(l10n.stemSeparate,
                          style: Theme.of(context).textTheme.titleLarge),
                    ),
                  ),
                  IconButton(
                    tooltip:
                        MaterialLocalizations.of(context).closeButtonTooltip,
                    style: IconButton.styleFrom(
                        minimumSize: const Size.square(48)),
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (service != null)
                StemPlaybackControl(player: player, service: service)
              else
                Text(l10n.stemUnavailableDevice),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final service = player.stemService;
    final platform = Theme.of(context).platform;
    if (service == null &&
        platform != TargetPlatform.iOS &&
        platform != TargetPlatform.android) {
      return const SizedBox.square(dimension: 48);
    }
    final l10n = AppLocalizations.of(context)!;
    return SizedBox.square(
      dimension: 48,
      child: StreamBuilder<MediaItem?>(
        stream: player.mediaItem,
        builder: (context, _) {
          final id = player.currentTrackInfo.id;
          return StreamBuilder<StemPhase>(
            key: ValueKey(id),
            initialData: service?.jobFor(id)?.phase,
            stream: service?.updates
                .where((job) => job.trackId == id)
                .map((job) => job.phase)
                .distinct(),
            builder: (context, job) => StreamBuilder<StemMode>(
              stream: player.stemModeStream,
              initialData: player.stemMode,
              builder: (context, playback) {
                final mode = playback.requireData;
                final phase = job.data;
                final working = phase != null && !phase.terminal;
                final selected = mode != StemMode.original;
                final icon =
                    Icon(selected ? MingCute.mic_fill : MingCute.mic_line);

                return Semantics(
                  value: working
                      ? _phaseLabel(l10n, phase)
                      : _modeLabel(l10n, mode),
                  child: IconButton(
                    tooltip: l10n.stemSeparate,
                    isSelected: selected,
                    color: selected
                        ? AppTheme.accentColor1
                        : AppTheme.primaryColor1,
                    icon: working
                        ? Badge(
                            backgroundColor: AppTheme.accentColor1, child: icon)
                        : icon,
                    onPressed: () => _showOptions(context, service),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class StemPlaybackControl extends StatefulWidget {
  final BloomeeMusicPlayer player;
  final StemService service;

  const StemPlaybackControl(
      {super.key, required this.player, required this.service});

  @override
  State<StemPlaybackControl> createState() => _StemPlaybackControlState();
}

class _StemPlaybackControlState extends State<StemPlaybackControl> {
  final _subscriptions = <StreamSubscription>[];
  late Track _track;
  StemJob? _job;
  StemAvailability? _availability;
  bool _availabilityFailed = false;
  int _query = 0;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    _track = widget.player.currentTrackInfo;
    _job = widget.service.jobFor(_track.id);
    _subscriptions.addAll([
      widget.player.mediaItem.listen((_) {
        final track = widget.player.currentTrackInfo;
        if (!mounted || track.id == _track.id) return;
        setState(() {
          _track = track;
          _availability = null;
          _availabilityFailed = false;
          _job = widget.service.jobFor(track.id);
        });
        unawaited(_readAvailability());
      }),
      widget.service.updates.listen((job) {
        if (mounted && job.trackId == _track.id) setState(() => _job = job);
      }),
      widget.service.bundleChanges.listen((id) {
        if (mounted && (id == null || id == _track.id)) {
          unawaited(_readAvailability());
        }
      }),
    ]);
    unawaited(_readAvailability());
  }

  Future<void> _readAvailability() async {
    final request = ++_query;
    if (!widget.service.supports(_track)) return;
    try {
      final result = await widget.service.availability(_track);
      if (mounted && request == _query) {
        setState(() {
          _availability = result;
          _availabilityFailed = false;
        });
      }
    } catch (_) {
      if (mounted && request == _query) {
        setState(() {
          _availability = null;
          _availabilityFailed = true;
        });
      }
    }
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }

  void _request(AppLocalizations l10n) => unawaited(widget.service.request(
      _track, StemPriority.manual,
      notice: StemNotice(title: l10n.stemSeparate, cancel: l10n.buttonCancel)));

  @override
  Widget build(BuildContext context) {
    final job = _job;
    final availability = _availability;
    final l10n = AppLocalizations.of(context)!;
    if (job != null && !job.phase.terminal) {
      return StemJobProgress(
          job: job,
          cancel: () => unawaited(widget.service.cancel(job.trackId)));
    }
    if (!widget.service.supports(_track)) {
      return Text(l10n.stemUnsupportedSource);
    }
    if (_availabilityFailed) return Text(l10n.stemOtherError);
    if (availability == null) {
      return LinearProgressIndicator(semanticsLabel: l10n.stemPreparing);
    }
    if (!availability.eligible) {
      return Text(stemIssueLabel(l10n, availability.issue));
    }
    if (availability.bundle != null) {
      return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(
            child: StemModeSelector(
                player: widget.player,
                announceReady: job?.phase == StemPhase.succeeded,
                onUnavailable: _readAvailability)),
        const SizedBox(width: 8),
        IconButton(
          tooltip: l10n.stemClearTrack,
          style: IconButton.styleFrom(minimumSize: const Size.square(48)),
          icon: const Icon(Icons.delete_outline_rounded),
          onPressed: _clearing
              ? null
              : () async {
                  setState(() => _clearing = true);
                  try {
                    await confirmStemCacheClear(context, widget.player,
                        trackId: _track.id);
                  } finally {
                    if (mounted) setState(() => _clearing = false);
                  }
                },
        ),
      ]);
    }
    final status = switch (job?.phase) {
      StemPhase.failed => stemIssueLabel(l10n, job!.issue),
      StemPhase.interrupted => job!.issue == StemIssue.background
          ? l10n.stemInterrupted
          : stemIssueLabel(l10n, job.issue),
      StemPhase.cancelled => l10n.stemCancelled,
      _ => null,
    };
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (status != null)
            Semantics(
                liveRegion: true,
                child:
                    Text(status, style: Theme.of(context).textTheme.bodySmall)),
          TextButton.icon(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => _request(l10n),
            icon: ExcludeSemantics(
                child: Icon(
                    status == null
                        ? Icons.graphic_eq_rounded
                        : Icons.refresh_rounded,
                    size: 20)),
            label: Text(status == null ? l10n.stemStart : l10n.stemRetry),
          ),
        ],
      ),
    );
  }
}

class StemJobProgress extends StatelessWidget {
  final StemJob job;
  final VoidCallback cancel;
  const StemJobProgress({super.key, required this.job, required this.cancel});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final label = _phaseLabel(l10n, job.phase);
    final value = job.determinate ? job.progress : null;
    final percent = value == null
        ? null
        : NumberFormat.percentPattern(l10n.localeName).format(value);
    final remaining = job.remaining;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(children: [
        Expanded(
            child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
                liveRegion: true,
                child:
                    Text(label, style: Theme.of(context).textTheme.bodyMedium)),
            const SizedBox(height: 4),
            LinearProgressIndicator(
                value: value, semanticsLabel: label, semanticsValue: percent),
            if (percent != null || remaining != null) ...[
              const SizedBox(height: 4),
              Wrap(spacing: 8, children: [
                if (percent != null) Text(percent),
                if (remaining != null)
                  Text(l10n.stemRemaining(_clock(remaining, l10n.localeName))),
              ]),
            ],
          ],
        )),
        const SizedBox(width: 8),
        IconButton(
          tooltip: l10n.buttonCancel,
          style: IconButton.styleFrom(minimumSize: const Size.square(48)),
          onPressed: job.phase == StemPhase.cancelling ? null : cancel,
          icon: const Icon(Icons.close_rounded),
        ),
      ]),
    );
  }
}

class StemModeSelector extends StatelessWidget {
  final BloomeeMusicPlayer player;
  final bool announceReady;
  final VoidCallback? onUnavailable;
  const StemModeSelector(
      {super.key,
      required this.player,
      this.announceReady = false,
      this.onUnavailable});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final labels = [for (final mode in StemMode.values) _modeLabel(l10n, mode)];
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (announceReady)
          Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(l10n.stemReady, style: theme.textTheme.bodySmall),
              )),
        Semantics(
          label: l10n.stemSeparate,
          container: true,
          child: LayoutBuilder(builder: (context, constraints) {
            final style = theme.textTheme.labelLarge;
            final needs = labels.fold<double>(24, (total, text) {
              final measure = TextPainter(
                  text: TextSpan(text: text, style: style),
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context))
                ..layout();
              final width = measure.width;
              measure.dispose();
              return total + width + 28;
            });
            return StreamBuilder<StemMode>(
              stream: player.stemModeStream,
              initialData: player.stemMode,
              builder: (context, snapshot) => SegmentedButton<StemMode>(
                direction: needs > constraints.maxWidth
                    ? Axis.vertical
                    : Axis.horizontal,
                style: SegmentedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 6)),
                segments: [
                  for (final mode in StemMode.values)
                    ButtonSegment(value: mode, label: Text(labels[mode.index]))
                ],
                selected: {snapshot.data ?? StemMode.original},
                onSelectionChanged: (selection) async {
                  final result = await player.selectStemMode(selection.single);
                  if (context.mounted && result is EngineFailure) {
                    SnackbarService.showMessage(l10n.stemSwitchError);
                    onUnavailable?.call();
                  }
                },
              ),
            );
          }),
        ),
      ]),
    );
  }
}

String _modeLabel(AppLocalizations l10n, StemMode mode) => switch (mode) {
      StemMode.original => l10n.stemModeOriginal,
      StemMode.vocals => l10n.stemModeVocals,
      StemMode.instrumental => l10n.stemModeInstrumental,
    };

String _phaseLabel(AppLocalizations l10n, StemPhase phase) => switch (phase) {
      StemPhase.queued => l10n.stemQueued,
      StemPhase.preparing => l10n.stemPreparing,
      StemPhase.separating => l10n.stemSeparating,
      StemPhase.encoding => l10n.stemEncoding,
      StemPhase.committing => l10n.stemSaving,
      _ => l10n.stemCancelling,
    };

String _clock(Duration value, String locale) {
  final digits = NumberFormat('00', locale);
  final hours = value.inHours;
  final prefix = hours > 0 ? '${NumberFormat('0', locale).format(hours)}:' : '';
  return '$prefix${digits.format(value.inMinutes.remainder(60))}:${digits.format(value.inSeconds.remainder(60))}';
}

String stemIssueLabel(AppLocalizations l10n, StemIssue? issue) =>
    switch (issue) {
      StemIssue.unsupportedSource => l10n.stemUnsupportedSource,
      StemIssue.sourceNotDownloaded => l10n.stemSourceNotDownloaded,
      StemIssue.sourceUnavailable ||
      StemIssue.sourceChanged =>
        l10n.stemSourceError,
      StemIssue.model => l10n.stemModelError,
      StemIssue.decode => l10n.stemDecodeError,
      StemIssue.inference => l10n.stemInferenceError,
      StemIssue.encoding || StemIssue.corrupt => l10n.stemEncodingError,
      StemIssue.storage => l10n.stemStorageError,
      StemIssue.lowBattery => l10n.stemBatteryError,
      StemIssue.thermal => l10n.stemThermalError,
      StemIssue.memory => l10n.stemMemoryError,
      StemIssue.background => l10n.stemInterrupted,
      StemIssue.cancelled => l10n.stemCancelled,
      _ => l10n.stemOtherError,
    };
