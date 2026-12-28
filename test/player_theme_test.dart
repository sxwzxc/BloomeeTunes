import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show Float32List;
import 'dart:ui' as ui;

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/core/models/visualizer_frame.dart';
import 'package:Bloomee/screens/widgets/obsidian_glass.dart';
import 'package:Bloomee/screens/widgets/player_lighting.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/custom_switch.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/player_theme_settings.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/widgets/player_flow.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/services/player/player_wallpaper.dart';
import 'package:Bloomee/utils/artwork_glow_color.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/player_test_fixture.dart';

ByteData _artworkSample(List<int> pixels) {
  final bytes = ByteData(pixels.length * 4);
  for (final (i, rgba) in pixels.indexed) {
    bytes.setUint32(i * 4, rgba);
  }
  return bytes;
}

Future<List<String>> _sampleCovers(
        WidgetTester tester, List<List<Color>> covers) async =>
    (await tester.runAsync(() async {
      final root = await Directory.systemTemp.createTemp('player_flow_');
      addTearDown(() => root.delete(recursive: true));
      final urls = <String>[];
      for (final colors in covers) {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        final width = 24 / colors.length;
        for (final (i, color) in colors.indexed) {
          canvas.drawRect(
              Rect.fromLTWH(i * width, 0, width, 24), Paint()..color = color);
        }
        final picture = recorder.endRecording();
        final image = await picture.toImage(24, 24);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        picture.dispose();
        final cover = await File('${root.path}/${urls.length}.png')
            .writeAsBytes(png!.buffer.asUint8List());
        final url = cover.uri.toString();
        expect((await ArtworkGlowColor.colors(url))?.flow, isNotNull);
        urls.add(url);
      }
      return urls;
    }))!;

Future<Uint8List> _flowPixels(WidgetTester tester, GlobalKey key,
        {double pixelRatio = .25}) async =>
    (await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: pixelRatio);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return bytes!.buffer.asUint8List();
    }))!;

Future<void> _frames(WidgetTester tester, int count) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

