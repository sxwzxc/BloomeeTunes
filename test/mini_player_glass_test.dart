import 'dart:ui' as ui;

import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/routes/shell_branch_container.dart';
import 'package:Bloomee/screens/screen/home_views/setting_view.dart';
import 'package:Bloomee/screens/widgets/global_footer.dart';
import 'package:Bloomee/screens/widgets/liquid_glass.dart';
import 'package:Bloomee/screens/widgets/mini_player_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:responsive_framework/responsive_framework.dart';

import 'support/player_test_fixture.dart';

class _Mini extends Cubit<MiniPlayerState> implements MiniPlayerCubit {
  _Mini() : super(const MiniPlayerState.hidden());

  void show(TestMusicPlayer player) =>
      emit(MiniPlayerState(track: player.currentTrackInfo));
}

class _BackdropProbe extends StatelessWidget {
  const _BackdropProbe();

  @override
  Widget build(BuildContext context) => const Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: ColoredBox(color: Color(0xffb75148))),
          Expanded(child: ColoredBox(color: Color(0xff42979e))),
        ],
      );
}

void main() {
  for (final size in [
    const Size(375, 812),
    const Size(740, 375),
    const Size(1280, 760),
  ]) {
    testWidgets('the mini player blurs the page only inside its shape at $size',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      const bottomInset = 22.0;
      tester.view.padding = const FakeViewPadding(bottom: bottomInset);
      addTearDown(tester.view.reset);
      final player = TestMusicPlayer();
      final cubit = BloomeePlayerCubit(player);
      final mini = _Mini();
      final overlay = PlayerOverlayCubit();
      addTearDown(() async {
        await mini.close();
        await overlay.close();
        await cubit.close();
        await player.closeStreams();
      });
      final captureKey = GlobalKey();
      final router = GoRouter(initialLocation: '/songs', routes: [
        StatefulShellRoute(
          builder: (_, __, shell) => GlobalFooter(navigationShell: shell),
          navigatorContainerBuilder: (_, shell, children) =>
              ShellBranchContainer(navigationShell: shell, children: children),
          branches: [
            for (final tab in ['songs', 'playlists', 'settings'])
              StatefulShellBranch(routes: [
                GoRoute(
                  path: '/$tab',
                  builder: (_, __) => tab == 'settings'
                      ? const SettingsView()
                      : const _BackdropProbe(),
                ),
              ]),
          ],
        ),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(MultiBlocProvider(
        providers: [
          BlocProvider<MiniPlayerCubit>.value(value: mini),
          BlocProvider.value(value: overlay),
          BlocProvider.value(value: cubit),
          BlocProvider<LibraryItemsCubit>(create: (_) => TestLibraryCubit()),
          BlocProvider<SettingsCubit>(create: (_) => TestSettingsCubit()),
          BlocProvider(create: (_) => VisualizerCubit(null)),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => RepaintBoundary(
            key: captureKey,
            child: ResponsiveBreakpoints.builder(
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                    disableAnimations: true,
                    textScaler: const TextScaler.linear(1.6)),
                child: child!,
              ),
              breakpoints: const [
                Breakpoint(start: 0, end: 800, name: MOBILE),
                Breakpoint(start: 801, end: double.infinity, name: DESKTOP),
              ],
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      if (size.shortestSide < 600) {
        final nav = find.byType(HorizontalNavBar);
        expect(tester.getRect(nav).bottom, size.height - bottomInset,
            reason: 'the tabs sit directly above the system safe area');
        expect(
          find.descendant(
            of: nav,
            matching: find.byType(LiquidGlassSurface),
          ),
          findsOneWidget,
        );
      }
      Future<Color Function(Offset)> capture() async =>
          (await tester.runAsync(() async {
            final boundary = captureKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
            final image = await boundary.toImage();
            final width = image.width;
            final pixels =
                (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
            image.dispose();
            return (Offset point) {
              final i = (point.dy.floor() * width + point.dx.floor()) * 4;
              return Color.fromARGB(pixels.getUint8(i + 3), pixels.getUint8(i),
                  pixels.getUint8(i + 1), pixels.getUint8(i + 2));
            };
          }))!;
      final page = await capture();

      mini.show(player);
      await tester.pumpAndSettle();
      final card = find.byType(MiniPlayerCard);
      expect(card, findsOneWidget);
      final glass =
          find.descendant(of: card, matching: find.byType(BackdropFilter));
      expect(glass, findsOneWidget);
      final rect = tester.getRect(glass);
      final composited = await capture();
      for (final corner in [
        rect.topLeft + const Offset(2, 2),
        rect.topRight + const Offset(-3, 2),
        rect.bottomLeft + const Offset(2, -3),
        rect.bottomRight + const Offset(-3, -3),
      ]) {
        expect(composited(corner), page(corner));
      }
      final seam = tester.getCenter(find.byType(_BackdropProbe)).dx;
      final left = composited(Offset(seam - 34, rect.top + 6));
      final right = composited(Offset(seam + 34, rect.top + 6));
      final blend = composited(Offset(seam - 2, rect.top + 6));
      expect(left, isNot(right),
          reason: 'the backdrop is visible through the tint');
      expect(blend.g, allOf(greaterThan(left.g), lessThan(right.g)),
          reason: 'the hard edge behind the card is blurred');

      router.go('/settings');
      await tester.pumpAndSettle();
      final settings = find.byType(SettingsView);
      final settingsScroll = find.descendant(
        of: settings,
        matching: find.byType(Scrollable),
      );
      final l10n = AppLocalizations.of(tester.element(settings))!;
      final about = find.text(l10n.settingsAbout);
      final viewport = tester.getRect(settingsScroll);
      for (var attempt = 0;
          attempt < 12 && about.evaluate().isEmpty;
          attempt++) {
        await tester.dragFrom(Offset(viewport.center.dx, viewport.top + 80),
            const Offset(0, -140));
        await tester.pumpAndSettle();
      }
      final scroll = tester.state<ScrollableState>(settingsScroll).position;
      scroll.jumpTo(scroll.maxScrollExtent);
      await tester.pumpAndSettle();
      final detail =
          'viewport=$viewport, scroll=${scroll.pixels}/${scroll.maxScrollExtent}, '
          'body padding=${MediaQuery.paddingOf(tester.element(settings)).bottom}, '
          'glass=${tester.getRect(glass)}';
      expect(about, findsOneWidget, reason: detail);
      expect(tester.getRect(about).top, greaterThanOrEqualTo(viewport.top));
      expect(tester.getRect(about).bottom, lessThan(tester.getRect(glass).top));
      expect(about.hitTestable(), findsOneWidget,
          reason: '$detail, about=${tester.getRect(about)}');

      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(overlay.state, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
  }
}
