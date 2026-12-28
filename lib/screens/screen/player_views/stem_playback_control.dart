import 'dart:async';
import 'dart:math' as math;

import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/screens/widgets/interaction_sheet.dart';
import 'package:Bloomee/screens/widgets/interaction_motion.dart';
import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/stem_inference_labels.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/screens/widgets/stem_cache_actions.dart';
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/services/stems/stem_models.dart';
import 'package:Bloomee/services/stems/stem_inference.dart';
import 'package:Bloomee/services/stems/stem_service.dart';
import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter/material.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:intl/intl.dart';

import 'stem_track_tile.dart';

class InlineStemModeSelector extends StatelessWidget {
  const InlineStemModeSelector({
    super.key,
    required this.player,
    required this.active,
  });

  final BloomeeMusicPlayer player;
  final bool active;

  static double rowHeightOf(BuildContext context) =>
      (MediaQuery.textScalerOf(context).scale(15) * 1.15 + 2).ceilToDouble();

  @override
  Widget build(BuildContext context) {
    final service = player.stemService;
    if (service == null) return const SizedBox.shrink();
    if (!active) return SizedBox(height: rowHeightOf(context));
    return StreamBuilder<MediaItem?>(
      stream: player.mediaItem,
      initialData: player.mediaItem.valueOrNull,
      builder: (context, _) {
        final track = player.currentTrackInfo;
        return _InlineStemTrack(
          key: ValueKey(track.id),
          track: track,
          service: service,
          player: player,
        );
      },
    );
  }
}

class _InlineStemTrack extends StatefulWidget {
  const _InlineStemTrack({
    super.key,
    required this.track,
    required this.service,
    required this.player,
  });

  final Track track;
  final StemService service;
  final BloomeeMusicPlayer player;

  @override
  State<_InlineStemTrack> createState() => _InlineStemTrackState();
}

