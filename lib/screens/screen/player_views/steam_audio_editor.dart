import 'dart:math' as math;

import 'package:Bloomee/core/models/steam_audio_settings.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_slider_tile.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

String steamAudioModeLabel(AppLocalizations l10n, SteamAudioMode mode) =>
    switch (mode) {
      SteamAudioMode.fixed => l10n.audioSteamFixed,
      SteamAudioMode.clockwise => l10n.audioSteamClockwise,
      SteamAudioMode.counterclockwise => l10n.audioSteamCounterclockwise,
      SteamAudioMode.sweep => l10n.audioSteamSweep,
      SteamAudioMode.highOrbit => l10n.audioSteamHighOrbit,
      SteamAudioMode.custom => l10n.audioSteamCustom,
    };

class SteamAudioEditor extends StatefulWidget {
  const SteamAudioEditor({
    super.key,
    required this.settings,
    required this.advancedAvailable,
    required this.onPreviewPoint,
  });

  final SteamAudioSettings settings;
  final bool advancedAvailable;
  final ValueChanged<SteamAudioPoint?> onPreviewPoint;

  @override
  State<SteamAudioEditor> createState() => _SteamAudioEditorState();
}

class _SteamAudioEditorState extends State<SteamAudioEditor> {
  late SteamAudioSettings _draft = widget.settings;
  int _selected = 0;

  @override
  void initState() {
    super.initState();
    _previewSelection();
  }

  void _previewSelection() => widget.onPreviewPoint(switch (_draft.mode) {
        SteamAudioMode.fixed => _draft.fixedPoint,
        SteamAudioMode.custom => _draft.customPoints[_selected],
        _ => null,
      });

  void _updatePosition(VoidCallback change) {
    setState(change);
    _previewSelection();
  }

  void _setPoint(SteamAudioPoint point) {
    _updatePosition(() {
      if (_draft.mode == SteamAudioMode.fixed) {
        _draft = _draft.copyWith(fixedPoint: point);
      } else if (_draft.mode == SteamAudioMode.custom) {
        final points = _draft.customPoints.toList();
        points[_selected] = point;
        _draft = _draft.copyWith(customPoints: points);
      }
    });
  }

  void _addPoint() {
    _updatePosition(() {
      final points = _draft.customPoints.toList();
      final previous = points[_selected++];
      final next = points[_selected % points.length];
      final az = previous.azimuth + _shortTurn(previous, next) / 2;
      final el = (previous.elevation + next.elevation) / 2;
      final inherited = _draft.rendering.distanceCm;
      final distance = previous.distanceCm == null && next.distanceCm == null
          ? null
          : (((previous.distanceCm ?? inherited) +
                      (next.distanceCm ?? inherited)) /
                  2)
              .round();
      points.insert(
        _selected,
        SteamAudioPoint(((az + 180) % 360 - 180).round(), el.round(),
            distanceCm: distance),
      );
      _draft = _draft.copyWith(customPoints: points);
    });
  }

  void _movePoint(int to) {
    _updatePosition(() {
      final points = _draft.customPoints.toList();
      points.insert(to, points.removeAt(_selected));
      _selected = to;
      _draft = _draft.copyWith(customPoints: points);
    });
  }

