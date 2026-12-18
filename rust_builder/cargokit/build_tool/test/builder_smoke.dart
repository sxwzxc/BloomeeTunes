import 'package:build_tool/src/builder.dart';
import 'package:build_tool/src/cargo.dart';
import 'package:build_tool/src/options.dart';
import 'package:build_tool/src/target.dart';
import 'package:build_tool/src/util.dart';

// Run directly so the build tool's old test runner does not need a snapshot
// which Flutter's pinned Dart SDK no longer ships.
Future<void> main() async {
  final environment = BuildEnvironment(
    configuration: BuildConfiguration.release,
    crateOptions: CargokitCrateOptions(cargo: {
      BuildConfiguration.release:
          CargoBuildOptions(toolchain: Toolchain.stable, flags: ['--locked']),
    }),
    targetTempDir: 'artifacts',
    manifestDir: 'rust',
    crateInfo: CrateInfo(packageName: 'rust_lib_Bloomee'),
    isAndroid: false,
  );

  for (final triple in [
    'aarch64-apple-ios',
    'aarch64-apple-ios-sim',
    'x86_64-apple-ios',
    'aarch64-apple-darwin',
    'x86_64-pc-windows-msvc',
  ]) {
    TestRunCommandArgs? invocation;
    testRunCommandOverride = (args) {
      invocation = args;
      return TestRunCommandResult();
    };
    try {
      final target = Target.forRustTriple(triple)!;
      await RustBuilder(target: target, environment: environment).build();
    } finally {
      testRunCommandOverride = null;
    }
    final args = invocation!.arguments;
    final ios = triple.contains('-apple-ios');
    final command = args.take(4).join(' ');
    final type = args.indexOf('--crate-type');
    final expectedCommand = ios ? 'rustc' : 'build';
    if (invocation!.executable != 'rustup' ||
        command != 'run stable cargo $expectedCommand' ||
        (ios &&
            (!args.contains('--lib') ||
                type == -1 ||
                args[type + 1] != 'staticlib')) ||
        (!ios && type != -1) ||
        !args.contains('--locked') ||
        !args.contains('--release') ||
        args[args.indexOf('--target') + 1] != triple) {
      throw StateError('$triple: unexpected Cargo invocation: $args');
    }
    print('$triple: $expectedCommand ${ios ? '(staticlib only)' : ''}');
  }
}
