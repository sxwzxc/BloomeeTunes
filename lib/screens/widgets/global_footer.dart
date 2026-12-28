import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/routes/shell_branch_container.dart';
import 'package:Bloomee/screens/widgets/interaction_motion.dart';
import 'package:Bloomee/screens/widgets/player_overlay_wrapper.dart';
import 'package:Bloomee/screens/widgets/liquid_tab_bar.dart';
import 'package:Bloomee/screens/widgets/mini_player_widget.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/astertune_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:icons_plus/icons_plus.dart';

const _branchIcons = [
  MingCute.music_2_line,
  MingCute.book_5_line,
  MingCute.settings_3_line,
];

const _selectedBranchIcons = [
  MingCute.music_2_fill,
  MingCute.book_5_fill,
  MingCute.settings_3_fill,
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

class GlobalFooter extends StatefulWidget {
  const GlobalFooter({super.key, required this.navigationShell});
  final StatefulNavigationShell navigationShell;

  @override
  State<GlobalFooter> createState() => _GlobalFooterState();
}

class _GlobalFooterState extends State<GlobalFooter> {
  final _motion = TabMotionController();
  final _scrolling = ValueNotifier(false);
  StatefulNavigationShell get navigationShell => widget.navigationShell;

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification is ScrollStartNotification ||
        notification is ScrollUpdateNotification ||
        notification is OverscrollNotification) {
      if (!_scrolling.value) _scrolling.value = true;
    } else if (notification is ScrollEndNotification) {
      if (_scrolling.value) _scrolling.value = false;
    }
    return false;
  }

  @override
  void dispose() {
    _motion.indicator.dispose();
    _scrolling.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = _useBottomNav(context);

    return TabMotionScope(
        controller: _motion,
        enabled: mobileMotionPlatform,
        child: PlayerOverlayWrapper(
          child: BackButtonListener(
            // Player pages pushed onto the shell's navigator are above the
            // overlay. Branch routes (such as Settings subpages) are below it.
            onBackButtonPressed: () async {
              if (ModalRoute.isCurrentOf(context) != true) return false;
              return _dismissPlayer(context);
            },
            child: PopScope(
              canPop: false,
              onPopInvokedWithResult: (didPop, _) async {
                if (didPop) return;
                await _handleHardwareBackPress(context);
              },
              child: Focus(
                  canRequestFocus: false,
                  onKeyEvent: (_, event) {
                    if (event is KeyDownEvent &&
                        event.logicalKey == LogicalKeyboardKey.escape &&
                        ModalRoute.isCurrentOf(context) != false &&
                        (_motion.cancelPreview?.call() ?? false)) {
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: NotificationListener<ScrollNotification>(
                    onNotification: _onScrollNotification,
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
                                  child: VerticalNavBar(
                                      navigationShell: navigationShell),
                                ),
                                Expanded(
                                  child: navigationShell,
                                ),
                              ],
                            ),
                      bottomNavigationBar: ValueListenableBuilder<bool>(
                        valueListenable: _scrolling,
                        builder: (context, scrolling, _) => Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SafeArea(
                              top: false,
                              bottom: !isMobile,
                              child: MiniPlayerWidget(scrolling: scrolling),
                            ),
                            if (isMobile)
                              HorizontalNavBar(
                                navigationShell: navigationShell,
                                scrolling: scrolling,
                              ),
                          ],
                        ),
                      ),
                    ),
                  )),
            ),
          ),
        ));
  }

  bool _dismissPlayer(BuildContext context) {
    final overlayC = context.read<PlayerOverlayCubit>();
    if (overlayC.cancelPlayerPreview?.call() ?? false) return true;
    if (overlayC.cancelPlayerContentPreview?.call() ?? false) return true;
    if (_motion.cancelPreview?.call() ?? false) return true;
    if (!overlayC.state) return false;
    if (!overlayC.collapseUpNextPanel()) overlayC.hidePlayer();
    return true;
  }

  Future<void> _handleHardwareBackPress(BuildContext context) async {
    if (_dismissPlayer(context)) return;
    if (navigationShell.currentIndex != 0) {
      navigationShell.goBranch(0);
      return;
    }

    if (context.mounted) {
      await SystemNavigator.pop();
    }
  }
}

class VerticalNavBar extends StatefulWidget {
  const VerticalNavBar({super.key, required this.navigationShell});
  final StatefulNavigationShell navigationShell;

