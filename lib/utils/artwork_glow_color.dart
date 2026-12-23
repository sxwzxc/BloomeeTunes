import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:Bloomee/utils/load_image.dart';
import 'package:flutter/material.dart';

typedef FlowColors = (Color, Color, Color, Color);
typedef ArtworkColors = ({Color glow, FlowColors? flow, ByteData pixels});

/// A bright rim light and a separate four-color backdrop from the same sample.
///
/// The cover is decoded at 24x24 (576 pixels), so this is far cheaper than a
/// full palette pass and safe to run on the UI isolate. Results are cached
/// per URL and concurrent requests for the same URL share one decode.
class ArtworkGlowColor {
  ArtworkGlowColor._();

  static const sampleSize = 24;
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
    final stream = ResizeImage(
      provider,
      width: sampleSize,
      height: sampleSize,
      // The directional texture indexes a fixed grid, including for tiny icons.
      allowUpscaling: true,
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
      final color = (glow: _pick(data), flow: palette(data), pixels: data);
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
    const degreesPerBin = 360 / bins;
    final masses = List.filled(bins, 0.0);
    final scores = List.filled(bins, 0.0);
    final hues = List.filled(bins, 0.0);
    final saturations = List.filled(bins, 0.0);
    final values = List.filled(bins, 0.0);
    final pigmentWeights = List.filled(bins, 0.0);
    var opaque = 0;
    var chromatic = 0;
    for (var i = 0; i + 3 < data.lengthInBytes; i += 4) {
      if (data.getUint8(i + 3) < 160) continue;
      opaque++;
      final hsv = HSVColor.fromColor(Color.fromARGB(
          255, data.getUint8(i), data.getUint8(i + 1), data.getUint8(i + 2)));
      final chroma = hsv.saturation * hsv.value;
      // Muted shadows can still carry the main hue of a cover. Keep the
      // stricter chroma threshold for highlights that are almost neutral.
      if (hsv.value < .12 || chroma < .055 + .035 * hsv.value) continue;
      chromatic++;
      final nearest = (hsv.hue / degreesPerBin).round();
      // Let neighboring bins pool votes for a single broad color family.
      // Average offsets around each center so reds can straddle 0 degrees.
      for (var j = nearest - 1; j <= nearest + 1; j++) {
        final bucket = j % bins;
        final delta = hsv.hue - j * degreesPerBin;
        final weight = (.68 + .32 * chroma) * (1 - delta.abs() / 27);
        masses[bucket] += weight;
        scores[bucket] += weight * hsv.saturation;
        // Pick the hue family by coverage, but let vivid pixels describe it
        // so a navy silhouette does not mute the blue sky surrounding it.
        final pigment = weight * (.35 + chroma);
        pigmentWeights[bucket] += pigment;
        hues[bucket] += delta * pigment;
        saturations[bucket] += hsv.saturation * pigment;
        values[bucket] += hsv.value * pigment;
      }
    }
    if (chromatic == 0 || chromatic / opaque < .025) return null;

    final order = List.generate(bins, (i) => i)
      ..sort((a, b) => masses[b].compareTo(masses[a]));
    HSVColor sampled(int i) => HSVColor.fromAHSV(
        1,
        (i * degreesPerBin + hues[i] / pigmentWeights[i]) % 360,
        saturations[i] / pigmentWeights[i],
        values[i] / pigmentWeights[i]);
    final primary = sampled(order.first);
    // A small accent still needs several supporting pixels on a real sleeve,
    // but it does not need to occupy a fixed fraction of the dominant hue.
    final threshold = math.max(.56, opaque * .012);
    final candidates = order
        .skip(1)
        .where((i) => masses[i] >= threshold)
        .map((i) => (color: sampled(i), index: i))
        .toList();
    final selected = [primary];
    while (selected.length < 3) {
      HSVColor? best;
      var bestScore = 0.0;
      for (final (:color, :index) in candidates) {
        final distance = selected
            .map((other) => ((other.hue - color.hue + 180) % 360 - 180).abs())
            .reduce(math.min);
        if (distance < 29) continue;
        final vividness = scores[index] / masses[index];
        final score = math.pow(masses[index], .30) *
            (.44 + .56 * vividness) *
            (.27 + .73 * (distance / 100).clamp(0.0, 1.0));
        if (score > bestScore) {
          best = color;
          bestScore = score;
        }
      }
      if (best == null) break;
      selected.add(best);
    }

    Color tone(HSVColor color, double level, [double hueOffset = 0]) => color
        .withHue((color.hue + hueOffset) % 360)
        .withSaturation((color.saturation * 1.28 + .035).clamp(.25, .98))
        .withValue((.08 + color.value * level).clamp(.12, .76))
        .toColor();
    final shadow = selected.reduce((a, b) => a.value < b.value ? a : b);
    return (
      tone(primary, .76),
      selected.length > 1 ? tone(selected[1], .73) : tone(primary, .76, 10),
      selected.length > 2 ? tone(selected[2], .73) : tone(primary, .60, -12),
      Color.lerp(tone(primary, .40), tone(shadow, .40), .30)!,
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