class _InlineStemTrackState extends State<_InlineStemTrack> {
  static const _labelStyle = TextStyle(
    fontFamily: 'Gilroy',
    fontSize: 12,
    height: 1.1,
    fontWeight: FontWeight.w600,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  late final _modes = widget.player.stemModeStream;
  late final _jobs = widget.service.updates
      .where((job) => job.trackId == widget.track.id)
      .distinct((a, b) =>
          a.phase == b.phase &&
          a.determinate == b.determinate &&
          (a.progress * 100).round() == (b.progress * 100).round());
  bool _busy = false;

  Future<void> _select(StemMode mode, AppLocalizations l10n) async {
    final _InlineStemTrack(:player, :service, :track) = widget;
    bool current() => mounted && player.currentTrackInfo.id == track.id;
    if (_busy || !current() || mode == player.stemMode) return;
    setState(() => _busy = true);
    try {
      if (mode != StemMode.original) {
        final availability = await service.availability(track);
        if (!current()) return;
        if (!availability.eligible) {
          SnackbarService.showMessage(stemIssueLabel(l10n, availability.issue));
          return;
        }
        if (availability.bundle == null) {
          await service.request(track, StemPriority.manual,
              notice: StemNotice(
                  title: l10n.stemSeparate, cancel: l10n.buttonCancel));
          if (current() && service.jobFor(track.id) == null) {
            SnackbarService.showMessage(l10n.stemUnavailableDevice);
          }
          return;
        }
      }
      final result = await player.selectStemMode(mode);
      if (current() && result is EngineFailure) {
        SnackbarService.showMessage(l10n.stemSwitchError);
      }
    } catch (_) {
      if (current()) SnackbarService.showMessage(l10n.stemOtherError);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = PlayerColors.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final idleInk =
        colors.light ? const Color(0xff363636) : const Color(0xffdddddd);
    final edge =
        colors.light ? const Color(0xff575757) : const Color(0xffe8e8e8);
    final divider = edge.withValues(alpha: highContrast ? 1 : .52);
    final activeInk =
        colors.light ? const Color(0xff123686) : const Color(0xffacd8ff);
    const horizontalPadding = 5.0;
    final percentFormat = NumberFormat.percentPattern(l10n.localeName);
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    );
    int labelWidth(String text) {
      painter.text = TextSpan(text: text, style: _labelStyle);
      painter.layout();
      return (painter.width + horizontalPadding * 2).ceil();
    }

    final originalWidth = labelWidth(l10n.stemModeOriginal);
    final instrumentalWidth = labelWidth(l10n.stemModeInstrumental);
    final vocalsWidth = labelWidth(l10n.stemModeVocals);
    // Reserve only what the localized labels or full percentage need.
    final progressWidth =
        labelWidth(stemProcessingLabel(l10n, percentFormat.format(1)));
    painter.dispose();
    final extra =
        math.max(0, progressWidth - instrumentalWidth - vocalsWidth - 1);
    final instrumentalSlot = instrumentalWidth + extra ~/ 2;
    final vocalsSlot = vocalsWidth + extra - extra ~/ 2;
    final width = originalWidth + instrumentalSlot + vocalsSlot + 2;

    Widget label(String text, {Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: horizontalPadding),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(text,
                maxLines: 1, style: _labelStyle.copyWith(color: color)),
          ),
        );

    return StreamBuilder<StemJob>(
      stream: _jobs,
      initialData: widget.service.jobFor(widget.track.id),
      builder: (context, snapshot) => StreamBuilder<StemMode>(
        stream: _modes,
        initialData: widget.player.stemMode,
        builder: (context, playback) {
          final mode = playback.requireData;
          final job = snapshot.data;
          final working = job != null && !job.phase.terminal;
          final percent = working && job.determinate
              ? percentFormat.format(job.progress)
              : null;
          final failure = job?.phase == StemPhase.failed ||
              job?.phase == StemPhase.interrupted;
          Widget segment(StemMode choice) {
            final selected = mode == choice;
            final foreground = selected ? activeInk : idleInk;
            final text = _modeLabel(l10n, choice);
            final button = TextButton(
              onPressed: _busy || widget.track.id == 'Null'
                  ? null
                  : () => _select(choice, l10n),
              style: TextButton.styleFrom(
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.standard,
                padding: EdgeInsets.zero,
                shape: const StadiumBorder(),
                foregroundColor: foreground,
                disabledForegroundColor: foreground,
                backgroundColor: Colors.transparent,
                overlayColor: idleInk,
                animationDuration: Duration.zero,
              ).copyWith(
                  side: WidgetStateProperty.resolveWith((states) =>
                      states.contains(WidgetState.focused)
                          ? BorderSide(color: edge, width: 2)
                          : BorderSide.none)),
              child: label(text),
            );
            return MergeSemantics(
              key: ValueKey(choice),
              child: Semantics(
                selected: selected,
                child: failure && choice != StemMode.original
                    ? Tooltip(
                        message: stemIssueLabel(l10n, job?.issue),
                        child: button,
                      )
                    : button,
              ),
            );
          }

          Widget split() => Center(
              child: SizedBox(
                  width: 1, height: 9, child: ColoredBox(color: divider)));

          return MotionBoundary(
            horizontal: true,
            vertical: true,
            child: DecoratedBox(
              key: const ValueKey('player-inline-stem-mode'),
              decoration: ShapeDecoration(
                shape: StadiumBorder(side: BorderSide(color: edge)),
              ),
              position: DecorationPosition.foreground,
              child: SizedBox(
                width: width.toDouble(),
                height: InlineStemModeSelector.rowHeightOf(context),
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                          flex: originalWidth,
                          child: segment(StemMode.original)),
                      split(),
                      if (working)
                        Expanded(
                          flex: instrumentalSlot + vocalsSlot,
                          child: Tooltip(
                            message: _phaseLabel(l10n, job.phase),
                            excludeFromSemantics: true,
                            child: Center(
                              child: label(stemProcessingLabel(l10n, percent),
                                  color: idleInk),
                            ),
                          ),
                        )
                      else ...[
                        Expanded(
                            flex: instrumentalSlot,
                            child: segment(StemMode.instrumental)),
                        split(),
                        Expanded(
                            flex: vocalsSlot, child: segment(StemMode.vocals)),
                      ],
                    ]),
              ),
            ),
          );
        },
      ),
    );
  }
}

class StemPlaybackButton extends StatelessWidget {
  final BloomeeMusicPlayer player;

  const StemPlaybackButton({super.key, required this.player});

