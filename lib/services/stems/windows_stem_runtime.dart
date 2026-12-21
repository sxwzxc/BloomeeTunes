import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

abstract final class WindowsStemRuntime {
  static Future<int> capabilities() => Platform.isWindows
      ? Isolate.run(_probe) : Future.value(0);

  static int _probe() {
    try {
      final path = p.join(p.dirname(Platform.resolvedExecutable), 'rust_lib_Bloomee.dll');
      final probe = DynamicLibrary.open(path).lookupFunction<Uint32 Function(), int Function()>(
          'bloomee_windows_stem_capabilities');
      return probe();
    } catch (_) {
      return 0;
    }
  }
}
