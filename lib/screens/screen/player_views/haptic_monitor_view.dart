import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/player_views/music_haptics_view.dart';
import 'package:Bloomee/services/player/music_haptics.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:icons_plus/icons_plus.dart';

enum _SpectrumMode { spectrogram, bars }

class HapticMonitorView extends StatefulWidget {
  const HapticMonitorView({super.key, required this.readFrame});

  final Future<HapticMonitorFrame?> Function() readFrame;

  @override
  State<HapticMonitorView> createState() => _HapticMonitorViewState();
}

class _HapticMonitorViewState extends State<HapticMonitorView>
    with SingleTickerProviderStateMixin {
  final _position = ValueNotifier<double?>(null);
  final _drive = ValueNotifier<int?>(null);
  final _clock = Stopwatch()..start();
  HapticMonitorFrame? _frame;
  Timer? _timer;
  bool _inFlight = false;
  bool _visible = false;
  bool _active = false;
  bool _reduceMotion = false;
  double _anchorPosition = 0;
  double _rate = 0;
  int _anchorMicroseconds = 0;
  late final AppLifecycleListener _lifecycle;
  late final Ticker _ticker;
  _SpectrumMode _mode = _SpectrumMode.spectrogram;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((_) => _tick());
    _lifecycle = AppLifecycleListener(onStateChange: (_) => _updatePolling());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = ModalRoute.isCurrentOf(context) ?? true;
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _updatePolling();
  }

  void _updatePolling() {
    _timer?.cancel();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _active = _visible &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
    _ticker.stop();
    _rate = 0;
    if (!_active) return;
    final interval = _reduceMotion ? 350 : 125;
    _timer = Timer.periodic(Duration(milliseconds: interval), (_) => _read());
    unawaited(_read());
  }

  Future<void> _read() async {
    if (_inFlight) return;
    _inFlight = true;
    try {
      final next = await widget.readFrame();
      if (!mounted || !_active || next == null) return;
      if (next.state == HapticMonitorState.unavailable) _timer?.cancel();
      _acceptClock(next);
      _drive.value = next.state == HapticMonitorState.ready ? next.drive : null;
      final previous = _frame;
      final sameTimeline = next.timelineStartMs != null
          ? next.timelineStartMs == previous?.timelineStartMs &&
              next.timelineRevision == previous?.timelineRevision
          : identical(next.waveform, previous?.waveform) &&
              identical(next.spectrum, previous?.spectrum);
      if (next.state != previous?.state || !sameTimeline) {
        setState(() => _frame = next);
      }
    } finally {
      _inFlight = false;
    }
  }

  void _acceptClock(HapticMonitorFrame next) {
    final measured = next.positionMs?.toDouble();
    if (measured == null || next.rate <= 0 || _reduceMotion) {
      _rate = 0;
      _ticker.stop();
      _position.value = measured;
      return;
    }

    final displayed = _position.value ?? measured;
    final error = measured - displayed;
    final continuous = _rate > 0 &&
        next.timelineRevision == _frame?.timelineRevision &&
        error.abs() < 160;
    // Correct ordinary clock drift gradually, but snap when playback seeks.
    _anchorPosition = continuous ? displayed : measured;
    _rate = next.rate + (continuous ? (error / 400).clamp(-0.15, 0.15) : 0);
    _anchorMicroseconds = _clock.elapsedMicroseconds;
    _position.value = _anchorPosition;
    if (!_ticker.isActive) _ticker.start();
  }

  void _tick() {
    final elapsed = (_clock.elapsedMicroseconds - _anchorMicroseconds) / 1000;
    _position.value = _anchorPosition + math.min(elapsed, 500.0) * _rate;
    if (elapsed >= 500) _ticker.stop();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    _ticker.dispose();
    _drive.dispose();
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final frame = _frame;
    final message = switch (frame?.state) {
      null || HapticMonitorState.analyzing => l10n.hapticsStatusAnalyzing,
      HapticMonitorState.idle => l10n.hapticsMonitorNoTrack,
      HapticMonitorState.disabled => l10n.hapticsMonitorDisabled,
      HapticMonitorState.unavailable => l10n.hapticsStatusUnavailable,
      HapticMonitorState.unsupportedSource => l10n.hapticsStatusUnsupported,
      HapticMonitorState.error => l10n.hapticsStatusError,
      HapticMonitorState.ready => null,
    };
    final showPlots = message == null ||
        frame == null ||
        frame.state == HapticMonitorState.analyzing;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.hapticsMonitorTitle),
        actions: [
          if (MusicHaptics.isMobile &&
              frame?.state != HapticMonitorState.unavailable)
            IconButton(
              tooltip: l10n.hapticsTitle,
              icon: const Icon(MingCute.settings_6_line),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                    builder: (_) => const MusicHapticsView()),
              ),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(builder: (context, constraints) {
          final chartHeight = (constraints.maxHeight * .27).clamp(132.0, 260.0);
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1040),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (message != null) ...[
                      Semantics(liveRegion: true, child: Text(message)),
                      const SizedBox(height: 20),
                    ],
                    if (showPlots) ...[
                      ValueListenableBuilder<int?>(
                        valueListenable: _drive,
                        builder: (context, value, _) => _ChartHeading(
                          title: l10n.hapticsMonitorWaveform,
                          value: value == null ? null : '$value%',
                        ),
                      ),
                      _plot(
                        height: chartHeight,
                        theme: theme,
                        waveform: frame?.waveform,
                        startMs: frame?.timelineStartMs,
                        label: l10n.hapticsMonitorWaveform,
                        timeAxis: true,
                      ),
                      const SizedBox(height: 28),
                      _ChartHeading(
                        title: l10n.hapticsMonitorSpectrum,
                        value: frame?.spectrum?.isNotEmpty == true
                            ? '${frame!.minHz}\u2013${frame.maxHz} Hz'
                            : null,
                      ),
                      SegmentedButton<_SpectrumMode>(
                        expandedInsets: EdgeInsets.zero,
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(
                            value: _SpectrumMode.spectrogram,
                            label: Text(l10n.hapticsMonitorSpectrogram),
                          ),
                          ButtonSegment(
                            value: _SpectrumMode.bars,
                            label: Text(l10n.hapticsMonitorBars),
                          ),
                        ],
                        selected: {_mode},
                        onSelectionChanged: (value) =>
                            setState(() => _mode = value.first),
                      ),
                      const SizedBox(height: 12),
                      _plot(
                        height: chartHeight,
                        theme: theme,
                        spectrum: frame?.spectrum,
                        bands: frame?.bands ?? 0,
                        startMs: frame?.timelineStartMs,
                        label: l10n.hapticsMonitorSpectrum,
                        timeAxis: _mode == _SpectrumMode.spectrogram,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _plot({
    required double height,
    required ThemeData theme,
    required String label,
    required bool timeAxis,
    Uint8List? waveform,
    Uint8List? spectrum,
    int bands = 0,
    int? startMs,
  }) {
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          image: true,
          label: label,
          child: SizedBox(
            height: height,
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _ScopePainter(
                  waveform: waveform,
                  spectrum: spectrum,
                  bands: bands,
                  timeAxis: timeAxis,
                  colors: colors,
                  position: _position,
                  startMs: startMs,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        if (timeAxis)
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            textDirection: TextDirection.ltr,
            children: [Text('\u22124.5 s'), Text('+1.2 s')],
          ),
      ],
    );
  }
}