  void _showOptions(BuildContext context, StemService? service) {
    final l10n = AppLocalizations.of(context)!;
    showInteractionSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      elevation: 0,
      constraints: const BoxConstraints(maxWidth: 520),
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (context) => SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Material(
          color: AppTheme.colorsOf(context).surface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(
                color: AppTheme.colorsOf(context)
                    .onSurfaceVariant
                    .withValues(alpha: 0.10)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 12),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppTheme.colorsOf(context)
                      .onSurfaceVariant
                      .withValues(alpha: 0.20),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 12, 4),
                child: Row(children: [
                  Expanded(
                    child: Semantics(
                        header: true,
                        child: Text(
                          l10n.stemSeparate,
                          style: AppTheme.secondoryTextStyleMedium.copyWith(
                            fontSize: 20,
                            color: AppTheme.colorsOf(context).onSurface,
                          ),
                        )),
                  ),
                  IconButton(
                    tooltip:
                        MaterialLocalizations.of(context).closeButtonTooltip,
                    style: IconButton.styleFrom(
                      minimumSize: const Size.square(48),
                      foregroundColor:
                          AppTheme.colorsOf(context).onSurfaceVariant,
                    ),
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ]),
              ),
              Flexible(
                child: SingleChildScrollView(
                  primary: interactionSheetPrimary(context),
                  physics: interactionSheetPhysics(context),
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                  child: service != null
                      ? Theme.of(context).platform == TargetPlatform.windows
                          ? FutureBuilder<List<StemInferenceMode>>(
                              future: service.inferenceModes(),
                              builder: (context, snapshot) {
                                if (snapshot.connectionState ==
                                    ConnectionState.waiting) {
                                  return _StemStatus(l10n.stemPreparing);
                                }
                                if (snapshot.data?.isNotEmpty != true) {
                                  return _StemStatus(
                                      l10n.stemUnavailableDevice);
                                }
                                return StemPlaybackControl(
                                    player: player, service: service);
                              },
                            )
                          : StemPlaybackControl(
                              player: player, service: service)
                      : _StemStatus(l10n.stemUnavailableDevice),
                ),
              ),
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
                        ? PlayerColors.of(context).accent
                        : PlayerColors.of(context).ink,
                    icon: working
                        ? Badge(
                            backgroundColor:
                                AppTheme.colorsOf(context).secondary,
                            child: icon)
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

  Future<void> _clear() async {
    setState(() => _clearing = true);
    try {
      await confirmStemCacheClear(context, widget.player, trackId: _track.id);
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StemTrackTile(
          title: _track.title.trim().isEmpty
              ? l10n.stemQueueUnknownTrack
              : _track.title,
          subtitle: _track.artists.map((artist) => artist.name).join(', '),
          artwork: _track.thumbnail,
        ),
        const SettingDivider(),
        const SizedBox(height: 16),
        _buildActions(l10n),
      ],
    );
  }

  Widget _buildActions(AppLocalizations l10n) {
    final job = _job;
    final availability = _availability;
    if (job != null && !job.phase.terminal) {
      return StemJobProgress(
          job: job,
          cancel: () => unawaited(widget.service.cancel(job.trackId)));
    }
    if (!widget.service.supports(_track)) {
      return _StemStatus(l10n.stemUnsupportedSource);
    }
    if (_availabilityFailed) {
      return _StemStatus(l10n.stemOtherError, isError: true);
    }
    if (availability == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _StemStatus(l10n.stemPreparing, icon: Icons.hourglass_empty_rounded),
          if (!MediaQuery.disableAnimationsOf(context)) ...[
            const SizedBox(height: 8),
            const _StemProgressBar(),
          ],
        ],
      );
    }
    if (!availability.eligible) {
      return _StemStatus(stemIssueLabel(l10n, availability.issue));
    }
    if (availability.bundle != null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        StemModeSelector(
          player: widget.player,
          announceReady: job?.phase == StemPhase.succeeded,
          onUnavailable: _readAvailability,
        ),
        const SizedBox(height: 12),
        const SettingDivider(),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: TextButton.icon(
            style: TextButton.styleFrom(
              minimumSize: const Size.square(48),
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            icon: const Icon(Icons.delete_outline_rounded, size: 18),
            label: Text(l10n.stemClearTrack),
            onPressed: _clearing ? null : _clear,
          ),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (status != null) ...[
          _StemStatus(status, isError: job?.phase == StemPhase.failed),
          const SizedBox(height: 12),
        ],
        FilledButton.icon(
          style: FilledButton.styleFrom(
            minimumSize: const Size.square(48),
            backgroundColor: AppTheme.colorsOf(context).primary,
            foregroundColor: AppTheme.colorsOf(context).onPrimary,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          onPressed: () => _request(l10n),
          icon: Icon(
              status == null ? Icons.graphic_eq_rounded : Icons.refresh_rounded,
              size: 20),
          label: Text(status == null ? l10n.stemStart : l10n.stemRetry,
              textAlign: TextAlign.center),
        ),
      ],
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
    final detailStyle = AppTheme.secondoryTextStyle.copyWith(
      fontSize: 13,
      color: AppTheme.colorsOf(context).onSurfaceVariant,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(children: [
        Expanded(
            child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(label,
                  style: AppTheme.secondoryTextStyleMedium.copyWith(
                    fontSize: 14,
                    color: AppTheme.colorsOf(context).onSurfaceVariant,
                  )),
            ),
            if (value != null || !MediaQuery.disableAnimationsOf(context)) ...[
              const SizedBox(height: 8),
              _StemProgressBar(value: value, label: label, percent: percent),
            ],
            if (percent != null || remaining != null) ...[
              const SizedBox(height: 6),
              Wrap(spacing: 10, runSpacing: 4, children: [
                if (percent != null) Text(percent, style: detailStyle),
                if (remaining != null)
                  Text(l10n.stemRemaining(_clock(remaining, l10n.localeName)),
                      style: detailStyle),
              ]),
            ],
          ],
        )),
        const SizedBox(width: 8),
        IconButton(
          tooltip: l10n.buttonCancel,
          style: IconButton.styleFrom(
            minimumSize: const Size.square(48),
            foregroundColor: AppTheme.colorsOf(context).onSurfaceVariant,
          ),
          onPressed: job.phase == StemPhase.cancelling ? null : cancel,
          icon: const Icon(Icons.close_rounded),
        ),
      ]),
    );
  }
}

