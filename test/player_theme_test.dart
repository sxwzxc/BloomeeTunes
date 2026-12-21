import 'dart:io';
import 'dart:ui' as ui;

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/custom_switch.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/player_theme_settings.dart';
import 'package:Bloomee/screens/widgets/player_flow.dart';
import 'package:Bloomee/services/player/player_wallpaper.dart';
import 'package:Bloomee/utils/artwork_glow_color.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/player_test_fixture.dart';

class _Picker extends FilePicker {
  FilePickerResult? result;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async =>
      result;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test('theme survives reload and sanitizes malformed values', () {
    final theme = PlayerTheme.defaults.copyWith(
      source: PlayerBackgroundSource.custom,
      tone: PlayerTone.light,
      speed: 150,
      animated: false,
      colors: [0xBB5500, 0x008877, 0x445566],
      wallpaperId: 123,
    );
    expect(PlayerTheme.fromJson(theme.toJson()), theme);
    expect(PlayerTheme.fromJson('not JSON'), PlayerTheme.defaults);
    expect(
        PlayerTheme.fromJson(
            '{"source":1,"colors":[1,2,-1],"speed":999,"wallpaperId":"../file"}'),
        PlayerTheme.defaults.copyWith(speed: 200));
  });

  test('artwork preserves separate vivid colors and rejects neutrals', () {
    ByteData sample(List<int> pixels) {
      final bytes = ByteData(pixels.length * 4);
      for (final (i, rgba) in pixels.indexed) {
        bytes.setUint32(i * 4, rgba);
      }
      return bytes;
    }

    final grey = sample([0x010101ff, 0xccccccff, 0x00ff0000, 0xffffffff]);
    expect(ArtworkGlowColor.palette(grey), isNull);
    final palette = ArtworkGlowColor.palette(sample([
      0xff0000ff,
      0xff0000ff,
      0x0000ffff,
      0x888888ff,
    ]))!;
    expect(HSVColor.fromColor(palette.$1).hue, closeTo(0, 1));
    expect(HSVColor.fromColor(palette.$2).hue, closeTo(240, 1));
    expect(palette.$3, isNot(palette.$1));
  });

  test('bounded artwork decode, wallpaper import and failures', () async {
    final root = await Directory.systemTemp.createTemp('player_theme_');
    addTearDown(() => root.delete(recursive: true));
    final picture = ui.PictureRecorder();
    Canvas(picture).drawColor(const Color(0xffe34a08), BlendMode.src);
    final recording = picture.endRecording();
    final image = await recording.toImage(3000, 300);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    recording.dispose();
    final file = await File('${root.path}/orange.png')
        .writeAsBytes(data!.buffer.asUint8List());
    final url = file.uri.toString();
    final request = ArtworkGlowColor.colors(url);
    expect(ArtworkGlowColor.colors(url), same(request));
    final colors = await request;
    expect(colors?.flow, isNotNull);
    expect(ArtworkGlowColor.cachedColors(url), colors);
    expect(ArtworkGlowColor.cached(url), colors!.glow);
    final target = File('${root.path}/copy.png');
    await PlayerWallpaper.importImage(file, target);
    final codec = await ui.instantiateImageCodec(await target.readAsBytes());
    final copy = (await codec.getNextFrame()).image;
    expect((copy.width, copy.height), (2560, 256));
    copy.dispose();
    codec.dispose();
    expect(await file.exists(), isTrue);
    final invalid = await File('${root.path}/bad.jpg').writeAsString('invalid');
    expect(await ArtworkGlowColor.colors(invalid.path), isNull);
    expect(await ArtworkGlowColor.colors('asset:placeholder'), isNull);
    await expectLater(
        PlayerWallpaper.importImage(invalid, target), throwsA(anything));
    expect(await target.length(), greaterThan(100));
  });

  test('foreground stays legible over custom colors and extreme wallpapers',
      () {
    for (final light in [true, false]) {
      final colors = PlayerColors(light);
      for (final source in [
        Colors.black,
        Colors.white,
        Colors.cyan,
        Colors.yellow,
        Colors.blue,
        Colors.red
      ]) {
        for (final background in [
          colors.fit(source),
          Color.alphaBlend(colors.wallpaperScrim, source)
        ]) {
          final ink = Color.alphaBlend(colors.secondary, background)
                  .computeLuminance() +
              .05;
          final bg = background.computeLuminance() + .05;
          expect(light ? bg / ink : ink / bg, greaterThanOrEqualTo(4.5));
        }
      }
    }
  });

