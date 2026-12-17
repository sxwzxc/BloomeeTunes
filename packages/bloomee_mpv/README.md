# Bloomee playback runtime

This is a build adapter for mpv, not the DSP implementation. It prepares a
checksum-pinned mpv source tree with one native audio filter. That filter
converts its input to packed stereo float PCM and calls the independent
[`bloomee_dsp`](../bloomee_dsp) C ABI. The same ABI can also be statically linked
in platform builds. The filter does not capture OS audio or use OS effects.

## Windows x64 development build

From an MSYS2 **UCRT64** shell, with Git, curl and rustup on `PATH`:

```bash
pacman -S --needed mingw-w64-ucrt-x86_64-{gcc,meson,pkgconf,ffmpeg,libplacebo,libass,libiconv}
rustup target add x86_64-pc-windows-gnu
bash packages/bloomee_mpv/build-windows-ucrt64.sh build/bloomee-mpv
```

The staged `build/bloomee-mpv/runtime` directory includes the mpv and Rust
DLLs, imported runtime DLLs, hashes and toolchain versions. Use a separate
build directory when changing compiler or dependency versions. This development
build uses the MSYS2 FFmpeg distribution; optimize and audit the dependency
bundle before promoting it to the default release runtime.

In PowerShell, validate the bundle independently, then build the Flutter app:

```powershell
$env:BLOOMEE_MPV_RUNTIME_DIR = (Resolve-Path build/bloomee-mpv/runtime).Path
python packages/bloomee_mpv/test_pcm.py $env:BLOOMEE_MPV_RUNTIME_DIR
$env:PATH = "$env:BLOOMEE_MPV_RUNTIME_DIR;$env:PATH"
$env:BLOOMEE_TEST_LIBMPV = Join-Path $env:BLOOMEE_MPV_RUNTIME_DIR 'libmpv-2.dll'
flutter test --no-pub test/playback_audio_native_test.dart
flutter build windows --debug --no-pub
```

The app's Windows install step uses the staged DLLs when
`BLOOMEE_MPV_RUNTIME_DIR` is set. Otherwise it keeps the standard media_kit
runtime. Only a runtime reporting the `-bloomee-dsp1` build marker is eligible
for the additional effects. The playback speed and EQ do not require it.

## Cloud application builds

The [DSP build workflow](../../.github/workflows/build-audio-dsp.yml) builds
preview apps without publishing a release. It produces Windows and Linux x64,
three Android APKs, an unsigned iOS arm64 IPA and a macOS app. It checks each
package for the replacement libmpv. Windows and Linux also render a local
PCM fixture through libmpv and compare the output with the Rust reference.

The C adapter and Rust implementation are shared. The native builds keep
platform-specific mpv recipes: Windows uses 0.42.0, Android uses media_kit's
0.35.1 recipe and JNI helpers, and Linux and Apple use 0.36.0. Apple preserves
the framework install names expected by media_kit. The packaging stage changes
native artifact sourcing only in the preview workflow's isolated Pub cache.

Linux packages their own libmpv; currently the preview targets Ubuntu 24.04
compatible FFmpeg/system audio libraries. The unsigned iOS app is for device
signing/sideloading. Only files readable by Bloomee are in scope: the separate
iOS AVPlayer system-library path does not run this filter. Packaging checks
are not Android/iOS device playback tests.
