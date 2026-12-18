# AI stem separation progress

This ledger distinguishes implemented code, locally verified behavior, and
mobile checks deferred to the cloud. Update it after each stage; use the first
incomplete stage and the working tree to resume. Keep the original song and
its media ID out of the stem store's ownership.

| Stage | Status | Files, contracts and evidence |
| --- | --- | --- |
| 01 Domain and interfaces | Implemented | `GLOSSARY.md`, `lib/services/stems/stem_models.dart`: source snapshots, jobs, output bundles and playback identity. |
| 02 Local source access | Host tests passed | `LocalStemSource`, Android `StemLocalSource`, iOS `acquireStemSource` on the existing music library channel. MediaStore is reopened by registered row ID with cancellable bounded copying. iOS reads managed or authorized linked files in place; the separation lease survives playback changes and is released after the worker stops. Device access still needs validation. |
| 03 Persistent store | Host tests passed | `StemStore`: manifest and pointer under Application Support, length/hash validation, atomic pointer publication, reference-counted native readers, statistics and interrupted-work recovery. Verified corrupt cache recovery and deferred deletion with two live leases. |
| 04 Embedded model | Verified asset | The release asset is a real 59,074,342-byte ONNX binary with the expected SHA-256. `pubspec.yaml`, `THIRD_PARTY.md`, `EmbeddedStemModel`: Android streams it to private storage, iOS reads the bundled file directly, both verify before use. No network path at runtime. |
| 05 Audio preparation | Host tests passed | `rust/src/stems/{audio,bmff,spectral}.rs`: reusable streaming decode/resample, MP4 start/duration edits, centered reflect-padded Hann analysis and normalized synthesis. Passed impulse alignment, stereo STFT, and real AAC edit-list checks (1,024 priming frames removed, 13,230 output frames). |
| 06 ONNX inference | Host tests passed | `inference.rs`, Android ORT AAR, and the same-version Microsoft static iOS xcframework (1.24.3). Read the actual graph: `input`/`output` FP32 `[batch_size,4,2560,256]`, instantiated with batch 1. CPU, arena/pattern/spinning disabled, reusable input/output, termination via RunOptions. Real host ORT test passed. Mobile build deferred. |
| 07 Complete separation | Host tests passed | `pipeline.rs` and `flac.rs`: guarded quarter-overlap, one inference per window, 1.019 primary gain then PCM residual, bounded disk scratch for a common peak gain, sequential FLAC frames with STREAMINFO/MD5. Both are decoded and hashed prior to publication. Real two-window WAV-to-FLAC test: 220,503 frames each, residual sum within 1.1 quantization steps. |
| 08 FRB API | Host tests passed | `api/stem.rs`, `stems/worker.rs`, generated FRB 2.12.0 bindings, and `FrbStemRunner`: job-ID reservation, low-priority named worker, real byte/frame events, ORT termination and idle release. Host verified real ONNX termination, not just Dart cancellation. |
| 09 Global service | Host tests passed | `StemService` registered in `ServiceLocator`: priority/FIFO, dedup/promotion, real progress/ETA, cancellation, cache reuse, retry, idle release and staged-job recovery. Tests cover preemption through worker exit, dedup, no cancelled auto-restart, and lifecycle retry. |
| 10 Player engine | Host tests passed | `PlayerEngine.replaceCurrentSource`: opens standby paused, transfers latest seek/transport intent at handoff, suppresses internal completion effects, holds leases until native stop. Verified with native libmpv on Windows. |
| 11 Player modes | Implemented | `StemPlaybackResolver`, `BloomeeMusicPlayer.selectStemMode`: latest-request-wins, same track/metadata, same-position fallback, audio focus/noisy routing, native source leases. |
| 12 Playback preloading | Host tests passed | Standby matches the complete `PlaybackPlanKey` plus a request generation; native host test rejects stale identity. Pending and loaded decks retain their own leases. Switches use published cache or original and never wait for inference. |
| 13 AI lookahead | Implemented | Player schedules lookahead after ordinary preload and only after choosing a separated mode. Lookahead is foreground only. Android allows admitted manual work to continue in the background; iOS pauses all separation on backgrounding and requeues the interrupted track. Both platforms exclude stem work/results from OS cloud backup. Device acceptance deferred. |
| 14 Player/settings UI | Host tests passed | `StemPlaybackControl`, settings toggle, real progress/ETA, cancel/retry, actual-mode selector and ready feedback. Source failures are localized in all 10 ARBs. Selector tested on 375 px portrait and compact landscape with large text and reduced motion. |
| 15 Cache management UI | Implemented | `stem_cache_actions.dart`, `storage_setting.dart`, per-song action beside modes: confirms deletion, shows counts/bytes, retires work safely, switches to original where possible or defers removal until the last reader closes. |
| 16 Integration/release | Local checks complete | Version `4.0.0+0`, CHANGELOG, [technical notes](ai-stem-separation.md), host results below and model/ORT checks in the release workflows. Device/build validation is delegated to the cloud; Git records the release commit. |

## Baseline and constraints

- `main` started clean at `b842a021`; `pubspec.yaml` declared `3.4.1+0`.
- `MediaResolverService` resolves installed/downloaded tracks for playback;
  stem eligibility must be stricter. iOS system items remain playback-only.
  Files in linked folders need a readable local original for separation.
- `BloomeeMusicPlayer` owns song identity and policy. `PlayerEngine` owns
  the active/standby players, time, native events, effects and crossfade.
  Stem replacement must not go through the song-change or history path.
- Android/iOS builds, signing, installation, and hardware tests are excluded
  from local verification by request. Native sources and packaging are in scope.

## Release checks

- Host Flutter analysis passed with `--no-fatal-infos`; informational project
  lints do not gate the build. Generated Dart localization and FRB files are
  checked in. The Flutter suite passed 346 tests (2 host-configuration skips).
  Native playback used the available Windows libmpv without the current DSP ABI.
- The Rust library passed 49 tests with upstream ORT 1.24.3, including the
  real two-window separation and real run termination tests. The existing
  opt-in haptic clip export was not run (requires `HAPTIC_CLIPS_DIR`). The
  shared DSP library separately passed all 18 tests.
- Verified the Android AAR native libraries and iOS static framework slice
  headers and C API symbol. The iOS pod pins the Microsoft NuGet package and
  inner archive hashes because the legacy CDN failed TLS validation here.
  Workflow lint, XML parsing, and the source model hash check passed. No APK
  or IPA built here is claimed. The cloud checks the actual packaged bytes.
