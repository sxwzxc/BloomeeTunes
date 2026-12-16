import 'dart:ffi';

import 'package:Bloomee/services/rust_library.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('iOS uses Rust symbols from the current process', () {
    final library = rustLibraryOverride(isIOS: true);

    expect(library?.ffiDynamicLibrary, DynamicLibrary.process());
  });

  test('other platforms retain the default Rust library loader', () {
    expect(rustLibraryOverride(isIOS: false), isNull);
  });
}
