// ignore_for_file: public_member_api_docs, sort_constructors_first

import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:flutter/material.dart';

class BloomeeSwitch extends StatefulWidget {
  final bool value;
  final VoidCallback? onChanged;
  final bool optimistic;

  const BloomeeSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.optimistic = true,
  });

  @override
  State<BloomeeSwitch> createState() => _BloomeeSwitchState();
}

class _BloomeeSwitchState extends State<BloomeeSwitch> {
  late bool _localValue;

  @override
  void initState() {
    super.initState();
    _localValue = widget.value;
  }

  @override
  void didUpdateWidget(covariant BloomeeSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Sync with external state when the parent rebuilds with a new value.
    if (oldWidget.value != widget.value) {
      _localValue = widget.value;
    }
  }

  void _handleTap() {
    final changed = widget.onChanged;
    if (changed == null) return;
    // Optimistically flip for instant animation.
    if (widget.optimistic) setState(() => _localValue = !_localValue);
    changed();
  }

  @override
  Widget build(BuildContext context) {
    final value = widget.optimistic ? _localValue : widget.value;
    final enabled = widget.onChanged != null;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 250);
    return Semantics(
      enabled: enabled,
      toggled: value,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: enabled ? _handleTap : null,
          customBorder: const StadiumBorder(),
          child: SizedBox.square(
            dimension: 48,
            child: Center(
              child: AnimatedContainer(
                duration: duration,
                curve: Curves.easeInOut,
                width: 48,
                height: 28,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(15),
                  color: value
                      ? AppTheme.colorsOf(context).primary.withValues(alpha: 0.15)
                      : AppTheme.colorsOf(context).onSurfaceVariant.withValues(alpha: 0.05),
                  border: Border.all(
                    color: value
                        ? AppTheme.colorsOf(context).primary.withValues(alpha: 0.5)
                        : AppTheme.colorsOf(context).onSurfaceVariant.withValues(alpha: 0.15),
                    width: 1.5,
                  ),
                ),
                child: AnimatedAlign(
                  duration: duration,
                  curve: Curves.easeInOut,
                  alignment:
                      value ? Alignment.centerRight : Alignment.centerLeft,
                  child: AnimatedContainer(
                    duration: duration,
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      color: value
                          ? AppTheme.colorsOf(context).primary
                              .withValues(alpha: enabled ? 1 : 0.5)
                          : AppTheme.colorsOf(context).onSurfaceVariant
                              .withValues(alpha: enabled ? 0.4 : 0.25),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