double _meanRgbDelta(Uint8List a, Uint8List b) {
  var sum = 0;
  for (var i = 0; i < a.length; i += 4) {
    sum += (a[i] - b[i]).abs() +
        (a[i + 1] - b[i + 1]).abs() +
        (a[i + 2] - b[i + 2]).abs();
  }
  return sum / (a.length * .75);
}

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
    expect(PlayerTheme.fromJson(null).tone, PlayerTone.dark);
    expect(PlayerTheme.fromJson('{"tone":"system"}').tone, PlayerTone.system);
    final theme = PlayerTheme.defaults.copyWith(
      source: PlayerBackgroundSource.custom,
      tone: PlayerTone.light,
      speed: 150,
      animated: false,
      colors: [0xBB5500, 0x008877, 0x445566],
      wallpaperId: 123,
      miniPlayerLiquidGlass: false,
    );
    expect(PlayerTheme.fromJson(theme.toJson()), theme);
    expect(PlayerTheme.fromJson('not JSON'), PlayerTheme.defaults);
    expect(
        PlayerTheme.fromJson(
            '{"source":1,"colors":[1,2,-1],"speed":999,"wallpaperId":"../file"}'),
        PlayerTheme.defaults.copyWith(speed: 200));
  });

  test('old themes and malformed values leave mini player glass enabled', () {
    for (final json in [null, '{}', '{"miniPlayerLiquidGlass":"false"}']) {
      expect(PlayerTheme.fromJson(json).miniPlayerLiquidGlass, isTrue);
    }
    expect(
        PlayerTheme.fromJson('{"miniPlayerLiquidGlass":false}')
            .miniPlayerLiquidGlass,
        isFalse);
  });

  test(
      'lyrics control styles round-trip and retain glass as the legacy default',
      () {
    for (final json in [null, '{}', '{"lyricsTransportStyle":"future"}']) {
      expect(PlayerTheme.fromJson(json).lyricsTransportStyle,
          LyricsTransportStyle.liquidGlass);
    }
    for (final style in LyricsTransportStyle.values) {
      final theme = PlayerTheme.defaults.copyWith(lyricsTransportStyle: style);
      expect(PlayerTheme.fromJson(theme.toJson()), theme);
      expect(theme.copyWith(speed: 123).lyricsTransportStyle, style);
    }
  });

  test('older and unknown flow modes fall back without losing other options',
      () {
    for (final raw in ['{"speed":150}', '{"speed":150,"flowMode":"future"}']) {
      expect(
          PlayerTheme.fromJson(raw), PlayerTheme.defaults.copyWith(speed: 150));
    }
    for (final mode in PlayerFlowMode.values) {
      final theme = PlayerTheme.defaults.copyWith(flowMode: mode);
      expect(PlayerTheme.fromJson(theme.toJson()).flowMode, mode);
      final wall = theme.copyWith(source: PlayerBackgroundSource.wallpaper);
      expect(wall.activeMode, PlayerFlowMode.classic);
      expect(wall.copyWith(source: PlayerBackgroundSource.preset).activeMode,
          mode);
    }
  });

  test('lyric pronunciation is enabled by default and saved independently', () {
    for (final raw in [null, '{}', '{"lyricsShowPronunciation":0}']) {
      expect(PlayerTheme.fromJson(raw).lyricsShowPronunciation, isTrue);
    }
    final saved = PlayerTheme.defaults.copyWith(lyricsShowPronunciation: false);
    expect(PlayerTheme.fromJson(saved.toJson()), saved);
    expect(saved.copyWith(lyricsWordByWord: false).lyricsShowPronunciation,
        isFalse);
  });

  test('lyric text scale defaults, clamps, and round-trips', () {
    expect(PlayerTheme.fromJson('{}').lyricsTextScale, 1);
    expect(PlayerTheme.fromJson('{"lyricsTextSize":"120"}').lyricsTextSize, 100);
    expect(PlayerTheme.fromJson('{"lyricsTextSize":700}').lyricsTextSize, 140);
    expect(PlayerTheme.fromJson('{"lyricsTextSize":0}').lyricsTextSize, 80);
    final theme = PlayerTheme.defaults.copyWith(lyricsTextSize: 125);
    expect(theme.lyricsTextScale, 1.25);
    expect(PlayerTheme.fromJson(theme.toJson()), theme);
    expect(theme.copyWith(lyricsWordByWord: false).lyricsTextSize, 125);
  });

  test('word-by-word lyrics round-trip and default to on in legacy settings',
      () {
    for (final raw in [null, '{}', '{"lyricsWordByWord":"false"}']) {
      expect(PlayerTheme.fromJson(raw).lyricsWordByWord, isTrue);
    }
    final theme = PlayerTheme.defaults.copyWith(lyricsWordByWord: false);
    expect(PlayerTheme.fromJson(theme.toJson()), theme);
    expect(
        theme
            .copyWith(lyricsTransportStyle: LyricsTransportStyle.none)
            .lyricsWordByWord,
        isFalse);
  });

  testWidgets(
      'bloom casts the actual left and right edges and retargets mid-fade',
      (tester) async {
    final urls = await _sampleCovers(tester, const [
      [Color(0xffff0011), Color(0xff0033ff)],
      [Color(0xff0033ff), Color(0xffff0011)],
      [Colors.green],
    ]);
    final key = GlobalKey();
    Future<Uint8List> mount(String url, {bool animated = true}) async {
      await tester.pumpWidget(MediaQuery(
          data: const MediaQueryData(),
          child: Center(
            child: RepaintBoundary(
                key: key,
                child: SizedBox.square(
                  dimension: 400,
                  child: PlayerFlow(
                    theme: PlayerTheme.defaults.copyWith(
                        flowMode: PlayerFlowMode.bloom, animated: animated),
                    imageUrl: url,
                    playing: false,
                    bloomAtCover: true,
                    child: const Center(
                        child: SizedBox.square(
                            dimension: 200,
                            child: Stack(
                                alignment: Alignment.center,
                                fit: StackFit.expand,
                                clipBehavior: Clip.none,
                                children: [
                                  PlayerBloom(),
                                  ColoredBox(color: Colors.black)
                                ]))),
                  ),
                )),
          )));
      return _flowPixels(tester, key);
    }

    int redMinusBlue(Uint8List pixels, int x) {
      final index = (50 * 100 + x) * 4;
      return pixels[index] - pixels[index + 2];
    }

    final first = await mount(urls.first);
    expect(redMinusBlue(first, 22), greaterThan(55));
    expect(redMinusBlue(first, 78), lessThan(-55));
    expect(await mount(urls[1]), first);
    await _frames(tester, 56);
    final reversed = await _flowPixels(tester, key);
    expect(redMinusBlue(reversed, 22), lessThan(-55));
    expect(redMinusBlue(reversed, 78), greaterThan(55));
    await mount(urls[0]);
    await _frames(tester, 10);
    final middle = await _flowPixels(tester, key);
    expect(_meanRgbDelta(middle, await mount(urls[2])), lessThan(1));
    await tester.pumpAndSettle();
    expect(
        await _flowPixels(tester, key), await mount(urls[2], animated: false));
    expect(await mount('', animated: false), isNot(equals(first)));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('cover bloom changes shape and settles when playback pauses',
      (tester) async {
    final url = (await _sampleCovers(tester, const [
      [Color(0xff1683ed), Color(0xffee4d9d)],
    ]))
        .single;
    final key = GlobalKey();
    Future<void> mount({bool playing = true, bool reduce = false}) async {
      await tester.pumpWidget(MediaQuery(
        data: MediaQueryData(disableAnimations: reduce),
        child: Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox.square(
              dimension: 400,
              child: PlayerFlow(
                theme: PlayerTheme.defaults.copyWith(
                    flowMode: PlayerFlowMode.bloom, tone: PlayerTone.dark),
                imageUrl: url,
                playing: playing,
                bloomAtCover: true,
                child: const Center(
                  child: SizedBox.square(
                    dimension: 200,
                    child: Stack(
                      alignment: Alignment.center,
                      clipBehavior: Clip.none,
                      fit: StackFit.expand,
                      children: [
                        PlayerBloom(rimRadius: 18),
                        ClipRRect(
                            borderRadius: BorderRadius.all(Radius.circular(18)),
                            child: ColoredBox(color: Colors.black)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ));
    }

    await mount();
    final initial = await _flowPixels(tester, key);
    await _frames(tester, 165);
    final moved = await _flowPixels(tester, key);
    expect(_meanRgbDelta(initial, moved), greaterThan(1));
    // Away from the cover the light must both recede and grow over the cycle.
    var brighter = 0, dimmer = 0;
    for (var i = 0; i < initial.length; i += 4) {
      final delta = moved[i] +
          moved[i + 1] +
          moved[i + 2] -
          initial[i] -
          initial[i + 1] -
          initial[i + 2];
      if (delta > 35) brighter++;
      if (delta < -35) dimmer++;
    }
    expect(brighter, greaterThan(100));
    expect(dimmer, greaterThan(100));
    await mount(playing: false);
    await _frames(tester, 54);
    final paused = await _flowPixels(tester, key);
    await _frames(tester, 45);
    expect(await _flowPixels(tester, key), paused);
    expect(tester.binding.transientCallbackCount, 0);
    await mount(reduce: true);
    expect(await _flowPixels(tester, key), initial);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets(
      'only visible moving glass reacts to low bands and releases the feed',
      (tester) async {
    final signals = StreamController<VisualizerFrame>.broadcast(sync: true);
    addTearDown(signals.close);
    const key = ValueKey('sample');
    Future<void> mount(
        {PlayerFlowMode mode = PlayerFlowMode.obsidian,
        bool active = true,
        bool playing = true,
        bool reduced = false,
        bool animated = true}) async {
      await tester.pumpWidget(MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: PlayerViewActivity(
            active: active,
            child: PlayerFlow(
              theme: PlayerTheme.defaults
                  .copyWith(flowMode: mode, animated: animated),
              imageUrl: '',
              frames: signals.stream,
              playing: playing,
              child: const SizedBox(key: key),
            )),
      ));
    }

    double bass() => tester
        .widget<PlayerLighting>(find.byType(PlayerLighting))
        .frame
        .value
        .bass;
    void peak(int band) => signals.add(VisualizerFrame.live(
        Float32List(VisualizerFrame.bands)..[band] = 1,
        Float32List(VisualizerFrame.samples)));
    await mount();
    expect(signals.hasListener, isTrue);
    peak(44);
    await _frames(tester, 8);
    expect(bass(), 0);
    peak(2);
    await _frames(tester, 6);
    expect(bass(), inExclusiveRange(.6, 1));
    await _frames(tester, 80);
    expect(bass(), lessThan(.02));
    await mount(playing: false);
    expect(signals.hasListener, isFalse);
    await mount(active: false);
    expect(signals.hasListener, isFalse);
    await mount(reduced: true);
    expect(signals.hasListener, isFalse);
    await mount(animated: false);
    expect(signals.hasListener, isFalse);
    await mount();
    expect(signals.hasListener, isTrue);
    for (final mode in [
      PlayerFlowMode.aurora,
      PlayerFlowMode.bloom,
      PlayerFlowMode.classic
    ]) {
      await mount(mode: mode);
      expect(signals.hasListener, isFalse);
    }
    await mount();
    await tester.pumpWidget(const SizedBox());
    expect(signals.hasListener, isFalse);
  });

  test('artwork preserves separate vivid colors and rejects neutrals', () {
    final grey =
        _artworkSample([0x010101ff, 0xccccccff, 0x00ff0000, 0xffffffff]);
    expect(ArtworkGlowColor.palette(grey), isNull);
    expect(ArtworkGlowColor.palette(_artworkSample([0xfbfaffff, 0x181619ff])),
        isNull);
    expect(
        ArtworkGlowColor.palette(
            _artworkSample([0xff0000ff, ...List.filled(50, 0x888888ff)])),
        isNull);
    final palette = ArtworkGlowColor.palette(_artworkSample([
      0xff0000ff,
      0xff0000ff,
      0x0000ffff,
      0x888888ff,
    ]))!;
    expect(HSVColor.fromColor(palette.$1).hue, closeTo(0, 1));
    expect(HSVColor.fromColor(palette.$2).hue, closeTo(240, 1));
    expect(palette.$3, isNot(palette.$1));
    expect(
        palette.$4.computeLuminance(), lessThan(palette.$1.computeLuminance()));
    final single =
        ArtworkGlowColor.palette(_artworkSample([0xf5a438ff, 0xeea33aff]))!;
    expect(HSVColor.fromColor(single.$2).hue,
        closeTo(HSVColor.fromColor(single.$1).hue, 15));
    expect(HSVColor.fromColor(single.$2).value, lessThan(.8));
  });

  test('dark green covers retain their hue and depth', () {
    for (final rgb in [0x203526, 0x20452e]) {
      final cover = HSVColor.fromColor(Color(0xff000000 | rgb));
      final palette = ArtworkGlowColor.palette(
          _artworkSample([for (var i = 0; i < 24; i++) rgb << 8 | 0xff]))!;
      final primary = HSVColor.fromColor(palette.$1);
      // Converting a dark swatch back to 8-bit RGB can shift hue by a degree.
      expect(primary.hue, closeTo(cover.hue, 2));
      expect(primary.value, closeTo(cover.value, .05));
      expect(primary.saturation, greaterThan(cover.saturation));
      expect(HSVColor.fromColor(palette.$2).value, lessThan(cover.value + .07));
      expect(HSVColor.fromColor(palette.$4).value, lessThan(cover.value));

      expect(const PlayerColors(false).fitArtwork(palette.$1), palette.$1);
    }
  });

  test('nearly white and black pixels do not replace cover pigment', () {
    final pigment = List.filled(24, 0x2d62c1ff);
    final clean = ArtworkGlowColor.palette(_artworkSample(pigment));
    for (final neutral in [0xfffaffff, 0x151416ff]) {
      expect(
        ArtworkGlowColor.palette(
          _artworkSample([...List.filled(200, neutral), ...pigment]),
        ),
        clean,
      );
    }
    const dark = PlayerColors(false);
    const light = PlayerColors(true);
    expect(dark.fitArtwork(Colors.white).computeLuminance(), lessThan(.125));
    expect(light.fitArtwork(Colors.black).computeLuminance(), greaterThan(.38));
  });

  test('related dark hues win over a smaller vivid patch', () {
    int rgba(double hue, double value) =>
        (HSVColor.fromAHSV(1, hue, .85, value).toColor().toARGB32() &
                0xffffff) <<
            8 |
        0xff;
    final swatches = _artworkSample([
      ...List.filled(18, rgba(133, .28)),
      ...List.filled(18, rgba(146, .32)),
      ...List.filled(18, rgba(160, .35)),
      ...List.filled(20, rgba(0, .94)),
    ]);
    final mix = ArtworkGlowColor.palette(swatches)!;
    expect(HSVColor.fromColor(mix.$1).hue, inInclusiveRange(133, 160));
    expect(HSVColor.fromColor(mix.$2).hue, closeTo(0, 1));

    final reds =
        ArtworkGlowColor.palette(_artworkSample([rgba(357, .5), rgba(3, .5)]))!;
    final redHue = HSVColor.fromColor(reds.$1).hue;
    expect(((redHue + 180) % 360 - 180).abs(), lessThan(3));
  });

  test('a supported accent outranks nearby hues without admitting noise', () {
    final palette = ArtworkGlowColor.palette(_artworkSample([
      ...List.filled(480, 0x1669d5ff),
      ...List.filled(70, 0x6123cfff),
      ...List.filled(24, 0xf44c9dff),
      ...List.filled(2, 0x44ec47ff),
    ]))!;
    expect(HSVColor.fromColor(palette.$1).hue, inInclusiveRange(207, 230));
    expect(HSVColor.fromColor(palette.$2).hue, inInclusiveRange(320, 340));
    expect(HSVColor.fromColor(palette.$3).hue, inInclusiveRange(250, 275));

    final blue = List.filled(574, 0x1669d5ff);
    expect(
        ArtworkGlowColor.palette(
            _artworkSample([...blue, 0x44ec47ff, 0x44ec47ff])),
        ArtworkGlowColor.palette(_artworkSample(blue)));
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
          colors.fitArtwork(source),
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

  for (final tone in [PlayerTone.dark, PlayerTone.light]) {
    testWidgets('new flow styles move, freeze and keep lyrics legible in $tone',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      // Both physical dimensions must align to the 1/8 capture grid; a partial
      // last row otherwise returns premultiplied RGB against transparent black.
      tester.view.physicalSize = const Size(376, 808);
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      final colors = PlayerColors(tone == PlayerTone.light);
      final platform = tester.binding.platformDispatcher;
      platform.platformBrightnessTestValue =
          colors.light ? Brightness.dark : Brightness.light;
      addTearDown(platform.clearPlatformBrightnessTestValue);
      final staticFrames = <Uint8List>[];
      for (final mode in PlayerFlowMode.values.skip(1)) {
        Future<Uint8List> render(
            {bool reduced = false,
            bool animated = true,
            PlayerBackgroundSource source =
                PlayerBackgroundSource.preset}) async {
          await tester.pumpWidget(MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: Theme(
                data: colors.light
                    ? AppTheme().lightThemeData
                    : AppTheme().defaultThemeData,
                child: RepaintBoundary(
                    key: key,
                    child: PlayerFlow(
                      theme: PlayerTheme.defaults.copyWith(
                          tone: PlayerTone.system,
                          flowMode: mode,
                          source: source,
                          animated: animated,
                          colors: [0xffffff, 0, 0x00ffff]),
                      imageUrl: '',
                      playing: true,
                    ))),
          ));
          return _flowPixels(tester, key, pixelRatio: .125);
        }

        final initial = await render(animated: false);
        expect(await render(reduced: true), initial);
        expect(tester.binding.transientCallbackCount, 0);
        for (final other in staticFrames) {
          expect(_meanRgbDelta(other, initial), greaterThan(4),
              reason: mode.name);
        }
        staticFrames.add(initial);
        await render();
        await _frames(tester, 114);
        final moved = await _flowPixels(tester, key, pixelRatio: .125);
        expect(_meanRgbDelta(initial, moved), greaterThan(.1),
            reason: mode.name);
        expect(await render(reduced: true), initial);
        final custom = await render(
            animated: false, source: PlayerBackgroundSource.custom);
        expect(_meanRgbDelta(custom, initial), greaterThan(.5),
            reason: mode.name);
        for (final pixels in [initial, moved, custom]) {
          var contrast = double.infinity;
          for (var i = 0; i < pixels.length; i += 4) {
            expect(pixels[i + 3], 255);
            final bg =
                Color.fromARGB(255, pixels[i], pixels[i + 1], pixels[i + 2]);
            final ink = Color.alphaBlend(colors.secondary, bg);
            final ratio =
                (bg.computeLuminance() + .05) / (ink.computeLuminance() + .05);
            final value = colors.light ? ratio : 1 / ratio;
            if (value < contrast) contrast = value;
          }
          expect(contrast, greaterThanOrEqualTo(4.5), reason: mode.name);
        }
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('flow ramps, freezes out of view, and honors reduced motion',
      (tester) async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() =>
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    final key = GlobalKey();
    Future<void> mount(
        {bool reduced = false,
        bool playing = true,
        bool animated = true,
        bool active = true,
        bool tickerEnabled = true,
        PlayerTone tone = PlayerTone.dark}) async {
      await tester.pumpWidget(MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: TickerMode(
            enabled: tickerEnabled,
            child: PlayerViewActivity(
              active: active,
              child: RepaintBoundary(
                  key: key,
                  child: PlayerFlow(
                      theme: PlayerTheme.defaults
                          .copyWith(animated: animated, tone: tone),
                      imageUrl: '',
                      playing: playing)),
            ),
          )));
    }

    Future<Uint8List> pixels() => _flowPixels(tester, key);
    await mount();
    final dark = await pixels();
    await _frames(tester, 45);
    final playing = await pixels();
    expect(playing, isNot(equals(dark)));
    await mount(playing: false);
    await _frames(tester, 22);
    final braking = await pixels();
    expect(braking, isNot(equals(playing)));
    await _frames(tester, 24);
    final paused = await pixels();
    expect(paused, isNot(equals(braking)));
    await tester.pumpAndSettle();
    expect(await pixels(), paused);
    await mount();
    await _frames(tester, 32);
    final resumed = await pixels();
    expect(resumed, isNot(equals(paused)));

    await mount(active: false);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pump(const Duration(seconds: 2));
    expect(await pixels(), resumed);
    await mount(tickerEnabled: false);
    expect(tester.binding.transientCallbackCount, 0);
    expect(await pixels(), resumed);
    await mount();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(tester.binding.transientCallbackCount, 0);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump(const Duration(seconds: 2));
    expect(await pixels(), resumed);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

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
    (PlayerTone.dark, const Size(1580, 880)),
  ]) {
    testWidgets('flow drifts slowly and stays legible at $size in $tone',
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
            theme: PlayerTheme.defaults
                .copyWith(source: PlayerBackgroundSource.preset, tone: tone),
            imageUrl: '',
            playing: true,
          ),
        ),
      ));
      final before = await _flowPixels(tester, key);
      await _frames(tester, 40);
      final shortDelta = _meanRgbDelta(before, await _flowPixels(tester, key));
      await _frames(tester, 240);
      final after = await _flowPixels(tester, key);
      final longDelta = _meanRgbDelta(before, after);
      expect(shortDelta, inExclusiveRange(0, 3));
      expect(longDelta, greaterThan(2));
      expect(longDelta, greaterThan(shortDelta * 2));

      final light = tone == PlayerTone.light;
      final ink = PlayerColors(light).secondary;
      var minContrast = double.infinity;
      for (var i = 0; i < after.length; i += 4) {
        expect(after[i + 3], 255);
        final bg = Color.fromARGB(255, after[i], after[i + 1], after[i + 2]);
        final bgL = bg.computeLuminance() + .05;
        final inkL = Color.alphaBlend(ink, bg).computeLuminance() + .05;
        final contrast = light ? bgL / inkL : inkL / bgL;
        if (contrast < minContrast) minContrast = contrast;
      }
      expect(minContrast, greaterThanOrEqualTo(4.5));
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('artwork cross-fades while paused and retargets without a jump',
      (tester) async {
    final urls = await _sampleCovers(tester, const [
      [Colors.red],
      [Colors.cyan],
      [Colors.amber]
    ]);

    final key = GlobalKey();
    Future<Uint8List> mount(String url, {bool reduced = false}) async {
      await tester.pumpWidget(MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: RepaintBoundary(
          key: key,
          child: PlayerFlow(
            theme: PlayerTheme.defaults.copyWith(tone: PlayerTone.dark),
            imageUrl: url,
            playing: false,
          ),
        ),
      ));
      return _flowPixels(tester, key);
    }

    final initial = await mount(urls[0]);
    expect(await mount(urls[1]), initial);
    await _frames(tester, 34);
    final halfway = await _flowPixels(tester, key);
    expect(_meanRgbDelta(initial, halfway), greaterThan(5));
    expect(await mount(urls[2]), halfway);
    await _frames(tester, 70);
    final settled = await _flowPixels(tester, key);
    expect(_meanRgbDelta(halfway, settled), greaterThan(5));
    expect(tester.binding.transientCallbackCount, 0);
    expect(await mount(urls[2], reduced: true), settled);
    expect(await mount(urls[0], reduced: true), initial);
    expect(tester.binding.transientCallbackCount, 0);

    expect(await mount(urls[0]), initial);
    expect(await mount(''), initial);
    await _frames(tester, 72);
    final fallback = await _flowPixels(tester, key);
    expect(_meanRgbDelta(initial, fallback), greaterThan(5));
    expect(await mount('', reduced: true), fallback);
  });

  testWidgets('forest cover stays recognizably green without obscuring text',
      (tester) async {
    final url = (await _sampleCovers(tester, const [
      [
        Color(0xff25452b),
        Color(0xff24543b),
        Color(0xff255644),
        Color(0xffbd773c)
      ],
    ]))
        .single;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 812);
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    for (final light in [false, true]) {
      await tester.pumpWidget(MediaQuery(
        data: MediaQueryData.fromView(tester.view),
        child: RepaintBoundary(
          key: key,
          child: PlayerFlow(
            theme: PlayerTheme.defaults.copyWith(
              animated: false,
              tone: light ? PlayerTone.light : PlayerTone.dark,
            ),
            imageUrl: url,
            playing: false,
          ),
        ),
      ));
      final pixels = await _flowPixels(tester, key);
      final ink = PlayerColors(light).secondary;
      var green = 0;
      var minContrast = double.infinity;
      for (var i = 0; i < pixels.length; i += 4) {
        final r = pixels[i], g = pixels[i + 1], b = pixels[i + 2];
        if (g - r >= 9 && g - b >= 9) green++;
        final bg = Color.fromARGB(255, r, g, b);
        final bgL = bg.computeLuminance() + .05;
        final inkL = Color.alphaBlend(ink, bg).computeLuminance() + .05;
        final contrast = light ? bgL / inkL : inkL / bgL;
        if (contrast < minContrast) minContrast = contrast;
      }
      expect(green / (pixels.length ~/ 4), greaterThan(.60),
          reason: 'light=$light');
      expect(minContrast, greaterThanOrEqualTo(4.5));
    }
  });

  testWidgets(
      'saturated blue and pink cover yields a blue field with a violet lift',
      (tester) async {
    final url = (await _sampleCovers(tester, const [
      [
        Color(0xff155bbe),
        Color(0xff2878d5),
        Color(0xff1d53b7),
        Color(0xff24356b),
        Color(0xffd98fce),
        Color(0xfff4a8db),
      ]
    ]))
        .single;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    Future<Uint8List> render(ThemeData appTheme, {PlayerTone? tone}) async {
      await tester.pumpWidget(MediaQuery(
        data: MediaQueryData.fromView(tester.view),
        child: Theme(
          data: appTheme,
          child: RepaintBoundary(
            key: key,
            child: PlayerFlow(
              theme: PlayerTheme.defaults.copyWith(animated: false, tone: tone),
              imageUrl: url,
              playing: false,
            ),
          ),
        ),
      ));
      return _flowPixels(tester, key);
    }

    final pixels = await render(ThemeData.light());
    Color at(Uint8List pixels, int x, int y) {
      final i = (y * 90 + x) * 4;
      return Color.fromARGB(255, pixels[i], pixels[i + 1], pixels[i + 2]);
    }

    final top = HSVColor.fromColor(at(pixels, 10, 18));
    final bottom = HSVColor.fromColor(at(pixels, 55, 180));
    expect(top.hue, greaterThan(bottom.hue + 20));
    expect(bottom.hue, inInclusiveRange(195, 232));
    expect(bottom.saturation, greaterThan(.66));
    expect(bottom.value, greaterThan(.46));
    expect(pixels, await render(ThemeData.dark()));
    final light = await render(ThemeData.light(), tone: PlayerTone.light);
    final lightBlue = HSVColor.fromColor(at(light, 55, 180));
    expect(lightBlue.hue, closeTo(bottom.hue, 4));
    expect(lightBlue.saturation, greaterThan(.38));
    expect(lightBlue.value, greaterThan(bottom.value));
  });

  testWidgets('classic gives a small pink accent its own visible region',
      (tester) async {
    final url = (await _sampleCovers(tester, [
      [
        ...List.filled(20, const Color(0xff1669d5)),
        ...List.filled(3, const Color(0xff6123cf)),
        const Color(0xfff44c9d),
      ]
    ]))
        .single;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    for (final light in [false, true]) {
      await tester.pumpWidget(MediaQuery(
        data: MediaQueryData.fromView(tester.view),
        child: RepaintBoundary(
          key: key,
          child: PlayerFlow(
            theme: PlayerTheme.defaults.copyWith(
                animated: false,
                tone: light ? PlayerTone.light : PlayerTone.dark),
            imageUrl: url,
            playing: false,
          ),
        ),
      ));
      final pixels = await _flowPixels(tester, key);
      final ink = PlayerColors(light).secondary;
      var pink = 0, blue = 0;
      var minContrast = double.infinity;
      for (var i = 0; i < pixels.length; i += 4) {
        final c = Color.fromARGB(255, pixels[i], pixels[i + 1], pixels[i + 2]);
        final hsv = HSVColor.fromColor(c);
        if (hsv.hue >= 300 && hsv.hue <= 352 && hsv.saturation >= .25) pink++;
        if (hsv.hue >= 198 && hsv.hue <= 239 && hsv.saturation >= .30) blue++;
        final bgL = c.computeLuminance() + .05;
        final inkL = Color.alphaBlend(ink, c).computeLuminance() + .05;
        final contrast = light ? bgL / inkL : inkL / bgL;
        if (contrast < minContrast) minContrast = contrast;
      }
      expect(pink / (pixels.length ~/ 4), greaterThan(.08),
          reason: 'light=$light');
      expect(blue / (pixels.length ~/ 4), greaterThan(.40),
          reason: 'light=$light');
      expect(minContrast, greaterThanOrEqualTo(4.5));
    }
  });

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
    final source = File('assets/icons/astertune_icon.png').absolute;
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

  testWidgets(
      'all four choices update the preview without changing the color source',
      (tester) async {
    final settings = await mountSettings(tester, const Size(375, 812));
    final l =
        AppLocalizations.of(tester.element(find.byType(PlayerThemeSettings)))!;
    final initial = settings.state.playerTheme;
    for (final (label, mode) in [
      (l.playerThemeFlowAurora, PlayerFlowMode.aurora),
      (l.playerThemeFlowObsidian, PlayerFlowMode.obsidian),
      (l.playerThemeFlowBloom, PlayerFlowMode.bloom),
      (l.playerThemeFlowClassic, PlayerFlowMode.classic),
    ]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(settings.state.playerTheme, initial.copyWith(flowMode: mode));
      expect(tester.widget<PlayerFlow>(find.byType(PlayerFlow)).theme.flowMode,
          mode);
      expect(find.byType(ObsidianGlass),
          mode == PlayerFlowMode.obsidian ? findsOneWidget : findsNothing);
      expect(find.byType(PlayerBloom),
          mode == PlayerFlowMode.bloom ? findsOneWidget : findsNothing);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('motion switch, speed slider and reset update the preview',
      (tester) async {
    final settings = await mountSettings(tester, const Size(1100, 900));
    final labels =
        AppLocalizations.of(tester.element(find.byType(PlayerThemeSettings)))!;
    final toggle = find.descendant(
      of: find.widgetWithText(SettingToggleTile, labels.playerThemeMotion),
      matching: find.byType(BloomeeSwitch),
    );
    await tester.scrollUntilVisible(toggle, 100);
    await tester.tap(toggle);
    await tester.pump();
    expect(settings.state.playerTheme.animated, isTrue);
    await tester.ensureVisible(find.byType(Slider));
    await tester.pump();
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

      await tap(find.text(l.playerThemeLight));
      expect(settings.state.playerTheme.tone, PlayerTone.light);
      await tap(find.text(l.playerThemeDark));
      expect(settings.state.playerTheme.tone, PlayerTone.dark);
      final glass = find.descendant(
        of: find.widgetWithText(
            SettingToggleTile, l.playerThemeMiniPlayerGlass),
        matching: find.byType(BloomeeSwitch),
      );
      expect(settings.state.playerTheme.miniPlayerLiquidGlass, isTrue);
      await tap(glass);
      expect(settings.state.playerTheme.miniPlayerLiquidGlass, isFalse);
      await tap(glass);
      expect(settings.state.playerTheme.miniPlayerLiquidGlass, isTrue);
      await tap(find.text(l.playerThemeCustom));
      expect(settings.state.playerTheme.source, PlayerBackgroundSource.custom);
      await tap(find.byTooltip('${l.playerThemeColor} 2'));
      final slider = find.byType(Slider).first;
      await tester.ensureVisible(slider);
      await tester.tap(slider);
      await tester.pumpAndSettle();
      expect(settings.state.playerTheme.colors[1],
          isNot(PlayerTheme.defaults.colors[1]));
      final motion = find.descendant(
        of: find.widgetWithText(SettingToggleTile, l.playerThemeMotion),
        matching: find.byType(BloomeeSwitch),
      );
      await tester.scrollUntilVisible(motion, 100);
      final toggle = tester.widget<BloomeeSwitch>(motion);
      expect(toggle.onChanged == null, size.width == 740);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
