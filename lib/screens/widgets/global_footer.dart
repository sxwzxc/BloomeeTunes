import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/screens/widgets/player_overlay_wrapper.dart';
import 'package:Bloomee/screens/widgets/liquid_glass.dart';
import 'package:Bloomee/screens/widgets/mini_player_widget.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:google_nav_bar/google_nav_bar.dart';
import 'package:icons_plus/icons_plus.dart';

const _branchIcons = [
  MingCute.music_2_fill,
  MingCute.book_5_fill,
  MingCute.settings_3_line,
];

List<String> _branchLabels(AppLocalizations l10n) => [
      l10n.navLocal,
      l10n.navLibrary,
      l10n.settingsTitle,
    ];

/// Whether to show the bottom navigation bar (true) or the side rail (false).
///
/// Follows Android/Material guidance instead of a raw width cut-off:
/// - Phones and phablets (shortest side < 600dp, the `sw600dp` qualifier)
///   always get the bottom bar, in portrait AND landscape, and regardless of
///   a large "display size"/font-scale setting or foldable cover screens.
/// - Tablets (shortest side >= 600dp) get the rail.
/// - Desktop windows have no fixed device class, so they follow width:
///   below 600dp (Material "compact") they get the bottom bar.
bool _useBottomNav(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  switch (defaultTargetPlatform) {
    case TargetPlatform.windows:
    case TargetPlatform.linux:
    case TargetPlatform.macOS:
      return size.width < 600;
    case TargetPlatform.android:
    case TargetPlatform.iOS:
    case TargetPlatform.fuchsia:
      return size.shortestSide < 600;
  }
}

class GlobalFooter extends StatelessWidget {
  const GlobalFooter({super.key, required this.navigationShell});
  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context) {
    final isMobile = _useBottomNav(context);

    return PlayerOverlayWrapper(
      child: BackButtonListener(
        // FIX H-04: Back button priority order:
        // ① Navigator routes (FullscreenLyricsView, PlayerSettings, TimerView, etc.)
        // ② UpNext panel collapse
        // ③ Player overlay hide
        // ④ GoRouter shell navigation
        // ⑤ System exit
        //
        // Previously the handler short-circuited at step ③ whenever the player
        // was visible, swallowing Navigator pops and causing sub-screens to
        // appear orphaned over a hidden/collapsed player.
        onBackButtonPressed: () async {
          final overlayC = context.read<PlayerOverlayCubit>();
          final router = GoRouter.of(context);

          // ① Navigator MUST have first priority — always.
          if (router.canPop()) {
            router.pop();
            return true;
          }

          // ② Collapse UpNext panel if expanded (player must be visible).
          if (overlayC.state && overlayC.collapseUpNextPanel()) {
            return true;
          }

          // ③ Hide the player overlay.
          if (overlayC.state) {
            overlayC.hidePlayer();
            return true;
          }

          // ④ Let PopScope handle tab/exit navigation below.
          return false;
        },
        child: PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) async {
            if (didPop) return;
            await _handleHardwareBackPress(context);
          },
          child: Scaffold(
            backgroundColor: AppTheme.colorsOf(context).surface,
            drawerScrimColor: AppTheme.colorsOf(context).surface,
            // The shell must not resize for the keyboard: its body holds every
            // tab, so each keyboard frame would relayout all of them. The
            // active tab handles insets itself (see ShellBranchContainer).
            resizeToAvoidBottomInset: false,
            extendBody: true,
            // Tabs switch instantly. A fade/scale transition here wrapped the
            // whole page in an offscreen layer for every frame of the switch,
            // which measured at 25-115ms raster frames per tab change.
            body: isMobile
                ? navigationShell
                : Row(
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: VerticalNavBar(navigationShell: navigationShell),
                      ),
                      Expanded(
                        child: navigationShell,
                      ),
                    ],
                  ),
            bottomNavigationBar: LiquidGlassGroup(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SafeArea(
                    top: false,
                    bottom: !isMobile,
                    child: const MiniPlayerWidget(),
                  ),
                  if (isMobile)
                    SafeArea(
                      top: false,
                      minimum: const EdgeInsets.only(bottom: 6),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
                        child:
                            HorizontalNavBar(navigationShell: navigationShell),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Handles PopScope back presses using the same priority order as
  /// BackButtonListener above.
  Future<void> _handleHardwareBackPress(BuildContext context) async {
    final overlayC = context.read<PlayerOverlayCubit>();
    final router = GoRouter.of(context);

    // ① Navigator routes first
    if (router.canPop()) {
      router.pop();
      return;
    }

    // ② Collapse UpNext panel
    if (overlayC.state && overlayC.collapseUpNextPanel()) return;

    // ③ Hide player
    if (overlayC.state) {
      overlayC.hidePlayer();
      return;
    }

    // ④ Navigate to home tab
    if (navigationShell.currentIndex != 0) {
      navigationShell.goBranch(0);
      return;
    }

    // ⑤ Exit app
    if (context.mounted) {
      await SystemNavigator.pop();
    }
  }
}

class VerticalNavBar extends StatelessWidget {
  const VerticalNavBar({super.key, required this.navigationShell});
  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context) {
    final labels = _branchLabels(AppLocalizations.of(context)!);

    return NavigationRail(
      backgroundColor:
          AppTheme.colorsOf(context).surface.withValues(alpha: 0.3),
      destinations: [
        for (var branch = 0; branch < labels.length; branch++)
          NavigationRailDestination(
            icon: Icon(_branchIcons[branch]),
            label: Text(labels[branch]),
          ),
      ],
      selectedIndex: navigationShell.currentIndex,
      minWidth: 70,
      onDestinationSelected: (index) => navigationShell.goBranch(index),
      groupAlignment: 0.0,
      unselectedIconTheme:
          IconThemeData(color: AppTheme.colorsOf(context).onSurfaceVariant),
      indicatorColor: AppTheme.colorsOf(context).primary,
      indicatorShape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(15)),
      ),
    );
  }
}

