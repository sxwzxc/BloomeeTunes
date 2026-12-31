# Offline AI vocal separation

BloomeeTunes can generate synchronized vocal and instrumental files for
registered Android local audio, iOS managed imports, readable local files in
iOS linked folders, and local Windows files when the Windows inference runtime
is bundled. iOS cloud placeholders must be downloaded in Files first;
separation does not request a download. Network/plugin items, system-library
tracks, and protected audio are not inputs. They retain their existing playback
paths. Unsupported decoders produce a localized failure; separator codec
coverage is the Symphonia configuration in `rust/Cargo.toml`, not every format
libmpv can play.

On Android, iOS, and Windows, tap the microphone in the full player's
bottom-left controls to start separation, check its progress, or choose
Original, Vocals, or Instrumental. The player keeps the button visible for
unsupported sources and explains why separation is unavailable when tapped.

Open **Separation queue** from the full player's overflow menu or player
settings. The queue accepts a searchable multi-selection from eligible local
songs, shows running progress and interrupted manual work, and lets users
reorder or remove waiting jobs. The current song moves ahead of other
waiting jobs without stopping a manual job that has already started. The
Separated tab lists saved results and supports deleting or exporting either
stem. It can still manage a saved pair when its original is unavailable.
Waiting jobs are held for the app session; completed results persist on disk.
While BloomeeTunes is visible, running or queued separation keeps the display
from timing out. Going to the background or running out of pending work
restores the normal timeout. The app does not set the brightness or prevent
manual dimming or locking.

After separation, the full player's overflow menu can save the vocals or
instrumental as an individual FLAC through the system file picker. Delete
removes only that song's cached pair after confirmation, not the original or
any copies already saved elsewhere. Export holds a cache read lease until
the picker and file write finish.

## Automatic separation

Under **Settings > Player > Vocal separation**, **Auto-separate** is off by
default. Turn it on to prepare the instrumental of the song playing now.
**Auto-separate next song** appears only while the main switch is on, and is
on by default. Turning the main switch off suspends both automatic jobs
without changing the saved next-song choice or the manual queue.
Automatic separation does not change the currently playing audio source.

## Separation engine

Under **Settings > Player > Expert settings > Vocal separation engine**, pick
the default and fallback modes for new jobs. iOS defaults to Core ML (CPU +
GPU) with four-thread CPU as fallback. On Android, the default is QNN HTP
with four-thread XNNPACK as fallback. Devices without HTP start directly on
four-thread XNNPACK with four-thread CPU as fallback. Explicit engine settings
are retained. An inference failure retries once with the selected fallback on
the same input. Source, disk, and cancellation errors are not retried.
Existing stem bundles do not have to be regenerated.

Every iOS separation mode is foreground-only. When the app goes into the
background, the current job stops and returns to the head of its queue. On
return to the foreground, the normal queue priority applies and that track
starts again from the beginning; background interruption does not trigger the
fallback engine. Already published results and audio playback are unaffected.
Changing the engine settings does not restart a running job.

## Foreground benchmark

Open **Settings > Player > Expert settings > Separation benchmark** and
select a local song in a playlist or in Local. Select one or more modes and
1-3 passes per mode. CPU
with two threads is the playback-friendly baseline; the other choices only
apply to the test, including a single-threaded CPU baseline. Android offers
XNNPACK and native Vulkan WebGPU; eligible Snapdragon ARM64 devices can also
try QNN GPU or HTP. The iOS modes include Core ML with automatic, CPU + GPU,
or CPU + ANE compute units. Close or wait for any ordinary separation jobs
first. Moving the app to the background stops the benchmark, as does closing
the test page.

Each mode uses the full song, the shipped model, and a separate ONNX session.
The first pass includes session creation, but does not guarantee cold OS file
caches. Further passes reuse the session. The benchmark prepares and reads
the same input for every mode, writes and verifies temporary FLAC pairs, and
never publishes them to the playback cache. It does not pause or start the player.

