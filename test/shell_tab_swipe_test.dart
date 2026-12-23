import 'dart:async';

import 'package:Bloomee/routes/shell_branch_container.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

const _tabs = ['Songs', 'Library', 'Settings'];

Future<GoRouter> _mount(
  WidgetTester tester, {
  Size size = const Size(375, 812),
  ScrollController? songs,
  ScrollController? shelf,
  bool reducedMotion = true,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final router = GoRouter(initialLocation: '/Songs', routes: [
    StatefulShellRoute(
      navigatorContainerBuilder: (context, shell, children) =>
          ShellBranchContainer(navigationShell: shell, children: children),
      builder: (context, state, shell) => Scaffold(
        resizeToAvoidBottomInset: false,
        body: shell,
        bottomNavigationBar: NavigationBar(
          selectedIndex: shell.currentIndex,
          onDestinationSelected: (index) => shell.goBranch(index),
          destinations: [
            for (final tab in _tabs)
              NavigationDestination(icon: const Icon(Icons.circle), label: tab),
          ],
        ),
      ),
      branches: [
        for (final tab in _tabs)
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/$tab',
              builder: (context, state) => tab != 'Songs'
                  ? Center(child: Text('$tab page'))
                  : ListView(
                      controller: songs,
                      children: [
                        const SizedBox(height: 70, child: Text('Songs page')),
                        if (shelf != null)
                          SizedBox(
                            height: 90,
                            child: ListView(
                              key: const Key('shelf'),
                              controller: shelf,
                              scrollDirection: Axis.horizontal,
                              children: const [SizedBox(width: 1400)],
                            ),
                          ),
                        const SizedBox(height: 1600),
                      ],
                    ),
              routes: [
                if (tab == 'Library')
                  GoRoute(
                    path: 'playlist',
                    builder: (context, state) =>
                        const Center(child: Text('Playlist detail')),
                  ),
              ],
            ),
          ]),
      ],
    ),
  ]);
  addTearDown(router.dispose);
  await tester.pumpWidget(MaterialApp.router(
    routerConfig: router,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        disableAnimations: reducedMotion,
        textScaler: const TextScaler.linear(1.4),
      ),
      child: child!,
    ),
  ));
  await tester.pumpAndSettle();
  return router;
}

int _selected(WidgetTester tester) =>
    tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;

Future<void> _swipe(WidgetTester tester, Offset start, Offset delta,
    {PointerDeviceKind kind = PointerDeviceKind.touch}) async {
  await tester.dragFrom(start, delta, kind: kind);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a held tab drag moves one joint without selecting the neighbor',
      (tester) async {
    await _mount(tester, reducedMotion: false);
    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Songs'));
    await tester.pumpAndSettle();
    final page = find.text('Songs page');
    final original = tester.getTopLeft(page);
    final pointer = await tester.startGesture(const Offset(180, 275));
    await pointer.moveBy(const Offset(-85, 0));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.getTopLeft(page), original - const Offset(85, 0));
    expect(find.text('Library page'), findsOneWidget);
    expect(_selected(tester), 0);
    await pointer.moveBy(const Offset(85, 0));
    await pointer.up();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(page), original);
    expect(_selected(tester), 0);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('touch swipes switch one tab and sync the bottom bar',
      (tester) async {
    final size = defaultTargetPlatform == TargetPlatform.iOS
        ? const Size(375, 812)
        : const Size(812, 375);
    await _mount(tester, size: size);
    final center = Offset(size.width / 2, 190);
    for (final expected in [1, 2, 2]) {
      await _swipe(tester, center, const Offset(-125, 0));
      expect(_selected(tester), expected);
      expect(find.text('${_tabs[expected]} page'), findsOneWidget);
    }
    await _swipe(tester, center, const Offset(125, 0));
    expect(_selected(tester), 1);
    await tester.tap(find.text('Songs'));
    await tester.pumpAndSettle();
    expect(_selected(tester), 0);
    await _swipe(tester, center, const Offset(125, 0));
    expect(_selected(tester), 0);
  },
      variant: const TargetPlatformVariant(
          {TargetPlatform.iOS, TargetPlatform.android}));

  testWidgets(
      'edge, short, mouse, keyboard and nested scrolling preserve the tab',
      (tester) async {
    final songs = ScrollController();
    final shelf = ScrollController();
    addTearDown(songs.dispose);
    addTearDown(shelf.dispose);
    await _mount(tester, songs: songs, shelf: shelf);
    await _swipe(tester, const Offset(371, 225), const Offset(-130, 0));
    expect(_selected(tester), 0, reason: 'system edge');
    await _swipe(tester, const Offset(185, 225), const Offset(-34, 0));
    expect(_selected(tester), 0, reason: 'short swipe');
    await _swipe(tester, const Offset(185, 225), const Offset(-125, 0),
        kind: PointerDeviceKind.mouse);
    expect(_selected(tester), 0, reason: 'mouse drag');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    await _swipe(tester, const Offset(185, 225), const Offset(-125, 0));
    expect(_selected(tester), 0, reason: 'soft keyboard is visible');
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await _swipe(tester, tester.getCenter(find.byKey(const Key('shelf'))),
        const Offset(-115, 0));
    expect(_selected(tester), 0);
    expect(shelf.offset, greaterThan(0));

    await _swipe(tester, const Offset(185, 330), const Offset(-28, -155));
    expect(_selected(tester), 0);
    final scrolled = songs.offset;
    expect(scrolled, greaterThan(0));
    await _swipe(tester, const Offset(185, 330), const Offset(-125, 0));
    expect(_selected(tester), 1);
    await _swipe(tester, const Offset(185, 330), const Offset(125, 0));
    expect(_selected(tester), 0);
    expect(songs.offset, scrolled);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets('touch does not swipe tabs on desktop', (tester) async {
    await _mount(tester);
    await _swipe(tester, const Offset(185, 250), const Offset(-125, 0));
    expect(_selected(tester), 0);
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));

  testWidgets('touch does not swipe tabs inside a playlist', (tester) async {
    final phone = await _mount(tester);
    phone.go('/Library/playlist');
    await tester.pumpAndSettle();
    expect(phone.canPop(), isTrue);
    await _swipe(tester, const Offset(185, 250), const Offset(-125, 0));
    expect(_selected(tester), 1);
    expect(find.text('Playlist detail'), findsOneWidget);
    phone.pop();
    await tester.pumpAndSettle();
    await _swipe(tester, const Offset(185, 250), const Offset(-125, 0));
    expect(_selected(tester), 2);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets('predictive back leaves the inactive tab history untouched',
      (tester) async {
    final router = await _mount(tester, reducedMotion: false);
    router.go('/Library/playlist');
    await tester.pumpAndSettle();
    final playlist = find.text('Playlist detail');
    final playlistElement = tester.element(playlist);
    final libraryNavigator = Navigator.of(playlistElement);

    await tester.tap(find.text('Songs'));
    await tester.pumpAndSettle();
    final songs = find.text('Songs page');
    final songsNavigator = Navigator.of(tester.element(songs));
    unawaited(songsNavigator.push<void>(MaterialPageRoute(
      builder: (_) => const Center(child: Text('Song detail')),
    )));
    await tester.pumpAndSettle();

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
    expect(songsNavigator.userGestureInProgress, isTrue);
    expect(libraryNavigator.userGestureInProgress, isFalse);
    await send(const MethodCall('commitBackGesture'));
    await tester.pumpAndSettle();
    expect(songs, findsOneWidget);
    expect(find.text('Song detail'), findsNothing);

    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    expect(tester.element(playlist), same(playlistElement));
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
}
