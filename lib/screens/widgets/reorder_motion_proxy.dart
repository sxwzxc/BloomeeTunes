import 'package:flutter/material.dart';

/// Flutter owns insertion, autoscroll and the commit. This only styles the
/// lifted item and keeps its measured extent and semantics unchanged.
Widget reorderMotionProxy(
        Widget child, int index, Animation<double> animation) =>
    AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (context, child) {
          final theme = Theme.of(context).colorScheme;
          if (MediaQuery.disableAnimationsOf(context)) {
            return DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                    border: Border(
                        top: BorderSide(color: theme.primary, width: 2))),
                child: child);
          }
          final lift = Curves.easeOutCubic.transform(animation.value);
          return Material(
              elevation: 8 * lift,
              color: Color.lerp(
                  theme.surface, theme.surfaceContainerHighest, lift),
              borderRadius: BorderRadius.circular(8),
              clipBehavior: Clip.antiAlias,
              child: child);
        });
