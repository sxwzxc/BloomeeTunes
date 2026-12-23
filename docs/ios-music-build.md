# iPhone Music and Haptics

## Cloud build

**Build Android, iOS & Windows** runs on eligible pushes to `main` and pushes
of `v*` tags. It publishes the signed Android APK, unsigned iOS IPA and
portable Windows x64 ZIP from successful platform jobs to the same GitHub
Release. Failed platforms are omitted; if all fail, no release is created.
Release filenames include the app version and build number, for example
`astertune_android_v4.2.0-build-123_arm64-v8a.apk` and
`astertune_ios_v4.2.0-build-123_unsigned.ipa`. The unsigned iOS build
needs no Apple signing secrets. For a manual build without a release, run
**Build Android, iOS & Windows** with `publish_release` off.

The mobile cloud builds package the Rust DSP and Steam Audio 360 by default.
The finished APK and IPA must contain both before they can be uploaded. Reverb
and 360 surround apply to ordinary local files on both platforms, including
FLAC in linked iPhone folders. The surround effect is still off until selected
in the app. Tracks played through the separate iPhone Music Library backend
remain outside this processing path.

Automatic builds use `macos-26` with Xcode 26. For a manual multi-platform
build with Xcode 27, choose `xcode-27` in `ios_runner`. For an iOS-only
artifact, run **Build iOS** manually and choose `xcode-27` in `runner`;
`macos-26` is the default in both menus. The iOS-only workflow also accepts
`developer_dir` to select a specific Xcode installation on the runner.
The job checks that both Xcode and the device SDK match the selected major
version. Both toolchains target iOS 26.0 or later.

This development workflow builds and uploads only the device IPA. It tests
the native build rules without running the full app test suites or building
a simulator app. The playback framework dependency graph is checked both
after building libmpv and in the exported IPA. Choose the export mode based
on where the IPA will be signed.

The iOS libmpv build keeps the shared audio session active when an individual
playback deck stops. The app deactivates it when playback stops altogether.
Staging and IPA verification reject the older driver that can silence the
incoming deck during a stem switch or crossfade.

