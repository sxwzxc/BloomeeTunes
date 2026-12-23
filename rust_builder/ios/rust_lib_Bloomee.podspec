#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint rust_lib_Bloomee.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'rust_lib_Bloomee'
  s.version          = '0.0.1'
  s.summary          = 'A new Flutter FFI plugin project.'
  s.description      = <<-DESC
A new Flutter FFI plugin project.
                       DESC
  s.homepage         = 'http://example.com'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Your Company' => 'email@example.com' }

  # This will ensure the source files in Classes/ are included in the native
  # builds of apps using this FFI plugin. Podspec does not support relative
  # paths, so Classes contains a forwarder C file that relatively imports
  # `../src/*` so that the C sources can be shared among all target platforms.
  s.source           = { :path => '.' }
  s.source_files = 'Classes/**/*'
  s.dependency 'Flutter'
  s.dependency 'BloomeeOrt', '1.24.3'
  s.platform = :ios, '26.0'

  s.swift_version = '5.0'

  rust_archive = '${PODS_CONFIGURATION_BUILD_DIR}/rust_lib_Bloomee/librust_lib_Bloomee.a'
  s.script_phase = {
    :name => 'Build Rust library',
    # First argument is relative path to the `rust` folder, second is name of rust library
    :script => 'sh "$PODS_TARGET_SRCROOT/../cargokit/build_pod.sh" ../../rust rust_lib_Bloomee',
    :execution_position => :before_compile,
    :input_files => ['${BUILT_PRODUCTS_DIR}/cargokit_phony'],
    # Match build_pod.sh's output directory, including during an IPA archive.
    :output_files => [rust_archive],
  }
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'ENABLE_USER_SCRIPT_SANDBOXING' => 'NO',
    # Flutter.framework does not contain a i386 slice.
    'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386',
  }
  # A static Pod does not link the Cargo archive. Load it in Runner and keep
  # the Flutter Rust Bridge entry points that Dart resolves via dlsym.
  s.user_target_xcconfig = {
    'OTHER_LDFLAGS' => "-force_load \"#{rust_archive}\" -Wl,-export_dynamic",
  }
end
