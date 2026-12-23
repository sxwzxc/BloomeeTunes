import 'dart:async';
import 'dart:math' as math;

import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/widgets/liquid_glass.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

typedef LiquidTabDestination = ({String title, IconData icon, String symbol});

class LiquidTabBar extends StatelessWidget {
  const LiquidTabBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    required this.enabled,
  });

  static const iosViewType = 'ls.bloomee/liquid_tab_bar';

  final List<LiquidTabDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colorsOf(context);
    if (LiquidGlassSurface.useNativeIosGlass) {
      return _IosLiquidTabBar(
        destinations: destinations,
        index: selectedIndex,
        colors: colors,
        direction: Directionality.of(context),
        enabled: enabled,
        onSelected: onSelected,
      );
    }

    final light = colors.brightness == Brightness.light;
    final direction = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final labelStyle = AppTheme.secondoryTextStyleMedium.copyWith(
      fontSize: 12,
      height: 1.15,
    );
    return LiquidGlassSurface(
      borderRadius: 32,
      bezelWidth: 18,
      grouped: true,
      enabled: enabled,
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: LayoutBuilder(builder: (context, constraints) {
          final cellWidth = constraints.maxWidth / destinations.length;
          final painter = TextPainter(
            textDirection: direction,
            textScaler: textScaler,
            maxLines: 2,
            ellipsis: '\u2026',
          );
          var labelHeight = 0.0;
          for (final destination in destinations) {
            painter.text = TextSpan(text: destination.title, style: labelStyle);
            painter.layout(maxWidth: math.max(1.0, cellWidth - 12));
            labelHeight = math.max(labelHeight, painter.height);
          }
          painter.dispose();
          final height = math.max(52.0, labelHeight + 20 + 4 + 12);

          return SizedBox(
            height: height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                IgnorePointer(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(end: selectedIndex.toDouble()),
                    duration: reducedMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 280),
                    curve: Curves.easeOutCubic,
                    builder: (context, position, child) {
                      final travel = math.sin(math.pi * position).abs();
                      return Align(
                        alignment: AlignmentDirectional(
                            2 * position / (destinations.length - 1) - 1, 0),
                        child: Transform.scale(
                          scaleX: 1 + .075 * travel,
                          scaleY: 1 - .045 * travel,
                          child: child,
                        ),
                      );
                    },
                    child: SizedBox(
                      width: cellWidth,
                      height: height,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: DecoratedBox(
                          key: const ValueKey('glass-tab-selection'),
                          decoration: ShapeDecoration(
                            shape: StadiumBorder(
                              side: BorderSide(
                                width: .8,
                                color: colors.onSurface
                                    .withValues(alpha: light ? .16 : .22),
                              ),
                            ),
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                Colors.white
                                    .withValues(alpha: light ? .68 : .18),
                                colors.primary
                                    .withValues(alpha: light ? .10 : .14),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Material(
                  type: MaterialType.transparency,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < destinations.length; i++)
                        Expanded(
                          child: Tooltip(
                            message: destinations[i].title,
                            excludeFromSemantics: true,
                            child: Semantics(
                              button: true,
                              selected: selectedIndex == i,
                              child: InkWell(
                                customBorder: const StadiumBorder(),
                                onTap: enabled ? () => onSelected(i) : null,
                                child: Padding(
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 6),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(destinations[i].icon,
                                          size: 20,
                                          color: selectedIndex == i
                                              ? colors.primary
                                              : colors.onSurfaceVariant),
                                      const SizedBox(height: 4),
                                      Text(
                                        destinations[i].title,
                                        textAlign: TextAlign.center,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: labelStyle.copyWith(
                                          color: selectedIndex == i
                                              ? colors.primary
                                              : colors.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }),
      ),
    );
  }
}

class _IosLiquidTabBar extends StatefulWidget {
  const _IosLiquidTabBar({
    required this.destinations,
    required this.index,
    required this.colors,
    required this.direction,
    required this.enabled,
    required this.onSelected,
  });

  final List<LiquidTabDestination> destinations;
  final int index;
  final ColorScheme colors;
  final TextDirection direction;
  final bool enabled;
  final ValueChanged<int> onSelected;

  @override
  State<_IosLiquidTabBar> createState() => _IosLiquidTabBarState();
}

class _IosLiquidTabBarState extends State<_IosLiquidTabBar> {
  MethodChannel? _channel;

  Map<String, Object> _configuration() => {
        'index': widget.index,
        'labels': [for (final item in widget.destinations) item.title],
        'symbols': [for (final item in widget.destinations) item.symbol],
        'dark': widget.colors.brightness == Brightness.dark,
        'accent': widget.colors.primary.toARGB32(),
        'rtl': widget.direction == TextDirection.rtl,
      };

  void _onCreated(int id) {
    if (!mounted) return;
    final channel = MethodChannel('${LiquidTabBar.iosViewType}_$id');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (call.method != 'select') throw MissingPluginException(call.method);
      final index = call.arguments;
      if (mounted &&
          widget.enabled &&
          index is int &&
          index >= 0 &&
          index < widget.destinations.length) {
        widget.onSelected(index);
      }
    });
    _sync();
  }

  void _sync() =>
      unawaited(_channel?.invokeMethod<void>('update', _configuration()));

  @override
  void didUpdateWidget(covariant _IosLiquidTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index ||
        oldWidget.direction != widget.direction ||
        oldWidget.colors.brightness != widget.colors.brightness ||
        oldWidget.colors.primary != widget.colors.primary ||
        !listEquals(oldWidget.destinations, widget.destinations)) {
      _sync();
    }
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        // Let the native controller lay out the bar and its bottom safe area.
        height: 64 + MediaQuery.viewPaddingOf(context).bottom,
        child: Offstage(
          offstage: !widget.enabled,
          child: UiKitView(
            viewType: LiquidTabBar.iosViewType,
            gestureBlockingPolicy:
                UiKitViewGestureBlockingPolicy.doNotBlockGesture,
            layoutDirection: widget.direction,
            creationParams: _configuration(),
            creationParamsCodec: const StandardMessageCodec(),
            onPlatformViewCreated: _onCreated,
          ),
        ),
      );
}
