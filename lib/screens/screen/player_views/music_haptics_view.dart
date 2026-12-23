import 'dart:async';

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/routes/direct_back_route.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/screen/player_views/haptic_monitor_view.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/services/player/music_haptics.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:icons_plus/icons_plus.dart';

class MusicHapticsView extends StatefulWidget {
  const MusicHapticsView({super.key});

  @override
  State<MusicHapticsView> createState() => _MusicHapticsViewState();
}

class _MusicHapticsViewState extends State<MusicHapticsView> {
  MusicHapticsStatus _status = const MusicHapticsStatus();
  Timer? _statusTimer;
  bool _visible = false;
  bool _polling = false;
  bool _statusBusy = false;
  int _statusEpoch = 0;
  late final AppLifecycleListener _lifecycle;
  late TextEditingController _lowHzController;
  late TextEditingController _highHzController;
  int _syncedLowHz = MusicHapticsConfig.defaults.customLowHz;
  int _syncedHighHz = MusicHapticsConfig.defaults.customHighHz;

  @override
  void initState() {
    super.initState();
    final initial = context.read<SettingsCubit>().state.musicHapticsConfig;
    _syncedLowHz = initial.customLowHz;
    _syncedHighHz = initial.customHighHz;
    _lowHzController = TextEditingController(text: _syncedLowHz.toString());
    _highHzController = TextEditingController(text: _syncedHighHz.toString());

    _lifecycle = AppLifecycleListener(onStateChange: (_) => _syncPolling());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = PlayerViewActivity.canUpdate(context) &&
        ModalRoute.isCurrentOf(context) != false;
    _syncPolling();
  }

  void _syncPolling() {
    final enabled = _visible && PlayerViewActivity.windowVisible;
    if (enabled == _polling) return;
    _polling = enabled;
    _statusEpoch++;
    _statusTimer?.cancel();
    if (enabled) unawaited(_refreshStatus());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _statusTimer?.cancel();
    _lowHzController.dispose();
    _highHzController.dispose();
    super.dispose();
  }

  Future<void> _refreshStatus() async {
    if (!_polling || _statusBusy) return;
    _statusTimer?.cancel();
    _statusBusy = true;
    final epoch = _statusEpoch;
    try {
      final next = await MusicHaptics.getStatus();
      if (mounted && epoch == _statusEpoch && next != _status) {
        setState(() => _status = next);
      }
    } finally {
      _statusBusy = false;
      if (mounted && _polling) {
        if (epoch != _statusEpoch) {
          _statusTimer = Timer(Duration.zero, _refreshStatus);
        } else if (context.read<SettingsCubit>().state.musicHapticsConfig.enabled) {
          _statusTimer = Timer(const Duration(milliseconds: 800), _refreshStatus);
        }
      }
    }
  }

  void _applyConfig(MusicHapticsConfig next) {
    context.read<SettingsCubit>().setMusicHapticsConfig(next);
    _statusEpoch++;
    unawaited(_refreshStatus());
  }

  void _resetDefaults(MusicHapticsConfig current) {
    HapticFeedback.mediumImpact();
    final reset = MusicHapticsConfig.defaults.copyWith(
      enabled: current.enabled,
    );
    _syncCustomControllers(reset.customLowHz, reset.customHighHz);
    _applyConfig(reset);
  }

  void _preview(MusicHapticsConfig config) {
    context.read<BloomeePlayerCubit>().previewMusicHaptics(config);
  }

  void _syncCustomControllers(int lowHz, int highHz) {
    if (_syncedLowHz != lowHz) {
      _syncedLowHz = lowHz;
      _lowHzController.text = lowHz.toString();
    }
    if (_syncedHighHz != highHz) {
      _syncedHighHz = highHz;
      _highHzController.text = highHz.toString();
    }
  }

