import 'dart:io';
import 'dart:ui' as ui;

import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/astertune_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/routes/shell_branch_container.dart';
import 'package:Bloomee/screens/screen/home_views/setting_view.dart';
import 'package:Bloomee/screens/widgets/astertune_surface.dart';
import 'package:Bloomee/screens/widgets/global_footer.dart';
import 'package:Bloomee/screens/widgets/liquid_glass.dart';
import 'package:Bloomee/screens/widgets/mini_player_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:responsive_framework/responsive_framework.dart';

import 'support/player_test_fixture.dart';

class _Mini extends Cubit<MiniPlayerState> implements MiniPlayerCubit {
  _Mini() : super(const MiniPlayerState.hidden());

  void show(TestMusicPlayer player) =>
      emit(MiniPlayerState(track: player.currentTrackInfo, isPlaying: true));
}

class _RecordingPlayer extends TestMusicPlayer {
  int nextCalls = 0;

  @override
  Future<void> skipToNext() async => nextCalls++;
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

Future<void> _loadPreviewFonts() async {
  Future<void> load(String family, List<String> paths) async {
    final loader = FontLoader(family);
    for (final path in paths) {
      loader.addFont(rootBundle.load(path));
    }
    await loader.load();
  }

  await Future.wait([
    load('Gilroy', [
      'assets/fonts/Gilroy/Gilroy-Regular.ttf',
      'assets/fonts/Gilroy/Gilroy-Medium.ttf',
      'assets/fonts/Gilroy/Gilroy-Bold.ttf',
    ]),
    load('Unageo', [
      'assets/fonts/Unageo/Unageo-Semibold.ttf',
      'assets/fonts/Unageo/Unageo-Bold.ttf',
    ]),
    load('MaterialIcons', ['fonts/MaterialIcons-Regular.otf']),
    load('packages/icons_plus/MingCute',
        ['packages/icons_plus/assets/fonts/MingCute.ttf']),
    load('packages/icons_plus/FontAwesome',
        ['packages/icons_plus/assets/fonts/FontAwesome.ttf']),
  ]);
}

void main() {
  const previewDir = String.fromEnvironment('ASTERTUNE_PREVIEWS');
  if (previewDir.isNotEmpty) setUpAll(_loadPreviewFonts);
  for (final (size, mode) in [
    (const Size(375, 812), ThemeMode.light),
    (const Size(375, 812), ThemeMode.dark),
    (const Size(740, 375), ThemeMode.dark),
    (const Size(1280, 760), ThemeMode.light),
  ]) {
    testWidgets('$mode footer materials preserve controls and content at $size',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      const bottomInset = 22.0;
      tester.view.padding = const FakeViewPadding(bottom: bottomInset);
      tester.binding.platformDispatcher.platformBrightnessTestValue =
          mode == ThemeMode.light ? Brightness.dark : Brightness.light;
      addTearDown(
          tester.binding.platformDispatcher.clearPlatformBrightnessTestValue);
      addTearDown(tester.view.reset);
      final player = _RecordingPlayer();
      player.setCurrentTrack(const Track(
        id: 'preview-track',
        title: 'Midnight Sky',
        artists: [ArtistSummary(id: 'demo', name: 'Northern Sky')],
        thumbnail: Artwork(url: '', layout: ImageLayout.square),
        isExplicit: false,
      ));
      final cubit = BloomeePlayerCubit(player);
      final mini = _Mini();
      final overlay = PlayerOverlayCubit();
      final settingsCubit = TestSettingsCubit()..setThemeMode(mode);
      addTearDown(() async {
        await settingsCubit.close();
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
          BlocProvider<SettingsCubit>.value(
            value: settingsCubit,
          ),
          BlocProvider(create: (_) => VisualizerCubit(null)),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          theme: AppTheme().lightThemeData,
          darkTheme: AppTheme().defaultThemeData,
          themeMode: mode,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => RepaintBoundary(
            key: captureKey,
            child: ResponsiveBreakpoints.builder(
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                    disableAnimations: true,
                    textScaler: previewDir.isNotEmpty
                        ? TextScaler.noScaling
                        : const TextScaler.linear(1.6)),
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
      final nav = find.byType(HorizontalNavBar);
      if (size.shortestSide < 600) {
        expect(tester.getRect(nav).bottom, size.height);
        expect(tester.getSize(nav).width, size.width);
        expect(tester.getRect(find.byTooltip('Songs')).bottom,
            size.height - bottomInset);
        expect(
          find.descendant(
            of: nav,
            matching: find.byType(BackdropFilter),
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
      final seam = tester.getCenter(find.byType(_BackdropProbe)).dx;
      if (nav.evaluate().isNotEmpty) {
        final y = tester.getTopLeft(nav).dy + 3;
        expect(
            page(Offset(seam, y)).g,
            inExclusiveRange(
                page(Offset(seam - 40, y)).g, page(Offset(seam + 40, y)).g));
      }

      mini.show(player);
      await tester.pumpAndSettle();
      final card = find.byType(MiniPlayerCard);
      expect(card, findsOneWidget);
      final lens =
          find.descendant(of: card, matching: find.byType(LiquidGlassSurface));
      expect(lens, findsOneWidget,
          reason: 'liquid glass is enabled by default');
      final glass =
          find.descendant(of: card, matching: find.byType(BackdropFilter));
      expect(glass, findsOneWidget);
      final rect = tester.getRect(glass);
      if (nav.evaluate().isNotEmpty) {
        expect(tester.getTopLeft(nav).dy - rect.bottom, 8);
      }
      expect(rect.left, 14);
      final composited = await capture();
      final clip = tester.widget<ClipRRect>(
          find.ancestor(of: glass, matching: find.byType(ClipRRect)).first);
      expect(
          clip.borderRadius, BorderRadius.circular(AsterTuneTheme.miniRadius));
      expect(
          composited(Offset(1, rect.top + 24)), page(Offset(1, rect.top + 24)),
          reason: 'the backdrop outside the panel is not tinted');
      final left = composited(Offset(seam - 34, rect.top + 6));
      final right = composited(Offset(seam + 34, rect.top + 6));
      final blend = composited(Offset(seam - 2, rect.top + 6));
      expect(left, isNot(right),
          reason: 'the backdrop is visible through the clear lens');
      expect(blend.g, allOf(greaterThan(left.g), lessThan(right.g)),
          reason: 'the hard edge behind the card is blurred');
      for (final dx in [-100, 100]) {
        final point = Offset(seam + dx, rect.top + 5);
        final before = page(point);
        final after = composited(point);
        expect(after.r, closeTo(before.r, 3 / 255));
        expect(after.g, closeTo(before.g, 3 / 255));
        expect(after.b, closeTo(before.b, 3 / 255));
      }

      final halo = tester.widget<DecoratedBox>(
          find.byKey(const ValueKey('mini-player-control-halo')));
      final haloDecoration = halo.decoration as BoxDecoration;
      expect(haloDecoration.shape, BoxShape.circle);
      expect(haloDecoration.boxShadow, isNull);
      expect((haloDecoration.gradient as RadialGradient).colors.last.a, 0);

      final activeTheme = settingsCubit.state.playerTheme;
      await settingsCubit
          .setPlayerTheme(activeTheme.copyWith(miniPlayerLiquidGlass: false));
      await tester.pumpAndSettle();
      expect(lens, findsNothing);
      expect(glass, findsNothing);
      final matte =
          find.descendant(of: card, matching: find.byType(AsterTuneGlassPanel));
      expect(tester.widget<AsterTuneGlassPanel>(matte).solid, isTrue);
      expect(tester.getRect(matte), rect);
      if (nav.evaluate().isNotEmpty) {
        expect(find.descendant(of: nav, matching: find.byType(BackdropFilter)),
            findsOneWidget);
      }
      await settingsCubit.setPlayerTheme(activeTheme);
      await tester.pumpAndSettle();
      expect(lens, findsOneWidget);

      final progress = find.byKey(const ValueKey('mini-player-progress'));
      final progressBounds = tester.getRect(progress);
      final engine = player.engine as TestPlayerEngine;
      engine.positions.add(const Duration(seconds: 90));
      await tester.pumpAndSettle();
      final progressed = await capture();
      expect(tester.getRect(glass), rect);
      expect(tester.getRect(progress), progressBounds);
      final tokens = AsterTuneTheme.of(tester.element(card));
      expect(progressed(progressBounds.center), tokens.accent.colors.last,
          reason: 'halfway playback paints the pink endpoint at the midpoint');

      final next = find.descendant(of: card, matching: find.byTooltip('Next'));
      expect(tester.getSize(next).shortestSide, greaterThanOrEqualTo(48));
      await tester.tap(next);
      expect(player.nextCalls, 1);
      expect(overlay.state, isFalse);

      router.go('/settings');
      await tester.pumpAndSettle();
      if (previewDir.isNotEmpty) {
        final previous = debugDisableShadows;
        try {
          debugDisableShadows = false;
          for (final view in tester.binding.renderViews) {
            view.reassemble();
          }
          await tester.pumpAndSettle();
          await tester.runAsync(() async {
            final boundary = captureKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
            final image = await boundary.toImage();
            final png =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            image.dispose();
            final output = await Directory(previewDir).create(recursive: true);
            await File(
                    '${output.path}/${mode.name}-${size.width.toInt()}x${size.height.toInt()}.png')
                .writeAsBytes(png.buffer
                    .asUint8List(png.offsetInBytes, png.lengthInBytes));
          });
        } finally {
          debugDisableShadows = previous;
        }
      }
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
