import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/lyrics/lyrics_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/astertune_theme.dart';
import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/routes/shell_branch_container.dart';
import 'package:Bloomee/screens/screen/player_views/fullscreen_lyrics_view.dart';
import 'package:Bloomee/screens/screen/player_screen.dart';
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
      emit(MiniPlayerState(track: player.currentTrackInfo));
}

class _Lyrics extends Cubit<LyricsState> implements LyricsCubit {
  _Lyrics(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void _mockIosPlatformViews(
  WidgetTester tester,
  List<MethodCall> createdCalls,
  Map<int, List<MethodCall>> updateCalls,
) {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform_views,
      (call) async {
    if (call.method == 'create') {
      createdCalls.add(call);
      final args = call.arguments as Map<Object?, Object?>;
      final id = args['id'] as int;
      final channel = MethodChannel('${args['viewType']}_$id');
      messenger.setMockMethodCallHandler(channel, (viewCall) async {
        updateCalls.putIfAbsent(id, () => []).add(viewCall);
        return null;
      });
    }
    return null;
  });
  addTearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
    for (final call in createdCalls) {
      final args = call.arguments as Map<Object?, Object?>;
      messenger.setMockMethodCallHandler(
        MethodChannel('${args['viewType']}_${args['id']}'),
        null,
      );
    }
  });
}

