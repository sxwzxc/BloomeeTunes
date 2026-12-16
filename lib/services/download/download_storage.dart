import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// Local file access also covers SAF documents saved by older app versions.
class DownloadStorage {
  static const channel = MethodChannel('ls.bloomee/download_storage');
  static bool isDocument(String path) => path.startsWith('content://');

  static Uri mediaUri(String directory, String name) => isDocument(directory)
      ? Uri.parse(directory)
      : Uri.file(p.join(directory, name));

  static Future<bool> exists(String directory, String name) async {
    if (!isDocument(directory)) return File(p.join(directory, name)).exists();
    try {
      return await channel.invokeMethod<bool>('exists', {'uri': directory}) ??
          false;
    } on MissingPluginException {
      // Keep legacy Android records if restored on a different device.
      return false;
    }
  }

  static Future<void> delete(String directory, String name) async {
    if (isDocument(directory)) {
      await channel.invokeMethod<void>('delete', {'uri': directory});
    } else {
      final file = File(p.join(directory, name));
      if (await file.exists()) await file.delete();
    }
  }
}
