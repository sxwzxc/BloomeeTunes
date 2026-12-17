import 'dart:async';

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/common_views/song_info_screen.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/services/local_audio_details_service.dart';
import 'package:Bloomee/src/rust/api/audio_properties.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const song = Track(
    id: 'local::test',
    title: 'Test track',
    artists: [],
    thumbnail: Artwork(url: '', layout: ImageLayout.square),
    isExplicit: false,
  );

  Future<void> mount(WidgetTester tester, LocalAudioDetailsLoader loader,
      {Size size = const Size(375, 800)}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme().defaultThemeData,
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      scaffoldMessengerKey: SnackbarService.messengerKey,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: true,
          textScaler: const TextScaler.linear(1.8),
        ),
        child: child!,
      ),
      home: SongInfoScreen(song: song, loadLocalAudioDetails: loader),
    ));
  }

  testWidgets('shows measured details once and copies a full wrapped path',
      (tester) async {
    final result = Completer<LocalAudioDetails>();
    final path = '/music/live/${'Session'.padRight(140, 'X')}/Track 08.flac';
    var loads = 0;
    String? clipboard;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));

    await mount(tester, (id) {
      expect(id, song.id);
      loads++;
      return result.future;
    });
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    result.complete(LocalAudioDetails(
      fileName: 'Track 08.flac',
      location: path,
      sizeBytes: 8 * 1024 * 1024,
      audio: const AudioFileProperties(
        format: 'FLAC',
        codec: 'FLAC',
        audioBitrateKbps: 970,
        totalBitrateKbps: 972,
        sampleRateHz: 44100,
        bitDepth: 24,
        channels: 2,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Track 08.flac'), findsOneWidget);
    expect(find.text('8 MiB'), findsOneWidget);
    expect(find.text('FLAC'), findsOneWidget);
    expect(find.text('970 kbps'), findsOneWidget);
    expect(find.text('972 kbps'), findsOneWidget);
    expect(find.text('44.1 kHz'), findsOneWidget);
    expect(find.text('24 bit'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(tester.getSize(find.text(path)).height, greaterThan(60));
    expect(tester.takeException(), isNull);

    final copy = find.byTooltip('Copy to clipboard');
    await tester.ensureVisible(copy);
    await tester.pumpAndSettle();
    expect(tester.getSize(copy).shortestSide, greaterThanOrEqualTo(48));
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(clipboard, path);

    tester.view.physicalSize = const Size(844, 390);
    await tester.pumpAndSettle();
    expect(loads, 1);
    expect(find.text(path), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a provider without audio specs keeps available file details',
      (tester) async {
    await mount(tester, (_) async {
      return const LocalAudioDetails(
        fileName: 'Song.m4a',
        location: 'content://provider/document/album%2Fsong.m4a',
      );
    });
    await tester.pumpAndSettle();
    expect(find.text('Song.m4a'), findsOneWidget);
    expect(find.text('Audio properties are unavailable for this source.'),
        findsOneWidget);
    expect(find.text('Audio bitrate'), findsNothing);
    expect(find.text('Bit depth'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a read failure leaves the normal song details available',
      (tester) async {
    await mount(tester, (_) async => throw StateError('Source disappeared'));
    await tester.pumpAndSettle();
    expect(find.text('File details are unavailable.'), findsOneWidget);
    expect(find.text(song.title), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
