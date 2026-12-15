import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/player_views/music_haptics_view.dart';
import 'package:Bloomee/services/player/music_haptics.dart';
import 'package:flutter/material.dart';
import 'package:icons_plus/icons_plus.dart';

enum _SpectrumMode { spectrogram, bars }

class HapticMonitorView extends StatefulWidget {
  const HapticMonitorView({super.key, required this.readFrame});

  final Future<HapticMonitorFrame?> Function() readFrame;

  @override
  State<HapticMonitorView> createState() => _HapticMonitorViewState();
}

class _HapticMonitorViewState extends State<HapticMonitorView> {
  HapticMonitorFrame? _frame;
  Timer? _timer;
  bool _inFlight = false;
  bool _visible = false;
  late final AppLifecycleListener _lifecycle;
  _SpectrumMode _mode = _SpectrumMode.spectrogram;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: (_) => _updatePolling());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = ModalRoute.isCurrentOf(context) ?? true;
    _updatePolling();
  }

  void _updatePolling() {
    _timer?.cancel();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (!_visible ||
        (lifecycle != null && lifecycle != AppLifecycleState.resumed)) {
      return;
    }
    final interval = MediaQuery.disableAnimationsOf(context) ? 350 : 100;
    _timer = Timer.periodic(Duration(milliseconds: interval), (_) => _read());
    unawaited(_read());
  }

  Future<void> _read() async {
    if (_inFlight) return;
    _inFlight = true;
    try {
      final next = await widget.readFrame();
      if (!mounted || !_visible || next == null) return;
      if (next.state == HapticMonitorState.unavailable) _timer?.cancel();
      if (next.state != HapticMonitorState.ready &&
          next.state == _frame?.state) {
        return;
      }
      setState(() => _frame = next);
    } finally {
      _inFlight = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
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
      HapticMonitorState.unavailable => l10n.hapticsMonitorUnavailable,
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
          if (MusicHaptics.isAndroid &&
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
                      _ChartHeading(
                        title: l10n.hapticsMonitorWaveform,
                        value: frame?.state == HapticMonitorState.ready
                            ? '${frame?.drive}%'
                            : null,
                      ),
                      _plot(
                        height: chartHeight,
                        theme: theme,
                        waveform: frame?.waveform,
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
  const _ScopePainter({
    required this.waveform,
    required this.spectrum,
    required this.bands,
    required this.timeAxis,
    required this.colors,
  });

  static const _playhead = 4.5 / 5.7;
  final Uint8List? waveform;
  final Uint8List? spectrum;
  final int bands;
  final bool timeAxis;
  final ColorScheme colors;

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
      final trace = Path();
      for (var i = 0; i < samples.length; i++) {
        final x = (i + .5) * size.width / samples.length;
        final y = size.height * (.92 - .84 * samples[i] / 255);
        if (i == 0) {
          trace.moveTo(x, y);
        } else {
          trace.lineTo(x, y);
        }
      }
      canvas.drawPath(
          trace,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..color = colors.primary);
    }

    final fft = spectrum;
    if (fft != null && bands > 0 && fft.length >= bands) {
      final columns = fft.length ~/ bands;
      if (timeAxis) {
        final palette = List.generate(32,
            (i) => Color.lerp(background, colors.tertiary, math.sqrt(i / 31))!);
        final dx = size.width / columns;
        final dy = size.height / bands;
        paint.isAntiAlias = false;
        for (var column = 0; column < columns; column++) {
          for (var band = 0; band < bands; band++) {
            final shade = fft[column * bands + band] >> 3;
            if (shade == 0) continue;
            paint.color = palette[shade];
            canvas.drawRect(
                Rect.fromLTWH(
                  column * dx,
                  size.height - (band + 1) * dy,
                  dx,
                  dy,
                ),
                paint);
          }
        }
      } else {
        final column = math.min((_playhead * columns).floor(), columns - 1);
        final width = size.width / bands;
        paint.color = colors.tertiary;
        for (var band = 0; band < bands; band++) {
          final bar = (size.height - 8) * fft[column * bands + band] / 255;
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

  @override
  bool shouldRepaint(covariant _ScopePainter old) =>
      old.waveform != waveform ||
      old.spectrum != spectrum ||
      old.bands != bands ||
      old.timeAxis != timeAxis ||
      old.colors != colors;
}
