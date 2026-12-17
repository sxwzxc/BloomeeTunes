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

const _historyMs = 4500.0;
const _viewMs = 5700.0;
const _waveStepMs = 20.0;
const _spectrumStepMs = 50.0;
const _playhead = _historyMs / _viewMs;

class HapticMonitorView extends StatefulWidget {
  const HapticMonitorView({super.key, required this.readFrame, this.elapsed});

  final Future<HapticMonitorFrame?> Function(HapticMonitorFrame? knownTimeline)
      readFrame;
  final Duration Function()? elapsed;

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
  bool _frozen = false;
  int _requestEpoch = 0;
  double _anchorPosition = 0;
  double _rate = 0;
  int _anchorMicroseconds = 0;
  late final AppLifecycleListener _lifecycle;
  late final Ticker _ticker;
  _SpectrumMode _mode = _SpectrumMode.spectrogram;

  Duration get _elapsed => widget.elapsed?.call() ?? _clock.elapsed;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((_) => _tick());
    _lifecycle = AppLifecycleListener(onStateChange: (_) => _updatePolling());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _updatePolling();
  }

  void _updatePolling() {
    _timer?.cancel();
    _requestEpoch++;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _active = _visible &&
        !_frozen &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
    _ticker.stop();
    _rate = 0;
    if (!_active) return;
    unawaited(_read());
  }

  Future<void> _read() async {
    if (!_active || _inFlight) return;
    _inFlight = true;
    final epoch = _requestEpoch;
    try {
      final next = await widget.readFrame(_frame);
      if (mounted && _active && epoch == _requestEpoch && next != null) {
        _acceptFrame(next);
      }
    } catch (_) {
      if (mounted && _active && epoch == _requestEpoch) {
        _acceptFrame(const HapticMonitorFrame(HapticMonitorState.error));
      }
    } finally {
      _inFlight = false;
      if (mounted &&
          _active &&
          _frame?.state != HapticMonitorState.unavailable) {
        final delay = epoch != _requestEpoch
            ? Duration.zero
            : Duration(
                milliseconds: _rate > 0 ? 50 : (_reduceMotion ? 350 : 170));
        _timer = Timer(delay, _read);
      }
    }
  }

  void _acceptFrame(HapticMonitorFrame next) {
    final previous = _frame;
    final sameTimeline =
        next.timelineStartMs != null && next.timelineRevision != null
            ? next.timelineStartMs == previous?.timelineStartMs &&
                next.timelineRevision == previous?.timelineRevision
            : identical(next.waveform, previous?.waveform) &&
                identical(next.spectrum, previous?.spectrum);
    if (next.state != previous?.state || !sameTimeline) {
      setState(() => _frame = next);
    }
    _acceptClock(next, previous);
    _drive.value = next.state == HapticMonitorState.ready
        ? (_rate > 0
            ? _traceDrive(next, _position.value!) ?? next.drive
            : next.drive)
        : null;
  }

  void _acceptClock(HapticMonitorFrame next, HapticMonitorFrame? previous) {
    final measured = next.positionMs?.toDouble();
    if (measured == null ||
        !next.rate.isFinite ||
        next.rate <= 0 ||
        _reduceMotion) {
      _rate = 0;
      _ticker.stop();
      _position.value = measured;
      return;
    }

    final now = _elapsed.inMicroseconds;
    final projected = _rate > 0 ? _projectPosition(now) : measured;
    final error = measured - projected;
    final continuous = _rate > 0 &&
        next.timelineRevision == previous?.timelineRevision &&
        error.abs() < 100;
    // Correct ordinary clock drift gradually, but snap when playback seeks.
    _anchorPosition = continuous ? projected : measured;
    _rate = next.rate + (continuous ? (error / 400).clamp(-0.15, 0.15) : 0);
    _anchorMicroseconds = now;
    _position.value = _anchorPosition;
    if (!_ticker.isActive) _ticker.start();
  }

  void _tick() {
    final now = _elapsed.inMicroseconds;
    final position = _projectPosition(now);
    _position.value = position;
    final frame = _frame;
    if (frame != null) {
      final level = _traceDrive(frame, position);
      if (level != null) _drive.value = level;
    }
    if (now - _anchorMicroseconds >= 250000) _ticker.stop();
  }

  double _projectPosition(int now) =>
      _anchorPosition +
      ((now - _anchorMicroseconds) / 1000).clamp(0.0, 250.0) * _rate;

  int? _traceDrive(HapticMonitorFrame frame, double position) {
    final wave = frame.waveform;
    final start = frame.timelineStartMs;
    if (wave == null || start == null) return null;
    final index = ((position - start) / _waveStepMs).floor();
    if (index < 0 || index >= wave.length) return null;
    var peak = wave[index];
    // A short trailing peak hold keeps sharp hits legible without delaying the attack.
    for (var back = 1; back <= 3 && back <= index; back++) {
      peak = math.max(peak, wave[index - back] * (5 - back) ~/ 5);
    }
    return (peak * 100 / 255).round();
  }

  void _toggleFreeze() {
    setState(() => _frozen = !_frozen);
    _updatePolling();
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
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.hapticsMonitorTitle),
        actions: [
          if (frame?.state == HapticMonitorState.ready)
            IconButton(
              tooltip: _frozen
                  ? l10n.hapticsMonitorResume
                  : l10n.hapticsMonitorFreeze,
              isSelected: _frozen,
              icon: const Icon(Icons.pause_rounded),
              selectedIcon: const Icon(Icons.play_arrow_rounded),
              onPressed: _toggleFreeze,
            ),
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
          final wide = constraints.maxWidth >= 740;
          final chartHeight = (constraints.maxHeight * (wide ? .38 : .26))
              .clamp(wide ? 112.0 : 132.0, 256.0);
          final waveform = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ChartHeading(
                title: l10n.hapticsMonitorWaveform,
                twoLineMinimum: wide,
                value: ValueListenableBuilder<int?>(
                  valueListenable: _drive,
                  builder: (context, value, _) => SizedBox(
                    width: MediaQuery.textScalerOf(context).scale(76),
                    child: Text(
                      value == null ? '\u2014' : '$value%',
                      textAlign: TextAlign.end,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: _traceColor(colors),
                        fontFeatures: const [ui.FontFeature.tabularFigures()],
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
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
            ],
          );
          final spectrumMode = _mode == _SpectrumMode.spectrogram;
          final hasSpectrum = frame?.spectrum?.isNotEmpty == true;
          final spectrum = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ChartHeading(
                title: l10n.hapticsMonitorSpectrum,
                twoLineMinimum: wide,
                value: hasSpectrum
                    ? Text('${frame!.minHz}\u2013${frame.maxHz} Hz',
                        textAlign: TextAlign.end,
                        style: theme.textTheme.labelLarge)
                    : null,
              ),
              _plot(
                height: chartHeight,
                theme: theme,
                spectrum: frame?.spectrum,
                bands: frame?.bands ?? 0,
                startMs: frame?.timelineStartMs,
                label: l10n.hapticsMonitorSpectrum,
                timeAxis: spectrumMode,
                lowHz: hasSpectrum ? frame!.minHz : null,
                highHz: hasSpectrum ? frame!.maxHz : null,
              ),
              const SizedBox(height: 8),
              SegmentedButton<_SpectrumMode>(
                expandedInsets: EdgeInsets.zero,
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: _SpectrumMode.spectrogram,
                    label: Text(l10n.hapticsMonitorSpectrogram,
                        textAlign: TextAlign.center),
                  ),
                  ButtonSegment(
                    value: _SpectrumMode.bars,
                    label: Text(l10n.hapticsMonitorBars,
                        textAlign: TextAlign.center),
                  ),
                ],
                selected: {_mode},
                onSelectionChanged: (value) =>
                    setState(() => _mode = value.first),
              ),
            ],
          );
          return SingleChildScrollView(
            padding:
                EdgeInsets.fromLTRB(wide ? 24 : 16, 12, wide ? 24 : 16, 24),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1040),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (message != null) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Semantics(
                            liveRegion: true,
                            child: Text(message,
                                style: theme.textTheme.bodyLarge)),
                      ),
                    ],
                    if (showPlots)
                      if (wide)
                        Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 11, child: waveform),
                              const SizedBox(width: 24),
                              Expanded(flex: 10, child: spectrum),
                            ])
                      else ...[
                        waveform,
                        const SizedBox(height: 24),
                        spectrum,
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
    int? lowHz,
    int? highHz,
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
        DefaultTextStyle.merge(
          style: theme.textTheme.labelMedium
              ?.copyWith(color: colors.onSurfaceVariant),
          child: timeAxis
              ? const _TimeAxis()
              : lowHz != null && highHz != null
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      textDirection: TextDirection.ltr,
                      children: [Text('$lowHz Hz'), Text('$highHz Hz')],
                    )
                  : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class _ChartHeading extends StatelessWidget {
  const _ChartHeading(
      {required this.title, required this.twoLineMinimum, this.value});

  final String title;
  final bool twoLineMinimum;
  final Widget? value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: ConstrainedBox(
          constraints: BoxConstraints(
              minHeight: math.max(
                  44,
                  MediaQuery.textScalerOf(context)
                      .scale(twoLineMinimum ? 50 : 38))),
          child: LayoutBuilder(
              builder: (context, constraints) => Row(
                    children: [
                      Expanded(
                          child: Text(title,
                              style: Theme.of(context).textTheme.titleMedium)),
                      if (value != null) ...[
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                              maxWidth: constraints.maxWidth * .43),
                          child: value!,
                        ),
                      ],
                    ],
                  )),
        ),
      );
}

