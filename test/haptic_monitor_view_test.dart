import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/player_views/haptic_monitor_view.dart';
import 'package:Bloomee/services/player/music_haptics.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';

const _previewDirectory = String.fromEnvironment('HAPTIC_MONITOR_PREVIEW');

void main() {
  test('clock-only telemetry reuses bytes only for an exact timeline match',
      () {
    final old = HapticMonitorFrame(HapticMonitorState.ready,
        waveform: Uint8List(365),
        spectrum: Uint8List(146 * 24),
        timelineStartMs: 600,
        timelineRevision: 7);
    final data = <String, Object?>{
      'state': 'ready',
      'timelineStartMs': 600,
      'timelineRevision': 7,
      'positionMs': 5110,
      'rate': 1,
      'drive': 53,
    };
    final current = HapticMonitorFrame.fromMap(data, knownTimeline: old);
    expect(current.waveform, same(old.waveform));
    expect(current.spectrum, same(old.spectrum));
    expect(current.positionMs, 5110);
    expect(current.drive, 53);
    expect(
        HapticMonitorFrame.fromMap({...data, 'timelineRevision': 8},
                knownTimeline: old)
            .waveform,
        isNull);
    expect(
        HapticMonitorFrame.fromMap({...data, 'timelineStartMs': 1200},
                knownTimeline: old)
            .spectrum,
        isNull);
  });

  testWidgets('meter follows playback between reads and can freeze its display',
      (tester) async {
    var elapsed = Duration.zero;
    var reads = 0;
    final wave = Uint8List(20)..[6] = 255;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: HapticMonitorView(
        elapsed: () => elapsed,
        readFrame: (known) async {
          reads++;
          if (reads > 1) expect(known?.waveform, same(wave));
          return HapticMonitorFrame(HapticMonitorState.ready,
              positionMs: 100,
              rate: 1,
              waveform: wave,
              timelineStartMs: 0,
              timelineRevision: 1);
        },
      ),
    ));
    await tester.pump();
    expect(find.text('0%'), findsOneWidget);
    elapsed = const Duration(milliseconds: 24);
    await tester.pump(elapsed);
    await tester.pump();
    expect(reads, 1);
    expect(find.text('100%'), findsOneWidget);

    await tester.tap(find.byTooltip('Freeze charts'));
    await tester.pump();
    elapsed += const Duration(seconds: 1);
    await tester.pump(const Duration(seconds: 1));
    expect(reads, 1);
    expect(find.text('100%'), findsOneWidget);
    await tester.tap(find.byTooltip('Resume live charts'));
    await tester.pump();
    expect(reads, 2);
    expect(find.text('0%'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a live monitor requests new clock data within 60 ms',
      (tester) async {
    var requests = 0;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: HapticMonitorView(readFrame: (_) async {
        requests++;
        return const HapticMonitorFrame(HapticMonitorState.ready,
            positionMs: 300, rate: 1);
      }),
    ));
    await tester.pump();
    expect(requests, 1);
    await tester.pump(const Duration(milliseconds: 60));
    expect(requests, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('monitor renders a live frame on narrow and landscape screens',
      (tester) async {
    if (_previewDirectory.isNotEmpty) await tester.runAsync(_loadPreviewFonts);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 812);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var requestCount = 0;
    var drive = 42;
    final waveform = Uint8List.fromList(List.generate(365, (i) {
      final decay = math.exp(-(i % 28) / 2.8) * (i % 112 < 28 ? 232 : 150);
      return (decay + 10 + 9 * math.sin(i * .43)).round().clamp(0, 255);
    }));
    final spectrum = Uint8List.fromList(List.generate(146 * 24, (i) {
      final t = i ~/ 24;
      final band = i % 24;
      final pulse = math.exp(-(t % 11) / 2.1) * (1 - band / 28) * 153;
      final tone = 50 * math.pow((math.sin(band * .92 + t * .055) + 1) / 2, 5);
      return (pulse + tone + i % 19).round().clamp(0, 255);
    }));
    final preview = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      theme: Default_Theme().defaultThemeData,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: const TextScaler.linear(1.5),
          disableAnimations: true,
        ),
        child: child!,
      ),
      home: RepaintBoundary(
          key: preview,
          child: HapticMonitorView(readFrame: (_) async {
            requestCount++;
            return HapticMonitorFrame(
              HapticMonitorState.ready,
              drive: drive,
              waveform: waveform,
              spectrum: spectrum,
              bands: 24,
              positionMs: 4930,
              timelineStartMs: 0,
              timelineRevision: 1,
            );
          })),
    ));
    await tester.pump();
    expect(find.text('42%'), findsOneWidget);
    expect(find.text('Haptic drive waveform'), findsOneWidget);
    expect(find.text('Audio spectrum'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _capture(tester, preview, 'portrait');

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
    await _capture(tester, preview, 'landscape');

    await tester.pumpWidget(const SizedBox());
    final requestsAtClose = requestCount;
    await tester.pump(const Duration(seconds: 1));
    expect(requestCount, requestsAtClose);
  });
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  if (_previewDirectory.isEmpty) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(_previewDirectory).create(recursive: true);
      await File('$_previewDirectory/$name.png')
          .writeAsBytes(png!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

Future<void> _loadPreviewFonts() async {
  await (FontLoader('Gilroy')
        ..addFont(rootBundle.load('assets/fonts/Gilroy/Gilroy-Regular.ttf'))
        ..addFont(rootBundle.load('assets/fonts/Gilroy/Gilroy-Medium.ttf'))
        ..addFont(rootBundle.load('assets/fonts/Gilroy/Gilroy-Bold.ttf')))
      .load();
  await (FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
      .load();
}
