import 'package:Bloomee/screens/widgets/gradient_progress_bar.dart';
import 'package:Bloomee/screens/widgets/scrub_preview.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/screens/widgets/windows_player_stage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const windows = TargetPlatformVariant({TargetPlatform.windows});

  testWidgets('Windows time rollover does not move the seek hit area',
      (tester) async {
    final position = ValueNotifier(const Duration(minutes: 9, seconds: 59));
    addTearDown(position.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: GradientProgressBar(
          progress: position.value,
          progressListenable: position,
          total: const Duration(minutes: 35),
          stableSideLabels: true,
          timeLabelLocation: TimeLabelLocation.sides,
          onSeek: (_) {},
        ),
      ),
    ));
    final hitArea = find.byType(ScrubPreviewBadge);
    final before = tester.getRect(hitArea);
    position.value = const Duration(minutes: 10);
    await tester.pump();
    expect(find.text('10:00'), findsOneWidget);
    expect(tester.getRect(hitArea), before);
  }, variant: windows);

  testWidgets('covered player route stops continuous view activity',
      (tester) async {
    final key = GlobalKey();
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      home: PlayerViewActivity(
        active: true,
        child: SizedBox(key: key),
      ),
    ));
    final context = key.currentContext!;
    expect(PlayerViewActivity.canUpdate(context), isTrue);

    await navigator.currentState!.push<void>(
      MaterialPageRoute<void>(builder: (_) => const SizedBox()),
    );
    await tester.pumpAndSettle();
    expect(PlayerViewActivity.canUpdate(context), isFalse);

    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(PlayerViewActivity.canUpdate(context), isTrue);
  }, variant: windows);

  testWidgets('the artwork is not laid out repeatedly as the queue slides',
      (tester) async {
    final queue = ValueNotifier(false);
    final trigger = FocusNode();
    addTearDown(queue.dispose);
    addTearDown(trigger.dispose);
    tester.view.devicePixelRatio = 1.25;
    tester.view.physicalSize = const Size(1800, 950);
    addTearDown(tester.view.reset);
    var artLayouts = 0;
    const artKey = ValueKey('test-art');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ValueListenableBuilder<bool>(
          valueListenable: queue,
          child: LayoutBuilder(builder: (context, constraints) {
            artLayouts++;
            return const ColoredBox(key: artKey, color: Colors.red);
          }),
          builder: (context, open, artwork) => WindowsPlayerStage(
            artwork: artwork!,
            metadata: const SizedBox(),
            lyrics: const SizedBox(),
            queue: const ColoredBox(color: Colors.black),
            lyricsOpen: true,
            queueOpen: open,
            onCloseQueue: () => queue.value = false,
            queueTrigger: trigger,
          ),
        ),
      ),
    ));
    final art = find.byKey(artKey);
    final start = tester.getRect(art);
    artLayouts = 0;
    queue.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final inFlight = tester.getRect(art);
    for (var i = 0; i < 21; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(inFlight.width, lessThan(start.width));
    expect(inFlight.width, greaterThan(tester.getRect(art).width));
    expect(artLayouts, 1);
  }, variant: windows);
}
