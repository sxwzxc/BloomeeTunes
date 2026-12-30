// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'dart:io';
import 'package:Bloomee/core/constants/app_brand.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'performance_probe.dart';

// Helpers

File? _resolveLocalImageFile(String? url) {
  if (url == null || url.trim().isEmpty) return null;

  final trimmed = url.trim();
  final parsed = Uri.tryParse(trimmed);

  String? path;
  if (parsed != null && parsed.scheme == 'file') {
    if (parsed.host.isNotEmpty) return null;
    try {
      path = parsed.toFilePath(windows: Platform.isWindows);
    } catch (_) {
      path = null;
    }
  }

  if (path == null && trimmed.startsWith('file://')) {
    final rawPath = trimmed.substring('file://'.length);
    if (rawPath.startsWith('/') ||
        rawPath.startsWith(r'\\') ||
        RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(rawPath)) {
      path = rawPath;
    }
  } else if (trimmed.startsWith('/') ||
      trimmed.startsWith(r'\\') ||
      RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(trimmed)) {
    path = trimmed;
  }

  if (path == null ||
      path.isEmpty ||
      path.startsWith(r'\\') ||
      path.startsWith('//')) {
    return null;
  }

  return File(p.normalize(path));
}

final _misses = <String, int>{};
final _missClock = Stopwatch()..start();
final _artworkRevision = ValueNotifier(0);

/// Imports and scans may make a previously missing path readable again.
void invalidateArtworkMisses() {
  _misses.clear();
  _artworkRevision.value++;
}

bool _recentlyFailed(String path) {
  final until = _misses.remove(path);
  if (until == null || until <= _missClock.elapsedMilliseconds) return false;
  _misses[path] = until;
  return true;
}

void _rememberMiss(String path) {
  PerformanceProbe.count(PerfEvent.artworkFailure);
  _misses.putIfAbsent(path, () => _missClock.elapsedMilliseconds + 20000);
  if (_misses.length > 512) _misses.remove(_misses.keys.first);
}

List<FileImage> localArtworkProviders(String? primary, [String? fallback]) {
  final files = <String, File>{};
  for (final url in [primary, fallback]) {
    final file = _resolveLocalImageFile(url);
    if (file != null && !_recentlyFailed(file.path)) files[file.path] = file;
  }
  return [for (final file in files.values) FileImage(file)];
}

Widget _placeholderImage(String placeholderPath, BoxFit fit) {
  return Image(
    image: AssetImage(placeholderPath),
    fit: fit,
  );
}

// Only resolves a local path. FileImage reads/decodes asynchronously.
ImageProvider<Object> getImageProviderSync(
  String? imageUrl, {
  String? fallbackUrl,
  String placeholderUrl = AppBrand.artwork,
}) {
  final ImageProvider<Object>? local =
      localArtworkProviders(imageUrl, fallbackUrl).firstOrNull;
  return local ?? AssetImage(placeholderUrl);
}

class LoadImageCached extends StatefulWidget {
  final String imageUrl;
  final String? fallbackUrl;
  final String placeholderUrl;
  final BoxFit fit;
  final double? width;
  final double? height;
  final BorderRadius? borderRadius;

  const LoadImageCached({
    Key? key,
    required this.imageUrl,
    this.placeholderUrl = AppBrand.artwork,
    this.fit = BoxFit.cover,
    this.fallbackUrl,
    this.width,
    this.height,
    this.borderRadius,
  }) : super(key: key);

  /// Creates a LoadImageCached that automatically fills all available space
  /// from its parent, making sizing fully deterministic and independent of
  /// the source image resolution.
  static Widget deterministic({
    Key? key,
    required String imageUrl,
    String? fallbackUrl,
    String placeholderUrl = AppBrand.artwork,
    BoxFit fit = BoxFit.cover,
    BorderRadius? borderRadius,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Resolve finite dimensions from the layout
        final w = constraints.maxWidth.isFinite ? constraints.maxWidth : null;
        final h = constraints.maxHeight.isFinite ? constraints.maxHeight : null;

        return LoadImageCached(
          key: key,
          imageUrl: imageUrl,
          fallbackUrl: fallbackUrl,
          placeholderUrl: placeholderUrl,
          fit: fit,
          width: w,
          height: h,
          borderRadius: borderRadius,
        );
      },
    );
  }

  @override
  State<LoadImageCached> createState() => _LoadImageCachedState();
}

class _LoadImageCachedState extends State<LoadImageCached> {
  /// Compute memCacheWidth based on explicit width + device pixel ratio
  /// for efficient memory usage while maintaining sharpness.
  int? get _memCacheWidth {
    if (widget.width == null && widget.height == null) return 500;
    if (widget.width == null) return null;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return (widget.width! * dpr).ceil().clamp(100, 1500);
  }

  /// Keep both decode dimensions bounded when a thumbnail has a non-square
  /// display box. Square artwork still shares the same cache key as before.
  int? get _memCacheHeight {
    if (widget.height == null) return null;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return (widget.height! * dpr).ceil().clamp(100, 1500);
  }

  @override
  Widget build(BuildContext context) {
    final cacheWidth = _memCacheWidth;
    final cacheHeight = _memCacheHeight;
    final content = ValueListenableBuilder<int>(
      valueListenable: _artworkRevision,
      builder: (context, revision, _) => _buildImageContent(
        localArtworkProviders(widget.imageUrl, widget.fallbackUrl),
        cacheWidth,
        cacheHeight,
        revision,
      ),
    );

    // Wrap with explicit size if provided — this is the key to deterministic rendering
    if (widget.width != null || widget.height != null) {
      return SizedBox(
        width: widget.width,
        height: widget.height,
        child: widget.borderRadius != null
            ? ClipRRect(borderRadius: widget.borderRadius!, child: content)
            : content,
      );
    }

    return widget.borderRadius != null
        ? ClipRRect(borderRadius: widget.borderRadius!, child: content)
        : content;
  }

  Widget _buildImageContent(List<FileImage> candidates, int? cacheWidth,
      int? cacheHeight, int revision,
      [int index = 0]) {
    final placeholder = _placeholderImage(widget.placeholderUrl, widget.fit);
    if (index >= candidates.length) return placeholder;
    final file = candidates[index];
    // Image supplies Flutter's scroll-aware deferral. ResizeImage keys share
    // pending decodes with the framework's bounded decoded-image cache.
    return Image(
      key: ValueKey((revision, file.file.path)),
      image: ResizeImage.resizeIfNeeded(cacheWidth, cacheHeight, file),
      fit: widget.fit,
      width: widget.width,
      height: widget.height,
      frameBuilder: (context, child, frame, synchronous) =>
          frame != null || synchronous ? child : placeholder,
      errorBuilder: (context, error, stackTrace) {
        if (revision == _artworkRevision.value) _rememberMiss(file.file.path);
        return _buildImageContent(
            candidates, cacheWidth, cacheHeight, revision, index + 1);
      },
    );
  }
}

// Async ImageProvider resolver (unchanged API)
Future<ImageProvider> getImageProvider(
  String imageUrl, {
  String placeholderUrl = AppBrand.artwork,
}) async {
  return getImageProviderSync(imageUrl, placeholderUrl: placeholderUrl);
}