  String _statusMessage(AppLocalizations l10n, MusicHapticsConfig config) {
    if (!_status.capabilities.available) {
      return l10n.hapticsStatusUnavailable;
    }
    if (!config.enabled) {
      return l10n.hapticsLocalOnlyNotice;
    }
    switch (_status.state) {
      case MusicHapticsAnalysisState.analyzing:
        return l10n.hapticsStatusAnalyzing;
      case MusicHapticsAnalysisState.unsupportedSource:
        return l10n.hapticsStatusUnsupported;
      case MusicHapticsAnalysisState.error:
        return l10n.hapticsStatusError;
      case MusicHapticsAnalysisState.idle:
        return l10n.hapticsStatusIdle;
      case MusicHapticsAnalysisState.ready:
        final count = _status.pulseCount;
        final levels = _status.levelCount;
        if (count == 0) return l10n.hapticsStatusNoBeats;
        if (_status.isMelody) {
          return levels > 1
              ? l10n.hapticsStatusPhrasesLevels(count, levels)
              : l10n.hapticsStatusPhrases(count);
        }
        return levels > 1
            ? l10n.hapticsStatusBeatsLevels(count, levels)
            : l10n.hapticsStatusBeats(count);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Scaffold(
      backgroundColor: AppTheme.colorsOf(context).surface,
      appBar: AppBar(
        backgroundColor: AppTheme.colorsOf(context).surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leadingWidth: 64,
        leading: Padding(
          padding: const EdgeInsets.only(left: 12.0),
          child: Center(
            child: IconButton(
              icon: Icon(
                Icons.arrow_back_rounded,
                color: AppTheme.colorsOf(context).onSurface,
                size: 24,
              ),
              onPressed: () => Navigator.pop(context),
            ),
          ),
        ),
        title: Text(
          l10n.hapticsTitle,
          style: TextStyle(
            color: AppTheme.colorsOf(context).onSurface,
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
          ).merge(Default_Theme.secondoryTextStyleMedium),
        ),
        actions: [
          BlocBuilder<SettingsCubit, SettingsState>(
            buildWhen: (prev, curr) =>
                prev.musicHapticsConfig != curr.musicHapticsConfig,
            builder: (context, state) {
              return IconButton(
                tooltip: l10n.hapticsResetDefaults,
                icon: Icon(
                  Icons.restart_alt_rounded,
                  color: AppTheme.colorsOf(context)
                      .onSurface
                      .withValues(alpha: 0.8),
                  size: 22,
                ),
                onPressed: _status.capabilities.available
                    ? () => _resetDefaults(state.musicHapticsConfig)
                    : null,
              );
            },
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: BlocBuilder<SettingsCubit, SettingsState>(
        buildWhen: (prev, curr) =>
            prev.musicHapticsConfig != curr.musicHapticsConfig ||
            prev.musicHapticsEnabled != curr.musicHapticsEnabled,
        builder: (context, state) {
          final config = state.musicHapticsConfig;
          final isAndroid = MusicHaptics.isAndroid;
          final backend = !isAndroid &&
                  config.analysisBackend == MusicHapticsAnalysisBackend.kotlin
              ? MusicHapticsAnalysisBackend.rust
              : config.analysisBackend;
          _syncCustomControllers(config.customLowHz, config.customHighHz);

          final supported = _status.capabilities.available;
          final controlsEnabled = supported && config.enabled;
          final canAdjustStrength = _status.capabilities.adjustableStrength ||
              _status.capabilities.miHapticAvailable;

          return ListView(
            physics: const BouncingScrollPhysics(),
            padding: settingsPagePadding(context),
            children: [
              // ─── Master Switch & Live Status ─────────────────────────────
              SettingCard(
                children: [
                  SettingToggleTile(
                    icon: MingCute.cellphone_vibration_line,
                    title: l10n.hapticsEnabledTitle,
                    subtitle: MusicHaptics.isAndroid
                        ? l10n.hapticsEnabledSubtitle
                        : l10n.iosMusicHapticsForeground,
                    value: config.enabled && supported,
                    onChanged: (enabled) {
                      if (!supported) return;
                      _applyConfig(config.copyWith(enabled: enabled));
                    },
                  ),
                  const SettingDivider(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        if (controlsEnabled &&
                            _status.state ==
                                MusicHapticsAnalysisState.analyzing) ...[
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTheme.colorsOf(context).primary,
                            ),
                          ),
                          const SizedBox(width: 10),
                        ] else ...[
                          Icon(
                            !supported
                                ? Icons.error_outline_rounded
                                : config.enabled &&
                                        _status.state ==
                                            MusicHapticsAnalysisState.ready &&
                                        _status.pulseCount > 0
                                    ? Icons.check_circle_outline_rounded
                                    : Icons.info_outline_rounded,
                            size: 16,
                            color: !supported
                                ? AppTheme.colorsOf(context).error
                                : config.enabled &&
                                        _status.state ==
                                            MusicHapticsAnalysisState.ready &&
                                        _status.pulseCount > 0
                                    ? AppTheme.colorsOf(context).secondary
                                    : AppTheme.colorsOf(context)
                                        .onSurfaceVariant
                                        .withValues(alpha: 0.5),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: Text(
                            _statusMessage(l10n, config),
                            style: Default_Theme.secondoryTextStyle.copyWith(
                              color:
                                  AppTheme.colorsOf(context).onSurfaceVariant,
                              fontSize: 13,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SettingDivider(),
                  SettingNavTile(
                    icon: MingCute.heartbeat_2_line,
                    title: l10n.hapticsMonitorTitle,
                    roundBottom: true,
                    onTap: () {
                      final player = context.read<BloomeePlayerCubit>();
                      Navigator.of(context).push(DirectBackRoute<void>(
                        builder: (_) => HapticMonitorView(
                          readFrame: (known) => MusicHaptics.readMonitor(
                            player.position,
                            knownTimeline: known,
                          ),
                        ),
                      ));
                    },
                  ),
                ],
              ),

              const SizedBox(height: 28),

              // ─── Style & Output ──────────────────────────────────────────
              SettingSectionHeader(label: l10n.hapticsSectionStyle),
              SettingCard(
                children: [
                  _HapticsRadioGroup<MusicHapticsFeelMode>(
                    icon: MingCute.wave_line,
                    title: l10n.hapticsFeelMode,
                    enabled: controlsEnabled,
                    selected: config.feelMode,
                    options: [
                      _HapticsRadioOption(
                        value: MusicHapticsFeelMode.beat,
                        title: l10n.hapticsFeelBeat,
                        subtitle: l10n.hapticsFeelBeatDesc,
                      ),
                      _HapticsRadioOption(
                        value: MusicHapticsFeelMode.melody,
                        title: l10n.hapticsFeelMelody,
                        subtitle: l10n.hapticsFeelMelodyDesc,
                      ),
                    ],
                    onSelected: (mode) =>
                        _applyConfig(config.copyWith(feelMode: mode)),
                  ),
                  const SettingDivider(),
                  if (MusicHaptics.isAndroid)
                    _HapticsRadioGroup<MusicHapticsOutputMode>(
                      icon: Icons.vibration_rounded,
                      title: l10n.hapticsOutputMode,
                      enabled: controlsEnabled,
                      selected: config.outputMode,
                      options: [
                        _HapticsRadioOption(
                          value: MusicHapticsOutputMode.mihapticWaveform,
                          title: l10n.hapticsOutputMiHaptic,
                          subtitle: _status.capabilities.miHapticAvailable
                              ? l10n.hapticsOutputMiHapticReady
                              : l10n.hapticsOutputMiHapticFallback,
                        ),
                        _HapticsRadioOption(
                          value: MusicHapticsOutputMode.continuousEnvelope,
                          title: l10n.hapticsOutputContinuous,
                          subtitle: l10n.hapticsOutputContinuousDesc,
                        ),
                      ],
                      onSelected: (mode) =>
                          _applyConfig(config.copyWith(outputMode: mode)),
                    ),
                  if (MusicHaptics.isAndroid) const SettingDivider(),
                  _ResponseCurveRow(
                    selected: config.responseCurve,
                    enabled: controlsEnabled && canAdjustStrength,
                    onSelected: (curve) =>
                        _applyConfig(config.copyWith(responseCurve: curve)),
                  ),
                ],
              ),

              const SizedBox(height: 28),

              // ─── Frequency Analysis ──────────────────────────────────────
              SettingSectionHeader(label: l10n.hapticsSectionAnalysis),
              SettingCard(
                children: [
                  if (MusicHaptics.isMobile) ...[
                    SettingDropdownTile<MusicHapticsAnalysisBackend>(
                      icon: Icons.tune_rounded,
                      title: l10n.hapticsAnalysisBackend,
                      subtitle: isAndroid &&
                              backend != MusicHapticsAnalysisBackend.kotlin &&
                              _status.rustFallback
                          ? l10n.hapticsBackendFallback
                          : switch (backend) {
                              MusicHapticsAnalysisBackend.rustEnhanced =>
                                l10n.hapticsBackendEnhancedHint,
                              MusicHapticsAnalysisBackend.rust =>
                                l10n.hapticsBackendCrispHint,
                              _ => l10n.hapticsBackendDescription,
                            },
                      value: backend,
                      items: [
                        if (isAndroid)
                          const SettingDropdownItem(
                            value: MusicHapticsAnalysisBackend.kotlin,
                            label: 'Kotlin',
                          ),
                        SettingDropdownItem(
                          value: MusicHapticsAnalysisBackend.rust,
                          label: isAndroid ? l10n.hapticsBackendRust : 'Rust',
                        ),
                        SettingDropdownItem(
                          value: MusicHapticsAnalysisBackend.rustEnhanced,
                          label: l10n.hapticsBackendEnhanced,
                          description: l10n.hapticsBackendEnhancedHint,
                        ),
                      ],
                      onChanged: (selected) {
                        if (selected == null || selected == backend) return;
                        _applyConfig(
                            config.copyWith(analysisBackend: selected));
                      },
                    ),
                    const SettingDivider(),
                  ],
                  IgnorePointer(
                    ignoring: !controlsEnabled,
                    child: Opacity(
                      opacity: controlsEnabled ? 1.0 : 0.45,
                      child: SettingDropdownTile<MusicHapticsAnalysisMode>(
                        icon: Icons.graphic_eq_rounded,
                        title: l10n.hapticsAnalysisMode,
                        subtitle: _analysisSubtitle(l10n, config),
                        value: config.analysisMode,
                        items: [
                          SettingDropdownItem(
                            value: MusicHapticsAnalysisMode.auto,
                            label: l10n.hapticsModeAuto,
                            description: l10n.hapticsModeAutoDesc,
                            icon: Icons.auto_awesome_rounded,
                          ),
                          SettingDropdownItem(
                            value: MusicHapticsAnalysisMode.bass,
                            label: l10n.hapticsModeBass,
                            description: l10n.hapticsBandRange(0, 200),
                            icon: Icons.speaker_rounded,
                          ),
                          SettingDropdownItem(
                            value: MusicHapticsAnalysisMode.voice,
                            label: l10n.hapticsModeVoice,
                            description: l10n.hapticsBandRange(250, 3500),
                            icon: Icons.record_voice_over_rounded,
                          ),
                          SettingDropdownItem(
                            value: MusicHapticsAnalysisMode.broad,
                            label: l10n.hapticsModeBroad,
                            description: l10n.hapticsBandRange(40, 8000),
                            icon: Icons.waves_rounded,
                          ),
                          SettingDropdownItem(
                            value: MusicHapticsAnalysisMode.custom,
                            label: l10n.hapticsModeCustom,
                            description: l10n.hapticsBandRange(
                              config.customLowHz,
                              config.customHighHz,
                            ),
                            icon: Icons.tune_rounded,
                          ),
                        ],
                        onChanged: (mode) {
                          if (mode == null) return;
                          _applyConfig(config.copyWith(analysisMode: mode));
                        },
                      ),
                    ),
                  ),
                  if (config.analysisMode ==
                      MusicHapticsAnalysisMode.custom) ...[
                    const SettingDivider(),
                    _CustomBandEditor(
                      lowController: _lowHzController,
                      highController: _highHzController,
                      currentLowHz: config.customLowHz,
                      currentHighHz: config.customHighHz,
                      enabled: controlsEnabled,
                      onApply: (low, high) {
                        _syncedLowHz = low;
                        _syncedHighHz = high;
                        _applyConfig(config.copyWith(
                          customLowHz: low,
                          customHighHz: high,
                        ));
                      },
                    ),
                  ],
                ],
              ),

              const SizedBox(height: 28),

              // ─── Fine Tuning Sliders ─────────────────────────────────────
              SettingSectionHeader(label: l10n.hapticsSectionTuning),
              SettingCard(
                children: [
                  _HapticsSliderTile(
                    label: l10n.hapticsStrength,
                    value: config.strengthPercent,
                    defaultValue: MusicHapticsConfig.defaults.strengthPercent,
                    min: MusicHapticsConfig.minStrengthPercent,
                    max: MusicHapticsConfig.maxStrengthPercent,
                    enabled: controlsEnabled && canAdjustStrength,
                    formatValue: (v) => '$v%',
                    onChanged: (v) =>
                        _applyConfig(config.copyWith(strengthPercent: v)),
                  ),
                  if (supported && !canAdjustStrength)
                    SettingInfoText(text: l10n.hapticsFixedStrengthNote),
                  const SettingDivider(),
                  _HapticsSliderTile(
                    label: l10n.hapticsSensitivity,
                    value: config.sensitivityPercent,
                    defaultValue:
                        MusicHapticsConfig.defaults.sensitivityPercent,
                    min: MusicHapticsConfig.minSensitivityPercent,
                    max: MusicHapticsConfig.maxSensitivityPercent,
                    enabled: controlsEnabled,
                    formatValue: (v) => '$v%',
                    onChanged: (v) =>
                        _applyConfig(config.copyWith(sensitivityPercent: v)),
                  ),
                  const SettingDivider(),
                  _HapticsSliderTile(
                    label: l10n.hapticsPulseLength,
                    value: config.lengthPercent,
                    defaultValue: MusicHapticsConfig.defaults.lengthPercent,
                    min: MusicHapticsConfig.minLengthPercent,
                    max: MusicHapticsConfig.maxLengthPercent,
                    enabled: controlsEnabled &&
                        config.feelMode == MusicHapticsFeelMode.beat,
                    formatValue: (v) => '$v%',
                    onChanged: (v) =>
                        _applyConfig(config.copyWith(lengthPercent: v)),
                  ),
                  const SettingDivider(),
                  _HapticsSliderTile(
                    label: l10n.hapticsSyncOffset,
                    value: config.timingMs,
                    defaultValue: MusicHapticsConfig.defaults.timingMs,
                    min: MusicHapticsConfig.minTimingMs,
                    max: MusicHapticsConfig.maxTimingMs,
                    enabled: controlsEnabled,
                    formatValue: (v) => v > 0 ? '+$v ms' : '$v ms',
                    onChanged: (v) =>
                        _applyConfig(config.copyWith(timingMs: v)),
                  ),
                ],
              ),

              const SizedBox(height: 24),

              // ─── Action Buttons ──────────────────────────────────────────
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: supported ? () => _preview(config) : null,
                      icon: const Icon(
                        MingCute.cellphone_vibration_line,
                        size: 18,
                      ),
                      label: Text(l10n.hapticsTestVibration),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.colorsOf(context).primary,
                        side: BorderSide(
                          color: AppTheme.colorsOf(context)
                              .primary
                              .withValues(alpha: supported ? 0.55 : 0.2),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        textStyle: Default_Theme.secondoryTextStyleMedium
                            .copyWith(fontSize: 14),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton(
                    onPressed: supported ? () => _resetDefaults(config) : null,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.colorsOf(context)
                          .onSurfaceVariant
                          .withValues(alpha: 0.75),
                      side: BorderSide(
                        color: AppTheme.colorsOf(context)
                            .onSurfaceVariant
                            .withValues(alpha: 0.14),
                      ),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      textStyle: Default_Theme.secondoryTextStyleMedium
                          .copyWith(fontSize: 14),
                    ),
                    child: Text(l10n.hapticsResetDefaults),
                  ),
                ],
              ),

              const SizedBox(height: 40),
            ],
          );
        },
      ),
    );
  }

  String _analysisSubtitle(AppLocalizations l10n, MusicHapticsConfig config) {
    switch (config.analysisMode) {
      case MusicHapticsAnalysisMode.auto:
        return l10n.hapticsModeAutoDesc;
      case MusicHapticsAnalysisMode.bass:
        return l10n.hapticsBandRange(0, 200);
      case MusicHapticsAnalysisMode.voice:
        return l10n.hapticsBandRange(250, 3500);
      case MusicHapticsAnalysisMode.broad:
        return l10n.hapticsBandRange(40, 8000);
      case MusicHapticsAnalysisMode.custom:
        return l10n.hapticsBandRange(config.customLowHz, config.customHighHz);
    }
  }
}

class _HapticsRadioOption<T> {
  final T value;
  final String title;
  final String subtitle;

  const _HapticsRadioOption({
    required this.value,
    required this.title,
    required this.subtitle,
  });
}

class _HapticsRadioGroup<T> extends StatelessWidget {
  final IconData icon;
  final String title;
  final bool enabled;
  final T selected;
  final List<_HapticsRadioOption<T>> options;
  final ValueChanged<T> onSelected;

  const _HapticsRadioGroup({
    required this.icon,
    required this.title,
    required this.enabled,
    required this.selected,
    required this.options,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SettingIconBox(icon: icon),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    title,
                    style: Default_Theme.secondoryTextStyleMedium.copyWith(
                      color: AppTheme.colorsOf(context).onSurfaceVariant,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.2,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < options.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _SelectableOptionTile(
                title: options[i].title,
                subtitle: options[i].subtitle,
                isSelected: options[i].value == selected,
                enabled: enabled,
                onTap: () => onSelected(options[i].value),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SelectableOptionTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool isSelected;
  final bool enabled;
  final VoidCallback onTap;

  const _SelectableOptionTile({
    required this.title,
    required this.subtitle,
    required this.isSelected,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: isSelected
                ? AppTheme.colorsOf(context).primary.withValues(alpha: 0.11)
                : AppTheme.colorsOf(context)
                    .onSurfaceVariant
                    .withValues(alpha: 0.03),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isSelected
                  ? AppTheme.colorsOf(context).primary.withValues(alpha: 0.45)
                  : AppTheme.colorsOf(context)
                      .onSurfaceVariant
                      .withValues(alpha: 0.07),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Default_Theme.secondoryTextStyleMedium.copyWith(
                        color: AppTheme.colorsOf(context).onSurfaceVariant,
                        fontSize: 14,
                        fontWeight:
                            isSelected ? FontWeight.w700 : FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: Default_Theme.secondoryTextStyle.copyWith(
                        color: AppTheme.colorsOf(context).onSurfaceVariant,
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSelected
                      ? AppTheme.colorsOf(context).primary
                      : Colors.transparent,
                  border: Border.all(
                    color: isSelected
                        ? AppTheme.colorsOf(context).primary
                        : AppTheme.colorsOf(context)
                            .onSurfaceVariant
                            .withValues(alpha: 0.25),
                    width: 2,
                  ),
                ),
                child: isSelected
                    ? Center(
                        child: Icon(
                          Icons.check_rounded,
                          size: 13,
                          color: AppTheme.colorsOf(context).onSurface,
                        ),
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ResponseCurveRow extends StatelessWidget {
  final MusicHapticsResponseCurve selected;
  final bool enabled;
  final ValueChanged<MusicHapticsResponseCurve> onSelected;

  const _ResponseCurveRow({
    required this.selected,
    required this.enabled,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final desc = selected == MusicHapticsResponseCurve.logarithmic
        ? l10n.hapticsCurveLogDesc
        : l10n.hapticsCurveLinearDesc;

    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const SettingIconBox(icon: Icons.show_chart_rounded),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.hapticsCurveMode,
                        style: Default_Theme.secondoryTextStyleMedium.copyWith(
                          color: AppTheme.colorsOf(context).onSurfaceVariant,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        desc,
                        style: Default_Theme.secondoryTextStyle.copyWith(
                          color: AppTheme.colorsOf(context).onSurfaceVariant,
                          fontSize: 12.5,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            IgnorePointer(
              ignoring: !enabled,
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  SettingQualityChip(
                    label: l10n.hapticsCurveLog,
                    isSelected:
                        selected == MusicHapticsResponseCurve.logarithmic,
                    onTap: () =>
                        onSelected(MusicHapticsResponseCurve.logarithmic),
                  ),
                  SettingQualityChip(
                    label: l10n.hapticsCurveLinear,
                    isSelected: selected == MusicHapticsResponseCurve.linear,
                    onTap: () => onSelected(MusicHapticsResponseCurve.linear),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CustomBandEditor extends StatefulWidget {
  final TextEditingController lowController;
  final TextEditingController highController;
  final int currentLowHz;
  final int currentHighHz;
  final bool enabled;
  final void Function(int lowHz, int highHz) onApply;

  const _CustomBandEditor({
    required this.lowController,
    required this.highController,
    required this.currentLowHz,
    required this.currentHighHz,
    required this.enabled,
    required this.onApply,
  });

  @override
  State<_CustomBandEditor> createState() => _CustomBandEditorState();
}

class _CustomBandEditorState extends State<_CustomBandEditor> {
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final low = int.tryParse(widget.lowController.text.trim()) ?? -1;
    final high = int.tryParse(widget.highController.text.trim()) ?? -1;
    final valid = MusicHapticsConfig.isValidCustomBand(low, high);
    final changed = low != widget.currentLowHz || high != widget.currentHighHz;

    return Opacity(
      opacity: widget.enabled ? 1.0 : 0.45,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: widget.lowController,
                    enabled: widget.enabled,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(4),
                    ],
                    onChanged: (_) => setState(() {}),
                    style: TextStyle(
                      color: AppTheme.colorsOf(context).onSurfaceVariant,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                    decoration: InputDecoration(
                      labelText: l10n.hapticsBandLow,
                      labelStyle: TextStyle(
                        color: AppTheme.colorsOf(context).onSurfaceVariant,
                        fontSize: 13,
                      ),
                      enabledBorder: UnderlineInputBorder(
                        borderSide: BorderSide(
                          color: AppTheme.colorsOf(context)
                              .onSurfaceVariant
                              .withValues(alpha: 0.2),
                        ),
                      ),
                      focusedBorder: UnderlineInputBorder(
                        borderSide: BorderSide(
                            color: AppTheme.colorsOf(context).primary),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: TextField(
                    controller: widget.highController,
                    enabled: widget.enabled,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(4),
                    ],
                    onChanged: (_) => setState(() {}),
                    style: TextStyle(
                      color: AppTheme.colorsOf(context).onSurfaceVariant,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                    decoration: InputDecoration(
                      labelText: l10n.hapticsBandHigh,
                      labelStyle: TextStyle(
                        color: AppTheme.colorsOf(context).onSurfaceVariant,
                        fontSize: 13,
                      ),
                      enabledBorder: UnderlineInputBorder(
                        borderSide: BorderSide(
                          color: AppTheme.colorsOf(context)
                              .onSurfaceVariant
                              .withValues(alpha: 0.2),
                        ),
                      ),
                      focusedBorder: UnderlineInputBorder(
                        borderSide: BorderSide(
                            color: AppTheme.colorsOf(context).primary),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (!valid) ...[
              const SizedBox(height: 8),
              Text(
                l10n.hapticsBandError,
                style: Default_Theme.secondoryTextStyle.copyWith(
                  color: AppTheme.colorsOf(context).error,
                  fontSize: 12,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton(
                onPressed: widget.enabled && valid && changed
                    ? () => widget.onApply(low, high)
                    : null,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.colorsOf(context).primary,
                  side: BorderSide(
                    color: AppTheme.colorsOf(context)
                        .primary
                        .withValues(alpha: valid && changed ? 0.55 : 0.2),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: Text(l10n.hapticsBandApply),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HapticsSliderTile extends StatefulWidget {
  final String label;
  final int value;
  final int defaultValue;
  final int min;
  final int max;
  final bool enabled;
  final String Function(int value) formatValue;
  final ValueChanged<int> onChanged;

  const _HapticsSliderTile({
    required this.label,
    required this.value,
    required this.defaultValue,
    required this.min,
    required this.max,
    required this.enabled,
    required this.formatValue,
    required this.onChanged,
  });

  @override
  State<_HapticsSliderTile> createState() => _HapticsSliderTileState();
}

class _HapticsSliderTileState extends State<_HapticsSliderTile> {
  late double _localValue;

  @override
  void initState() {
    super.initState();
    _localValue = widget.value.toDouble().clamp(
          widget.min.toDouble(),
          widget.max.toDouble(),
        );
  }

  @override
  void didUpdateWidget(_HapticsSliderTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      _localValue = widget.value.toDouble().clamp(
            widget.min.toDouble(),
            widget.max.toDouble(),
          );
    }
  }

  void _resetToDefault() {
    if (!widget.enabled || _localValue.round() == widget.defaultValue) return;
    HapticFeedback.selectionClick();
    setState(() => _localValue = widget.defaultValue.toDouble());
    widget.onChanged(widget.defaultValue);
  }

  @override
  Widget build(BuildContext context) {
    final currentInt = _localValue.round();
    final isCustomized = widget.enabled && currentInt != widget.defaultValue;

    return Opacity(
      opacity: widget.enabled ? 1.0 : 0.45,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onDoubleTap: _resetToDefault,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.label,
                      style: Default_Theme.secondoryTextStyleMedium.copyWith(
                        color: AppTheme.colorsOf(context).onSurfaceVariant,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    widget.formatValue(currentInt),
                    style: Default_Theme.secondoryTextStyleMedium.copyWith(
                      color: isCustomized
                          ? AppTheme.colorsOf(context).primary
                          : AppTheme.colorsOf(context).onSurfaceVariant,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            SliderTheme(
              data: SliderThemeData(
                trackHeight: 4,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
                activeTrackColor: AppTheme.colorsOf(context).primary,
                inactiveTrackColor: AppTheme.colorsOf(context)
                    .onSurfaceVariant
                    .withValues(alpha: 0.1),
                thumbColor: AppTheme.colorsOf(context).primary,
                overlayColor:
                    AppTheme.colorsOf(context).primary.withValues(alpha: 0.15),
                disabledActiveTrackColor: AppTheme.colorsOf(context)
                    .onSurfaceVariant
                    .withValues(alpha: 0.2),
                disabledInactiveTrackColor: AppTheme.colorsOf(context)
                    .onSurfaceVariant
                    .withValues(alpha: 0.08),
                disabledThumbColor: AppTheme.colorsOf(context)
                    .onSurfaceVariant
                    .withValues(alpha: 0.3),
              ),
              child: Slider(
                min: widget.min.toDouble(),
                max: widget.max.toDouble(),
                value: _localValue,
                onChanged: widget.enabled
                    ? (v) => setState(() => _localValue = v)
                    : null,
                onChangeEnd:
                    widget.enabled ? (v) => widget.onChanged(v.round()) : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
