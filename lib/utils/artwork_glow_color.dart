import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:Bloomee/utils/load_image.dart';
import 'package:flutter/material.dart';

typedef FlowColors = (Color, Color, Color);
typedef ArtworkColors = ({Color glow, FlowColors? flow});

/// A bright rim light and up to three separated hues from the same sample.
///
/// The cover is decoded at 24x24 (576 pixels), so this is far cheaper than a
/// full palette pass and safe to run on the UI isolate. Results are cached
/// per URL and concurrent requests for the same URL share one decode.
class ArtworkGlowColor {
  ArtworkGlowColor._();

  static const _sampleSize = 24;
  static const _maxCache = 64;
  static final _cache = <String, ArtworkColors>{};
  static final _pending = <String, Future<ArtworkColors?>>{};

  static Color? cached(String url) => _cache[url]?.glow;
  static ArtworkColors? cachedColors(String url) => _cache[url];

  static Future<Color?> resolve(String url) async => (await colors(url))?.glow;

  static Future<ArtworkColors?> colors(String url) {
    if (url.isEmpty) return Future.value(null);
    final hit = _cache[url];
    if (hit != null) return Future.value(hit);
    return _pending[url] ??= _decode(url).whenComplete(() {
      _pending.remove(url);
    });
  }

  static Future<ArtworkColors?> _decode(String url) async {
    final provider = getImageProviderSync(url);
    // A missing cover resolves to the app logo, never sample it as artwork.
    if (provider is AssetImage) return null;
    final completer = Completer<ImageInfo?>();
    final stream = ResizeImage.resizeIfNeeded(
      _sampleSize,
      _sampleSize,
      provider,
    ).resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        stream.removeListener(listener);
        if (!completer.isCompleted) completer.complete(info);
      },
      onError: (_, __) {
        stream.removeListener(listener);
        if (!completer.isCompleted) completer.complete(null);
      },
    );
    stream.addListener(listener);

    final info = await completer.future;
    if (info == null) return null;
    try {
      final data =
          await info.image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return null;
      final color = (glow: _pick(data), flow: palette(data));
      _cache[url] = color;
      if (_cache.length > _maxCache) _cache.remove(_cache.keys.first);
      return color;
    } catch (_) {
      return null;
    } finally {
      info.dispose();
    }
  }

  /// Group by hue instead of averaging complementary colors into grey. Very
  /// dark, transparent and neutral pixels carry little usable chroma.
  static FlowColors? palette(ByteData data) {
    const bins = 24;
    final scores = List.filled(bins, 0.0);
    final hues = List.filled(bins, 0.0);
    for (var i = 0; i + 3 < data.lengthInBytes; i += 4) {
      if (data.getUint8(i + 3) < 160) continue;
      final hsv = HSVColor.fromColor(Color.fromARGB(
          255, data.getUint8(i), data.getUint8(i + 1), data.getUint8(i + 2)));
      if (hsv.value < .13 || hsv.saturation < .12) continue;
      final bucket = (hsv.hue / 360 * bins).floor() % bins;
      final weight = hsv.saturation * hsv.value;
      scores[bucket] += weight;
      hues[bucket] += hsv.hue * weight;
    }
    final selected = <double>[];
    final order = List.generate(bins, (i) => i)
      ..sort((a, b) => scores[b].compareTo(scores[a]));
    final threshold = math.max(.5, scores[order.first] * .035);
    for (final index in order) {
      if (scores[index] < threshold) break;
      final hue = hues[index] / scores[index];
      if (selected.every((h) => ((h - hue + 180) % 360 - 180).abs() >= 36)) {
        selected.add(hue);
        if (selected.length == 3) break;
      }
    }
    if (selected.isEmpty) return null;
    Color tone(double hue) =>
        HSVColor.fromAHSV(1, hue % 360, .85, .96).toColor();
    final primary = selected.first;
    return (
      tone(primary),
      tone(selected.length > 1 ? selected[1] : primary + 32),
      tone(selected.length > 2 ? selected[2] : primary - 26),
    );
  }

  /// Weighted towards vivid, reasonably lit pixels, then lifted to a bright
  /// tone so it reads as light hitting a glass edge rather than a fill.
  static Color _pick(ByteData data) {
    double r = 0, g = 0, b = 0, weight = 0;
    double ar = 0, ag = 0, ab = 0;
    var count = 0;
    for (var i = 0; i + 3 < data.lengthInBytes; i += 4) {
      final pr = data.getUint8(i) / 255.0;
      final pg = data.getUint8(i + 1) / 255.0;
      final pb = data.getUint8(i + 2) / 255.0;
      if (data.getUint8(i + 3) < 128) continue;
      ar += pr;
      ag += pg;
      ab += pb;
      count++;

      final max = math.max(pr, math.max(pg, pb));
      final min = math.min(pr, math.min(pg, pb));
      final sat = max == 0 ? 0.0 : (max - min) / max;
      if (max < 0.15 || sat < 0.12) continue;
      final w = sat * sat * max;
      r += pr * w;
      g += pg * w;
      b += pb * w;
      weight += w;
    }

    final Color base;
    if (weight > 0.5) {
      base = Color.from(
          alpha: 1, red: r / weight, green: g / weight, blue: b / weight);
    } else if (count > 0) {
      base = Color.from(
          alpha: 1, red: ar / count, green: ag / count, blue: ab / count);
    } else {
      return Colors.white;
    }

    final hsv = HSVColor.fromColor(base);
    // Greyscale sleeves keep a neutral, slightly cool light.
    if (hsv.saturation < 0.12) {
      return const Color(0xFFDDE4F0);
    }
    return hsv
        .withSaturation(hsv.saturation.clamp(0.45, 0.85))
        .withValue(0.95)
        .toColor();
  }
}