class _TimeAxis extends StatelessWidget {
  const _TimeAxis();

  @override
  Widget build(BuildContext context) => const Row(
        textDirection: TextDirection.ltr,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
              flex: 45,
              child: Row(
                textDirection: TextDirection.ltr,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [Text('\u22124.5 s'), Text('0 s')],
              )),
          Expanded(flex: 12, child: Text('+1.2 s', textAlign: TextAlign.right)),
        ],
      );
}

Color _traceColor(ColorScheme colors) =>
    Color.lerp(colors.primary, colors.onSurface, .28)!;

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

  final Uint8List? waveform;
  final Uint8List? spectrum;
  final int bands;
  final bool timeAxis;
  final ColorScheme colors;
  final ValueListenable<double?> position;
  final int? startMs;
  late final ui.Vertices? _heatmap = timeAxis ? _buildHeatmap() : null;
  late final _palette =
      List.generate(32, (i) => _spectrumColor(colors, i / 31));
  Size? _traceSize;
  Path? _trace;
  Path? _area;
  Shader? _areaFill;
  Size? _gridSize;
  Path? _grid;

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
    final background = colors.surfaceContainerLow;
    final paint = Paint()..color = background;
    final playheadX = size.width * _playhead;
    final frame = RRect.fromRectAndRadius(bounds, const Radius.circular(8));
    canvas.save();
    canvas.clipRRect(frame);
    canvas.drawRect(bounds, paint);

    if (_gridSize != size) {
      _gridSize = size;
      final grid = _grid = Path();
      for (var line = 1; line <= 3; line++) {
        final y = size.height * (.92 - .84 * line / 4);
        grid.moveTo(0, y);
        grid.lineTo(size.width, y);
      }
      if (timeAxis) {
        for (var second = -4; second <= 1; second++) {
          if (second == 0) continue;
          final x = playheadX + second * 1000 * size.width / _viewMs;
          grid.moveTo(x, 0);
          grid.lineTo(x, size.height);
        }
      }
    }
    canvas.drawPath(
        _grid!,
        paint
          ..color = colors.outline.withValues(alpha: .24)
          ..style = PaintingStyle.stroke);
    paint.style = PaintingStyle.fill;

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
        final baseline = size.height * .92;
        _area = Path.from(trace)
          ..lineTo((samples.length - .5) * step, baseline)
          ..lineTo(.5 * step, baseline)
          ..close();
        final tint = _traceColor(colors);
        _areaFill = ui.Gradient.linear(Offset.zero, Offset(0, baseline), [
          tint.withValues(alpha: .35),
          tint.withValues(alpha: .025),
        ]);
      }
      canvas.save();
      canvas.translate(
          -_offsetMs(samples.length * _waveStepMs) * size.width / _viewMs, 0);
      canvas.drawPath(_area!, Paint()..shader = _areaFill);
      canvas.drawPath(
          _trace!,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8
            ..strokeJoin = StrokeJoin.round
            ..color = _traceColor(colors));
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
          canvas.drawVertices(
              heatmap, BlendMode.dst, paint..color = Colors.white);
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
        for (var band = 0; band < bands; band++) {
          final low = fft[column * bands + band];
          final high = fft[nextColumn * bands + band];
          final level = low + (high - low) * (point - column);
          if (level < 1) continue;
          final baseline = size.height * .92;
          final bar = size.height * .84 * level / 255;
          paint.color = _palette[(level / 255 * 31).round()];
          canvas.drawRRect(
              RRect.fromRectAndRadius(
                  Rect.fromLTWH(band * width + width * .12, baseline - bar,
                      width * .76, bar),
                  const Radius.circular(2)),
              paint);
        }
      }
    }
    if (timeAxis) {
      canvas.drawRect(
          Rect.fromLTWH(playheadX, 0, size.width - playheadX, size.height),
          paint..color = background.withValues(alpha: .20));
      canvas.drawLine(
          Offset(playheadX, 0),
          Offset(playheadX, size.height),
          paint
            ..color = colors.onSurface.withValues(alpha: .78)
            ..strokeWidth = 1.25);
      canvas.drawCircle(Offset(playheadX, 8), 2.5, paint);
    }
    canvas.restore();
    canvas.drawRRect(
        frame,
        paint
          ..color = colors.outline.withValues(alpha: .32)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1);
  }

  ui.Vertices? _buildHeatmap() {
    final fft = spectrum;
    if (fft == null || bands <= 0 || fft.length < bands) return null;
    final palette = _palette.map((color) => color.toARGB32()).toList();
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

Color _spectrumColor(ColorScheme colors, double level) {
  const cyan = Color(0xFF2DB6D2);
  const amber = Color(0xFFFFC46F);
  if (level <= .58) {
    return Color.lerp(
        colors.surfaceContainerLow, cyan, math.sqrt(level / .58))!;
  }
  return Color.lerp(cyan, amber, (level - .58) / .42)!;
}
