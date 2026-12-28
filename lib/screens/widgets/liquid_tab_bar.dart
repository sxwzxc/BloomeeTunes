import 'dart:math' as math;

import 'package:Bloomee/core/theme/astertune_theme.dart';
import 'package:Bloomee/screens/widgets/astertune_surface.dart';
import 'package:Bloomee/screens/widgets/liquid_glass.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

typedef LiquidTabDestination = ({
  String title,
  IconData icon,
  IconData selectedIcon
});

/// Full-width frosted navigation with the same selection treatment on every OS.
class LiquidTabBar extends StatelessWidget {
  const LiquidTabBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    required this.enabled,
    this.blur = true,
    this.previewIndex,
  });

  final List<LiquidTabDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool enabled;
  final bool blur;
  final ValueListenable<double?>? previewIndex;

  @override
  Widget build(BuildContext context) {
    if (destinations.isEmpty) return const SizedBox.shrink();
    final theme = AsterTuneTheme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    const labelStyle = TextStyle(
      fontFamily: 'Gilroy',
      fontSize: 12,
      fontWeight: FontWeight.w700,
      height: 1.16,
    );

    final nativeIosGlass = LiquidGlassSurface.useNativeIosGlass &&
        !MediaQuery.highContrastOf(context);
    final lightweight = !blur &&
        !nativeIosGlass &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android;
    final content = SafeArea(
      top: false,
      child: Align(
        heightFactor: 1,
        child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 580),
              child: LayoutBuilder(builder: (context, constraints) {
                // Give every destination the tallest label slot so selecting a
                // tab or switching language never moves neighboring controls.
                final painter = TextPainter(
                  textDirection: direction,
                  textScaler: scaler,
                  maxLines: 2,
                  ellipsis: '\u2026',
                );
                final labelWidth = math.max(
                    1.0, constraints.maxWidth / destinations.length - 12);
                var labelHeight = 0.0;
                for (final item in destinations) {
                  painter.text = TextSpan(text: item.title, style: labelStyle);
                  painter.layout(maxWidth: labelWidth);
                  labelHeight = math.max(labelHeight, painter.height);
                }
                painter.dispose();
                final height =
                    math.max(52.0, labelHeight + _TabButton.chromeHeight);
                Widget tabRow({required bool showIndicator}) => Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, item) in destinations.indexed)
                        Expanded(
                          child: _TabButton(
                            item: item,
                            selected: selectedIndex == i,
                            showIndicator: showIndicator,
                            labelHeight: labelHeight,
                            labelStyle: labelStyle,
                            onTap: enabled ? () => onSelected(i) : null,
                          ),
                        ),
                    ],
                  );
                final restingRow = tabRow(showIndicator: true);
                final movingRow = previewIndex == null
                    ? restingRow : tabRow(showIndicator: false);
                Widget buttons(double? progress) {
                  final moving = progress != null && progress != selectedIndex;
                  final current = progress ?? selectedIndex.toDouble();
                  final count = destinations.length;
                  final index = direction == TextDirection.rtl
                      ? count - 1 - current
                      : current;
                  final slot = constraints.maxWidth / count;
                  final selectionWidth =
                      theme.isDark ? 46.0 : _TabButton._dotSize;
                  return Stack(fit: StackFit.expand, children: [
                    if (moving)
                      Positioned(
                        left: (index + .5) * slot - selectionWidth / 2,
                        top: theme.isDark
                            ? (height -
                                    labelHeight -
                                    _TabButton.chromeHeight +
                                    6) /
                                2
                            : null,
                        bottom: theme.isDark
                            ? null
                            : (height -
                                    labelHeight -
                                    _TabButton.chromeHeight +
                                    6) /
                                2,
                        width: selectionWidth,
                        height: theme.isDark
                            ? _TabButton._iconSlotHeight
                            : _TabButton._dotSize,
                        child: IgnorePointer(
                            child: DecoratedBox(
                          key: const ValueKey('navigation-preview-indicator'),
                          decoration: BoxDecoration(
                            color: theme.isDark
                                ? theme.selectionFill
                                : theme.colors.primary,
                            border: theme.isDark
                                ? Border.all(
                                    color: theme.selectionEdge, width: .8)
                                : null,
                            borderRadius:
                                BorderRadius.circular(theme.isDark ? 13 : 2),
                          ),
                        )),
                      ),
                    moving ? movingRow : restingRow,
                  ]);
                }

                return SizedBox(
                  height: height,
                  child: previewIndex == null
                      ? buttons(null)
                      : ValueListenableBuilder<double?>(
                          valueListenable: previewIndex!,
                          builder: (context, progress, _) => buttons(progress)),
                );
              }),
            ),
          ),
        );
    final panel = nativeIosGlass
        ? LiquidGlassSurface(
            borderRadius: 0,
            blurSigma: theme.navigation.sigma,
            fallbackBlurSigma: theme.navigation.sigma,
            tintColor: Colors.transparent,
            iosStyle: LiquidGlassIosStyle.regular,
            enabled: PlayerViewActivity.isActive(context),
            repaintBoundary: false,
            child: content,
          )
        : AsterTuneGlassPanel(
            glass: theme.navigation,
            topEdgeOnly: true,
            blur: blur,
            lightweight: lightweight,
            child: content,
          );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
        systemNavigationBarIconBrightness:
            theme.isDark ? Brightness.light : Brightness.dark,
      ),
      child: panel,
    );
  }
}

