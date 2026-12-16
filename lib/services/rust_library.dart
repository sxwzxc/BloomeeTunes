import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

ExternalLibrary? rustLibraryOverride({required bool isIOS}) {
  if (!isIOS) return null;

  // iOS links Bloomee's sole Rust bridge into Runner, not a dylib bundle.
  return ExternalLibrary.process(iKnowHowToUseIt: true);
}
