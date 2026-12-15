import 'dart:typed_data';

import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/player_views/haptic_monitor_view.dart';
import 'package:Bloomee/services/player/music_haptics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('monitor renders a live frame on narrow and landscape screens',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 812);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var requestCount = 0;
    var drive = 42;
    final waveform = Uint8List.fromList([0, 50, 255, 128, 0]);
    final spectrum = Uint8List.fromList([0, 20, 255, 0, 128, 100]);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: const TextScaler.linear(1.5),
          disableAnimations: true,
        ),
        child: child!,
      ),
      home: HapticMonitorView(readFrame: () async {
        requestCount++;
        return HapticMonitorFrame(
          HapticMonitorState.ready,
          drive: drive,
          waveform: waveform,
          spectrum: spectrum,
          bands: 3,
        );
      }),
    ));
    await tester.pump();
    expect(find.text('42%'), findsOneWidget);
    expect(find.text('Haptic drive waveform'), findsOneWidget);
    expect(find.text('Audio spectrum'), findsOneWidget);
    expect(tester.takeException(), isNull);

    final bars = find.text('Frequency bars');
    await tester.ensureVisible(bars);
    await tester.tap(bars);
    await tester.pump();
    expect(find.text('+1.2 s'), findsOneWidget);

    tester.view.physicalSize = const Size(760, 375);
    drive = 83;
    await tester.pump(const Duration(milliseconds: 360));
    await tester.pump();
    expect(find.text('83%'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    final requestsAtClose = requestCount;
    await tester.pump(const Duration(seconds: 1));
    expect(requestCount, requestsAtClose);
  });
}
