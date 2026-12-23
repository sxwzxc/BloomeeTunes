# Bloomee playback runtime

This is a build adapter for mpv, not the DSP implementation. It prepares a
checksum-pinned mpv source tree with a native Bloomee DSP filter. That filter
converts its input to packed stereo float PCM and calls the independent
[`bloomee_dsp`](../bloomee_dsp) C ABI. The same ABI can also be statically linked
in platform builds. The filter does not capture OS audio or use OS effects.

The [music visualizer](../../docs/music-visualizer.md) is independent of the
filter. Its read-only `bloomee-spectrum` property exposes a cached FFT and
waveform from each deck's output chain without enabling effects or changing
the playback channel layout. Ship the rebuilt libmpv and `bloomee_dsp`
together. Set `BLOOMEE_TEST_SPECTRUM=mpv` for the native Flutter test with
this runtime. Stock desktop builds instead analyze supported local files.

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
runtime. The `-bloomee-dsp4-viper3` runtime adds global nonlinear oversampling;
`-bloomee-dsp4-viper3-catalog1` also includes the DaisySP and Airwindows effect
catalog. The **Settings > Audio effects** page still browses the catalog on
older runtimes, but cannot enable effects without the matching native filter.
The iOS system music path has the same PCM limitation as the built-in DSP.
`-bloomee-dsp4-viper2` still supports the expanded effects and profiles,
and `-bloomee-dsp4` receives only the original effects. Keep
the rebuilt libmpv and its Rust DLL together. The playback speed and builtin
EQ do not require either marker. Global input gain uses FFmpeg's `volume`
filter at the start of the EQ graph. The app offers it when libmpv reports
support for that filter, independently of the Rust DSP marker. The stock
Windows audio library can omit it; use the staged runtime above in that case.
Use a fresh build directory when upgrading from ABI 1, 2 or 3.

### Steam Audio 360 preview

Extract Valve's standalone Steam Audio 4.8.1 C SDK. Point
`BLOOMEE_STEAM_AUDIO_SDK_DIR` to the `steamaudio` directory containing `include`
and `lib/windows-x64/phonon.dll`. In the UCRT64 shell, build into a fresh
directory (the optional adapter does not change builds made without the SDK):

```bash
export BLOOMEE_STEAM_AUDIO_SDK_DIR=/path/to/steamaudio
bash packages/bloomee_mpv/build-windows-ucrt64.sh build/bloomee-steam-audio
```

In PowerShell, validate the PCM output and package the staged runtime:

```powershell
$env:BLOOMEE_MPV_RUNTIME_DIR = (Resolve-Path build/bloomee-steam-audio/runtime).Path
# Optional: set BLOOMEE_TEST_STEAM_SOFA to a compatible .sofa fixture.
$sofa = if ($env:BLOOMEE_TEST_STEAM_SOFA) { @($env:BLOOMEE_TEST_STEAM_SOFA) } else { @() }
python packages/bloomee_mpv/test_steam_audio_pcm.py $env:BLOOMEE_MPV_RUNTIME_DIR @sofa
$env:PATH = "$env:BLOOMEE_MPV_RUNTIME_DIR;$env:PATH"
$env:BLOOMEE_TEST_LIBMPV = Join-Path $env:BLOOMEE_MPV_RUNTIME_DIR 'libmpv-2.dll'
$env:BLOOMEE_TEST_STEAM_AUDIO = '1'
$env:BLOOMEE_TEST_STEAM_AUDIO_ADVANCED = '1'
flutter test --no-pub test/playback_audio_native_test.dart test/audio_effects_export_native_test.dart
flutter build windows --debug --no-pub
```

In the app, open **Audio Effects > Steam Audio 360**. The switch is off by
default. At 100% spatial mix and zero spread, single-source mode uses one moving
point. The **Sound Position & Path** editor can place it around or above/below
the listener, select a preset, or order up to 12 custom waypoints. Each leg
uses an equal part of the loop; the final point connects back to the first.
The loop is timed in rendered audio, not song timestamps, and seeks restart
it. A circular path stays at constant speed. Sweeps and custom paths ease into
reversals without overshooting waypoints. A live preview travels from the
current position to its latest target over about 80 ms, using the shorter turn.

**Distance & Propagation** sets the source distance from 0.25 to 40 m. Fixed
positions and custom waypoints may override it; distance interpolates with the
rest of the path. Distance has no effect by itself. Optional inverse-distance
attenuation is unity inside the reference distance and falls as reference /
distance outside it. Air absorption (0 to 100%) scales Steam Audio's default
frequency-dependent absorption, independently of attenuation. These are direct
sound cues, not near-field HRTFs or a room simulation.

**Spatial Rendering** controls the source's angular spread (0 to 180 degree
half-angle), the proportion of the original stereo signal mixed with it, and
the gain of just the spatial signal (-24 to +12 dB, default +3 dB). Spread is the apparent
angular extent of the source, not the radius of the orbit or the size of a room.
At 180 degrees it covers all directions and positional cues disappear. The
default is a full spatial mix with zero spread. Zero spatial mix
bypasses the Steam Audio filter entirely.

**Dual Stereo Sources** positions the incoming left/right channels as separate
emitters separated by 5 to 180 degrees (default 30, dual sources on). The full
angle stays the same when the path rises or falls. Both emitters share the path and distance
processing. Their directional weights are interpolated before a single binaural
decode, so this is not a mix with stationary dry stereo.

