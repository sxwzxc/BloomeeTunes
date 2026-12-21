# DaisySP and Airwindows effects

Open **Settings > Audio effects**. The existing equalizer and playback DSP
have their own entries there. Each library has a searchable, category-filtered
list; the top-level search looks across libraries. Effects are off until
enabled. Up to eight library effects can run in the same ordered rack. The
active list can move or disable stages. Parameter values persist when a stage
is disabled. Resetting the built-in effects does not reset the library rack.

## Coverage

- Airwindows: 540 Linux VST processors plus 27 distinct AU-only variants from
  the reference snapshot. Standard WinVST, signed AU, and Mac VST variants of
  those effects are not duplicates in the rack. AU mono kernels process the
  two playback channels separately; AU kernels that expect linked stereo get
  both channels together. There is no system plugin host.
- DaisySP: all ten MIT `Source/Effects` modules and 14 input-processing tools
  from filters, dynamics, sampling, utility and physical modeling. This
  excludes instruments, drum/noise generators and control-signal sources.
  The referenced `DaisySP-LGPL` checkout did not contain sources. Looper and
  Granular Player capture a short clip from the current playback deck in RAM,
  not from the microphone or from other applications.
- Airwindows settings use the upstream knobs and their normalized values.
  DaisySP settings adapt each module to stereo streaming and provide playable
  defaults. No claim is made that every old plugin has the same response at
  every input sample rate.

## Playback

The portable catalog compiles into `bloomee_dsp` behind its C interface. The
mpv filter opts into an ordered list with its `catalog` option. Processing uses
the input sample rate and preserves frame count. Each deck has independent
instance state, and seeks and track changes clear that state. The rack runs
after the built-in DSP and before its output limiter and fine volume (Steam
Audio, when enabled, still renders last). The existing ViPER nonlinear
oversampling setting does not resample Airwindows/DaisySP effects. Upstream
algorithms that implement their own oversampling retain it.

The `-catalog1` capability marker protects older libmpv builds; saved settings
are retained but do not change the audio when the runtime lacks the option or
the iOS system-media path does not provide PCM. Android and iOS release
recipes build the catalog when rebuilding the custom runtime. The Windows
UCRT64 and Apple recipes use the same source; stock desktop runtimes do not
gain DSP from the Flutter settings page alone.

## Export with effects

**Settings > Audio effects > Export audio with effects** lists the current
song first and searches local songs by title, artist and album. Select a song
to render its original file with the saved playback graph, including EQ,
tempo, the native DSP rack and Steam Audio when enabled. The export does not
include device volume, crossfades or temporary preview edits. It never
changes the current queue, playback position or the original audio file.

An isolated libmpv handle writes a 16-bit WAV without opening an audio device.
iOS linked folders use their existing read-only access and must already be
downloaded. System Music library references cannot be exported. Android uses
a separate read descriptor for `content://` sources. Cancelled renders are
discarded; closing the save picker lets you save the same WAV again.

## Regenerate and test

Use the exact upstream revisions in `packages/bloomee_dsp/tools/import_effects.py`.
The vendored sources and compiled metadata asset are tracked, so normal builds
do not read local reference directories or fetch effects at runtime.

```powershell
python packages/bloomee_dsp/tools/import_effects.py D:/MyLearn/airwindows D:/MyLearn/DaisySP
cargo build --locked --manifest-path packages/bloomee_dsp/Cargo.toml --target-dir build/effect-catalog --example catalog
python packages/bloomee_dsp/tools/export_effect_catalog.py build/effect-catalog/debug/examples/catalog.exe
cargo test --locked --manifest-path packages/bloomee_dsp/Cargo.toml --target-dir build/effect-catalog
flutter test test/catalog_effect_settings_test.dart test/playback_audio_view_test.dart
```

The PCM test instantiates every factory and processes a stereo sample at
44.1, 48 and 192 kHz. The UI tests exercise the setup path with enlarged text
in portrait, landscape and a wide window. Mobile device audition still needs
to check CPU load, unusually expensive combinations and the audio obtained
from device-specific paths.
