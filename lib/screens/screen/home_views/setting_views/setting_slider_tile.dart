import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:flutter/material.dart';
import 'package:Bloomee/screens/widgets/interaction_motion.dart';
import 'package:Bloomee/screens/widgets/interaction_sheet.dart';

class SettingSliderTile extends StatefulWidget {
  const SettingSliderTile({
    super.key,
    this.icon,
    required this.title,
    required this.value,
    required this.format,
    required this.onChanged,
    this.subtitle,
    this.min = 0,
    this.max = 100,
    this.divisions = 20,
    this.ticks = const [],
    this.live = false,
    this.sliderHeight,
  });

  final bool live;
  final double? sliderHeight;

  final IconData? icon;
  final String title;
  final double value;
  final String Function(double) format;
  final ValueChanged<double>? onChanged;
  final String Function(double)? subtitle;
  final double min;
  final double max;
  final int divisions;
  final List<double> ticks;

  @override
  State<SettingSliderTile> createState() => _SettingSliderTileState();
}

class _SettingSliderTileState extends State<SettingSliderTile> {
  double? _draft;
  double? _source;
  int? _pointer;

  void _cancel() {
    _pointer = null;
    _source = null;
    if (_draft != null) setState(() => _draft = null);
  }

  @override
  void didUpdateWidget(covariant SettingSliderTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.live &&
        (_source != null && _source != widget.value ||
            oldWidget.min != widget.min ||
            oldWidget.max != widget.max ||
            widget.onChanged == null)) {
      _source = _draft = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = _draft ?? widget.value;
    final description = widget.subtitle?.call(value);
    final compact = widget.icon == null;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, compact ? 4 : 16, 16, compact ? 8 : 16),
      child: Column(
        children: [
          ExcludeSemantics(
            child: SettingControlHeader(
              icon: widget.icon,
              title: widget.title,
              subtitle: description,
              compact: compact,
              trailing: Text(
                widget.format(value),
                style: Default_Theme.secondoryTextStyleMedium.copyWith(
                  color: AppTheme.colorsOf(context).primary,
                  fontSize: compact ? 14 : 16,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          if (!compact) const SizedBox(height: 8),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
              overlayShape:
                  RoundSliderOverlayShape(overlayRadius: widget.live ? 24 : 18),
              showValueIndicator: widget.live ? ShowValueIndicator.never : null,
              activeTrackColor: AppTheme.colorsOf(context).primary,
              inactiveTrackColor: AppTheme.colorsOf(context)
                  .onSurfaceVariant
                  .withValues(alpha: 0.10),
              thumbColor: AppTheme.colorsOf(context).primary,
              overlayColor:
                  AppTheme.colorsOf(context).primary.withValues(alpha: 0.15),
              tickMarkShape: widget.divisions > 12
                  ? SliderTickMarkShape.noTickMark
                  : const RoundSliderTickMarkShape(tickMarkRadius: 2.5),
              activeTickMarkColor:
                  AppTheme.colorsOf(context).surface.withValues(alpha: 0.5),
              inactiveTickMarkColor: AppTheme.colorsOf(context)
                  .onSurfaceVariant
                  .withValues(alpha: 0.2),
            ),
            child: SizedBox(
              height: widget.sliderHeight,
              child: Semantics(
                label: widget.live ? null : widget.title,
                hint: description,
                child: MotionBoundary(
                    horizontal: true,
                    vertical: interactionSheetPrimary(context) == true,
                    child: Listener(
                        onPointerDown: (event) => _pointer ??= event.pointer,
                        onPointerUp: (event) {
                          if (_pointer == event.pointer) _pointer = null;
                        },
                        onPointerCancel: (event) {
                          if (_pointer == event.pointer) _cancel();
                        },
                        child: Slider(
                          min: widget.min,
                          max: widget.max,
                          divisions: widget.divisions,
                          value: value,
                          label:
                              widget.live ? widget.title : widget.format(value),
                          semanticFormatterCallback: widget.format,
                          onChangeStart: widget.live
                              ? null
                              : (_) => _source = widget.value,
                          onChanged: widget.live || widget.onChanged == null
                              ? widget.onChanged
                              : (value) {
                                  if (_source != null)
                                    setState(() => _draft = value);
                                },
                          onChangeEnd: widget.live
                              ? null
                              : (value) {
                                  final source = _source;
                                  if (source == null) return;
                                  _source = null;
                                  setState(() => _draft = null);
                                  if (source == widget.value &&
                                      value != widget.value) {
                                    widget.onChanged?.call(value);
                                  }
                                },
                        ))),
              ),
            ),
          ),
          if (widget.ticks.isNotEmpty)
            ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: LayoutBuilder(builder: (context, constraints) {
                  final fontSize = MediaQuery.textScalerOf(context).scale(11);
                  final ticks = constraints.maxWidth <
                          fontSize * widget.ticks.length * 3.5
                      ? [widget.ticks.first, widget.ticks.last]
                      : widget.ticks;
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (final tick in ticks)
                        Flexible(
                          child: Text(
                            widget.format(tick),
                            style: Default_Theme.secondoryTextStyle.copyWith(
                              color: tick == value
                                  ? AppTheme.colorsOf(context).primary
                                  : AppTheme.colorsOf(context).onSurfaceVariant,
                              fontSize: 11,
                              fontWeight: tick == value
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                    ],
                  );
                }),
              ),
            ),
        ],
      ),
    );
  }
}
