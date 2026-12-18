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
python packages/bloomee_mpv/test_windows_pcm.py $env:BLOOMEE_MPV_RUNTIME_DIR
$env:PATH = "$env:BLOOMEE_MPV_RUNTIME_DIR;$env:PATH"
$env:BLOOMEE_TEST_LIBMPV = Join-Path $env:BLOOMEE_MPV_RUNTIME_DIR 'libmpv-2.dll'
flutter test --no-pub test/playback_audio_native_test.dart
flutter build windows --debug --no-pub
```

The app's Windows install step uses the staged DLLs when
`BLOOMEE_MPV_RUNTIME_DIR` is set. Otherwise it keeps the standard media_kit
runtime. The `-bloomee-dsp4-viper2` runtime supports the expanded effects and
profiles; a `-bloomee-dsp4` runtime receives only the original effects. Keep
the rebuilt libmpv and its Rust DLL together. The playback speed and builtin
EQ do not require either marker. Global input gain uses FFmpeg's `volume`
filter at the start of the EQ graph. The app offers it when libmpv reports
support for that filter, independently of the Rust DSP marker. The stock
Windows audio library can omit it; use the staged runtime above in that case.
Use a fresh build directory when upgrading from ABI 1, 2 or 3.

## Mobile release builds

GitHub Actions runs `build-android.sh` and `build-apple.sh` against pinned
media_kit upstream recipes. `stage_media_kit.py` stages the outputs in an
isolated pub cache, keeping the existing JNI or framework-loading contract.
Release jobs use `verify_runtime.py` to reject a final APK or IPA with a stock
mpv, missing expanded ViPER DSP support, or an unexpected architecture before
uploading it.
Both mobile build adapters enable FFmpeg's `volume` filter explicitly.
For iOS, FFmpeg drops unused SDK dylib links, and only packaged dylib paths
are converted to framework paths. The IPA check follows libmpv's transitive
`@rpath` dependencies and rejects any required runtime library missing from
the app's `Frameworks` directory.

## Other targets

`prepare-mpv.sh` also prepares the platform-independent sources. Build the Rust
library for the platform/ABI first; pass its link artifact to Meson as
`-Dbloomee-dsp-library=...` when building the patched mpv with the corresponding
platform toolchain. Mobile packaging must replace the platform media_kit mpv
artifact and preserve its existing JNI or framework-loading contract. A Windows
bundle cannot be used on Android, iOS, Linux or macOS. On iOS, the separate
AVPlayer system-library path does not run this filter.