  void _removePoint() {
    _updatePosition(() {
      final points = _draft.customPoints.toList()..removeAt(_selected);
      _selected = math.min(_selected, points.length - 1);
      _draft = _draft.copyWith(customPoints: points);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final number = NumberFormat.decimalPattern(l10n.localeName);
    final fixed = _draft.mode == SteamAudioMode.fixed;
    final custom = _draft.mode == SteamAudioMode.custom;
    final points = _draft.activePoints;
    final point = points[_selected];
    final theme = Theme.of(context);
    final iconStyle = IconButton.styleFrom(minimumSize: const Size.square(48));
    String degrees(int value) => '${number.format(value)}\u00b0';
    void move(int az, int el) =>
        _setPoint(SteamAudioPoint(az, el, distanceCm: point.distanceCm));
    void setDistance(int? value) => _setPoint(
        SteamAudioPoint(point.azimuth, point.elevation, distanceCm: value));

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      child: SizedBox(
        width: 496,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(l10n.audioSteamPositionPath,
                        style: theme.textTheme.titleLarge),
                  ),
                  IconButton(
                    tooltip: l10n.buttonCancel,
                    style: iconStyle,
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(l10n.audioSteamPath,
                        style: theme.textTheme.titleSmall),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final mode in SteamAudioMode.values)
                          ChoiceChip(
                            key: ValueKey('steam-mode-${mode.name}'),
                            label: Text(steamAudioModeLabel(l10n, mode)),
                            materialTapTargetSize: MaterialTapTargetSize.padded,
                            selected: mode == _draft.mode,
                            onSelected: (_) => _updatePosition(() {
                              _selected = 0;
                              _draft = _draft.copyWith(mode: mode);
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _PositionDial(
                      points: points,
                      selected: _selected,
                      onSelectAzimuth: fixed || custom
                          ? (azimuth) => move(azimuth, point.elevation)
                          : null,
                    ),
                    if (fixed) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final (preset, label) in [
                            (SteamAudioPoint.front, l10n.audioSteamFront),
                            (SteamAudioPoint.right, l10n.audioSteamRight),
                            (SteamAudioPoint.back, l10n.audioSteamBack),
                            (SteamAudioPoint.left, l10n.audioSteamLeft),
                            (SteamAudioPoint.above, l10n.audioSteamAbove),
                          ])
                            ChoiceChip(
                              label: Text(label),
                              materialTapTargetSize:
                                  MaterialTapTargetSize.padded,
                              selected: point.azimuth == preset.azimuth &&
                                  point.elevation == preset.elevation,
                              onSelected: (_) =>
                                  move(preset.azimuth, preset.elevation),
                            ),
                        ],
                      ),
                    ],
                    if (custom) ...[
                      const SizedBox(height: 12),
                      Text(l10n.audioSteamWaypoints,
                          style: theme.textTheme.titleSmall),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (var i = 0; i < points.length; ++i)
                            ChoiceChip(
                              key: ValueKey('steam-point-$i'),
                              label: Text(number.format(i + 1)),
                              materialTapTargetSize:
                                  MaterialTapTargetSize.padded,
                              selected: i == _selected,
                              onSelected: (_) =>
                                  _updatePosition(() => _selected = i),
                            ),
                        ],
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          IconButton(
                            tooltip: l10n.audioSteamAddPoint,
                            style: iconStyle,
                            onPressed:
                                points.length < SteamAudioSettings.maxPoints
                                    ? _addPoint
                                    : null,
                            icon: const Icon(Icons.add_rounded),
                          ),
                          IconButton(
                            tooltip: l10n.audioSteamRemovePoint,
                            style: iconStyle,
                            onPressed: points.length > 2 ? _removePoint : null,
                            icon: const Icon(Icons.delete_outline_rounded),
                          ),
                          IconButton(
                            tooltip: l10n.audioSteamMoveEarlier,
                            style: iconStyle,
                            onPressed: _selected > 0
                                ? () => _movePoint(_selected - 1)
                                : null,
                            icon: const Icon(Icons.arrow_back_rounded),
                          ),
                          IconButton(
                            tooltip: l10n.audioSteamMoveLater,
                            style: iconStyle,
                            onPressed: _selected < points.length - 1
                                ? () => _movePoint(_selected + 1)
                                : null,
                            icon: const Icon(Icons.arrow_forward_rounded),
                          ),
                        ],
                      ),
                    ],
                    if (fixed || custom) ...[
                      const SizedBox(height: 8),
                      _Slider(
                        label: l10n.audioSteamAzimuth,
                        value: point.azimuth,
                        min: -180,
                        max: 180,
                        format: degrees,
                        onChanged: (value) => move(value, point.elevation),
                      ),
                      _Slider(
                        label: l10n.audioSteamElevation,
                        value: point.elevation,
                        min: -90,
                        max: 90,
                        format: degrees,
                        onChanged: (value) => move(point.azimuth, value),
                      ),
                      if (widget.advancedAvailable &&
                          _draft.rendering.hasDistanceModel) ...[
                        SettingToggleTile(
                          key: const Key('steam-point-distance-toggle'),
                          icon: Icons.straighten_rounded,
                          title: l10n.audioSteamPointDistanceOverride,
                          value: point.distanceCm != null,
                          optimistic: false,
                          onChanged: (enabled) => setDistance(
                              enabled ? _draft.rendering.distanceCm : null),
                        ),
                        if (point.distanceCm case final distance?)
                          SteamAudioDistanceSlider(
                            key: const Key('steam-point-distance'),
                            title: l10n.audioSteamDistance,
                            value: distance,
                            live: true,
                            onChanged: setDistance,
                          ),
                      ],
                    ],
                    if (!fixed) ...[
                      const SizedBox(height: 8),
                      _Slider(
                        label: l10n.audioSteamPeriod,
                        value: _draft.periodSeconds,
                        min: SteamAudioSettings.minPeriod,
                        max: SteamAudioSettings.maxPeriod,
                        format: l10n.audioSteamSeconds,
                        onChanged: (value) => setState(() =>
                            _draft = _draft.copyWith(periodSeconds: value)),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: FilledButton(
                  style:
                      FilledButton.styleFrom(minimumSize: const Size(72, 48)),
                  key: const Key('steam-audio-apply'),
                  onPressed: () => Navigator.pop(context, _draft),
                  child: Text(l10n.audioSteamApply),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SteamAudioDistanceSlider extends StatelessWidget {
  const SteamAudioDistanceSlider({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.live = false,
  });

  final String title;
  final int value;
  final ValueChanged<int>? onChanged;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final number =
        NumberFormat('0.##', AppLocalizations.of(context)!.localeName);
    int centimetres(double position) => math.exp(position).round().clamp(
          SteamAudioRendering.minDistanceCm,
          SteamAudioRendering.maxDistanceCm,
        );
    return SettingSliderTile(
      title: title,
      min: math.log(SteamAudioRendering.minDistanceCm),
      max: math.log(SteamAudioRendering.maxDistanceCm),
      divisions: 160,
      value: math.log(value),
      sliderHeight: 48,
      format: (position) => '${number.format(centimetres(position) / 100)} m',
      live: live,
      onChanged: onChanged == null
          ? null
          : (position) => onChanged!(centimetres(position)),
    );
  }
}

class _Slider extends StatelessWidget {
  const _Slider(
      {required this.label,
      required this.value,
      required this.min,
      required this.max,
      required this.format,
      required this.onChanged});

  final String label;
  final int value;
  final int min;
  final int max;
  final String Function(int) format;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(child: Text(label)),
            Text(format(value)),
          ]),
          Semantics(
            label: label,
            child: Slider(
              min: min.toDouble(),
              max: max.toDouble(),
              value: value.toDouble(),
              label: format(value),
              semanticFormatterCallback: (value) => format(value.round()),
              onChanged: (value) => onChanged(value.round()),
            ),
          ),
        ],
      );
}