class _TabButton extends StatelessWidget {
  static const _iconSlotHeight = 24.0;
  static const _gap = 2.0;
  static const _dotSize = 4.0;
  static const chromeHeight = _iconSlotHeight + 2 * _gap + _dotSize + 6;

  const _TabButton({
    required this.item,
    required this.selected,
    required this.showIndicator,
    required this.labelHeight,
    required this.labelStyle,
    required this.onTap,
  });

  final LiquidTabDestination item;
  final bool selected;
  final bool showIndicator;
  final double labelHeight;
  final TextStyle labelStyle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = AsterTuneTheme.of(context);
    final colors = theme.colors;
    final darkSelection = theme.isDark && selected;
    final foreground = !selected
        ? theme.navigationIdle
        : theme.isDark
            ? colors.primary
            : colors.onSurface;
    final highContrast = MediaQuery.highContrastOf(context);
    return Tooltip(
      message: item.title,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        selected: selected,
        enabled: onTap != null,
        child: TextButton(
          onPressed: onTap,
          style: ButtonStyle(
            padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 6)),
            minimumSize: const WidgetStatePropertyAll(Size.square(48)),
            shape: const WidgetStatePropertyAll(
              RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(10))),
            ),
            side: WidgetStateProperty.resolveWith((states) =>
                states.contains(WidgetState.focused)
                    ? BorderSide(color: colors.primary, width: 2)
                    : BorderSide.none),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedContainer(
                duration:
                    !showIndicator || MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 160),
                height: _iconSlotHeight,
                width: 46,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(13),
                  gradient: darkSelection && showIndicator && !highContrast
                      ? LinearGradient(colors: [
                          for (final color in theme.accent.colors)
                            color.withValues(alpha: .14),
                        ])
                      : null,
                  border: darkSelection && showIndicator
                      ? Border.all(color: theme.selectionEdge, width: .8)
                      : null,
                ),
                child: Center(
                  child: Icon(
                    selected ? item.selectedIcon : item.icon,
                    size: 22,
                    color: foreground,
                    shadows: darkSelection && !highContrast
                        ? [
                            Shadow(
                              color: theme.accentGlow.color,
                              blurRadius: theme.accentGlow.blurRadius / 2,
                            ),
                          ]
                        : null,
                  ),
                ),
              ),
              const SizedBox(height: _gap),
              SizedBox(
                height: labelHeight,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Text(
                    item.title,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: labelStyle.copyWith(
                      color:
                          selected ? theme.navigationSelectedLabel : foreground,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: _gap),
              SizedBox.square(
                dimension: _dotSize,
                child: selected && showIndicator && !theme.isDark
                    ? DecoratedBox(
                        key: const ValueKey('navigation-selection-dot'),
                        decoration: BoxDecoration(
                          color: colors.primary,
                          shape: BoxShape.circle,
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
