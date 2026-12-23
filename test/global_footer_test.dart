import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/routes/shell_branch_container.dart';
import 'package:Bloomee/screens/screen/home_views/setting_view.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/audio_effects_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/player_setting.dart';
import 'package:Bloomee/screens/screen/player_screen.dart';
import 'package:Bloomee/screens/widgets/global_footer.dart';
import 'package:Bloomee/screens/widgets/mini_player_widget.dart';
import 'package:Bloomee/screens/widgets/up_next_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:responsive_framework/responsive_framework.dart';

import 'support/player_test_fixture.dart';

void main() {
  for (final predictive in [false, true]) {
    final backType = predictive ? 'predictive back' : 'back button';
    testWidgets('Android $backType closes the player before covered settings',
        (tester) async {
      Future<void> finishTransition() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 650));
        await tester.pump();
      }

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 812);
      addTearDown(tester.view.reset);
      final player = TestMusicPlayer();
      player.mediaItem.add(player.mediaItem.value!.copyWith(artUri: null));
      final playerCubit = BloomeePlayerCubit(player);
      final mini = MiniPlayerCubit(playerCubit: playerCubit);
      final overlay = PlayerOverlayCubit();
      addTearDown(() async {
        await overlay.close();
        await mini.close();
        await playerCubit.close();
        await player.closeStreams();
      });
      final router = GoRouter(initialLocation: '/settings', routes: [
        StatefulShellRoute(
          builder: (_, __, shell) => GlobalFooter(navigationShell: shell),
          navigatorContainerBuilder: (_, shell, children) =>
              ShellBranchContainer(navigationShell: shell, children: children),
          branches: [
            StatefulShellBranch(routes: [
              GoRoute(
                  path: '/settings', builder: (_, __) => const SettingsView()),
            ]),
          ],
        ),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(MultiBlocProvider(
        providers: [
          BlocProvider.value(value: playerCubit),
          BlocProvider.value(value: mini),
          BlocProvider.value(value: overlay),
          BlocProvider<SettingsCubit>(create: (_) => TestSettingsCubit()),
          BlocProvider<LibraryItemsCubit>(create: (_) => TestLibraryCubit()),
          BlocProvider(create: (_) => VisualizerCubit(null)),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          theme: AppTheme()
              .defaultThemeData
              .copyWith(platform: TargetPlatform.android),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => ResponsiveBreakpoints.builder(
            child: MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(disableAnimations: !predictive),
              child: child!,
            ),
            breakpoints: const [Breakpoint(start: 0, end: 800, name: MOBILE)],
          ),
        ),
      ));
      await finishTransition();

      final l10n =
          AppLocalizations.of(tester.element(find.byType(SettingsView)))!;
      await tester.tap(find.text(l10n.settingsPlayer));
      await finishTransition();
      final settingsPage = find.byType(PlayerSettings);
      expect(settingsPage, findsOneWidget);
      final settingsElement = tester.element(settingsPage);
      final settingsRoute = ModalRoute.of(settingsElement)!;
      if (predictive) {
        expect(settingsRoute.popGestureEnabled, isTrue);
      }
      await tester.tap(find.byType(MiniPlayerCard));
      await finishTransition();
      final playerPage = find.byType(AudioPlayerView);
      expect(playerPage, findsOneWidget);

      Future<void> pressBack(
          {bool playerInFront = false, bool cancel = false}) async {
        if (predictive) {
          Future<void> send(MethodCall message) async {
            await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
              'flutter/backgesture',
              const StandardMethodCodec().encodeMethodCall(message),
              (_) {},
            );
          }

          await send(const MethodCall('startBackGesture', {
            'touchOffset': [5.0, 300.0],
            'progress': 0.0,
            'swipeEdge': 0,
          }));
          if (playerInFront) {
            expect(settingsRoute.navigator!.userGestureInProgress, isFalse,
                reason: 'the covered branch must not claim the system swipe');
          }
          await send(const MethodCall('updateBackGestureProgress', {
            'touchOffset': [100.0, 300.0],
            'progress': .45,
            'swipeEdge': 0,
          }));
          await tester.pump();
          await send(
              MethodCall(cancel ? 'cancelBackGesture' : 'commitBackGesture'));
        } else {
          await tester.binding.handlePopRoute();
        }
        await finishTransition();
      }

      if (predictive) {
        await pressBack(playerInFront: true, cancel: true);
        expect(playerPage, findsOneWidget,
            reason: 'a cancelled swipe does not close anything');
        expect(tester.element(settingsPage), same(settingsElement));
        await pressBack(playerInFront: true);
        expect(playerPage, findsNothing,
            reason: 'system swipe must dismiss the foreground player');
        expect(settingsPage, findsOneWidget);
        expect(tester.element(settingsPage), same(settingsElement));
        await tester.tap(find.byType(MiniPlayerCard));
        await finishTransition();
      }

      await tester.tap(find.byTooltip(l10n.audioSettingsTitle));
      await finishTransition();
      final effectsPage = find.byType(AudioEffectsSettings);
      expect(effectsPage, findsOneWidget);
      await pressBack();
      expect(effectsPage, findsNothing);
      expect(playerPage, findsOneWidget);

      final queue = tester.widget<UpNextPanel>(find.byType(UpNextPanel));
      await tester.tap(find.byTooltip(l10n.playerPlaybackQueue));
      await finishTransition();
      expect(queue.controller!.isExpanded, isTrue);
      await pressBack();
      expect(queue.controller!.isExpanded, isFalse);
      expect(playerPage, findsOneWidget);

      await pressBack();
      expect(settingsPage, findsOneWidget);
      expect(tester.element(settingsPage), same(settingsElement));
      expect(playerPage, findsNothing);

      await pressBack();
      expect(settingsPage, findsNothing);
      expect(find.byType(SettingsView), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));
  }
}
