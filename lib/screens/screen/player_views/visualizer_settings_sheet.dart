import 'dart:async';

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';

import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/screens/widgets/interaction_sheet.dart';
import 'package:Bloomee/screens/widgets/interaction_motion.dart';
import 'package:Bloomee/routes/direct_back_route.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_slider_tile.dart';
import 'package:Bloomee/screens/widgets/visualizer/music_visualizer.dart';
import 'package:Bloomee/screens/widgets/visualizer/visualizer_labels.dart';
import 'package:Bloomee/screens/widgets/visualizer/visualizer_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'visualizer_stage.dart';
import 'stage_arrival.dart';

StageArrival? captureStageArrival(
    BuildContext context, GlobalKey anchor, VisualSurface source) {
  final media = MediaQuery.of(context);
  if (media.disableAnimations || media.highContrast) return null;
  final settings = context.read<VisualizerCubit>().state;
  final origin = settings[source];
  final destination = settings[VisualSurface.stage];
  if (!origin.enabled ||
      origin.style != destination.style ||
      origin.params != destination.params) return null;
  final player = context.read<BloomeePlayerCubit?>()?.bloomeePlayer;
  final box = anchor.currentContext?.findRenderObject();
  if (player == null ||
      player.mediaItem.valueOrNull == null ||
      box is! RenderBox ||
      !box.hasSize ||
      box.size.isEmpty) return null;
  final bounds = box.localToGlobal(Offset.zero) & box.size;
  if (!bounds.isFinite || !bounds.overlaps(Offset.zero & media.size))
    return null;
  return (
    bounds: bounds,
    trackId: player.currentTrackInfo.id,
    window: media.size
  );
}

Future<void> openVisualizerStage(BuildContext context,
    {StageArrival? arrival}) async {
  if (ModalRoute.isCurrentOf(context) == false) return;
  await Navigator.of(context, rootNavigator: true).push<void>(
    DirectBackRoute(
        decoratedEntrance: arrival != null,
        allowSnapshotting: arrival == null,
        builder: (stageContext) => VisualizerStage(
              arrival: arrival,
              onSettings: () => showVisualizerSettings(
                  stageContext, VisualSurface.stage,
                  allowStage: false),
            )),
  );
}

Future<void> showVisualizerSettings(BuildContext context, VisualSurface surface,
    {bool allowStage = true}) async {
  if (ModalRoute.isCurrentOf(context) == false) return;
  final cubit = context.read<VisualizerCubit>();
  final openStage = await showInteractionSheet<({StageArrival? arrival})>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    constraints: const BoxConstraints(maxWidth: 560),
    sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    builder: (context) => Theme(
      data: Theme.of(context).copyWith(
        visualDensity: VisualDensity.standard,
        materialTapTargetSize: MaterialTapTargetSize.padded,
      ),
      child: _VisualizerSheet(initial: surface, allowStage: allowStage),
    ),
  );
  unawaited(cubit.flush());
  if (openStage != null && context.mounted)
    await openVisualizerStage(context, arrival: openStage.arrival);
}

class _VisualizerSheet extends StatefulWidget {
  const _VisualizerSheet({required this.initial, required this.allowStage});
  final VisualSurface initial;
  final bool allowStage;

  @override
  State<_VisualizerSheet> createState() => _VisualizerSheetState();
}