**HRTF Profile** switches between Steam Audio's default HRTF, the bundled
MIT KEMAR (normal or large pinna) and SADIE II KU100 profiles, and imported
SOFA assets. The bundled profiles work offline and are staged on first use.
See [data credits](../../assets/audio/hrtf/THIRD_PARTY.md). Supported files
use `SimpleFreeFieldHRIR`, a single sample rate,
and zero `Data.Delay`; the SDK validates the actual file. The app accepts up
to 32 MiB, keeps its own local copy, and uses the same profile for playback,
preview and committed WAV exports. Playback falls back to the built-in HRTF
if a file disappears; export never silently substitutes it. Settings and
preset backups carry the asset ID, not the local SOFA itself.

Moving paths, live previews, dual emitters and spread-out sources encode into an
Ambisonic field, then use Steam Audio's binaural decoder. Order is adjustable
from 1 to 3 (default); the corresponding 4, 9 or 16 weights are ramped
per sample: the 4.8.1 encoder uses a single weight per channel for the entire
block. This avoids both nearest-direction stalls and the cancellation from
fading between two differently delayed ear signals. A fixed high shelf before
encoding compensates for high-frequency loss in the order-limited field. Fixed
positions without spread in single-source mode retain the point-source renderer.
The stereo downmix uses bounded power compensation, and both ears share a peak
limiter. Enabling spatial audio does not change the saved player volume.
The filter runs after the existing effects to keep other stereo effects from
altering its left/right ear cues. It uses the HRTF at 24, 44.1 or 48 kHz
and converts other input rates while active. Turning the switch off removes the
filter. A standard runtime or the iOS AVPlayer path does not run it. A previous
Steam Audio runtime can still render the basic path, but advanced inputs are
disabled and export will not silently omit saved advanced processing.

## Mobile release builds

GitHub Actions runs `build-android.sh` and `build-apple.sh` against pinned
media_kit upstream recipes. The **Build Android & iOS** workflow packages
Bloomee DSP and Steam Audio on ordinary pushes to `main` and `v*` tags. The
standalone **Build iOS** and the Android job in **Build & Release** use the same
components. There is no preview build switch; to build without publishing a
GitHub Release, dispatch **Build Android & iOS** with `publish_release` off.

Normal builds reuse verified Android runtime JARs or iOS device frameworks
when the native sources, requested ABIs and toolchain match exactly. The
restored files still pass runtime checks before use, and the finished APK/IPA
is verified separately. The first build of a new native cache key compiles the
runtime from scratch and saves it before signing or packaging the app.

Select `clean_build` in **Build Android & iOS**, **Build iOS**, or
**Build & Release** to bypass workflow cache reads and writes and rebuild the
native runtime. On iOS it also uses fresh Flutter, Pub and CocoaPods cache
directories. This does not delete existing caches, change publishing settings,
or replace tools preinstalled on the runner. For a diagnostic mobile build
without publishing, also turn `publish_release` off in **Build Android & iOS**.

`stage_media_kit.py` stages the outputs in an isolated pub cache, keeping the
existing JNI or framework-loading contract. The release `apk` and `ipa`
commands in `verify_runtime.py` reject stock mpv, missing Steam Audio advanced options or
current ViPER DSP support, or an unexpected architecture before upload.
Both mobile build adapters enable FFmpeg's `volume` filter explicitly.
For iOS, FFmpeg drops unused SDK dylib links, and only packaged dylib paths
are converted to framework paths. The IPA check follows libmpv's transitive
`@rpath` dependencies and rejects any required runtime library missing from
the app's `Frameworks` directory.

### Steam Audio on mobile

The mobile releases include Steam Audio 360. The effect is still off by
default in **Audio Effects > Steam Audio 360**, and linked local folders can use
it without reimporting files. Android signing and iOS sideloading use the
existing app workflows.

For a native build on a supported host, set `BLOOMEE_STEAM_AUDIO_SDK_DIR` to
the path printed by `bash packages/bloomee_mpv/fetch-steam-audio-sdk.sh BUILD_DIRECTORY`.
That script verifies the pinned 4.8.1 SDK ZIP. Then run the existing
`build-android.sh BUILD_DIRECTORY ABI` (Linux with the pinned NDK) or
`build-apple.sh BUILD_DIRECTORY ios` (macOS with the device SDK), stage the
result with `stage_media_kit.py ... --require-steam-audio`, and use the final
`verify_runtime.py apk` or `ipa` check, which requires Steam Audio automatically.

- Android links and packages `libphonon.so` next to `libmpv.so` for each ABI.
  The automatic release builds ARM64; the manual multi-platform release also
  builds ARMv7 and x86-64 packages. The build checks the shared-library
  dependency and the final verification checks that the correct ELF and both
  filter markers made it into the APK.
- iOS links the SDK into the device `Mpv.xcframework`, with the pinned PFFFT
  and libmysofa dependencies plus system zlib and libc++. There is no separate
  Steam Audio framework to install. The link check uses the iPhoneOS SDK; this
  build does not target the simulator. Music-library sources on the separate
  AVPlayer path are unchanged.
- Motion uses the SDK's precomputed Ambisonic HRTFs on all targets. The
  point-source renderer uses nearest lookup on ARM to avoid the 4.8.1 NEON
  phase error in bilinear lookup (ValveSoftware/steam-audio#590). The same
  editor and settings are shared across Windows, Android and iOS.

## Other targets

`prepare-mpv.sh` also prepares the platform-independent sources. Build the Rust
library for the platform/ABI first; pass its link artifact to Meson as
`-Dbloomee-dsp-library=...` when building the patched mpv with the corresponding
platform toolchain. Mobile packaging must replace the platform media_kit mpv
artifact and preserve its existing JNI or framework-loading contract. A Windows
bundle cannot be used on Android, iOS, Linux or macOS. On iOS, the separate
AVPlayer system-library path does not run this filter.
