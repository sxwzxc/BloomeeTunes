import 'dart:async';

import 'package:Bloomee/core/constants/sentinel_values.dart';
import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/song_library_labels.dart';
import 'package:Bloomee/routes/direct_back_route.dart';
import 'package:Bloomee/screens/screen/library_views/local_song_order_view.dart';
import 'package:Bloomee/screens/widgets/interaction_motion.dart';
import 'package:Bloomee/screens/widgets/interaction_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the 800px player examples use distance, recent speed, and reversal',
      () {
    final d = MotionRule.panel.threshold(800);
    expect(d, 96);
    bool release(List<double> positions, double velocity) {
      final decision = MotionDecision(d);
      positions.forEach(decision.update);
      return decision.completes(velocity);
    }

    expect(release([64], 0), isFalse);
    expect(release([100], 0), isTrue);
    expect(release([40], 900), isTrue);
    expect(release([40], 0), isFalse);
    expect(release([20], 1200), isFalse);
    expect(release([180, 130], 0), isFalse);
    expect(release([180, 177], 0), isTrue);
    expect(release([700, 660], 0), isTrue);
    expect(release([700, 660], -800), isFalse);
    expect(release([180, 130, 137, 142], 0), isTrue);
    expect(release([180, 130, 137], 0), isFalse);
  });

  test('a queue removal cannot be flung under half of its row width', () {
    final decision = MotionDecision(MotionRule.remove.threshold(360));
    decision.update(179);
    expect(decision.completes(4000, fling: false), isFalse);
    decision.update(180);
    expect(decision.completes(0, fling: false), isTrue);
    decision.update(264);
    decision.update(193);
    expect(decision.completes(0, fling: false), isFalse);
  });

  testWidgets(
      'interior back previews one live layer and system back cancels it',
      (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    final top = GlobalKey();
    var returned = 0;
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      home: const Scaffold(body: Center(child: Text('Original list'))),
    ));
    unawaited(navigator.currentState!
        .push(DirectBackRoute<void>(
          builder: (_) =>
              Scaffold(key: top, body: const Center(child: Text('Album'))),
        ))
        .then((_) => returned++));
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(const Offset(330, 280));
    await gesture.moveBy(const Offset(180, 0));
    await tester.pump();
    expect(tester.getTopLeft(find.byKey(top)).dx, 180);
    expect(find.text('Original list'), findsOneWidget);
    expect(find.text('Original list').hitTestable(), findsNothing);
    expect(returned, 0);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byKey(top)).dx, 0);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(returned, 0);

    await tester.dragFrom(const Offset(330, 280), const Offset(160, 0));
    await tester.pumpAndSettle();
    expect(returned, 1);
    expect(find.text('Original list').hitTestable(), findsOneWidget);
  });

  testWidgets('panel handoff consumes only the net drag remaining at the top',
      (tester) async {
    final sheet = GlobalKey();
    late ScrollController controller;
    var returned = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
      builder: (context) => TextButton(
        onPressed: () async {
          await showInteractionSheet<void>(
            context: context,
            isScrollControlled: true,
            builder: (context) {
              controller = PrimaryScrollController.of(context);
              return SizedBox(
                  key: sheet,
                  height: 320,
                  child: ListView.builder(
                    primary: true,
                    physics: interactionSheetPhysics(context),
                    itemExtent: 40,
                    itemCount: 30,
                    itemBuilder: (_, i) => Text('Row $i'),
                  ));
            },
          );
          returned++;
        },
        child: const Text('Open'),
      ),
    ))));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final start = tester.getTopLeft(find.byKey(sheet)).dy;
    final hold = await tester.startGesture(tester.getCenter(find.byKey(sheet)));
    await hold.moveBy(const Offset(0, -24));
    await tester.pump();
    final before = controller.offset;
    await hold.moveBy(Offset(0, before + 40));
    await tester.pump();
    expect(controller.offset, 0);
    expect(tester.getTopLeft(find.byKey(sheet)).dy - start, closeTo(40, .5));
    expect(returned, 0);
    await hold.moveBy(const Offset(0, -40));
    await tester.pump();
    expect(tester.getTopLeft(find.byKey(sheet)).dy, closeTo(start, .5));
    await hold.cancel();
    await tester.pumpAndSettle();
    expect(returned, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('local order cancels a drag and saves one explicit menu move',
      (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    List<String>? saved;
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(),
    ));
    unawaited(navigator.currentState!
        .push<List<String>>(DirectBackRoute(
          builder: (_) => LocalSongOrderView(tracks: [
            for (final title in ['First', 'Second', 'Third'])
              Track(
                  id: title,
                  title: title,
                  artists: const [],
                  thumbnail: trackNull.thumbnail,
                  isExplicit: false),
          ]),
        ))
        .then((order) => saved = order));
    await tester.pumpAndSettle();
    final handles = find.byType(ReorderableDragStartListener);
    expect(tester.getSize(handles.first), const Size.square(48));
    final drag = await tester.startGesture(tester.getCenter(handles.first));
    await drag.moveBy(const Offset(0, 125));
    await tester.pump(const Duration(milliseconds: 200));
    await drag.cancel();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('First')).dy,
        lessThan(tester.getTopLeft(find.text('Second')).dy));
    expect(saved, isNull);

    final labels = AppLocalizations.of(tester.element(handles.first))!;
    await tester.tap(find.byTooltip(labels.songReorder).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(labels.songMoveDown));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(labels.songSaveOrder));
    await tester.pumpAndSettle();
    expect(saved, ['Second', 'First', 'Third']);
  });
}