class _VisualizerSheetState extends State<_VisualizerSheet> {
  late VisualSurface _surface = widget.initial;
  final _previewBounds = GlobalKey();
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    final cubit = context.read<VisualizerCubit>();
    _lifecycle = AppLifecycleListener(onHide: cubit.flush);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final state = context.watch<VisualizerCubit>().state;
    final profile = state[_surface];
    void update(VisualizerProfile next) =>
        context.read<VisualizerCubit>().update(_surface, next);
    final stage = _surface == VisualSurface.stage;
    final coverOnly = _surface == VisualSurface.player &&
        profile.playerMode == PlayerVisualMode.cover;
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: FractionallySizedBox(
        heightFactor: .92,
        child: Material(
          color: AppTheme.colorsOf(context).surface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(color: AppTheme.colorsOf(context).outlineVariant),
          ),
          child: LayoutBuilder(builder: (context, box) {
            final compact = box.maxHeight < 460;
            final tabs = _Segments<VisualSurface>(
              choices: VisualSurface.values,
              label: (s) => s.label(l),
              selected: _surface,
              onSelect: (s) => setState(() => _surface = s),
            );
            final pinTabs =
                !compact && MediaQuery.textScalerOf(context).scale(14) <= 20;
            return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 4, 6, 4),
                    child: Row(children: [
                      Expanded(
                          child: Text(l.visualizerTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTheme.secondoryTextStyleMedium.copyWith(
                                  fontSize: 20,
                                  color: AppTheme.colorsOf(context)
                                      .onSurfaceVariant))),
                      if (widget.allowStage)
                        IconButton(
                          tooltip: l.visualizerOpenStage,
                          icon: Icon(Icons.open_in_full_rounded,
                              color: AppTheme.colorsOf(context).primary),
                          onPressed: () => Navigator.pop(context, (
                            arrival: captureStageArrival(
                                context, _previewBounds, _surface),
                          )),
                        ),
                      CloseButton(
                          color: AppTheme.colorsOf(context).onSurfaceVariant),
                    ]),
                  ),
                  if (pinTabs)
                    Padding(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                        child: tabs),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: ColoredBox(
                        color: const Color(0xFF100E17),
                        child: SizedBox(
                          height: (box.maxHeight * .24).clamp(42.0, 190.0),
                          child: coverOnly
                              ? const Center(
                                  child: AspectRatio(
                                      aspectRatio: 1, child: PlayerCover()))
                              : MusicVisualizer(
                                  key: _previewBounds,
                                  surface: _surface,
                                  preview: true),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                      child: SingleChildScrollView(
                    primary: interactionSheetPrimary(context),
                    physics: interactionSheetPhysics(context,
                        fallback: const ScrollPhysics()),
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 16),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!pinTabs) tabs,
                          if (state.saveFailed)
                            Semantics(
                                liveRegion: true,
                                child: Text(l.visualizerSaveFailed,
                                    style: TextStyle(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .error))),
                          if (MediaQuery.disableAnimationsOf(context))
                            Text(l.visualizerReducedMotion,
                                style: AppTheme.secondoryTextStyle.copyWith(
                                    fontSize: 13,
                                    color: AppTheme.colorsOf(context)
                                        .onSurfaceVariant)),
                          if (stage && widget.allowStage)
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                  backgroundColor:
                                      AppTheme.colorsOf(context).primary,
                                  foregroundColor:
                                      AppTheme.colorsOf(context).onPrimary,
                                  minimumSize: const Size(48, 48)),
                              onPressed: () => Navigator.pop(context, (
                                arrival: captureStageArrival(
                                    context, _previewBounds, _surface),
                              )),
                              icon: const Icon(Icons.open_in_full_rounded),
                              label: Text(l.visualizerOpenStage,
                                  textAlign: TextAlign.center),
                            ),
                          if (_surface == VisualSurface.player) ...[
                            _Segments<PlayerVisualMode>(
                              choices: PlayerVisualMode.values,
                              selected: profile.playerMode,
                              label: (mode) => mode.label(l),
                              onSelect: (mode) =>
                                  update(profile.copyWith(playerMode: mode)),
                            ),
                            const SizedBox(height: 16),
                          ] else
                            SettingToggleTile(
                              optimistic: false,
                              icon: stage
                                  ? Icons.lyrics_outlined
                                  : Icons.waves_rounded,
                              title: stage
                                  ? l.visualizerShowLyrics
                                  : l.visualizerLyricsStrip,
                              value:
                                  stage ? profile.showLyrics : profile.enabled,
                              onChanged: (v) => update(stage
                                  ? profile.copyWith(showLyrics: v)
                                  : profile.copyWith(enabled: v)),
                            ),
                          if (!coverOnly) ...[
                            _StylePicker(
                                selected: profile.style,
                                onSelect: (style) =>
                                    update(profile.copyWith(style: style))),
                            const SizedBox(height: 20),
                            _Parameters(
                                profile: profile,
                                onChanged: (p) =>
                                    update(profile.copyWith(params: p))),
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                  foregroundColor: AppTheme.colorsOf(context)
                                      .onSurfaceVariant,
                                  minimumSize: const Size(48, 48)),
                              icon: const Icon(Icons.restart_alt_rounded),
                              label: Text(l.visualizerResetStyle,
                                  textAlign: TextAlign.center),
                              onPressed: () => update(profile.copyWith(
                                  params:
                                      VisualParams.defaults(profile.style))),
                            ),
                          ],
                        ]),
                  )),
                ]);
          }),
        ),
      ),
    );
  }
}