  @override
  State<VerticalNavBar> createState() => _VerticalNavBarState();
}

class _VerticalNavBarState extends State<VerticalNavBar> {
  final _railBox = GlobalKey();
  final _icons = List.generate(_branchIcons.length, (_) => GlobalKey());
  final _selectedIcons = List.generate(_branchIcons.length, (_) => GlobalKey());

  Offset? _center(int index) {
    final entry = (index == widget.navigationShell.currentIndex
            ? _selectedIcons[index]
            : _icons[index])
        .currentContext;
    final rail = _railBox.currentContext?.findRenderObject();
    final icon = entry?.findRenderObject();
    if (icon is! RenderBox ||
        rail is! RenderBox ||
        !icon.hasSize ||
        !rail.hasSize) return null;
    return rail
        .globalToLocal(icon.localToGlobal(icon.size.center(Offset.zero)));
  }

  @override
  Widget build(BuildContext context) {
    final labels = _branchLabels(AppLocalizations.of(context)!);
    final theme = AsterTuneTheme.of(context);
    final colors = theme.colors;

    final scope = TabMotionScope.of(context);
    final motion = scope?.enabled == true ? scope!.controller : null;
    final navigationShell = widget.navigationShell;
    Widget rail({required bool indicator}) => NavigationRail(
          backgroundColor: colors.surfaceContainerLow,
          useIndicator: indicator ? null : false,
          destinations: [
            for (var branch = 0; branch < labels.length; branch++)
              NavigationRailDestination(
                icon: Icon(_branchIcons[branch],
                    key: motion == null ? null : _icons[branch]),
                selectedIcon: Icon(_selectedBranchIcons[branch],
                    key: motion == null ? null : _selectedIcons[branch]),
                label: Text(labels[branch]),
              ),
          ],
          selectedIndex: navigationShell.currentIndex,
          minWidth: 70,
          onDestinationSelected: (index) {
            motion?.cancelPreview?.call();
            navigationShell.goBranch(index);
          },
          groupAlignment: 0.0,
          unselectedIconTheme: IconThemeData(color: colors.onSurfaceVariant),
          selectedIconTheme: IconThemeData(color: colors.primary),
          indicatorColor: theme.selectionFill,
          indicatorShape: StadiumBorder(
            side: BorderSide(color: theme.selectionEdge),
          ),
        );
    if (motion == null) return rail(indicator: true);
    return ValueListenableBuilder<double?>(
        valueListenable: motion.indicator,
        builder: (context, preview, _) {
          Offset? center;
          if (preview != null && preview != navigationShell.currentIndex) {
            final from = preview.floor();
            final a = _center(from), b = _center(preview.ceil());
            if (a != null && b != null)
              center = Offset.lerp(a, b, preview - from);
          }
          return Stack(key: _railBox, children: [
            rail(indicator: center == null),
            if (center != null)
              Positioned(
                left: center.dx - 28,
                top: center.dy - 16,
                width: 56,
                height: 32,
                child: IgnorePointer(
                    child: DecoratedBox(
                  key: const ValueKey('navigation-rail-preview-indicator'),
                  decoration: ShapeDecoration(
                      color: theme.selectionFill,
                      shape: StadiumBorder(
                          side: BorderSide(color: theme.selectionEdge))),
                )),
              ),
          ]);
        });
  }
}

class HorizontalNavBar extends StatelessWidget {
  const HorizontalNavBar({
    super.key,
    required this.navigationShell,
    this.scrolling = false,
  });
  final StatefulNavigationShell navigationShell;
  final bool scrolling;

  @override
  Widget build(BuildContext context) {
    final labels = _branchLabels(AppLocalizations.of(context)!);
    final motion = TabMotionScope.of(context)?.controller;
    return LiquidTabBar(
      destinations: [
        for (var index = 0; index < labels.length; index++)
          (
            title: labels[index],
            icon: _branchIcons[index],
            selectedIcon: _selectedBranchIcons[index],
          ),
      ],
      selectedIndex: navigationShell.currentIndex,
      enabled: PlayerViewActivity.isActive(context),
      blur: !scrolling && (PlayerLift.of(context)?.sourceVisible ?? true),
      previewIndex: motion?.indicator,
      onSelected: (index) {
        motion?.cancelPreview?.call();
        navigationShell.goBranch(index);
      },
    );
  }
}
