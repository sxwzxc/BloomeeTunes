import 'package:Bloomee/l10n/equalizer_labels.dart';
import 'dart:async';

import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/widgets/interaction_motion.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/custom_switch.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'dart:ui' as ui;

const Map<String, List<double>> _kPresets = {
  'Flat': [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  'Acoustic': [3, 2, 1, 0, 0, 0, 1, 2, 2, 3],
  'Bass Boost': [6, 5, 4, 2, 0, 0, 0, 0, 0, 0],
  'Bass Reducer': [-6, -5, -4, -2, 0, 0, 0, 0, 0, 0],
  'Classical': [0, 0, 0, 0, 0, 0, -1, -2, -3, -4],
  'Dance': [5, 4, 2, 0, 0, -1, -1, 0, 1, 2],
  'Deep': [4, 3, 2, 1, 0, 0, 1, 2, 3, 4],
  'EDM': [4, 3, 1, 0, -1, 1, 0, 1, 3, 4],
  'Electronic': [4, 3, 1, 0, -2, 2, 0, 1, 3, 4],
  'Hip-Hop': [5, 4, 1, 0, -1, -1, 0, 1, 2, 3],
  'Jazz': [2, 1, 0, -1, -1, 0, 1, 2, 3, 3],
  'Latin': [3, 2, 0, 0, -1, -1, -1, 0, 2, 3],
  'Live': [2, 1, 0, 1, 1, 2, 2, 1, 0, 0],
  'Lounge': [2, 1, 0, 0, 0, 0, 0, 0, 1, 2],
  'Metal': [4, 3, 0, -1, 1, 0, 1, 0, 2, 3],
  'Piano': [1, 1, 0, 2, 3, 3, 2, 1, 0, 0],
  'Pop': [-1, 2, 4, 4, 2, 0, -1, -1, 2, 3],
  'R&B': [3, 2, 1, 0, -1, 0, 1, 2, 2, 3],
  'Rock': [4, 3, 1, 0, -1, -1, 0, 2, 3, 4],
  'Small Speakers': [5, 4, 3, 2, 1, 0, -1, -2, -3, -4],
  'Spoken Word': [-3, -2, -1, 2, 4, 4, 2, 0, -1, -2],
  'Treble Boost': [0, 0, 0, 0, 0, 0, 2, 4, 5, 6],
  'Treble Reducer': [0, 0, 0, 0, 0, 0, -2, -4, -5, -6],
  'Vocal Booster': [-2, -1, 0, 2, 4, 4, 3, 1, 0, -1],
};

class EqualizerView extends StatefulWidget {
  const EqualizerView({super.key});

  @override
  State<EqualizerView> createState() => _EqualizerViewState();
}

class _EqualizerViewState extends State<EqualizerView>
    with TickerProviderStateMixin {
  late SettingsCubit _settingsCubit;

  late List<double> _currentGains;
  late List<double> _animStartGains;
  String _selectedPreset = 'Flat';

  String get _eqSource => _settingsCubit.state.eqSource;
  bool get _enabled =>
      _eqSource == EqSourceValues.builtin && _settingsCubit.state.eqEnabled;

  late AnimationController _fadeCtrl;
  late Animation<double> _fadeAnim;
  late AnimationController _curveCtrl;
  late Animation<double> _curveAnim;

  static const double _minGain = -15;
  static const double _maxGain = 15;
  static const double _graphHeight = 280.0;

  int? _draggingBandIndex;
  int? _graphPointer;
  List<double>? _graphSource;
  late final AppLifecycleListener _lifecycle;
  bool _isGraphInteractive = false;

  StreamSubscription<SettingsState>? _settingsSub;

  @override
  void initState() {
    super.initState();
    _settingsCubit = context.read<SettingsCubit>();
    _lifecycle =
        AppLifecycleListener(onInactive: () => _finishGraph(commit: false));
    _currentGains = List.of(_settingsCubit.state.eqBandGains);
    _animStartGains = List.filled(_currentGains.length, 0.0);

    _selectedPreset = _settingsCubit.state.eqPreset;
    if (_selectedPreset != _matchingPreset()) {
      _selectedPreset = _matchingPreset();
    }

    _fadeCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 500));
    _fadeAnim = CurvedAnimation(parent: _fadeCtrl, curve: Curves.easeOut);
    _fadeCtrl.forward();

    _curveCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 600));
    _curveAnim =
        CurvedAnimation(parent: _curveCtrl, curve: Curves.easeOutCubic);
    _curveCtrl.forward();

    _settingsSub = _settingsCubit.stream.listen((settings) {
      if (!mounted || _draggingBandIndex != null) return;
      setState(() {
        if (!_curveCtrl.isAnimating) _animStartGains = List.of(_currentGains);
        _currentGains = List.of(settings.eqBandGains);
        _selectedPreset = _matchingPreset();
      });
    });
  }

  @override
  void dispose() {
    _settingsSub?.cancel();
    _lifecycle.dispose();
    _fadeCtrl.dispose();
    _curveCtrl.dispose();
    super.dispose();
  }

  void _onBandChanged(int index, double value) {
    setState(() {
      _currentGains[index] = value;
      _animStartGains[index] = value;
      _selectedPreset = _matchingPreset();
    });
    // Engine update skipped during active drag to prevent audio stutter
  }

  void _commitCurve() {
    _settingsCubit.setEqBandGains(List<double>.from(_currentGains));
    _settingsCubit.setEqPreset(_selectedPreset);
  }

  void _applyPreset(String name) {
    final values = _kPresets[name];
    if (values == null) return;

    HapticFeedback.lightImpact();

    setState(() {
      _selectedPreset = name;
      _animStartGains = List.from(_currentGains);
      for (var i = 0; i < _currentGains.length && i < values.length; i++) {
        _currentGains[i] = values[i];
      }
    });

    _curveCtrl.forward(from: 0);
    _settingsCubit.setEqBandGains(List<double>.from(_currentGains));
    _settingsCubit.setEqPreset(name);
  }

  void _resetEQ() {
    HapticFeedback.mediumImpact();
    setState(() {
      _animStartGains = List.from(_currentGains);
      for (var i = 0; i < _currentGains.length; i++) {
        _currentGains[i] = 0;
      }
      _selectedPreset = 'Flat';
    });

    _curveCtrl.forward(from: 0);
    _settingsCubit.setEqBandGains(List<double>.from(_currentGains));
    _settingsCubit.setEqPreset('Flat');
  }

  void _setEqSource(String source) {
    HapticFeedback.lightImpact();
    _settingsCubit.setEqSource(source);
  }

  String _matchingPreset() {
    for (final entry in _kPresets.entries) {
      bool match = true;
      for (var i = 0; i < _currentGains.length && i < entry.value.length; i++) {
        if ((_currentGains[i] - entry.value[i]).abs() > 0.5) {
          match = false;
          break;
        }
      }
      if (match) return entry.key;
    }
    return 'Custom';
  }

  String _freqLabel(double hz) {
    if (hz >= 1000) {
      double k = hz / 1000;
      return '${k == k.toInt() ? k.toInt() : k.toStringAsFixed(1)}K';
    }
    return hz.toInt().toString();
  }

  void _beginGraph(Offset localPosition, double width) {
    if (!_enabled || width <= 0 || _currentGains.isEmpty) return;
    final N = _currentGains.length;
    final bandWidth = width / (N > 1 ? N - 1 : 1);
    final index = (localPosition.dx / bandWidth).round().clamp(0, N - 1);
    _graphSource = List.of(_settingsCubit.state.eqBandGains);
    _draggingBandIndex = index;
    _updateGainFromPan(localPosition.dy);
  }

  void _updateGainFromPan(double localY) {
    if (_draggingBandIndex == null || !_enabled) return;
    const topPad = 30.0;
    const bottomPad = 44.0;
    const availableHeight = _graphHeight - topPad - bottomPad;

    double fraction = 1.0 - ((localY - topPad) / availableHeight);
    fraction = fraction.clamp(0.0, 1.0);
    double newGain = _minGain + fraction * (_maxGain - _minGain);

    _onBandChanged(_draggingBandIndex!, newGain);
  }

  void _finishGraph({required bool commit}) {
    final source = _graphSource;
    _graphSource = null;
    _graphPointer = null;
    if (!mounted || (_draggingBandIndex == null && !_isGraphInteractive))
      return;
    setState(() {
      _draggingBandIndex = null;
      _isGraphInteractive = false;
    });
    if (commit &&
        source != null &&
        _enabled &&
        listEquals(source, _settingsCubit.state.eqBandGains)) {
      _commitCurve();
    } else {
      setState(() {
        _currentGains = List.of(_settingsCubit.state.eqBandGains);
        _animStartGains = List.of(_currentGains);
        _selectedPreset = _matchingPreset();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    const frequencies = <double>[
      32,
      64,
      125,
      250,
      500,
      1000,
      2000,
      4000,
      8000,
      16000
    ];
    final isEnabled = _enabled;
    final isBuiltinMode = _eqSource == EqSourceValues.builtin;
    final accent = AppTheme.colorsOf(context).primary;

    return Scaffold(
      backgroundColor: AppTheme.colorsOf(context).surface,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_rounded,
              color: AppTheme.colorsOf(context).onSurface, size: 22),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(l10n.eqTitle,
            style: TextStyle(
                color: AppTheme.colorsOf(context).onSurface,
                fontSize: 20,
                fontWeight: FontWeight.w700)),
        actions: [
          if (isBuiltinMode)
            IconButton(
              icon: Icon(Icons.refresh_rounded,
                  color: AppTheme.colorsOf(context)
                      .onSurface
                      .withValues(alpha: 0.8),
                  size: 22),
              onPressed: _resetEQ,
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: FadeTransition(
        opacity: _fadeAnim,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: SingleChildScrollView(
              physics: _isGraphInteractive
                  ? const NeverScrollableScrollPhysics()
                  : const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(0, 16, 0, 40),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // FIX H-01: EQ Source selection — 'Built-in' or 'Device'
                  _buildSectionHeader(AppLocalizations.of(context)!.eqSource),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppTheme.colorsOf(context)
                            .onSurface
                            .withValues(alpha: 0.04),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                            color: AppTheme.colorsOf(context)
                                .onSurface
                                .withValues(alpha: 0.05)),
                      ),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: _EqSourceOption(
                                  label:
                                      AppLocalizations.of(context)!.eqBuiltin,
                                  subtitle: AppLocalizations.of(context)!
                                      .eqBuiltinSubtitle,
                                  isSelected:
                                      _eqSource == EqSourceValues.builtin,
                                  onTap: () =>
                                      _setEqSource(EqSourceValues.builtin),
                                  accent: accent,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: _EqSourceOption(
                                  label: AppLocalizations.of(context)!.eqDevice,
                                  subtitle: AppLocalizations.of(context)!
                                      .eqDeviceSubtitle,
                                  isSelected:
                                      _eqSource == EqSourceValues.device,
                                  onTap: () =>
                                      _setEqSource(EqSourceValues.device),
                                  accent: accent,
                                ),
                              ),
                            ],
                          ),
                          if (_eqSource == EqSourceValues.device) ...[
                            const SizedBox(height: 10),
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(Icons.info_outline_rounded,
                                      color: accent, size: 16),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      AppLocalizations.of(context)!
                                          .eqDeviceHint,
                                      style: TextStyle(
                                          color: AppTheme.colorsOf(context)
                                              .onSurface
                                              .withValues(alpha: 0.7),
                                          fontSize: 12,
                                          height: 1.5),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),

                  // Only show built-in EQ controls when in builtin mode
                  if (isBuiltinMode) ...[
                    _buildSectionHeader(
                        AppLocalizations.of(context)!.eqPresets),
                    _buildPresetTabs(accent),
                    const SizedBox(height: 32),
                    _buildSectionHeader(
                        AppLocalizations.of(context)!.eqCustomCurve),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Container(
                        decoration: BoxDecoration(
                          color: AppTheme.colorsOf(context)
                              .onSurface
                              .withValues(alpha: 0.04),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                              color: AppTheme.colorsOf(context)
                                  .onSurface
                                  .withValues(alpha: 0.05)),
                        ),
                        padding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
                        child: Column(
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(l10n.eqTitle,
                                    style: TextStyle(
                                        color: AppTheme.colorsOf(context)
                                            .onSurface
                                            .withValues(alpha: 0.95),
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600)),
                                BloomeeSwitch(
                                  value: isEnabled,
                                  onChanged: () {
                                    _settingsCubit.setEqEnabled(!isEnabled);
                                    setState(() {});
                                  },
                                ),
                              ],
                            ),
                            const SizedBox(height: 24),
                            AnimatedOpacity(
                              opacity: isEnabled ? 1.0 : 0.3,
                              duration: const Duration(milliseconds: 300),
                              child: SizedBox(
                                height: _graphHeight,
                                child: MotionBoundary(
                                    horizontal: true,
                                    child: Listener(
                                      onPointerDown: (event) {
                                        if (!isEnabled || _graphPointer != null)
                                          return;
                                        _graphPointer = event.pointer;
                                        setState(
                                            () => _isGraphInteractive = true);
                                      },
                                      onPointerUp: (event) {
                                        if (_graphPointer != event.pointer)
                                          return;
                                        _graphPointer = null;
                                        setState(
                                            () => _isGraphInteractive = false);
                                      },
                                      onPointerCancel: (event) {
                                        if (_graphPointer == event.pointer)
                                          _finishGraph(commit: false);
                                      },
                                      child: LayoutBuilder(
                                        builder: (context, constraints) {
                                          return GestureDetector(
                                            behavior: HitTestBehavior.opaque,
                                            dragStartBehavior:
                                                DragStartBehavior.down,
                                            onTapUp: (d) {
                                              _beginGraph(d.localPosition,
                                                  constraints.maxWidth);
                                              _finishGraph(commit: true);
                                            },
                                            onPanStart: (d) => _beginGraph(
                                                d.localPosition,
                                                constraints.maxWidth),
                                            onPanUpdate: (d) =>
                                                _updateGainFromPan(
                                                    d.localPosition.dy),
                                            onPanEnd: (_) =>
                                                _finishGraph(commit: true),
                                            onPanCancel: () =>
                                                _finishGraph(commit: false),
                                            child: AnimatedBuilder(
                                              animation: _curveAnim,
                                              builder: (context, _) =>
                                                  CustomPaint(
                                                size: Size(constraints.maxWidth,
                                                    constraints.maxHeight),
                                                painter: _InteractiveEQPainter(
                                                  startGains: _animStartGains,
                                                  targetGains: _currentGains,
                                                  minGain: _minGain,
                                                  maxGain: _maxGain,
                                                  accentColor: accent,
                                                  colors: AppTheme.colorsOf(
                                                      context),
                                                  animValue: _curveAnim.value,
                                                  frequencies: frequencies
                                                      .map(_freqLabel)
                                                      .toList(),
                                                  referenceValue:
                                                      _draggingBandIndex == null
                                                          ? null
                                                          : _graphSource?[
                                                              _draggingBandIndex!],
                                                  draggingIndex:
                                                      _draggingBandIndex,
                                                ),
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                    )),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 20, bottom: 12),
      child: Text(title,
          style: TextStyle(
              color: AppTheme.colorsOf(context)
                  .onSurfaceVariant
                  .withValues(alpha: 0.55),
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.2)),
    );
  }

  Widget _buildPresetTabs(Color accent) {
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: _kPresets.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final name = _kPresets.keys.elementAt(index);
          final isActive = name == _selectedPreset;
          return Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => _applyPreset(name),
              borderRadius: BorderRadius.circular(18),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isActive
                      ? accent.withValues(alpha: 0.15)
                      : AppTheme.colorsOf(context)
                          .onSurface
                          .withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                      color: isActive
                          ? accent.withValues(alpha: 0.5)
                          : AppTheme.colorsOf(context)
                              .onSurface
                              .withValues(alpha: 0.05)),
                ),
                child: Text(
                    equalizerPresetLabel(AppLocalizations.of(context)!, name),
                    style: TextStyle(
                        color: isActive
                            ? accent
                            : AppTheme.colorsOf(context)
                                .onSurface
                                .withValues(alpha: 0.75),
                        fontSize: 13,
                        fontWeight:
                            isActive ? FontWeight.w700 : FontWeight.w500)),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// A tappable EQ source option card.
class _EqSourceOption extends StatelessWidget {
  final String label;
  final String subtitle;
  final bool isSelected;
  final VoidCallback onTap;
  final Color accent;

  const _EqSourceOption({
    required this.label,
    required this.subtitle,
    required this.isSelected,
    required this.onTap,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected
              ? accent.withValues(alpha: 0.15)
              : AppTheme.colorsOf(context).onSurface.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected
                ? accent.withValues(alpha: 0.5)
                : AppTheme.colorsOf(context).onSurface.withValues(alpha: 0.08),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isSelected
                          ? accent
                          : AppTheme.colorsOf(context)
                              .onSurface
                              .withValues(alpha: 0.3),
                      width: isSelected ? 4 : 1.5,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: isSelected
                          ? accent
                          : AppTheme.colorsOf(context)
                              .onSurface
                              .withValues(alpha: 0.8),
                      fontSize: 13,
                      fontWeight:
                          isSelected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: TextStyle(
                color: AppTheme.colorsOf(context)
                    .onSurface
                    .withValues(alpha: 0.45),
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InteractiveEQPainter extends CustomPainter {
  final List<double> startGains;
  final List<double> targetGains;
  final double minGain;
  final double maxGain;
  final Color accentColor;
  final ColorScheme colors;
  final double animValue;
  final List<String> frequencies;
  final int? draggingIndex;
  final double? referenceValue;

  _InteractiveEQPainter({
    required this.startGains,
    required this.targetGains,
    required this.minGain,
    required this.maxGain,
    required this.accentColor,
    required this.colors,
    required this.animValue,
    required this.frequencies,
    this.draggingIndex,
    this.referenceValue,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final N = targetGains.length;
    if (N == 0) return;

    const topPad = 30.0;
    const bottomPad = 44.0;
    final availableHeight = h - topPad - bottomPad;
    final zeroY = topPad + availableHeight / 2;

    canvas.drawLine(Offset(0, zeroY), Offset(w, zeroY),
        Paint()..color = colors.outlineVariant);

    final points = <Offset>[];
    for (var i = 0; i < N; i++) {
      final x = w * i / (N > 1 ? N - 1 : 1);
      final currentGain =
          ui.lerpDouble(startGains[i], targetGains[i], animValue) ?? 0.0;
      final normalized = 1.0 - ((currentGain - minGain) / (maxGain - minGain));
      points.add(
          Offset(x, topPad + (normalized.clamp(0.0, 1.0) * availableHeight)));
    }

    final curvePath = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 0; i < points.length - 1; i++) {
      final p0 = i > 0 ? points[i - 1] : points[i];
      final p1 = points[i];
      final p2 = points[i + 1];
      final p3 = i + 2 < points.length ? points[i + 2] : points[i + 1];
      curvePath.cubicTo(
          p1.dx + (p2.dx - p0.dx) / 6,
          p1.dy + (p2.dy - p0.dy) / 6,
          p2.dx - (p3.dx - p1.dx) / 6,
          p2.dy - (p3.dy - p1.dy) / 6,
          p2.dx,
          p2.dy);
    }

    final fillPath = Path.from(curvePath)
      ..lineTo(w, h - bottomPad)
      ..lineTo(0, h - bottomPad)
      ..close();
    canvas.drawPath(
        fillPath,
        Paint()
          ..shader = ui.Gradient.linear(
              const Offset(0, topPad), Offset(0, h - bottomPad), [
            accentColor.withValues(alpha: 0.12),
            accentColor.withValues(alpha: 0.0)
          ]));
    canvas.drawPath(
        curvePath,
        Paint()
          ..color = accentColor
          ..strokeWidth = 3.5
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round);

    for (var i = 0; i < N; i++) {
      final isDragging = i == draggingIndex;
      final bandColor = draggingIndex == null || isDragging
          ? accentColor
          : accentColor.withValues(alpha: .52);
      canvas.drawCircle(
          points[i], isDragging ? 10.0 : 8.5, Paint()..color = colors.surface);
      canvas.drawCircle(
          points[i],
          isDragging ? 8.0 : 6.5,
          Paint()
            ..color = bandColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5);
      if (isDragging) {
        canvas.drawCircle(points[i], 3.0, Paint()..color = accentColor);
        if (referenceValue case final reference? when w >= 160) {
          final y = topPad +
              (1 - (reference - minGain) / (maxGain - minGain))
                      .clamp(0.0, 1.0) *
                  availableHeight;
          final x = points[i].dx;
          canvas.drawLine(
              Offset((x - 13).clamp(0.0, w), y),
              Offset((x + 13).clamp(0.0, w), y),
              Paint()
                ..color = colors.onSurfaceVariant
                ..strokeWidth = 1);
          final label = TextPainter(
              text: TextSpan(
                  text: '${targetGains[i].toStringAsFixed(1)} dB',
                  style: TextStyle(
                      color: colors.onSurface,
                      fontSize: 12,
                      fontWeight: FontWeight.w700)),
              textDirection: TextDirection.ltr)
            ..layout();
          label.paint(
              canvas,
              Offset(
                  (x - label.width / 2)
                      .clamp(0.0, (w - label.width).clamp(0.0, w)),
                  4));
          label.dispose();
        }
      }

      final tp = TextPainter(
          text: TextSpan(
              text: frequencies[i],
              style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600)),
          textDirection: TextDirection.ltr)
        ..layout();
      tp.paint(
          canvas, Offset(points[i].dx - (tp.width / 2), h - bottomPad + 14));
    }
  }

  @override
  bool shouldRepaint(covariant _InteractiveEQPainter old) =>
      old.animValue != animValue ||
      old.targetGains != targetGains ||
      old.draggingIndex != draggingIndex ||
      old.referenceValue != referenceValue ||
      old.colors != colors ||
      old.accentColor != accentColor;
}