class _Segments<T> extends StatelessWidget {
  const _Segments(
      {required this.choices,
      required this.selected,
      required this.label,
      required this.onSelect});
  final List<T> choices;
  final T selected;
  final String Function(T) label;
  final ValueChanged<T> onSelect;

  @override
  Widget build(BuildContext context) {
    return MotionBoundary(
        horizontal: true,
        vertical: true,
        child: Material(
          color: AppTheme.colorsOf(context).onSurface.withValues(alpha: .045),
          borderRadius: BorderRadius.circular(14),
          child: Row(children: [
            for (final value in choices)
              Expanded(
                  child: Semantics(
                selected: selected == value,
                child: TextButton(
                  style: TextButton.styleFrom(
                    backgroundColor: selected == value
                        ? AppTheme.colorsOf(context)
                            .primary
                            .withValues(alpha: .18)
                        : null,
                    foregroundColor: selected == value
                        ? AppTheme.colorsOf(context).onSurface
                        : AppTheme.colorsOf(context).onSurfaceVariant,
                    textStyle: selected == value
                        ? AppTheme.secondoryTextStyleMedium
                        : AppTheme.secondoryTextStyle,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 8),
                    minimumSize: const Size(48, 48),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                    side: selected == value
                        ? BorderSide(color: AppTheme.colorsOf(context).primary)
                        : null,
                  ),
                  onPressed: () => onSelect(value),
                  child: Text(label(value), textAlign: TextAlign.center),
                ),
              )),
          ]),
        ));
  }
}

class _StylePicker extends StatelessWidget {
  const _StylePicker({required this.selected, required this.onSelect});
  final VisualStyle selected;
  final ValueChanged<VisualStyle> onSelect;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SettingSectionHeader(label: l.visualizerStyle),
      LayoutBuilder(builder: (context, box) {
        final columns =
            box.maxWidth / MediaQuery.textScalerOf(context).scale(13) < 22
                ? 2
                : 3;
        return Wrap(spacing: 6, runSpacing: 6, children: [
          for (final style in VisualStyle.values)
            SizedBox(
              width: (box.maxWidth - (columns - 1) * 6) / columns,
              child: Semantics(
                  selected: style == selected,
                  child: TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 10),
                      backgroundColor: style == selected
                          ? AppTheme.colorsOf(context)
                              .primary
                              .withValues(alpha: .14)
                          : AppTheme.colorsOf(context)
                              .onSurface
                              .withValues(alpha: .04),
                      foregroundColor:
                          AppTheme.colorsOf(context).onSurfaceVariant,
                      minimumSize: const Size(48, 48),
                      side: style == selected
                          ? BorderSide(
                              color: AppTheme.colorsOf(context).primary)
                          : null,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: () => onSelect(style),
                    child: Column(children: [
                      Icon(style.icon,
                          size: 24,
                          color: style == selected
                              ? AppTheme.colorsOf(context).primary
                              : AppTheme.colorsOf(context).onSurfaceVariant),
                      const SizedBox(height: 5),
                      Text(style.label(l),
                          style: AppTheme.secondoryTextStyleMedium
                              .copyWith(fontSize: 13),
                          textAlign: TextAlign.center),
                    ]),
                  )),
            ),
        ]);
      }),
    ]);
  }
}

