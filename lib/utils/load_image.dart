// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'dart:io';
import 'package:flutter/material.dart';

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
      path.startsWith('//')) return null;

  // This runs during build, so avoid hitting the disk on every rebuild.
  // Only hits are cached: a missing file may appear later (e.g. a finished
  // download), and a deleted one falls back via Image.file's errorBuilder.
  if (_existingLocalPaths.contains(path)) return File(path);
  final file = File(path);
  if (!file.existsSync()) return null;
  if (_existingLocalPaths.length >= 2000) _existingLocalPaths.clear();
  _existingLocalPaths.add(path);
  return file;
}

final Set<String> _existingLocalPaths = <String>{};

Widget _placeholderImage(String placeholderPath, BoxFit fit) {
  return Image(
    image: AssetImage(placeholderPath),
    fit: fit,
  );
}

Widget _buildLocalFileImage({
  required File file,
  required String placeholderPath,
  required BoxFit fit,
  double? width,
  double? height,
  int? cacheWidth,
}) {
  return Image.file(
    file,
    cacheWidth: cacheWidth,
    fit: fit,
    width: width,
    height: height,
    errorBuilder: (context, error, stackTrace) =>
        _placeholderImage(placeholderPath, fit),
  );
}

// Synchronous ImageProvider resolver
ImageProvider<Object> getImageProviderSync(
  String? imageUrl, {
  String? fallbackUrl,
  String placeholderUrl = "assets/icons/bloomee_new_logo_c.png",
}) {
  final file =
      _resolveLocalImageFile(imageUrl) ?? _resolveLocalImageFile(fallbackUrl);
  if (file != null) return FileImage(file);

  return AssetImage(placeholderUrl);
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
    this.placeholderUrl = "assets/icons/bloomee_new_logo_c.png",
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
    String placeholderUrl = "assets/icons/bloomee_new_logo_c.png",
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
    if (widget.width == null) return 500; // sensible default
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return (widget.width! * dpr).ceil().clamp(100, 1500);
  }

  @override
  Widget build(BuildContext context) {
    final content = _buildImageContent();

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

  Widget _buildImageContent() {
    final file = _resolveLocalImageFile(widget.imageUrl) ??
        _resolveLocalImageFile(widget.fallbackUrl);
    if (file == null)
      return _placeholderImage(widget.placeholderUrl, widget.fit);
    return _buildLocalFileImage(
      file: file,
      placeholderPath: widget.placeholderUrl,
      cacheWidth: _memCacheWidth,
      fit: widget.fit,
      width: widget.width,
      height: widget.height,
    );
  }
}

// Async ImageProvider resolver (unchanged API)
Future<ImageProvider> getImageProvider(
  String imageUrl, {
  String placeholderUrl = "assets/icons/bloomee_new_logo_c.png",
}) async {
  return getImageProviderSync(imageUrl, placeholderUrl: placeholderUrl);
}