Save, share, or copy the JSON report. It records attempted modes in order,
failures and partial results, device and runtime information that is available,
power/thermal state and playback state around each mode, sampled process RSS,
and individual timings in microseconds. RTF is native per-pass elapsed time
divided by decoded song duration, so below 1 means faster than real time. The
suite elapsed time also includes shared input/model access and cleanup. The
first inference window captures which ORT providers ran kernels; ending and
reading that trace is timed separately, but the first inference itself still
includes recording overhead. Core ML's internal compute unit is not reported.
No report contains the song title, input URI, file path, or device serial number.

On Android the separator tries to set affinity on its worker (and the CPU
threads created from it), not on the app's process as a whole. It ranks the
CPU IDs Android currently allows using kernel capacity and maximum frequency
where available. Single-threaded runs target the strongest available core;
multi-threaded runs start at the top of that ranking. An unknown topology or
a rejected affinity request leaves system scheduling in charge. The benchmark
records the available, preferred and read-back masks.

## Model and signal path

- The bundled `UVR-MDX-NET-Inst_HQ_4.onnx` is the original 59,074,342-byte
  binary. Its SHA-256 is
  `3c4b5b9b05090fdf238f38ba5046813982d50e2a652e9cb3324ea79720c3c9c8`.
  The model and notices are Flutter assets and no inference path performs a
  download. Android extracts the asset to private storage in bounded reads on
  first use. iOS verifies and opens the copy in the app bundle.
- Inspecting the model graph gives `input` and `output`, FP32
  `[batch_size, 4, 2560, 256]`. Rust verifies the names and metadata via ONNX
  Runtime and uses batch 1. UVR's model data for tail MD5
  `0f2a6bc5b49d87d64728ee40e23bceb1` confirms FFT 5120, 2560 bins, 256 time
  columns and `Instrumental` with compensation 1.019.
- Symphonia streams PCM (with MP3 gapless handling and simple MP4 media edits).
  The Rust resampler retains its state across blocks and compensates group
  delay to produce the rounded, exact 44.1 kHz timeline. Mono is duplicated;
  multichannel sources are mixed to stereo before processing.
- Each 261,120-frame window advances by 195,840. Centered, reflected, periodic
  Hann STFT packs `[L.re,L.im,R.re,R.im][frequency][time]`; the lowest three
  input bins are suppressed. Synthesis restores zero Nyquist and divides by
  the overlap of the squared windows and FFT length. A separate Hann blend
  and edge guards combine neighboring inference windows. The compensated
  instrumental is subtracted from time-aligned original PCM once.
- An on-disk pair spool permits one common peak gain without retaining the
  whole song in RAM. The 16-bit stereo FLACs are encoded in blocks, validated
  by an independent FLAC decoder and PCM MD5, and hashed before publication.
  Reserve approximately 66 MB/minute for worst-case working storage, plus
  a model extraction (Android first use) and any MediaStore staging copy.

## Ownership and scheduling

`LocalStemSource` enforces eligibility and uses Android's ContentResolver
only for known local audio URI families. On iOS a separation job takes its own
read access using the same linked folder bookmark as playback. Rust reads the
original path in place, with no import or temporary copy of the input. The
job retains access until the worker is finished, even if playback releases
its reference while changing songs. Source revisions are checked before
publishing the result, and playback and separation release access separately.

`StemService` owns the app-wide order: the queued current song first, then
manual jobs in user order, then lookahead. It coalesces requests, promotes the
same track, and can cancel unrelated lookahead for manual work. The Rust reservation
remains exclusive until its worker exits. Progress measures bytes prepared,
frames emitted and frames encoded/checked. Estimates are extrapolated only
when a work total is known. The token reaches native copies, decode, resample,
spectral transforms, encoding, and publication. The same job ID terminates
an in-flight ORT run. An idle or memory-pressure path releases the session.

