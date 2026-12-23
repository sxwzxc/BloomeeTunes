import 'dart:convert';

import 'package:Bloomee/core/constants/sentinel_values.dart';
import 'package:Bloomee/routes/direct_back_route.dart';
import 'package:Bloomee/screens/screen/player_views/stage_arrival.dart';
import 'package:Bloomee/screens/widgets/artwork_flight.dart';
import 'package:Bloomee/screens/widgets/desktop_queue_dock.dart';
import 'package:Bloomee/screens/widgets/player_lift_presentation.dart';
import 'package:Bloomee/screens/widgets/scrub_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('playlist entry identity survives route restoration serialization', () {
    final value = jsonDecode(
        jsonEncode({'playlistKey': 'mix-A', 'artwork': 'cover.jpg'}));
    expect(playlistArtworkEntryFrom(value)?.storageKey, 'mix-A');
    expect(playlistArtworkEntryFrom(value)?.tag, ('library-playlist', 'mix-A'));
    expect(playlistArtworkEntryFrom('legacy-playlist-name'), isNull);
  });
  test('lift uses measured endpoints and an invertible surface position', () {
    const mini = Rect.fromLTWH(14, 700, 347, 64);
    final flight = PlayerLiftFlight(
        track: trackNull,
        miniSurface: mini,
        miniCover: const Rect.fromLTWH(24, 710, 46, 46),
        fullCover: const Rect.fromLTWH(38, 160, 299, 299));
    const viewport = Size(375, 820);
    expect(flight.extent, mini.top);
    expect(flight.surface(0, viewport).outerRect, mini);
    expect(flight.surface(.5, viewport).top, 350);
    expect(flight.surface(1, viewport).outerRect, Offset.zero & viewport);
    expect(flight.surface(.5, viewport), flight.surface(.5, viewport));
  });

  testWidgets('a missing cover or reduced motion never installs a Hero',
      (tester) async {
    Future<void> mount({required bool reduced, required String url}) =>
        tester.pumpWidget(MaterialApp(
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
              child: child!),
          home: Scaffold(
              body: ArtworkFlight(
                  tag: const ('album', 'entry-a'),
                  imageUrl: url,
                  child: const Text('Cover'))),
        ));
    await mount(reduced: false, url: 'album');
    expect(tester.widget<Hero>(find.byType(Hero)).transitionOnUserGestures,
        isTrue);
    await mount(reduced: false, url: '');
    expect(find.byType(Hero), findsNothing);
    await mount(reduced: true, url: 'album');
    expect(find.byType(Hero), findsNothing);
  });

  testWidgets('a raised scrub preview clamps and never remounts the control',
      (tester) async {
    tester.view.physicalSize = const Size(375, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final slider = GlobalKey();
    Future<void> mount(double? progress,
            {String? lyric = 'A candidate line'}) =>
        tester.pumpWidget(MaterialApp(
            home: Scaffold(
                body: Center(
          child: SizedBox(
              width: 284,
              height: 48,
              child: ScrubPreviewBadge(
                  position: progress,
                  time: '1:02',
                  lyric: lyric,
                  child: Slider(key: slider, value: .7, onChanged: (_) {}))),
        ))));
    await mount(null);
    final original = slider.currentContext;
    await mount(.99);
    final badge = find.byKey(const ValueKey('scrub-preview-badge'));
    expect(badge, findsOneWidget);
    expect(tester.getRect(badge).right, lessThanOrEqualTo(375));
    expect(slider.currentContext, same(original));
    await mount(.99, lyric: null);
    expect(badge, findsNothing);
    await mount(null);
    expect(badge, findsNothing);
  });

  testWidgets('desktop queue keeps its layout width while the reveal closes',
      (tester) async {
    var open = true;
    late StateSetter update;
    final panel = GlobalKey();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StatefulBuilder(
      builder: (context, setState) {
        update = setState;
        return DesktopQueueDock(
            open: open,
            width: 300,
            primary: const SizedBox.expand(),
            queue: SizedBox.expand(key: panel));
      },
    ))));
    final oldPanel = panel.currentContext;
    expect(tester.getSize(find.byKey(panel)).width, 300);
    update(() => open = false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(tester.getSize(find.byKey(panel)).width, 300);
    await tester.pumpAndSettle();
    expect(find.byKey(panel), findsNothing);
    update(() => open = true);
    await tester.pumpAndSettle();
    expect(panel.currentContext, same(oldPanel));
  });

  testWidgets('the stage grows the same canvas from a measured origin',
      (tester) async {
    const window = Size(800, 680);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = window;
    addTearDown(tester.view.reset);
    final canvas = GlobalKey();
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
      builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(DirectBackRoute<void>(
                decoratedEntrance: true,
                allowSnapshotting: false,
                builder: (_) => Scaffold(
                    body: StageArrivalCanvas(
                  arrival: (
                    bounds: const Rect.fromLTWH(20, 120, 160, 100),
                    window: window,
                    trackId: 'test'
                  ),
                  child: ColoredBox(key: canvas, color: Colors.blue),
                )),
              )),
          child: const Text('Open stage')),
    ))));
    await tester.tap(find.text('Open stage'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    expect(find.byKey(canvas), findsOneWidget);
    final state = canvas.currentContext;
    final intermediate = tester.getRect(find.byKey(canvas));
    expect(intermediate.width, inExclusiveRange(160, window.width));
    await tester.pumpAndSettle();
    expect(canvas.currentContext, same(state));
    expect(tester.getSize(find.byKey(canvas)), window);
  });
}