class HorizontalNavBar extends StatelessWidget {
  const HorizontalNavBar({super.key, required this.navigationShell});
  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colorsOf(context);
    final light = colors.brightness == Brightness.light;
    final labels = _branchLabels(AppLocalizations.of(context)!);

    return LiquidGlassSurface(
      borderRadius: 28,
      bezelWidth: 18,
      refraction: 1.2,
      dispersion: 0.8,
      blurRadius: 2.2,
      fallbackBlurSigma: 12,
      brightness: colors.brightness,
      iosStyle: LiquidGlassIosStyle.regular,
      capsule: true,
      grouped: true,
      enabled: PlayerViewActivity.isActive(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: LayoutBuilder(builder: (context, constraints) {
          final selectedIndex = navigationShell.currentIndex;
          final textStyle = Default_Theme.secondoryTextStyleMedium
              .merge(TextStyle(color: colors.primary, fontSize: 18));
          final compact = constraints.maxWidth < 420 ||
              labels.any((label) {
                final painter = TextPainter(
                  text: TextSpan(text: label, style: textStyle),
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                )..layout();
                final fits = painter.width + labels.length * 56 + 16 <=
                    constraints.maxWidth;
                painter.dispose();
                return !fits;
              });
          // Each icon keeps a 48px target. Cap the selected label at the
          // remaining space, while letting short labels keep their natural width.
          const selectedLabelEndPadding = 8.0;
          final labelWidth = (constraints.maxWidth -
                  labels.length * 48 -
                  7 -
                  selectedLabelEndPadding)
              .clamp(1.0, double.infinity);
          return GNav(
            gap: 7,
            tabBackgroundColor:
                colors.primary.withValues(alpha: light ? 0.16 : 0.24),
            color: colors.onSurfaceVariant,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            activeColor: colors.primary,
            textStyle: textStyle,
            padding: EdgeInsets.symmetric(
                horizontal: compact ? 12 : 16, vertical: 12),
            backgroundColor: Colors.transparent,
            tabs: List.generate(labels.length, (index) {
              final selected = index == selectedIndex;
              final icon = _branchIcons[index];
              return GButton(
                icon: icon,
                text: compact ? '' : labels[index],
                semanticLabel: labels[index],
                leading: compact
                    ? Tooltip(
                        message: labels[index],
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(icon,
                              size: 24,
                              color: selected
                                  ? colors.primary
                                  : colors.onSurfaceVariant),
                          if (selected) ...[
                            const SizedBox(width: 7),
                            ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: labelWidth),
                              child: Text(labels[index],
                                  style: Default_Theme.secondoryTextStyleMedium
                                      .copyWith(
                                          fontSize: 16, color: colors.primary)),
                            ),
                            const SizedBox(width: selectedLabelEndPadding),
                          ],
                        ]),
                      )
                    : null,
              );
            }),
            selectedIndex: selectedIndex,
            onTabChange: (index) => navigationShell.goBranch(index),
          );
        }),
      ),
    );
  }
}