  testWidgets(
      'rendered mesh changes with playback, not pause, static or reduced motion',
      (tester) async {
    final key = GlobalKey();
    Future<void> mount(
        {bool reduced = false,
        bool playing = true,
        bool animated = true,
        PlayerTone tone = PlayerTone.dark}) async {
      await tester.pumpWidget(MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: RepaintBoundary(
              key: key,
              child: PlayerFlow(
                  theme: PlayerTheme.defaults
                      .copyWith(animated: animated, tone: tone),
                  imageUrl: '',
                  playing: playing))));
    }

    Future<List<int>?> pixels() => tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: .05);
          final bytes = await image.toByteData();
          image.dispose();
          return bytes!.buffer.asUint8List().toList();
        });
    await mount();
    await tester.pump();
    final dark = await pixels();
    expect(dark!.toSet().length, greaterThan(80));
    await tester.pump(const Duration(milliseconds: 95));
    final playing = await pixels();
    expect(playing, isNot(equals(dark)));
    await mount(playing: false);
    await tester.pumpAndSettle();
    expect(await pixels(), playing);
    await mount(animated: false);
    await tester.pumpAndSettle();
    expect(await pixels(), dark);
    await mount(reduced: true);
    await tester.pumpAndSettle();
    expect(await pixels(), dark);
    await mount(reduced: true, tone: PlayerTone.light);
    await tester.pumpAndSettle();
    expect(await pixels(), isNot(equals(dark)));
    await tester.pumpWidget(const SizedBox());
  });

  for (final (tone, size) in [
    (PlayerTone.dark, const Size(375, 812)),
    (PlayerTone.light, const Size(740, 375)),
  ]) {
    testWidgets('flow has visible motion at its default speed in $tone',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      await tester.pumpWidget(MediaQuery(
        data: MediaQueryData.fromView(tester.view),
        child: RepaintBoundary(
          key: key,
          child: PlayerFlow(
            theme: PlayerTheme.defaults.copyWith(tone: tone),
            imageUrl: '',
            playing: true,
          ),
        ),
      ));
      Future<Uint8List> capture() async => (await tester.runAsync(() async {
            final boundary = key.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: .12);
            final bytes =
                await image.toByteData(format: ui.ImageByteFormat.rawRgba);
            image.dispose();
            return bytes!.buffer.asUint8List();
          }))!;

      final before = await capture();
      for (var frame = 0; frame < 40; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final after = await capture();
      var noticeablyChanged = 0;
      for (var i = 0; i < before.length; i += 4) {
        final delta = (before[i] - after[i]).abs() +
            (before[i + 1] - after[i + 1]).abs() +
            (before[i + 2] - after[i + 2]).abs();
        if (delta >= 30) noticeablyChanged++;
      }
      expect(noticeablyChanged / (before.length ~/ 4), greaterThan(.3));
      await tester.pumpWidget(const SizedBox());
    });
  }

  Future<TestSettingsCubit> mountSettings(WidgetTester tester, Size size,
      {bool large = false}) async {
    final player = TestMusicPlayer();
    final cubit = BloomeePlayerCubit(player);
    final settings = TestSettingsCubit();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(() async {
      tester.view.reset();
      await settings.close();
      await cubit.close();
      await player.closeStreams();
    });
    await tester.pumpWidget(MultiBlocProvider(
        providers: [
          BlocProvider<SettingsCubit>.value(value: settings),
          BlocProvider.value(value: cubit),
        ],
        child: MaterialApp(
          theme: AppTheme().defaultThemeData,
          locale: size.width == 375 ? const Locale('de') : const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(large ? 2 : 1),
                  disableAnimations: size.width == 740),
              child: child!),
          home: const PlayerThemeSettings(),
        )));
    await tester.pumpAndSettle();
    return settings;
  }

  testWidgets(
      'wallpaper import, cancellation and removal leave the original untouched',
      (tester) async {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final directory = Directory.systemTemp.createTempSync('player_wallpaper_');
    binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => directory.path);
    addTearDown(() async {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      await directory.delete(recursive: true);
    });
    final picker = _Picker();
    FilePicker.platform = picker;
    final settings = await mountSettings(tester, const Size(1100, 900));
    await tester.tap(find.text('壁纸'));
    await tester.pumpAndSettle();
    expect(settings.state.playerTheme.source, PlayerBackgroundSource.artwork);
    final source = File('assets/icons/BloomeeLogo4.png').absolute;
    picker.result = FilePickerResult([
      PlatformFile(
          name: 'wall.png', path: source.path, size: source.lengthSync())
    ]);
    Future<void> waitFor(bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(done(), isTrue);
    }

    await tester.tap(find.text('壁纸'));
    await waitFor(() => settings.state.playerTheme.wallpaperId > 0);
    await waitFor(() => find.byType(RawImage).evaluate().isNotEmpty);
    final id = settings.state.playerTheme.wallpaperId;
    final copy = await PlayerWallpaper.file(id);
    expect(copy.existsSync(), isTrue);
    expect(settings.state.playerTheme.toJson(), isNot(contains(source.path)));
    await tester.tap(find.text('移除壁纸'));
    await waitFor(() => !copy.existsSync());
    expect(source.existsSync(), isTrue);
    expect(settings.state.playerTheme.source, PlayerBackgroundSource.artwork);
    expect(settings.state.playerTheme.wallpaperId, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'unavailable wallpaper shows a way back to the default background',
      (tester) async {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final directory = Directory.systemTemp.createTempSync('missing_wallpaper_');
    binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => directory.path);
    addTearDown(() async {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      await directory.delete(recursive: true);
    });
    final player = TestMusicPlayer();
    final cubit = BloomeePlayerCubit(player);
    addTearDown(() async {
      await cubit.close();
      await player.closeStreams();
    });
    await tester.pumpWidget(MultiBlocProvider(
        providers: [
          BlocProvider<SettingsCubit>(
              create: (_) => TestSettingsCubit(
                  theme: PlayerTheme.defaults.copyWith(
                      source: PlayerBackgroundSource.wallpaper,
                      wallpaperId: 404))),
          BlocProvider.value(value: cubit),
        ],
        child: MaterialApp(
            theme: AppTheme().defaultThemeData,
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const PlayerThemeSettings())));
    for (var i = 0;
        i < 30 && find.byIcon(Icons.broken_image_outlined).evaluate().isEmpty;
        i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)));
      await tester.pump();
    }
    expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
    expect(find.byType(PlayerFlow), findsOneWidget);
    expect(find.text('更换壁纸'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('motion switch, speed slider and reset update the preview',
      (tester) async {
    final settings = await mountSettings(tester, const Size(1100, 900));
    final toggle = find.byType(BloomeeSwitch);
    await tester.tap(toggle);
    await tester.pump();
    expect(settings.state.playerTheme.animated, isTrue);
    await tester
        .tapAt(tester.getCenter(find.byType(Slider)) + const Offset(140, 0));
    await tester.pump(const Duration(milliseconds: 300));
    expect(settings.state.playerTheme.speed, greaterThan(100));
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(settings.state.playerTheme.animated, isFalse);
    expect(find.byType(Slider), findsNothing);
    await tester.tap(find.byTooltip('恢复默认'));
    await tester.pump();
    expect(settings.state.playerTheme, PlayerTheme.defaults);
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in [
    const Size(375, 760),
    const Size(740, 360),
    const Size(1400, 900)
  ]) {
    testWidgets(
        'theme settings support large text, static and custom colors at $size',
        (tester) async {
      final settings = await mountSettings(tester, size, large: true);
      final l = AppLocalizations.of(
          tester.element(find.byType(PlayerThemeSettings)))!;
      Future<void> tap(Finder finder) async {
        await tester.scrollUntilVisible(finder, 100);
        await tester.pumpAndSettle();
        await tester.tap(finder.hitTestable());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await tap(find.text(l.playerThemeDark));
      expect(settings.state.playerTheme.tone, PlayerTone.dark);
      await tap(find.text(l.playerThemeCustom));
      expect(settings.state.playerTheme.source, PlayerBackgroundSource.custom);
      await tap(find.byTooltip('${l.playerThemeColor} 2'));
      final slider = find.byType(Slider).first;
      await tester.ensureVisible(slider);
      await tester.tap(slider);
      await tester.pumpAndSettle();
      expect(settings.state.playerTheme.colors[1],
          isNot(PlayerTheme.defaults.colors[1]));
      await tester.scrollUntilVisible(find.byType(BloomeeSwitch), 100);
      final toggle = tester.widget<BloomeeSwitch>(find.byType(BloomeeSwitch));
      expect(toggle.onChanged == null, size.width == 740);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