If the artifact service is temporarily unreachable, the job waits 30 seconds
and retries the verified IPA upload without rebuilding. A second upload
failure leaves the IPA out of the release. For repeated `ENOTFOUND` errors, check DNS
and HTTPS access from the macOS runner to the GitHub Actions artifact endpoints
listed in [GitHub's self-hosted runner networking documentation](https://docs.github.com/en/actions/hosting-your-own-runners/managing-self-hosted-runners/about-self-hosted-runners#communication-between-self-hosted-runners-and-github).

### Unsigned IPA for SideStore or LiveContainer

Leave `ipa_export: none` (the default). No Apple signing secrets are needed
in GitHub Actions, and `bundle_id` applies only to signed exports. Download
the versioned `*_unsigned.ipa` from the release, or `AsterTune-iOS-unsigned.ipa`
from the run's **Artifacts**, and import it into SideStore or LiveContainer
without extracting it. The IPA
contains the device app at `Payload/Runner.app`. The workflow strips embedded
Mach-O signatures (including Flutter's ad-hoc framework signatures) and checks
the finished archive for remaining signatures, signing resources, or profiles.
The destination installer performs its own signing.

An IPA reporting `Library not loaded: @rpath/SwiftCoreMedia.framework/SwiftCoreMedia`
from `Swscale` contains an incorrectly rewritten system dependency. The
prepared framework set must pass `verify_runtime.py ios-runtime` before it is
staged in CocoaPods. That dependency was corrected in the public 3.4.1 build
33. Reimport a corrected IPA into the existing container rather than
replacing its data or copying in a system framework.

The Rust bridge emits only a static library for iOS, including simulator
targets. Its ONNX Runtime symbols resolve when CocoaPods links the final
Runner executable. Android and desktop builds keep their existing Cargo
invocation.

### Signed IPA

In **Settings > Secrets and variables > Actions**, configure these repository
secrets:

| Secret | Value |
| --- | --- |
| `IOS_CERTIFICATE_BASE64` | Base64 of the `.p12` containing the Apple signing certificate and its private key |
| `IOS_CERTIFICATE_PASSWORD` | Password used when exporting the `.p12` |
| `IOS_PROVISIONING_PROFILE_BASE64` | Base64 of the matching `.mobileprovision` file |

To encode a file on Windows without modifying it, use PowerShell:
`[Convert]::ToBase64String([IO.File]::ReadAllBytes((Resolve-Path './file.p12').Path))`.
Use the same command with the profile filename for the profile secret. Never
commit or share the secret values. Run the signing workflow only from trusted refs.

Under **Build iOS > Run workflow**, select `ipa_export` and set `bundle_id` to
the explicit iOS App ID in the provisioning profile. The app defaults to
`ls.bloomee.musicplayer`; use an ID registered to your Apple team if different.

| `ipa_export` | Certificate and profile | Where the IPA can be used |
| --- | --- | --- |
| `release-testing` | Apple Distribution + iOS Ad Hoc | Install on devices registered in the selected profile |
| `debugging` | Apple Development + iOS App Development | Install for development on devices registered in the selected profile |
| `app-store-connect` | Apple Distribution + App Store Connect | Upload separately to App Store Connect for TestFlight or App Store distribution |

Download `AsterTune-iOS-<mode>.ipa` directly from the run's **Artifacts**. The workflow
verifies the exported signature and Bundle ID, and removes the temporary
signing materials. It does not publish to GitHub Releases or upload to Apple.

## Local sources

- In **Local**, tap **Add Songs** to select one or more audio files directly
  without linking their folder. **Add Songs** and **Import Folder Copy** make
  managed copies. Copies are
  matched by content hash; files with the same name but different content are
  kept separately. Deleting a managed copy from Local Music requires confirmation.
- In **Local**, tap **Add Music Folder**, open the music folder in the iOS Files
  picker, then tap **Open** to authorize the folder itself. AsterTune scans it and
  its subfolders immediately without copying the originals. **Scan Now** checks
  the app's imports and the folders you have linked; it cannot scan other folders
  on the iPhone. To read cloud placeholders, download them in Files first.
- Linked folders use a local security-scoped bookmark. Failed or partial scans
  do not delete old references. Reauthorize a folder from its chip. With
  automatic scanning enabled, the app checks at startup and in the foreground.
- **Include iPhone Music Library** is opt-in. Protected, cloud-only and
  unreadable songs are reported separately. AVPlayer handles these local Music
  items; regular and linked files stay on media_kit. Backend switches are
  sequential. audio_service remains the lock-screen control entry point.
- Removing a linked item, a Music item, or an existing download from Local
  Music does not delete the file. Existing downloads retain their original IDs.

### Local artwork and lyrics

Local audio on iOS, Android and desktop can use embedded cover art. For files
without embedded artwork, use `cover.jpg`, `folder.png`, `front.jpg` or another
supported album image name in the same directory. Put `Song.lrc` beside
`Song.flac` to use local timed or plain lyrics; a valid sidecar takes priority
over embedded lyrics. LRC text can use UTF-8 or BOM-marked UTF-16. Manually
saved lyrics in AsterTune still take priority.

On iOS, run **Scan Now** to refresh tracks already linked to a folder without
reimporting them. **Import Folder Copy** also preserves accessible companion
files; to add companions to an older managed copy, select its source folder
again. iCloud placeholders must be available offline. On Android, select the
music folder in AsterTune to grant read access to accompanying non-audio files;
select it again if it was added before this permission was stored. These
folder rules do not apply to tracks from the separate iPhone Music Library.

### Importing inside LiveContainer

If tapping **Open** in the Files picker has no effect, open AsterTune's app
settings inside LiveContainer, enable **Fix File Picker**, then relaunch
AsterTune. This setting is per app. AsterTune's **Add Songs** requests a copy
from the picker; it does not require a bookmark to the originals.

If the picker still does not return selections, use the app's data folder:

1. Open **Local** in AsterTune once to create `Documents/Bloomee Imports`.
2. In LiveContainer, open the data folder for the container used by AsterTune.
   In Files, copy the audio files into `Documents/Bloomee Imports`.
3. Return to AsterTune and choose **Local > More Options > Import from Inbox**.
   This imports without displaying the system picker and reports imported,
   duplicate, and failed files. It does not delete the files you staged.
   Once the songs are in the library, you can clear the staged copies in Files.

## Haptics rollout

iPhone uses the Rust dual-track score and shared render windows for Core
Haptics, plus AVAssetReader when Symphonia cannot decode a source. Both the
output and speculative analysis stop outside the foreground. The monitor
shows the intended drive signal, not a physical motor measurement.

Android keeps Kotlin as the default. Open **Music Haptics > Frequency Analysis
> Analysis Engine** to select **Rust (experimental)** in the same APK. Switch
back to Kotlin on the same local track to compare; keep the band, feel mode,
and output settings unchanged. Switching restarts haptic analysis without
stopping playback. The setting is saved locally. If Rust cannot analyze a
track, the sheet shows that Kotlin was used instead; do not count that result
as a Rust comparison. To build artifacts without publishing a release, run
**Build Android, iOS & Windows** manually with `publish_release` off.

Rust runs through JNI, with MediaCodec PCM fallback and the same Android
renderer and MiHaptic strategy as Kotlin. The two analyzers use separate
caches. The Rust analyzer is a first shared implementation inspired
by the Kotlin FFT/SuperFlux pipeline, not a line-for-line port. Full Kotlin
fixture parity, migration of Android rendering, real-device availability,
timing, and lock-screen behavior have not been validated.
