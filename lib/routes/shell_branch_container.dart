import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../screens/widgets/interaction_motion.dart';
import '../screens/widgets/player_view_activity.dart';

class TabMotionController {
  final indicator = ValueNotifier<double?>(null);
  bool Function()? cancelPreview;
}

class TabMotionScope extends InheritedWidget {
  const TabMotionScope(
      {super.key,
      required this.controller,
      required this.enabled,
      required super.child});
  final TabMotionController controller;
  final bool enabled;

  static TabMotionScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TabMotionScope>();

  @override
  bool updateShouldNotify(TabMotionScope oldWidget) =>
      enabled != oldWidget.enabled;
}

/// Container for the [StatefulShellRoute] branch navigators.
///
/// Same structure as go_router's default IndexedStack container, plus
/// keyboard-inset handling so that typing doesn't stutter:
///
/// * Inactive branches get a frozen [MediaQuery] without view insets. They
///   don't rebuild or relayout while the keyboard animates.
/// * The active branch gets only the part of the keyboard inset that isn't
///   already covered by the shell's bottom bar (mini player + nav bar), so
///   its own Scaffold resizes exactly once, by the right amount.
class ShellBranchContainer extends StatefulWidget {
  const ShellBranchContainer({
    super.key,
    required this.navigationShell,
    required this.children,
  });

  final StatefulNavigationShell navigationShell;
  final List<Widget> children;

  @override
  State<ShellBranchContainer> createState() => _ShellBranchContainerState();
}

