import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Only numeric IDs leave this store. Picker paths can be temporary and the
/// application container can move between launches on iOS.
class PlayerWallpaper {
  static Future<File> file(int id) async {
    final root = await getApplicationSupportDirectory();
    return File(p.join(root.path, 'player_wallpaper', '$id.png'));
  }

  static Future<int?> pick() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.image);
    if (result == null) return null;
    final path = result.files.single.path;
    if (path == null) throw const FormatException('No readable image');
    final id = DateTime.now().microsecondsSinceEpoch;
    final target = await file(id);
    try {
      await importImage(File(path), target);
      return id;
    } catch (_) {
      await remove(id);
      rethrow;
    }
  }

  /// Limit the decoded size, discard metadata and freeze animated images.
  static Future<void> importImage(File source, File target) async {
    if (await source.length() > 32 * 1024 * 1024) {
      throw const FormatException('Image too large');
    }
    final buffer = await ui.ImmutableBuffer.fromFilePath(source.path);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final scale =
          math.min(1.0, 2560 / math.max(descriptor.width, descriptor.height));
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).round()),
        targetHeight: math.max(1, (descriptor.height * scale).round()),
      );
      image = (await codec.getNextFrame()).image;
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) throw const FormatException('Invalid image');
      await target.parent.create(recursive: true);
      await target.writeAsBytes(bytes.buffer.asUint8List());
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  static Future<void> remove(int id) async {
    if (id == 0) return;
    try {
      await (await file(id)).delete();
    } on FileSystemException {
      // A missing or locked old copy must not revert a successful replacement.
    }
  }
}