class _ChartHeading extends StatelessWidget {
  const _ChartHeading({required this.title, this.value});

  final String title;
  final String? value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            if (value != null) Text(value!),
          ],
        ),
      );
}

class _ScopePainter extends CustomPainter {
  _ScopePainter({
    required this.waveform,
    required this.spectrum,
    required this.bands,
    required this.timeAxis,
    required this.colors,
    required this.position,
    required this.startMs,
  }) : super(repaint: position);

  static const _historyMs = 4500.0;
  static const _viewMs = 5700.0;
  static const _waveStepMs = 20.0;
  static const _spectrumStepMs = 50.0;
  static const _playhead = _historyMs / _viewMs;
  final Uint8List? waveform;
  final Uint8List? spectrum;
  final int bands;
  final bool timeAxis;
  final ColorScheme colors;
  final ValueListenable<double?> position;
  final int? startMs;
  late final ui.Vertices? _heatmap = timeAxis ? _buildHeatmap() : null;
  Size? _traceSize;
  Path? _trace;

  double get _positionInTimeline =>
      startMs == null ? _historyMs : (position.value ?? 0.0) - startMs!;

  double _offsetMs(double duration) => startMs == null
      ? 0.0
      : (_positionInTimeline - _historyMs)
          .clamp(0.0, math.max(0.0, duration - _viewMs))
          .toDouble();

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final background = colors.surfaceContainerHighest;
    final paint = Paint()..color = background;
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(bounds, const Radius.circular(8)));
    canvas.drawRect(bounds, paint);

    paint.color = colors.outline.withValues(alpha: .28);
    for (var line = 1; line < 6; line++) {
      final x = line * size.width / 6;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var line = 1; line < 4; line++) {
      final y = line * size.height / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }

    final samples = waveform;
    if (samples != null && samples.length > 1) {
      final step = startMs == null
          ? size.width / samples.length
          : size.width * _waveStepMs / _viewMs;
      if (_traceSize != size) {
        _traceSize = size;
        final trace = _trace = Path();
        for (var i = 0; i < samples.length; i++) {
          final x = (i + .5) * step;
          final y = size.height * (.92 - .84 * samples[i] / 255);
          if (i == 0) {
            trace.moveTo(x, y);
          } else {
            trace.lineTo(x, y);
          }
        }
      }
      canvas.save();
      canvas.translate(
          -_offsetMs(samples.length * _waveStepMs) * size.width / _viewMs, 0);
      canvas.drawPath(
          _trace!,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..color = colors.primary);
      canvas.restore();
    }

    final fft = spectrum;
    if (fft != null && bands > 0 && fft.length >= bands) {
      final columns = fft.length ~/ bands;
      if (timeAxis) {
        final heatmap = _heatmap;
        if (heatmap != null) {
          final step = startMs == null
              ? size.width / columns
              : size.width * _spectrumStepMs / _viewMs;
          canvas.save();
          canvas.translate(
              -_offsetMs(columns * _spectrumStepMs) * size.width / _viewMs, 0);
          canvas.scale(step, size.height / bands);
          canvas.drawVertices(heatmap, BlendMode.dst, paint);
          canvas.restore();
        }
      } else {
        final point = (startMs == null
                ? _playhead * columns
                : _positionInTimeline / _spectrumStepMs)
            .clamp(0.0, columns - 1.0);
        final column = point.floor();
        final nextColumn = math.min(column + 1, columns - 1);
        final width = size.width / bands;
        paint.color = colors.tertiary;
        for (var band = 0; band < bands; band++) {
          final low = fft[column * bands + band];
          final high = fft[nextColumn * bands + band];
          final level = low + (high - low) * (point - column);
          final bar = (size.height - 8) * level / 255;
          canvas.drawRect(
              Rect.fromLTWH(
                band * width + width * .12,
                size.height - bar,
                width * .76,
                bar,
              ),
              paint);
        }
      }
    }
    if (timeAxis) {
      final x = size.width * _playhead;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height),
          Paint()..color = colors.onSurface.withValues(alpha: .7));
    }
    canvas.restore();
  }

  ui.Vertices? _buildHeatmap() {
    final fft = spectrum;
    if (fft == null || bands <= 0 || fft.length < bands) return null;
    final palette = List.generate(
        32,
        (i) => Color.lerp(
              colors.surfaceContainerHighest,
              colors.tertiary,
              math.sqrt(i / 31),
            )!
                .toARGB32());
    // Bake the colored cells once per timeline chunk; scroll the mesh as a unit.
    final cells = fft.length ~/ bands * bands;
    final points = Float32List(cells * 8);
    final fills = Int32List(cells * 4);
    final triangles = Uint16List(cells * 6);
    var count = 0;
    for (var i = 0; i < cells; i++) {
      final shade = fft[i] >> 3;
      if (shade == 0) continue;
      final x = (i ~/ bands).toDouble();
      final y = (bands - 1 - i % bands).toDouble();
      final k = count * 8;
      points[k] = points[k + 6] = x;
      points[k + 2] = points[k + 4] = x + 1;
      points[k + 1] = points[k + 3] = y;
      points[k + 5] = points[k + 7] = y + 1;
      final v = count * 4;
      fills.fillRange(v, v + 4, palette[shade]);
      final t = count * 6;
      triangles[t] = triangles[t + 3] = v;
      triangles[t + 1] = v + 1;
      triangles[t + 2] = triangles[t + 4] = v + 2;
      triangles[t + 5] = v + 3;
      count++;
    }
    if (count == 0) return null;
    return ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.sublistView(points, 0, count * 8),
      colors: Int32List.sublistView(fills, 0, count * 4),
      indices: Uint16List.sublistView(triangles, 0, count * 6),
    );
  }

  @override
  bool shouldRepaint(covariant _ScopePainter old) =>
      old.waveform != waveform ||
      old.spectrum != spectrum ||
      old.bands != bands ||
      old.timeAxis != timeAxis ||
      old.startMs != startMs ||
      old.colors != colors;
}
