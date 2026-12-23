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
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/routes/shell_branch_container.dart';
import 'package:Bloomee/screens/screen/player_views/fullscreen_lyrics_view.dart';
import 'package:Bloomee/screens/screen/player_screen.dart';
import 'package:Bloomee/screens/widgets/global_footer.dart';
import 'package:Bloomee/screens/widgets/liquid_glass.dart';
import 'package:Bloomee/screens/widgets/liquid_tab_bar.dart';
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
      'iOS footer glass composites only when the full player is not covering it',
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

    final miniView = find.descendant(
      of: find.byType(MiniPlayerCard),
      matching: find.byType(UiKitView),
    );
    final navView = find.descendant(
      of: find.byType(HorizontalNavBar),
      matching: find.byType(UiKitView),
    );
    expect(miniView, findsOneWidget);
    expect(navView, findsOneWidget);

    final nativeTabs = tester.widget<UiKitView>(navView);
    expect(nativeTabs.viewType, LiquidTabBar.iosViewType);
    expect(nativeTabs.gestureBlockingPolicy,
        UiKitViewGestureBlockingPolicy.doNotBlockGesture);
    final navParams = nativeTabs.creationParams as Map<String, Object?>;
    expect(navParams['labels'], ['Songs', 'Playlists', 'Settings']);
    expect(navParams['symbols'],
        ['music.note', 'books.vertical.fill', 'gearshape']);
    expect(navParams['index'], 0);
    final miniParams = tester.widget<UiKitView>(miniView).creationParams
        as Map<String, Object?>;
    expect(miniParams['capsule'], isFalse);
    expect(miniParams['cornerRadius'], 26.0);
    Set<int> glassLayers() => tester.layers
        .whereType<PlatformViewLayer>()
        .map((layer) => layer.viewId)
        .toSet();
    final footerLayers = glassLayers();
    expect(footerLayers, hasLength(2));

    final tabViewId = (created
        .singleWhere((call) =>
            (call.arguments as Map)['viewType'] == LiquidTabBar.iosViewType)
        .arguments as Map)['id'] as int;
    final channel = '${LiquidTabBar.iosViewType}_$tabViewId';
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel,
      const StandardMethodCodec()
          .encodeMethodCall(const MethodCall('select', 1)),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(find.text('playlists page'), findsOneWidget);
    router.go('/settings');
    await tester.pumpAndSettle();
    expect((updates[tabViewId]!.last.arguments as Map)['index'], 2);
    expect(glassLayers(), footerLayers,
        reason: 'the native tab bar is retained');

    // Tapping mini player still opens the full player overlay through the glass.
    await tester.tap(find.byType(MiniPlayerCard));
    await tester.pumpAndSettle();
    expect(overlay.state, isTrue);
    expect(glassLayers(), isEmpty,
        reason:
            'covered footer views must not split the player render surface');

    await tester.tap(find.byType(PlayerArtwork));
    await tester.pumpAndSettle();
    final lyricsPage = find.byType(FullscreenLyricsView);
    expect(lyricsPage, findsOneWidget);
    expect(glassLayers(), hasLength(1));
    expect(glassLayers().intersection(footerLayers), isEmpty);

    Navigator.of(tester.element(lyricsPage)).pop();
    await tester.pumpAndSettle();
    expect(glassLayers(), isEmpty);

    overlay.hidePlayer();
    await tester.pumpAndSettle();
    expect(glassLayers(), footerLayers,
        reason: 'closing the player restores the same native glass views');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets(
      'iOS FullscreenLyricsView transport mounts native UIGlassEffect synced with tone',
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
