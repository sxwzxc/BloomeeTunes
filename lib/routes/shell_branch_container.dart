import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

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
class ShellBranchContainer extends StatelessWidget {
  const ShellBranchContainer({
    super.key,
    required this.navigationShell,
    required this.children,
  });

  final StatefulNavigationShell navigationShell;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final currentIndex = navigationShell.currentIndex;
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

        return IndexedStack(
          index: currentIndex,
          children: [
            for (var i = 0; i < children.length; i++)
              // Keep the wrapper structure identical for every branch so
              // switching tabs never remounts a branch Navigator.
              Offstage(
                offstage: i != currentIndex,
                child: TickerMode(
                  enabled: i == currentIndex,
                  child: MediaQuery(
                    data: i == currentIndex ? activeData : noInsets,
                    child: children[i],
                  ),
                ),
              ),
          ],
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

    final supportsSwipe = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.android);
    if (!supportsSwipe) return branches;

    final router = GoRouter.of(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final leftEdge = math.max(
        24.0,
        math.max(
            mediaQuery.systemGestureInsets.left, mediaQuery.viewPadding.left));
    final rightEdge = math.max(
        24.0,
        math.max(mediaQuery.systemGestureInsets.right,
            mediaQuery.viewPadding.right));
    bool canSwipe() => mediaQuery.viewInsets.bottom == 0 && !router.canPop();

    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      excludeFromSemantics: true,
      gestures: {
        _TabSwipeRecognizer:
            GestureRecognizerFactoryWithHandlers<_TabSwipeRecognizer>(
          _TabSwipeRecognizer.new,
          (recognizer) {
            // Leave platform back gestures and nested routes out of the arena.
            recognizer.canStart = (position) =>
                canSwipe() &&
                position.dx >= leftEdge &&
                position.dx < mediaQuery.size.width - rightEdge;
            recognizer.onSwipe = (dx) {
              if (!canSwipe()) return;
              final forward = rtl ? dx > 0 : dx < 0;
              final next = currentIndex + (forward ? 1 : -1);
              if (next >= 0 && next < children.length) {
                navigationShell.goBranch(next);
              }
            };
          },
        ),
      },
      child: branches,
    );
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

class _TabSwipeRecognizer extends HorizontalDragGestureRecognizer {
  _TabSwipeRecognizer()
      : super(supportedDevices: const {PointerDeviceKind.touch}) {
    dragStartBehavior = DragStartBehavior.down;
    onStart = (details) => _start = details.globalPosition;
    onEnd = (details) {
      final delta = details.globalPosition - _start;
      if (delta.dx.abs() >= 56 && delta.dx.abs() > delta.dy.abs() * 1.35) {
        onSwipe(delta.dx);
      }
    };
  }

  Offset _start = Offset.zero;
  late bool Function(Offset position) canStart;
  late ValueChanged<double> onSwipe;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      super.isPointerAllowed(event) && canStart(event.position);
}
