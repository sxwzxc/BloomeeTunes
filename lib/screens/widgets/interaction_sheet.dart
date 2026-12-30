import 'dart:async';

import 'package:flutter/material.dart';

import 'interaction_motion.dart';
import 'panel_scroll_handoff.dart';
import 'window_frame.dart';

/// An opt-in replacement for dismissible action sheets, not for dialogs or
/// protected progress and editing flows. The Navigator still owns the modal.
Future<T?> showInteractionSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool useSafeArea = false,
  bool useRootNavigator = false,
  bool isDismissible = true,
  bool enableDrag = true,
  bool? showDragHandle,
  BoxConstraints? constraints,
  Color? backgroundColor,
  double? elevation,
  Color? barrierColor,
  AnimationStyle? sheetAnimationStyle,
}) {
  final releaseImmersiveCaption = WindowFrame.retainImmersiveCaptionForModal();
  if (!mobileMotionPlatform || !enableDrag) {
    return showModalBottomSheet<T>(
            context: context,
            builder: builder,
            isScrollControlled: isScrollControlled,
            useSafeArea: useSafeArea,
            useRootNavigator: useRootNavigator,
            isDismissible: isDismissible,
            enableDrag: enableDrag,
            showDragHandle: showDragHandle,
            constraints: constraints,
            backgroundColor: backgroundColor,
            elevation: elevation,
            barrierColor: barrierColor,
            sheetAnimationStyle: sheetAnimationStyle)
        .whenComplete(
      releaseImmersiveCaption,
    );
  }
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  final originRoute = ModalRoute.of(context);
  final originFocus = FocusManager.instance.primaryFocus;
  final material = MaterialLocalizations.of(context);
  final theme = Theme.of(context).bottomSheetTheme;
  late final _InteractionSheetRoute<T> route;
  route = _InteractionSheetRoute<T>(
    builder: (context) => _SheetDragSurface(
        route: route,
        handle: showDragHandle ?? theme.showDragHandle ?? false,
        builder: builder),
    isScrollControlled: isScrollControlled,
    useSafeArea: useSafeArea,
    isDismissible: isDismissible,
    constraints: constraints,
    backgroundColor: backgroundColor,
    elevation: elevation,
    barrierLabel: material.scrimLabel,
    barrierOnTapHint: material.scrimOnTapHint(material.bottomSheetLabel),
    modalBarrierColor: barrierColor ?? theme.modalBarrierColor,
    capturedThemes:
        InheritedTheme.capture(from: context, to: navigator.context),
    sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : sheetAnimationStyle,
  );
  final selected = navigator.push(route);
  unawaited(route.completed.whenComplete(releaseImmersiveCaption));
  unawaited(route.completed.then((_) {
    if (originRoute?.isCurrent == false || !navigator.mounted) return;
    final current = FocusManager.instance.primaryFocus?.context;
    // A route normally restores its own FocusScope. Do not replace a valid
    // restoration or reach through another sheet into a covered route.
    if (current != null &&
        current.mounted &&
        ModalRoute.of(current) == originRoute) return;
    final original = originFocus?.context;
    if (original != null &&
        original.mounted &&
        ModalRoute.of(original) == originRoute &&
        originFocus!.canRequestFocus &&
        originRoute?.navigator == navigator) {
      originFocus.requestFocus();
    }
  }));
  return selected;
}

class SheetHeaderArrival extends StatelessWidget {
  const SheetHeaderArrival({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    if (route is! ModalBottomSheetRoute ||
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.highContrastOf(context)) return child;
    return FadeTransition(
        opacity: Tween(begin: .76, end: 1.0).animate(route.animation!),
        child: child);
  }
}

/// The button keeps its hit target and semantics; only its glyph is emphasized.
class SheetTrigger extends StatefulWidget {
  const SheetTrigger(
      {super.key,
      required this.activate,
      required this.glyph,
      required this.builder});
  final VoidCallback? activate;
  final Widget glyph;
  final Widget Function(VoidCallback?, Widget) builder;

  @override
  State<SheetTrigger> createState() => _SheetTriggerState();
}

class _SheetTriggerState extends State<SheetTrigger>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 175));
  late final _scale = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.12), weight: 35),
    TweenSequenceItem(
        tween: Tween(begin: 1.12, end: 1.0)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 65),
  ]).animate(_pulse);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return widget.builder(
        widget.activate == null
            ? null
            : () {
                if (!reduced) _pulse.forward(from: 0);
                widget.activate?.call();
              },
        reduced
            ? widget.glyph
            : ScaleTransition(scale: _scale, child: widget.glyph));
  }
}

bool? interactionSheetPrimary(BuildContext context) =>
    ModalRoute.of(context) is _InteractionSheetRoute<dynamic> ? true : null;

ScrollPhysics interactionSheetPhysics(
  BuildContext context, {
  ScrollPhysics fallback = const BouncingScrollPhysics(),
}) =>
    interactionSheetPrimary(context) == true
        ? const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics())
        : fallback;

class _InteractionSheetRoute<T> extends ModalBottomSheetRoute<T> {
  _InteractionSheetRoute(
      {required super.builder,
      required super.isScrollControlled,
      super.useSafeArea,
      super.isDismissible,
      super.constraints,
      super.backgroundColor,
      super.elevation,
      super.barrierLabel,
      super.barrierOnTapHint,
      super.modalBarrierColor,
      super.capturedThemes,
      super.sheetAnimationStyle})
      : super(enableDrag: false, showDragHandle: false);