void main() {
  testWidgets(
      'iOS LiquidGlassSurface embeds native UIGlassEffect UiKitView and syncs theme updates',
      (tester) async {
    final created = <MethodCall>[];
    final updates = <int, List<MethodCall>>{};
    _mockIosPlatformViews(tester, created, updates);
    LiquidGlassSurface.debugUseNativeIosGlass = true;
    addTearDown(() => LiquidGlassSurface.debugUseNativeIosGlass = null);

    var tapped = false;
    var brightness = Brightness.dark;
    late StateSetter setOuterState;

    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          setOuterState = setState;
          return MaterialApp(
            theme: brightness == Brightness.light
                ? AppTheme().lightThemeData
                : AppTheme().defaultThemeData,
            home: Scaffold(
              body: Center(
                child: LiquidGlassSurface(
                  borderRadius: 28,
                  capsule: true,
                  child: GestureDetector(
                    onTap: () => tapped = true,
                    child: const SizedBox(
                      width: 240,
                      height: 60,
                      child: Center(child: Text('Glass Button')),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    final viewFinder = find.byType(UiKitView);
    expect(viewFinder, findsOneWidget);
    final uiKitView = tester.widget<UiKitView>(viewFinder);
    expect(uiKitView.viewType, LiquidGlassSurface.iosViewType);
    expect(uiKitView.hitTestBehavior, PlatformViewHitTestBehavior.transparent);
    expect(uiKitView.creationParams, <String, Object?>{
      'cornerRadius': 28.0,
      'capsule': true,
      'brightness': 'dark',
      'style': 'regular',
      'interactive': false,
    });
    expect(created, hasLength(1));

    // Touch events must pass straight through to the Flutter foreground.
    await tester.tap(find.text('Glass Button'));
    await tester.pump();
    expect(tapped, isTrue);

    // Switching brightness updates the native UIVisualEffectView in place.
    setOuterState(() => brightness = Brightness.light);
    await tester.pumpAndSettle();
    expect(created, hasLength(1));
    final viewId =
        (created.single.arguments as Map<Object?, Object?>)['id'] as int;
    expect(updates[viewId], isNotNull);
    expect(updates[viewId]!.last.method, 'update');
    expect(updates[viewId]!.last.arguments, <String, Object?>{
      'cornerRadius': 28.0,
      'capsule': true,
      'brightness': 'light',
      'style': 'regular',
      'interactive': false,
    });
  });

  testWidgets(
      'iOS mini player restores native glass and removes it from covered composition',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 812);
    tester.view.padding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.reset);

    final created = <MethodCall>[];
    final updates = <int, List<MethodCall>>{};
    _mockIosPlatformViews(tester, created, updates);
    LiquidGlassSurface.debugUseNativeIosGlass = true;
    addTearDown(() => LiquidGlassSurface.debugUseNativeIosGlass = null);

    final player = TestMusicPlayer();
    final cubit = BloomeePlayerCubit(player);
    final mini = _Mini()..show(player);
    final overlay = PlayerOverlayCubit();
    final lyrics = _Lyrics(LyricsNoPlugin(player.currentTrackInfo));
    addTearDown(() async {
      await lyrics.close();
      await mini.close();
      await overlay.close();
      await cubit.close();
      await player.closeStreams();
    });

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
                builder: (_, __) => Center(child: Text('$tab page')),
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
        BlocProvider<LyricsCubit>.value(value: lyrics),
        BlocProvider<LibraryItemsCubit>(create: (_) => TestLibraryCubit()),
        BlocProvider<SettingsCubit>(create: (_) => TestSettingsCubit()),
        BlocProvider(create: (_) => VisualizerCubit(null)),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        theme: AppTheme().defaultThemeData,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => ResponsiveBreakpoints.builder(
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          breakpoints: const [
            Breakpoint(start: 0, end: 800, name: MOBILE),
            Breakpoint(start: 801, end: double.infinity, name: DESKTOP),
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final footerFilters = find.descendant(
      of: find.byType(GlobalFooter),
      matching: find.byType(BackdropFilter),
    );
    expect(footerFilters, findsNothing,
        reason: 'iOS navigation and mini player use native glass');
    expect(created, hasLength(2));
    final params = tester
        .widgetList<UiKitView>(find.byType(UiKitView))
        .map((view) => view.creationParams as Map<String, Object?>)
        .toList();
    expect(params.map((value) => value['style']), containsAll(['regular', 'clear']));
    expect(params.every((value) => !value.containsKey('tintColor')), isTrue);
    Set<int> glassLayers() => tester.layers
        .whereType<PlatformViewLayer>()
        .map((layer) => layer.viewId)
        .toSet();
    final miniLayers = glassLayers();
    expect(miniLayers, hasLength(2));

    final miniCard = find.byKey(const ValueKey('mini-player-glass'));
    final playerScreen = find.byType(AudioPlayerView);
    Offset dragOrigin() =>
        tester.getRect(miniCard).centerLeft + const Offset(64, 0);
    final drag = await tester.startGesture(dragOrigin());
    await drag.moveBy(const Offset(0, -36));
    await tester.pump();
    expect(tester.getTopLeft(playerScreen).dy, 812 - 36);
    expect(glassLayers(), miniLayers,
        reason: 'detaching the native touch source can cancel the swipe');
    await drag.moveBy(const Offset(0, -24));
    await tester.pump(const Duration(milliseconds: 180));
    expect(tester.getTopLeft(playerScreen).dy, 812 - 60);
    expect(glassLayers(), miniLayers);
    expect(overlay.state, isFalse);
    await drag.moveBy(const Offset(0, 60));
    await drag.up();
    await tester.pumpAndSettle();
    expect(playerScreen, findsNothing);
    expect(glassLayers(), miniLayers);
    expect(find.byType(MiniPlayerCard).hitTestable(), findsOneWidget);

    await tester.tap(find.text('Playlists'));
    await tester.pumpAndSettle();
    expect(find.text('playlists page'), findsOneWidget);
    router.go('/settings');
    await tester.pumpAndSettle();
    expect(find.text('settings page'), findsOneWidget);
    expect(glassLayers(), miniLayers);

    final open = await tester.startGesture(dragOrigin());
    await open.moveBy(const Offset(0, -120));
    await tester.pump();
    expect(glassLayers(), miniLayers);
    expect(overlay.state, isFalse);
    await open.up();
    await tester.pumpAndSettle();
    expect(overlay.state, isTrue);
    expect(footerFilters, findsNothing,
        reason: 'the covered shell stops native glass composition');
    final playerPage = tester.element(find.byType(AudioPlayerView));
    expect(Theme.of(playerPage).extension<AsterTuneTheme>(), isNull);
    expect(Theme.of(playerPage).colorScheme,
        AppTheme.playbackDarkTheme.colorScheme);
    expect(glassLayers(), isEmpty,
        reason:
            'covered footer views must not split the player render surface');

    await tester.tap(find.byType(PlayerArtwork));
    await tester.pumpAndSettle();
    final lyricsPage = find.byType(FullscreenLyricsView);
    expect(lyricsPage, findsOneWidget);
    expect(Theme.of(tester.element(lyricsPage)).extension<AsterTuneTheme>(),
        isNull);
    expect(glassLayers(), hasLength(1));
    expect(glassLayers().intersection(miniLayers), isEmpty);

    Navigator.of(tester.element(lyricsPage)).pop();
    await tester.pumpAndSettle();
    expect(glassLayers(), isEmpty);

    overlay.hidePlayer();
    await tester.pumpAndSettle();
    expect(footerFilters, findsNothing);
    expect(glassLayers(), miniLayers);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets(
      'iOS lyrics transport suspends native glass through the options sheet exit',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 812);
    tester.view.padding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.reset);

    final created = <MethodCall>[];
    final updates = <int, List<MethodCall>>{};
    _mockIosPlatformViews(tester, created, updates);
    LiquidGlassSurface.debugUseNativeIosGlass = true;
    addTearDown(() => LiquidGlassSurface.debugUseNativeIosGlass = null);

    final player = TestMusicPlayer();
    final cubit = BloomeePlayerCubit(player);
    final mini = MiniPlayerCubit(playerCubit: cubit);
    final lyrics = _Lyrics(LyricsLoaded(
      Lyrics(
        id: 'id',
        artist: 'Artist',
        title: 'Song',
        mediaID: 'current',
        provider: LyricsProvider.plugin,
        lyricsPlain: 'Verse 1\nVerse 2',
      ),
      player.currentTrackInfo,
    ));
    addTearDown(() async {
      await lyrics.close();
      await mini.close();
      await cubit.close();
      await player.closeStreams();
    });

    await tester.pumpWidget(MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => VisualizerCubit(null)),
        BlocProvider<SettingsCubit>(
          create: (_) => TestSettingsCubit(
            theme: PlayerTheme.defaults.copyWith(
              source: PlayerBackgroundSource.preset,
              tone: PlayerTone.light,
              animated: false,
            ),
          ),
        ),
        BlocProvider.value(value: cubit),
        BlocProvider.value(value: mini),
        BlocProvider<LyricsCubit>.value(value: lyrics),
      ],
      child: MaterialApp(
        theme: AppTheme().defaultThemeData,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const FullscreenLyricsView(),
      ),
    ));
    await tester.pumpAndSettle();

    final viewFinder = find.byType(UiKitView);
    expect(viewFinder, findsOneWidget);
    final params = tester.widget<UiKitView>(viewFinder).creationParams
        as Map<String, Object?>;
    expect(params['brightness'], 'light');
    expect(params['cornerRadius'], 28.0);
    List<int> nativeLayers() => tester.layers
        .whereType<PlatformViewLayer>()
        .map((layer) => layer.viewId)
        .toList();
    final original = nativeLayers();
    expect(original, hasLength(1));
    final transport = find.byWidgetPredicate(
        (widget) => widget is LiquidGlassSurface && widget.borderRadius == 28);
    final transportBounds = tester.getRect(transport);
    const colors = PlayerColors(true);
    final fallbackColor = Color.alphaBlend(colors.panel, colors.base);
    final fallback = find.descendant(
      of: transport,
      matching: find.byWidgetPredicate((widget) =>
          widget is DecoratedBox &&
          widget.decoration is BoxDecoration &&
          (widget.decoration as BoxDecoration).color == fallbackColor),
    );
    expect(fallback, findsNothing);

    await tester.tap(find.byTooltip('More Options'));
    await tester.pump();
    final sheet = find.byType(BottomSheet);
    expect(sheet, findsOneWidget);
    expect(nativeLayers(), isNot(contains(original.single)),
        reason: 'the sheet must not composite over the native transport glass');
    expect(tester.getRect(fallback), transportBounds);
    await tester.pumpAndSettle();
    final sheetGlass = nativeLayers();
    expect(sheetGlass, hasLength(1));
    expect(sheetGlass, isNot(original));
    expect(tester.widget<BottomSheet>(sheet).backgroundColor, Colors.transparent);

    Navigator.of(tester.element(sheet)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(sheet, findsOneWidget,
        reason: 'the sheet is still sliding offscreen');
    expect(nativeLayers(), isNot(contains(original.single)));
    expect(fallback, findsOneWidget);
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(fallback, findsNothing);
    expect(nativeLayers(), original);
    expect(created, hasLength(2),
        reason: 'only the sheet is new; the same transport is restored');

    await tester.tap(find.byTooltip('More Options'));
    await tester.pumpAndSettle();
    final minimal = find.text('Minimal');
    await tester.ensureVisible(minimal);
    await tester.tap(minimal);
    await tester.pumpAndSettle();
    expect(nativeLayers(), hasLength(1),
        reason:
            'switching to the small lens must not place it behind the sheet');
    Navigator.of(tester.element(sheet)).pop();
    await tester.pumpAndSettle();
    expect(nativeLayers(), hasLength(1));
    expect(tester.getSize(viewFinder), const Size(54, 54));
    final lensParams = tester.widget<UiKitView>(viewFinder).creationParams
        as Map<String, Object?>;
    expect(lensParams['style'], 'clear');
    expect(lensParams['capsule'], isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets(
      'Android and Windows use grouped BackdropFilter fallback when shader filter is unavailable',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme().lightThemeData,
        home: const Scaffold(
          body: LiquidGlassGroup(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LiquidGlassSurface(
                  grouped: true,
                  child: SizedBox(
                      width: 240, height: 64, child: Text('Now Playing')),
                ),
                LiquidGlassSurface(
                  grouped: true,
                  enabled: false,
                  child: SizedBox(width: 240, height: 56, child: Text('Tabs')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(UiKitView), findsNothing);
    expect(find.byType(BackdropGroup), findsOneWidget);
    final filters =
        tester.widgetList<BackdropFilter>(find.byType(BackdropFilter)).toList();
    expect(filters, hasLength(2));
    expect(filters[0].enabled, isTrue);
    expect(filters[1].enabled, isFalse);
    expect(tester.takeException(), isNull);
  },
      variant: const TargetPlatformVariant(
          {TargetPlatform.android, TargetPlatform.windows}));
}
