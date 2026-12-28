import 'package:flutter/widgets.dart';

/// Visibility for continuously updating UI; audio playback is never paused.
/// Directly mounted player screens default to active, outside the overlay.
class PlayerViewActivity extends InheritedWidget {
  final bool active;

  const PlayerViewActivity({
    super.key,
    required this.active,
    required super.child,
  });

  static bool isActive(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<PlayerViewActivity>()
          ?.active ??
      true;

  static bool canUpdate(BuildContext context) =>
      isActive(context) &&
      TickerMode.valuesOf(context).enabled &&
      ModalRoute.isCurrentOf(context) != false;

  // Inactive can still be visible (e.g. system UI or another focused window).
  static bool get windowVisible => switch (WidgetsBinding.instance.lifecycleState) {
        AppLifecycleState.hidden || AppLifecycleState.paused ||
        AppLifecycleState.detached => false,
        _ => true,
      };

  @override
  bool updateShouldNotify(PlayerViewActivity oldWidget) =>
      active != oldWidget.active;
}