class _StemStatus extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool isError;
  final bool liveRegion;

  const _StemStatus(
    this.label, {
    this.icon = Icons.info_outline_rounded,
    this.isError = false,
    this.liveRegion = true,
  });

  @override
  Widget build(BuildContext context) {
    final color = isError
        ? Theme.of(context).colorScheme.error
        : AppTheme.colorsOf(context).onSurfaceVariant.withValues(alpha: 0.72);
    return Semantics(
      liveRegion: liveRegion,
      child: Row(children: [
        ExcludeSemantics(child: Icon(icon, size: 20, color: color)),
        const SizedBox(width: 8),
        Expanded(
            child: Text(label,
                style: AppTheme.secondoryTextStyle.copyWith(
                  fontSize: 14,
                  color: color,
                ))),
      ]),
    );
  }
}

class _StemProgressBar extends StatelessWidget {
  final double? value;
  final String? label;
  final String? percent;

  const _StemProgressBar({this.value, this.label, this.percent});

  @override
  Widget build(BuildContext context) => LinearProgressIndicator(
        value: value,
        semanticsLabel: label,
        semanticsValue: percent,
        minHeight: 4,
        borderRadius: BorderRadius.circular(4),
        color: AppTheme.colorsOf(context).primary,
        backgroundColor:
            AppTheme.colorsOf(context).onSurfaceVariant.withValues(alpha: 0.12),
      );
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
    final style = AppTheme.secondoryTextStyleMedium.copyWith(fontSize: 14);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _StemStatus(l10n.stemReady,
          icon: Icons.check_circle_outline_rounded, liveRegion: announceReady),
      const SizedBox(height: 12),
      Semantics(
        label: l10n.stemSeparate,
        container: true,
        child: LayoutBuilder(builder: (context, constraints) {
          final measure = TextPainter(
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            locale: Localizations.localeOf(context),
          );
          Size measureLabel(String text, {double maxWidth = double.infinity}) {
            measure.text = TextSpan(text: text, style: style);
            measure.layout(maxWidth: maxWidth);
            return measure.size;
          }

          // Reserve room for padding and the selected check in every segment.
          const labelInset = 48.0;
          final minSegmentWidth = labels.fold<double>(48, (width, text) {
            return math.max(width, measureLabel(text).width + labelInset);
          });
          final vertical =
              minSegmentWidth * labels.length > constraints.maxWidth;
          // Expanded vertical segments need a finite height inside the sheet's scroll view.
          final labelWidth = math.max(1.0, constraints.maxWidth - labelInset);
          final height = vertical
              ? labels.fold<double>(48, (height, text) {
                    final textHeight =
                        measureLabel(text, maxWidth: labelWidth).height;
                    return math.max(height, textHeight + 24);
                  }) *
                  labels.length
              : null;
          measure.dispose();

          return SizedBox(
            height: height,
            child: StreamBuilder<StemMode>(
              stream: player.stemModeStream,
              initialData: player.stemMode,
              builder: (context, snapshot) => SegmentedButton<StemMode>(
                direction: vertical ? Axis.vertical : Axis.horizontal,
                expandedInsets: EdgeInsets.zero,
                selectedIcon: const Icon(Icons.check_rounded, size: 16),
                style: SegmentedButton.styleFrom(
                  minimumSize: const Size.square(48),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                  side: BorderSide(
                      color: AppTheme.colorsOf(context)
                          .onSurfaceVariant
                          .withValues(alpha: 0.18)),
                  backgroundColor: AppTheme.colorsOf(context)
                      .onSurfaceVariant
                      .withValues(alpha: 0.03),
                  foregroundColor: AppTheme.colorsOf(context)
                      .onSurfaceVariant
                      .withValues(alpha: 0.75),
                  selectedBackgroundColor: AppTheme.colorsOf(context)
                      .primary
                      .withValues(alpha: 0.16),
                  selectedForegroundColor:
                      AppTheme.colorsOf(context).onSurfaceVariant,
                  textStyle: style,
                  animationDuration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : null,
                ),
                segments: [
                  for (final mode in StemMode.values)
                    ButtonSegment(
                        value: mode,
                        label: Text(labels[mode.index],
                            textAlign: TextAlign.center)),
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
            ),
          );
        }),
      ),
    ]);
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