`StemStore` publishes under `Application Support/stem_store/v1`:

```text
.work/<jobId>/job.json
<hash(mediaId)>/current.json
<hash(mediaId)>/objects/<bundleId>/{manifest.json,vocals.flac,instrumental.flac}
```

The manifest records the input SHA-256, source revision, algorithm, model,
format, exact frame count, output SHA-256 and file sizes. An atomic rename of
the pointer is the publication boundary. Neither cache ownership nor read
leases touch the original. Recovery removes abandoned work and stale objects;
it exposes interrupted tasks as retryable. Cleanup unpublishes before deleting
and defers any object still held by the active, pending or fading deck. Backup
rules exclude derived files and staging.

`StemPlaybackResolver` returns a source plan for the original track identity.
The engine opens a replacement paused and seeks using the newest transport
intent before handoff. Successful replacement does not send a track-change,
history or completion event. Song preloading matches track, URI, source
revision, mode, bundle and request generation. Automatic separation and
lookahead are independent of the selected playback mode. If a result is not
ready, ordinary preload and playback use the original without waiting for
inference. That fallback does not change the selected preference; the next
prepared song uses it again, even if its original was preloaded earlier.
Separation finishing mid-song never changes the currently audible mode.

## Mobile runtimes and cloud acceptance

- Android requires Android 8.1 (API 27) or later and packages Microsoft
  `onnxruntime-android:1.30.0` for arm64-v8a, armeabi-v7a and x86_64. Rust opens
  its C library lazily. APKs that include ARM64 also bundle Qualcomm QNN EP
  `2.9.0` and QAIRT `2.53.0` in the regular release. QNN loads only when requested
  on eligible Snapdragon hardware; CPU modes remain available without QNN.
  Unsupported QNN operators may use CPU. A manually requested job can use a
  media-processing foreground service on API 35+ and the
  local-file-processing `dataSync` type on older Android. The notification
  and OS timeout can interrupt native work. No playback service is used to
  keep separation alive.
- iOS links Microsoft's static 1.24.3 XCFramework. `BloomeeOrt.podspec` pins the
  official NuGet package and the nested framework hashes rather than relying
  on the old CocoaPods download hostname. iOS does not request background
  processing for separation. A native scene notification cancels the pending
  work and signals any in-flight ONNX run without waiting on Dart.
- Lookahead itself is foreground-only. Battery, thermal, memory and disk
  admission/monitoring are conservative. Device-specific memory and runtime
  are not inferred from host testing.
- Cloud workflows check the actual ONNX bytes in the APK/IPA, the Android
  ORT library for each included ABI, and the QNN runtime, signed DSP skeletons
  and redistribution notices in APKs containing ARM64. Device acceptance should also cover
  Android MediaStore/SAF permission loss, iOS managed imports and linked
  folders (including changing tracks, cancelling, and cloud placeholders),
  flight mode,
  approximately 01:35 paused/live switching, dragging and skipping during
  handoff, EQ/DSP, lock-screen transport and interruptions, long-track
  resource usage, foreground-to-background transitions and OS cancellation.
  Mobile builds, signing and physical device checks were not performed here.

## Reproduce host checks

```text
flutter gen-l10n
flutter analyze --no-fatal-infos --no-pub
flutter test --no-pub
cargo test --locked --manifest-path rust/Cargo.toml --lib
cargo test --locked --manifest-path rust/Cargo.toml --lib stems:: -- --include-ignored --test-threads=1
```

For the last command set `ORT_DYLIB_PATH` to a local upstream ONNX Runtime 1.24
library for the host. Set `BLOOMEE_TEST_LIBMPV` for the optional native playback
tests, and set `BLOOMEE_TEST_LIBMPV_EFFECTS=0` for a runtime without the current
Bloomee DSP ABI. Cloud artifact checks use `verify-stem-assets.py` as build
tooling only; there is no Python application/runtime dependency.
