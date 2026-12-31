# Windows desktop

## Playback and library

- **Full player**: the timeline and transport stay at the bottom while the
  artwork and lyrics share the stage. Use the bottom lyrics button to hide or
  restore inline lyrics; the toolbar and artwork still open full-screen lyrics.
  The queue docks alongside the stage at 1100 logical pixels and slides over
  it below that width. Below 820, the artwork and track information sit above
  the lyrics. The existing Cover, Visualizer, and Both modes are unchanged as
  preferences; Both places the selected visualization below the track info.
  Escape closes the queue before closing the player.
- **Player Settings**: choose the Windows endpoint, change shared/exclusive
  WASAPI while playback is stopped, or adjust requested PCM format, sample rate,
  audio buffer and ReplayGain. Values are remembered per output device. Current
  output properties are read back from mpv while playing. Exclusive mode and
  processing bypass both disable dual-deck preloading and crossfade. Processing
  bypass is not a guarantee of bit-perfect output or encoded HDMI passthrough.
- **Player Settings** also includes playback-position and volume restoration.
  A restored queue does not auto-play. A playback cursor only applies to the
  same track ID.
- **Local Music**: open audio files or import a CUE sheet or M3U/M3U8, manage
  and watch selected folders, and cancel a manual scan. Explorer drag and drop
  and executable arguments use the same import pipeline. Use `--enqueue` to
  append instead of playing. Opening a backup file still requires import review.
- **Music library tools**: browse directories, combine metadata filters, save a
  live query as a smart list, select tracks to play/enqueue, or compare identical
  files. Duplicate detection never deletes anything. M3U8 export includes only
  available local recordings and does not flatten CUE slices into whole files.
- **Track file tools**: reveal, relink or rename a local recording without losing
  its library ID. Hide only removes it from the local catalog. The Recycle Bin
  action has no permanent-delete fallback. Tag writing currently supports FLAC
  files up to 256 MiB, including batch changes; each file is staged, checked for
  an unchanged audio payload and replaced independently. MP3/M4A tagging is not
  offered. A failed Windows replacement can leave a `.bloomee_tags_*` recovery
  folder next to the recording.
- **Audio effects**: named presets include the effect rack and built-in EQ.
  Import is validated, and a same-name preset requires confirmation to replace.
  Backup import does not clear preferences omitted from the backup.

## Windows controls

Settings uses a left category list and a right editing pane. Related pages
such as individual audio effects open in the same pane. In a narrow window,
the selected page fills the settings area; Back or Escape returns to the
category list after dismissing any deeper page first.

In **Window Settings**, configure always-on-top, minimize to tray, or per-action
global `Ctrl+Alt` shortcuts. Shortcuts and Windows sign-in startup are off until
explicitly selected. MSIX disables the portable app's startup registration.
The taskbar preview has transport controls. The tray retains its existing
menu; tray-wheel volume is not implemented.

Open the floating lyrics, mini player or stage from Window Settings, or bind
a shortcut. To recover a click-through lyrics window, turn off click-through
in Window Settings (or use the same shortcut to close the window). Stage
output can be placed fullscreen on a chosen display; Escape closes the stage.

The MSIX manifest advertises local file types without choosing defaults for
the user. For a portable installation the optional
[`BloomeeFileActions.ps1`](../tools/windows/BloomeeFileActions.ps1) registers
per-user Open With and single-file Explorer verbs with `-Executable`. Use
`-Uninstall` to remove those registrations and `-WhatIf` to preview changes.

## Release Configuration

- The automatic **Build Android, iOS & Windows** workflow publishes a
  portable Windows x64 ZIP when the Windows job passes. Extract the ZIP
  and run `bloomee.exe`. The manual **Build & Release** workflow also
  produces an unsigned Microsoft Store MSIX as an Actions artifact, not a
  release attachment.
- The Windows job stages the UCRT64 DSP/ViPER/catalog/spectrum and Steam Audio
  runtime, then checks x64 PE headers and hashes. It checks the ZIP against the
  staged libraries and verifies that the MSIX matches the ZIP when requested.
  The build recipe and dependency list are in the
  [native runtime guide](../packages/bloomee_mpv/README.md).
- The Windows workflow always stages the pinned
  `Microsoft.ML.OnnxRuntime.DirectML` `1.24.4` package and
  `Microsoft.AI.DirectML` `1.15.4` fallback package. Repository variables
  `BLOOMEE_WINDOWS_ORT_VERSION` and `BLOOMEE_WINDOWS_DIRECTML_VERSION` may
  override those pins, but leaving them unset still produces a package with
  offline separation enabled. The package verification step fails if either
  runtime is missing. A local build can use `BLOOMEE_ORT_RUNTIME_DIR` to stage
  both DLLs, or an absolute `ORT_DYLIB_PATH` as a development fallback. CPU is
  required; DirectML is probed and the existing CPU fallback handles backend
  failure. Separation runs in the existing job queue and supports single or
  batch FLAC export.
- Without `BLOOMEE_MPV_RUNTIME_DIR`, local builds still use the stock media_kit
  runtime. Portable update checks require `BLOOMEE_RELEASE_REPOSITORY=owner/repo`
  as a Dart build define. CI opts its prerelease packages into the preview
  channel; stable builds ignore previews. MSIX does not use this updater.

## Verification Still Needed

The automated Windows release build, ZIP payload check, native stem capability
probe, and five-second startup check passed for this implementation. Before
shipping, check both packages on a clean Windows machine, cold/hot file opens,
Explorer drag, Recycle Bin behavior, hotkey conflicts, two monitors and mixed
DPI, exclusive-device disconnect and CPU/DirectML fallback. Check long
translated labels and keyboard focus on the settings pages and auxiliary
windows.

An older assertion in `test/backup_database_test.dart` expects replacement
imports to clear an omitted EQ preset. The implementation now preserves it;
the existing test was not changed or run in the static-only pass.