class _Parameters extends StatelessWidget {
  const _Parameters({required this.profile, required this.onChanged});
  final VisualizerProfile profile;
  final ValueChanged<VisualParams> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final p = profile.params;
    final style = profile.style;
    final cosmic = style.isCosmic;
    final cubit = context.read<VisualizerCubit>();
    final shared = cubit.state.cosmicPalette;
    final selected = cosmic ? shared ?? p.palette : p.palette;
    final retro = style == VisualStyle.retro;
    final scope = style == VisualStyle.scope;
    Widget slider(
            String title, int value, int min, int max, ValueChanged<int> change,
            {int step = 5, String suffix = '%'}) =>
        SettingSliderTile(
          key: ValueKey(title),
          title: title,
          value: value.toDouble(),
          min: min.toDouble(),
          max: max.toDouble(),
          divisions: (max - min) ~/ step,
          live: true,
          format: (v) => '${v.round()}$suffix',
          onChanged: (v) => change(v.round()),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SettingControlHeader(
          title: cosmic ? l.visualizerCosmicColors : l.visualizerPalette,
          compact: true),
      const SizedBox(height: 4),
      Wrap(alignment: WrapAlignment.center, children: [
        for (final palette in VisualPalette.values)
          Semantics(
            selected: palette == selected,
            child: IconButton(
              constraints: const BoxConstraints.tightFor(width: 48, height: 48),
              tooltip: palette.label(l),
              onPressed: () => cosmic
                  ? cubit.setCosmicPalette(palette)
                  : onChanged(p.copyWith(palette: palette)),
              icon: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                      begin: Alignment.bottomLeft,
                      end: Alignment.topRight,
                      colors: VisualInks.forPalette(palette, null).colors),
                ),
                child: Icon(
                    selected == palette
                        ? Icons.check_rounded
                        : palette == VisualPalette.artwork
                            ? Icons.album_outlined
                            : null,
                    color: Colors.black,
                    size: 21),
              ),
            ),
          ),
      ]),
      Text(selected.label(l),
          textAlign: TextAlign.center,
          style: AppTheme.secondoryTextStyleMedium.copyWith(
              fontSize: 13,
              color: AppTheme.colorsOf(context).onSurfaceVariant)),
      if (cosmic && shared != null)
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () => cubit.setCosmicPalette(null),
          child: Text(l.visualizerStyleColors, textAlign: TextAlign.center),
        ),
      const SizedBox(height: 18),
      SettingCard(children: [
        const SizedBox(height: 8),
        slider(l.visualizerIntensity, cubit.state.intensity, 40, 200,
            cubit.setIntensity),
        const SettingDivider(),
        if (retro)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
            child: Column(children: [
              SettingControlHeader(title: l.visualizerBars, compact: true),
              const SizedBox(height: 8),
              _Segments<bool>(
                  choices: const [true, false],
                  selected: p.segmented,
                  label: (v) => v ? l.visualizerSegments : l.visualizerSolid,
                  onSelect: (v) => onChanged(p.copyWith(segmented: v))),
            ]),
          ),
        const SizedBox(height: 12),
        if (!cosmic && !scope && style != VisualStyle.stars)
          slider(l.visualizerBands, p.bands, 12, 48,
              (v) => onChanged(p.copyWith(bands: v)),
              step: 1, suffix: ''),
        if (!cosmic)
          slider(l.visualizerSensitivity, p.sensitivity, 40, 200,
              (v) => onChanged(p.copyWith(sensitivity: v))),
        slider(l.visualizerFall, p.fall, 40, 220,
            (v) => onChanged(p.copyWith(fall: v))),
        if (retro)
          slider(l.visualizerHold, p.holdMs, 50, 800,
              (v) => onChanged(p.copyWith(holdMs: v)),
              step: 25, suffix: ' ms'),
        if (!retro)
          slider(l.visualizerSpeed, p.speed, 20, 200,
              (v) => onChanged(p.copyWith(speed: v))),
        if (style == VisualStyle.aurora || style == VisualStyle.stars)
          slider(l.visualizerDensity, p.density, 10, 100,
              (v) => onChanged(p.copyWith(density: v))),
        if (scope || style == VisualStyle.ridges)
          slider(l.visualizerTrails, p.trails, 1, 16,
              (v) => onChanged(p.copyWith(trails: v)),
              step: 1, suffix: ''),
        if (scope || (retro && p.segmented)) ...[
          const SettingDivider(),
          SettingToggleTile(
              icon: Icons.grid_on_rounded,
              title: scope ? l.visualizerScopeGrid : l.visualizerGrid,
              value: p.grid,
              optimistic: false,
              onChanged: (v) => onChanged(p.copyWith(grid: v))),
        ],
        const SettingDivider(),
        SettingToggleTile(
            icon: Icons.flare_rounded,
            title: l.visualizerGlow,
            value: p.glow,
            optimistic: false,
            onChanged: (v) => onChanged(p.copyWith(glow: v))),
      ]),
    ]);
  }
}
