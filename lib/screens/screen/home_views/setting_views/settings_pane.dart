import 'dart:math' as math;

import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:flutter/material.dart';

/// Presentation shared by screens hosted inside the Windows settings pane.
/// Standalone routes and other platforms keep their own app bar and padding.
class SettingsPane extends InheritedWidget {
  const SettingsPane({super.key, this.onShowCategories, required super.child});

  final VoidCallback? onShowCategories;

  static SettingsPane? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsPane>();

  static PreferredSizeWidget? appBar(BuildContext context, String title,
      {List<Widget>? actions}) {
    final pane = maybeOf(context);
    if (pane == null) return null;
    final colors = AppTheme.colorsOf(context);
    final nested = ModalRoute.canPopOf(context) ?? false;
    final back = nested
        ? const BackButton()
        : pane.onShowCategories == null
            ? null
            : BackButton(onPressed: pane.onShowCategories);
    final height =
        math.max(56.0, MediaQuery.textScalerOf(context).scale(22) * 1.3 + 16);
    return AppBar(
      automaticallyImplyLeading: false,
      leading: back,
      centerTitle: false,
      titleSpacing: back == null ? 24 : 0,
      toolbarHeight: height,
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      foregroundColor: colors.onSurface,
      title: Text(title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTheme.secondoryTextStyleMedium.copyWith(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: colors.onSurface)),
      actions: actions,
    );
  }

  @override
  bool updateShouldNotify(SettingsPane oldWidget) =>
      onShowCategories != oldWidget.onShowCategories;
}