class _ShellBranchContainerState extends State<ShellBranchContainer>
    with SingleTickerProviderStateMixin {
  late final MotionPosition _position;
  late final AppLifecycleListener _lifecycle;
  TabMotionController? _controller;
  Size? _window;
  int? _neighbor;
  int? _source;
  double _width = 0;
  double _sign = 1;
  int _epoch = 0;

  int get currentIndex => widget.navigationShell.currentIndex;

  @override
  void initState() {
    super.initState();
    _position = MotionPosition(this)..addListener(_updateIndicator);
    _lifecycle = AppLifecycleListener(onInactive: _cancelPreview);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = TabMotionScope.of(context)?.controller;
    if (_controller != controller) {
      _controller?.cancelPreview = null;
      _controller = controller;
      _controller?.cancelPreview = _cancelPreview;
    }
    final window = MediaQuery.sizeOf(context);
    if ((_window != null && _window != window) || !_available())
      _cancelAfterBuild();
    _window = window;
  }

  @override
  void didUpdateWidget(covariant ShellBranchContainer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (currentIndex != oldWidget.navigationShell.currentIndex)
      _cancelAfterBuild();
  }

  void _cancelAfterBuild() {
    if (_source == null) return;
    final epoch = ++_epoch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && epoch == _epoch) _cancelPreview();
    });
  }

  bool _available() =>
      mobileMotionPlatform &&
      (TabMotionScope.of(context)?.enabled ?? true) &&
      PlayerViewActivity.isActive(context) &&
      TickerMode.valuesOf(context).enabled &&
      MediaQuery.viewInsetsOf(context).bottom == 0 &&
      ModalRoute.isCurrentOf(context) != false &&
      !GoRouter.of(context).canPop();

  void _updateIndicator() {
    final source = _source, neighbor = _neighbor;
    _controller?.indicator.value =
        source == null || neighbor == null || _width == 0
            ? null
            : source +
                (neighbor - source) *
                    (_position.value.abs() / _width).clamp(0.0, 1.0);
  }

  bool _cancelPreview() {
    if (_source == null) return false;
    _epoch++;
    setState(() => _source = _neighbor = null);
    _position.reset(0);
    return true;
  }

  MotionDrag? _begin(double delta, double width) {
    if (!_available() ||
        width <= 0 ||
        (_source != null && _source != currentIndex)) return null;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final sign = delta.sign;
    final target = currentIndex + ((rtl ? sign > 0 : sign < 0) ? 1 : -1);
    if (_source == null) {
      _width = width;
      _sign = sign;
      setState(() {
        _source = currentIndex;
        _neighbor =
            target >= 0 && target < widget.children.length ? target : null;
      });
    }
    if (_neighbor != null) {
      final source = _source;
      final neighbor = _neighbor!;
      return _position.drag(
          source: 0,
          target: _sign * _width,
          direction: _sign,
          rule: MotionRule.tab,
          reduced: reduced,
          valid: () => mounted && _available() && currentIndex == source,
          restored: _cancelPreview,
          commit: () {
            final shell = widget.navigationShell;
            _cancelPreview();
            shell.goBranch(neighbor);
          });
    }
    final epoch = ++_epoch;
    var distance = _position.value.abs() * 4;
    _position.reset(_position.value);
    void restore() {
      if (epoch == _epoch)
        _position.settle(0, reduced: reduced, onDone: _cancelPreview);
    }

    return MotionDrag((delta) {
      if (epoch != _epoch) return;
      distance = (distance + delta * _sign).clamp(0.0, 64.0);
      _position.reset(_sign * distance / 4);
    }, (_) => restore(), restore);
  }

  @override
  void dispose() {
    _controller?.cancelPreview = null;
    _lifecycle.dispose();
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final noInsets = mediaQuery.copyWith(viewInsets: EdgeInsets.zero);

    Widget branches = LayoutBuilder(
      builder: (context, constraints) {
        // The shell body starts at the top of the screen, so whatever is
        // below it (the bottom bar) is the height the keyboard covers first.
        final coveredBelow = constraints.maxHeight.isFinite
            ? math.max(0.0, mediaQuery.size.height - constraints.maxHeight)
            : 0.0;
        final activeInsets = mediaQuery.viewInsets.copyWith(
          bottom: math.max(0.0, mediaQuery.viewInsets.bottom - coveredBelow),
        );
        // An extending footer contributes padding rather than reducing the
        // body height. The keyboard already covers that part of the footer.
        final activeData = mediaQuery.copyWith(
          viewInsets: activeInsets,
          padding: mediaQuery.padding.copyWith(
            bottom:
                math.max(0.0, mediaQuery.padding.bottom - activeInsets.bottom),
          ),
        );

        final preview = _source == currentIndex;
        final neighbor = preview ? _neighbor : null;
        final width = constraints.maxWidth;
        final branches = Stack(
          fit: StackFit.expand,
          children: [
            for (var i = 0; i < widget.children.length; i++)
              // Keep the wrapper structure identical for every branch so
              // switching tabs never remounts a branch Navigator.
              Offstage(
                offstage: i != currentIndex && i != neighbor,
                child: ListenableBuilder(
                    listenable: _position,
                    builder: (context, child) => Transform.translate(
                        offset: Offset(
                            !preview
                                ? 0
                                : i == currentIndex
                                    ? _position.value
                                    : i == neighbor
                                        ? _position.value - _sign * _width
                                        : 0,
                            0),
                        child: child),
                    child: ExcludeSemantics(
                        excluding: i != currentIndex,
                        child: ExcludeFocus(
                            excluding: i != currentIndex,
                            child: IgnorePointer(
                                ignoring: i != currentIndex,
                                child: TickerMode(
                                  enabled: i == currentIndex,
                                  child: MediaQuery(
                                    data: i == currentIndex
                                        ? activeData
                                        : noInsets,
                                    child:
                                        Stack(fit: StackFit.expand, children: [
                                      if (i == neighbor &&
                                          widget
                                                  .navigationShell
                                                  .route
                                                  .branches[i]
                                                  .navigatorKey
                                                  .currentState ==
                                              null)
                                        const _BranchPlaceholder(),
                                      widget.children[i],
                                    ]),
                                  ),
                                ))))),
              ),
            if (preview)
              Positioned.fill(
                  child: MotionRegion(
                horizontal: true,
                axisOnHold: Axis.horizontal,
                hold: () => _position.settling ? _begin(_sign, width) : null,
                start: (_, __) => null,
                behavior: HitTestBehavior.opaque,
                child: const SizedBox.expand(),
              )),
          ],
        );
        return ColoredBox(
          color: Theme.of(context).colorScheme.surface,
          child: ClipRect(
              child: MotionRegion(
            enabled: mobileMotionPlatform &&
                (TabMotionScope.of(context)?.enabled ?? true),
            horizontal: true,
            canStart: () => _source == null && _available(),
            behavior: HitTestBehavior.translucent,
            start: (_, delta) => _begin(delta, width),
            child: branches,
          )),
        );
      },
    );

    final theme = Theme.of(context);
    if (!kIsWeb && theme.platform == TargetPlatform.android) {
      branches = Theme(
        data: theme.copyWith(
          pageTransitionsTheme: const PageTransitionsTheme(builders: {
            TargetPlatform.android: _ShellPredictiveBackTransitions(),
          }),
        ),
        child: branches,
      );
    }

    return branches;
  }
}

class _ShellPredictiveBackTransitions
    extends PredictiveBackPageTransitionsBuilder {
  const _ShellPredictiveBackTransitions();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // A branch route is still current in its own Navigator when hidden under
    // the player or another tab. Do not let it register a predictive gesture:
    // the unclaimed commit reaches the shell's normal back handler instead.
    if (!TickerMode.valuesOf(context).enabled) {
      return const FadeForwardsPageTransitionsBuilder().buildTransitions(
          route, context, animation, secondaryAnimation, child);
    }
    return super
        .buildTransitions(route, context, animation, secondaryAnimation, child);
  }
}

class _BranchPlaceholder extends StatelessWidget {
  const _BranchPlaceholder();
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
        color: colors.surface,
        child: SafeArea(
            child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
                width: 120,
                height: 16,
                child: ColoredBox(color: colors.surfaceContainerHighest)),
            const SizedBox(height: 20),
            for (var i = 0; i < 3; i++)
              Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: SizedBox(
                      width: double.infinity,
                      height: 42,
                      child: ColoredBox(color: colors.surfaceContainer))),
          ]),
        )));
  }
}
