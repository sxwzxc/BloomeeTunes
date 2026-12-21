import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

abstract final class WindowsFileTools {
  static bool supportsTags(String path) => p.extension(path).toLowerCase() == '.flac';

  static String renameTarget(String source, String stem) {
    final name = stem.trim();
    if (name.isEmpty || name.length > 160 || name.endsWith('.') ||
        name.contains(RegExp(r'[<>:"/\\|?*\x00-\x1f]')) ||
        RegExp(r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)', caseSensitive: false).hasMatch(name)) {
      throw const FormatException('Invalid Windows filename');
    }
    return p.join(p.dirname(source), '$name${p.extension(source)}');
  }

  static void moveWithoutReplacing(String source, String target) {
    if (!Platform.isWindows) throw UnsupportedError('Windows file operation');
    final move = DynamicLibrary.open('kernel32.dll').lookupFunction<
        Int32 Function(Pointer<Utf16>, Pointer<Utf16>),
        int Function(Pointer<Utf16>, Pointer<Utf16>)>('MoveFileW');
    using((arena) {
      final old = source.toNativeUtf16(allocator: arena);
      final next = target.toNativeUtf16(allocator: arena);
      if (move(old, next) == 0) {
        throw const FileSystemException('Could not rename without replacing an existing file');
      }
    });
  }

  static Future<void> updateTags(String path, Map<String, String> changes) async {
    if (!Platform.isWindows || !supportsTags(path)) {
      throw UnsupportedError('Tag editing is available for FLAC on Windows');
    }
    if (changes.isEmpty) return;
    final source = File(path);
    final before = await source.stat();
    if (before.type != FileSystemEntityType.file || before.size > 256 * 1024 * 1024 ||
        await FileSystemEntity.type(path, followLinks: false) != FileSystemEntityType.file) {
      throw const FileSystemException('Choose an ordinary FLAC file no larger than 256 MiB');
    }
    final stage = await source.parent.createTemp('.bloomee_tags_');
    var cleanup = true;
    try {
      final staged = await source.copy(p.join(stage.path, 'recording.flac'));
      final data = jsonEncode(changes);
      await _edit(staged.path, data);
      final current = await source.stat();
      if (current.type != FileSystemEntityType.file || current.size != before.size ||
          current.modified != before.modified || current.changed != before.changed) {
        throw const FileSystemException('The audio file changed before saving');
      }
      final backup = File(p.join(stage.path, 'original.flac'));
      if (!_replace(path, staged.path, backup.path)) {
        cleanup = !await backup.exists();
        if (!cleanup && !await source.exists()) {
          moveWithoutReplacing(backup.path, source.path);
          cleanup = true;
        }
        throw FileSystemException('Could not replace the FLAC; original retained',
            cleanup ? path : backup.path);
      }
    } finally {
      if (cleanup) {
        try { await stage.delete(recursive: true); } on FileSystemException { /* Staging only. */ }
      }
    }
  }

  static bool _replace(String source, String staged, String backup) {
    final replace = DynamicLibrary.open('kernel32.dll').lookupFunction<
        Int32 Function(Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Uint32, Pointer<Void>, Pointer<Void>),
        int Function(Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, int, Pointer<Void>, Pointer<Void>)>('ReplaceFileW');
    return using((arena) => replace(source.toNativeUtf16(allocator: arena),
        staged.toNativeUtf16(allocator: arena), backup.toNativeUtf16(allocator: arena),
        0, nullptr, nullptr) != 0);
  }

  static Future<void> _edit(String path, String changes) => Isolate.run(() {
    final dll = DynamicLibrary.open(p.join(p.dirname(Platform.resolvedExecutable), 'rust_lib_Bloomee.dll'));
    final edit = dll.lookupFunction<Int32 Function(Pointer<Utf8>, Pointer<Utf8>),
        int Function(Pointer<Utf8>, Pointer<Utf8>)>('bloomee_edit_staged_flac');
    using((arena) {
      if (edit(path.toNativeUtf8(allocator: arena), changes.toNativeUtf8(allocator: arena)) != 0) {
        throw const FormatException('The runtime could not preserve this FLAC file');
      }
    });
  });
}
