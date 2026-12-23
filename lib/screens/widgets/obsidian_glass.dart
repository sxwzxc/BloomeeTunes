import 'dart:ui' as ui;

import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:flutter/material.dart';

class ObsidianGlass extends StatelessWidget {
  const ObsidianGlass({super.key, required this.child, this.compact = false});

  final Widget child;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final light = PlayerColors.of(context).light;
    final radius = BorderRadius.circular(compact ? 18 : 28);
    final sigma = compact ? 12.0 : 24.0;
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        enabled: PlayerViewActivity.isActive(context) &&
            TickerMode.valuesOf(context).enabled,
        filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            color: light ? const Color(0x75ffffff) : const Color(0x14ffffff),
            border: Border.all(
                color:
                    light ? const Color(0x241d163d) : const Color(0x1fffffff)),
          ),
          child: child,
        ),
      ),
    );
  }
}