double _shortTurn(SteamAudioPoint from, SteamAudioPoint to) {
  final delta = to.azimuth - from.azimuth;
  if (delta > 180) return delta - 360.0;
  if (delta < -180) return delta + 360.0;
  return delta.toDouble();
}

const _radians = math.pi / 180;

class _PositionDial extends StatelessWidget {
  const _PositionDial(
      {required this.points,
      required this.selected,
      required this.onSelectAzimuth});

  final List<SteamAudioPoint> points;
  final int selected;
  final ValueChanged<int>? onSelectAzimuth;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.bodySmall;
    Widget direction(String text) =>
        Text(text, textAlign: TextAlign.center, style: style);
    return ExcludeSemantics(
      child: Column(
        children: [
          direction(l10n.audioSteamFront),
          Row(children: [
            Expanded(child: direction(l10n.audioSteamLeft)),
            Flexible(
              flex: 4,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 176),
                child: AspectRatio(
                  aspectRatio: 1,
                  child: LayoutBuilder(builder: (context, constraints) {
                    return MouseRegion(
                      cursor: onSelectAzimuth != null
                          ? SystemMouseCursors.click
                          : MouseCursor.defer,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapUp: onSelectAzimuth == null
                            ? null
                            : (details) {
                                final delta = details.localPosition -
                                    constraints.biggest.center(Offset.zero);
                                if (delta.distance < 8) return;
                                onSelectAzimuth!(
                                    (math.atan2(delta.dx, -delta.dy) / _radians)
                                        .round());
                              },
                        child: CustomPaint(
                          painter: _DialPainter(points, selected, colors),
                          child: Icon(Icons.headphones_rounded,
                              size: 20, color: colors.onSurfaceVariant),
                        ),
                      ),
                    );
                  }),
                ),
              ),
            ),
            Expanded(child: direction(l10n.audioSteamRight)),
          ]),
          direction(l10n.audioSteamBack),
        ],
      ),
    );
  }
}

class _DialPainter extends CustomPainter {
  _DialPainter(this.points, this.selected, this.colors);

  final List<SteamAudioPoint> points;
  final int selected;
  final ColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final r = size.shortestSide * 0.43;
    final guides = Paint()
      ..style = PaintingStyle.stroke
      ..color = colors.outline;
    canvas.drawCircle(center, r, guides);
    canvas.drawCircle(center, r * 0.53, guides);
    for (var i = 0; i < 4; ++i) {
      final axis = Offset.fromDirection(i * math.pi / 2);
      canvas.drawLine(
          center + axis * (r * 0.74), center + axis * (r + 4), guides);
    }

    Offset position(double az, double el) {
      final projected = r * (0.26 + 0.74 * math.cos(el * _radians));
      return center + Offset.fromDirection((az - 90) * _radians, projected);
    }

    if (points.length > 1) {
      final trace = Path();
      final start = position(
          points.first.azimuth.toDouble(), points.first.elevation.toDouble());
      trace.moveTo(start.dx, start.dy);
      for (var i = 0; i < points.length; ++i) {
        final from = points[i];
        final to = points[(i + 1) % points.length];
        for (var step = 1; step <= 16; ++step) {
          final t = step / 16;
          final p = position(from.azimuth + _shortTurn(from, to) * t,
              from.elevation + (to.elevation - from.elevation) * t);
          trace.lineTo(p.dx, p.dy);
        }
      }
      canvas.drawPath(
          trace,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = colors.primary);
    }

    for (var i = 0; i < points.length; ++i) {
      if (i == selected) continue;
      final p = points[i];
      canvas.drawCircle(position(p.azimuth.toDouble(), p.elevation.toDouble()),
          4, Paint()..color = colors.primary);
    }
    final point = points[selected];
    final dot = position(point.azimuth.toDouble(), point.elevation.toDouble());
    canvas.drawCircle(dot, 8, Paint()..color = colors.primary);
    canvas.drawCircle(dot, 3, Paint()..color = colors.onPrimary);
  }

  @override
  bool shouldRepaint(_DialPainter old) =>
      old.points != points || old.selected != selected || old.colors != colors;
}