  late final MotionPosition _position;
  bool _preview = false;
  bool _committing = false;
  double _height = 0;
  MotionDrag? Function()? _takeover;

  @override
  void install() {
    super.install();
    _position = MotionPosition(navigator!);
  }

  MotionDrag? start(BuildContext context) {
    if (!isCurrent ||
        animation?.isCompleted != true ||
        super.popDisposition != RoutePopDisposition.pop ||
        MediaQuery.viewInsetsOf(context).bottom > 0) return null;
    final height = context.size?.height ?? 0;
    if (height <= 0) return null;
    _height = height;
    _preview = true;
    _takeover = () => start(context);
    return _position.drag(
        source: 0,
        target: _height,
        direction: 1,
        rule: MotionRule.panel,
        reduced: MediaQuery.disableAnimationsOf(context),
        restored: cancelPreview,
        valid: () =>
            isCurrent && super.popDisposition == RoutePopDisposition.pop,
        commit: () {
          _committing = true;
          navigator!.pop<T>();
        });
  }

  void cancelPreview() {
    if (!_preview || _committing) return;
    _preview = false;
    _takeover = null;
    _position.reset(0);
  }

  @override
  RoutePopDisposition get popDisposition => _preview && !_committing
      ? RoutePopDisposition.doNotPop
      : super.popDisposition;

  @override
  void onPopInvokedWithResult(bool didPop, T? result) {
    if (!didPop && _preview && !_committing) {
      cancelPreview();
      return;
    }
    super.onPopInvokedWithResult(didPop, result);
  }

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    super.didChangeNext(nextRoute);
    if (nextRoute != null) cancelPreview();
  }

  @override
  bool didPop(T? result) {
    if (_committing) controller?.reverseDuration = Duration.zero;
    return super.didPop(result);
  }

  @override
  Widget buildModalBarrier() => ListenableBuilder(
        listenable: Listenable.merge([_position, animation]),
        builder: (context, _) => ModalBarrier(
          color: barrierColor.withValues(
              alpha: barrierColor.a *
                  barrierCurve.transform(animation?.value ?? 0) *
                  (_height <= 0
                      ? 1
                      : 1 - (_position.value / _height).clamp(0.0, 1.0))),
          dismissible: barrierDismissible,
          semanticsLabel: barrierLabel,
          semanticsOnTapHint: barrierOnTapHint,
          barrierSemanticsDismissible: semanticsDismissible,
        ),
      );

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation, Widget child) =>
      ClipRect(
        child: ListenableBuilder(
          listenable: _position,
          child: child,
          builder: (context, child) => Stack(fit: StackFit.expand, children: [
            Transform.translate(
                offset: Offset(0, _position.value), child: child),
            if (_preview && !_committing)
              Positioned.fill(
                  child: MotionRegion(
                vertical: true,
                axisOnHold: Axis.vertical,
                hold: () => _position.settling ? _takeover?.call() : null,
                start: (_, __) => null,
                behavior: HitTestBehavior.opaque,
                child: const SizedBox.expand(),
              )),
          ]),
        ),
      );

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }
}

class _SheetDragSurface extends StatefulWidget {
  const _SheetDragSurface(
      {required this.route, required this.handle, required this.builder});
  final _InteractionSheetRoute<dynamic> route;
  final bool handle;
  final WidgetBuilder builder;

  @override
  State<_SheetDragSurface> createState() => _SheetDragSurfaceState();
}

class _SheetDragSurfaceState extends State<_SheetDragSurface> {
  late final AppLifecycleListener _lifecycle;
  late final PanelScrollController _scroll;
  Size? _window;
  double? _keyboard;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onInactive: widget.route.cancelPreview);
    _scroll = PanelScrollController(
      startPanelDrag: () => widget.route.start(context),
      panelOffset: () => widget.route._position.value,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final window = MediaQuery.sizeOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    if (_window != null && (_window != window || _keyboard != keyboard)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.route.cancelPreview();
      });
    }
    _window = window;
    _keyboard = keyboard;
  }

  @override
  Widget build(BuildContext context) => MotionRegion(
        vertical: true,
        direction: (_, delta) => delta > 0,
        start: (_, __) => widget.route.start(context),
        behavior: HitTestBehavior.translucent,
        child: PrimaryScrollController(
            controller: _scroll,
            child: Builder(
              builder: (context) {
                final content = widget.builder(context);
                if (!widget.handle) return content;
                return Column(mainAxisSize: MainAxisSize.min, children: [
                  Semantics(
                    button: true,
                    label: MaterialLocalizations.of(context).closeButtonTooltip,
                    child: InkWell(
                      onTap: () => Navigator.of(context).maybePop(),
                      child: SizedBox(
                          height: 48,
                          width: double.infinity,
                          child: Center(
                            child: Container(
                                width: 32,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant
                                      .withValues(alpha: .4),
                                  borderRadius: BorderRadius.circular(2),
                                )),
                          )),
                    ),
                  ),
                  Flexible(child: content),
                ]);
              },
            )),
      );

  @override
  void dispose() {
    _scroll.dispose();
    _lifecycle.dispose();
    super.dispose();
  }
}
