Pod::Spec.new do |s|
  s.name = 'BloomeeOrt'
  s.version = '1.24.3'
  s.summary = 'Microsoft ONNX Runtime C API for iOS'
  s.homepage = 'https://github.com/microsoft/onnxruntime'
  s.author = { 'Microsoft ONNX Runtime' => 'onnxruntime@microsoft.com' }
  s.license = { :type => 'MIT', :file => 'LICENSE' }
  s.platform = :ios, '15.1'

  # Microsoft's public CocoaPods CDN currently fails TLS validation. Microsoft
  # also publishes the official static iOS xcframework in this NuGet package.
  # CocoaPods fetches and checks it at build time, never on the phone.
  s.source = {
    :http => 'https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/1.24.3/microsoft.ml.onnxruntime.1.24.3.nupkg',
    :type => 'zip',
    :sha256 => 'e4ab3b236c1b803e1e7167fe9a75caa1b82a2fd4ae82abbd130937c07517bcdb',
  }
  s.prepare_command = <<-'CMD'
    set -e
    zip=runtimes/ios/native/onnxruntime.xcframework.zip
    printf '%s  %s\n' c0be787ef509d06261f0e5232a381de577f38a5ea60d7d9810ed014c99e90142 "$zip" | shasum -a 256 -c
    unzip -q "$zip"
  CMD
  s.vendored_frameworks = 'onnxruntime.xcframework'
  s.static_framework = true
  s.libraries = 'c++'
  s.weak_frameworks = ['CoreML']
  s.preserve_paths = ['LICENSE', 'ThirdPartyNotices.txt']
end
