import 'package:flutter/widgets.dart';

import 'window_frame.dart';

/// Visibility for continuously updating UI; audio playback is never paused.
/// Directly mounted player screens default to active, outside the overlay.
class PlayerViewActivity extends InheritedWidget {
  final bool active;
  final bool visualsEnabled;

  const PlayerViewActivity({
    super.key,
    required this.active,
    this.visualsEnabled = true,
    required super.child,
  });

  static PlayerViewActivity? _of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlayerViewActivity>();

  static bool isActive(BuildContext context) => _of(context)?.active ?? true;

  static bool canUpdate(BuildContext context) =>
      isActive(context) &&
      TickerMode.valuesOf(context).enabled &&
      ModalRoute.isCurrentOf(context) != false;

  /// Whether continuously animated decoration may consume frames.
  ///
  /// This is deliberately separate from [canUpdate]: playback progress and
  /// accessibility state may still need to update while a player surface is
  /// moving into place, but the decorative backdrop and visualizer do not.
  static bool canAnimate(BuildContext context) =>
      (_of(context)?.visualsEnabled ?? true) &&
      canUpdate(context) &&
      WindowFrame.isWindowFocused;

  // Inactive can still be visible (e.g. system UI or another focused window).
  static bool get windowVisible =>
      switch (WidgetsBinding.instance.lifecycleState) {
        AppLifecycleState.hidden ||
        AppLifecycleState.paused ||
        AppLifecycleState.detached =>
          false,
        _ => true,
      };

  @override
  bool updateShouldNotify(PlayerViewActivity oldWidget) =>
      active != oldWidget.active || visualsEnabled != oldWidget.visualsEnabled;
}
