import 'package:Bloomee/core/constants/route_paths.dart';
import 'package:Bloomee/screens/widgets/global_footer.dart';
import 'package:Bloomee/screens/widgets/artwork_flight.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:Bloomee/routes/shell_branch_container.dart';
import 'package:Bloomee/routes/direct_back_route.dart';
import 'package:Bloomee/screens/screen/common_views/add_to_playlist_screen.dart';
import 'package:Bloomee/screens/screen/library_screen.dart';
import 'package:Bloomee/screens/screen/library_views/playlist_screen.dart';
import 'package:Bloomee/screens/screen/home_views/setting_view.dart';
import 'package:Bloomee/screens/screen/local_music_screen.dart';

/// Canonical app router configuration.
///
/// Use [AppRouter] in new code. The [GlobalRoutes] typedef at the bottom
/// provides backward-compatible access for existing callers.
class AppRouter {
  static final globalRouterKey = GlobalKey<NavigatorState>();

  static final globalRouter = GoRouter(
    initialLocation: '/LocalMusic',
    navigatorKey: globalRouterKey,
    redirect: (context, state) {
      return switch (state.uri.pathSegments) {
        ['Explore', ...] || ['Search', ...] => '/LocalMusic',
        ['Offline', ...] ||
        ['Library', RoutePaths.importMediaFromPlatforms] ||
        ['Library', RoutePaths.importProcess] =>
          '/Library',
        _ => null,
      };
    },
    routes: [
      GoRoute(
        path: '/AddToPlaylist',
        parentNavigatorKey: globalRouterKey,
        name: RoutePaths.addToPlaylistScreen,
        pageBuilder: (context, state) => DirectBackPage<void>(
            key: state.pageKey,
            name: state.name,
            child: const AddToPlaylistScreen()),
      ),
      StatefulShellRoute(
          builder: (context, state, navigationShell) =>
              GlobalFooter(navigationShell: navigationShell),
          navigatorContainerBuilder: (context, navigationShell, children) =>
              ShellBranchContainer(
                navigationShell: navigationShell,
                children: children,
              ),
          branches: [
            StatefulShellBranch(routes: [
              GoRoute(
                name: RoutePaths.localMusicScreen,
                path: '/LocalMusic',
                builder: (context, state) => const LocalMusicScreen(),
              ),
            ]),
            StatefulShellBranch(routes: [
              GoRoute(
                  name: RoutePaths.libraryScreen,
                  path: '/Library',
                  builder: (context, state) => const LibraryScreen(),
                  routes: [
                    GoRoute(
                      name: RoutePaths.playlistView,
                      path: RoutePaths.playlistView,
                      pageBuilder: (context, state) {
                        final extra = state.extra;
                        final artwork = playlistArtworkEntryFrom(extra);
                        final initialPlaylistName = artwork?.storageKey ??
                            (extra is String ? extra : null);
                        return DirectBackPage<void>(
                            key: state.pageKey,
                            name: state.name,
                            child: SafeArea(
                              top: false,
                              left: false,
                              right: false,
                              child: PlaylistView(
                                initialPlaylistName: initialPlaylistName,
                                artworkEntry: artwork,
                              ),
                            ));
                      },
                    ),
                  ]),
            ]),
            StatefulShellBranch(routes: [
              GoRoute(
                name: RoutePaths.settingsScreen,
                path: '/Settings',
                builder: (context, state) => const SettingsView(),
              ),
            ]),
          ])
    ],
  );
}

/// Backward-compat alias for [AppRouter].
/// Prefer importing from [routes/app_router.dart] and using [AppRouter] directly.
typedef GlobalRoutes = AppRouter;
