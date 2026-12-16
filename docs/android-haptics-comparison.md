# Android melody haptics comparison

Both analyzers receive the same short mono WAV. Kotlin uses the application's
FFT, contour accumulator and phrase shaper; Rust uses its file decoder, analyzer
and binary score encoder. Both scores are then passed through the same Android
continuous-waveform sampler. The report measures intended drive from 0 to 1,
sampled every 10 ms at default sensitivity, strength and response curve. It
does not model motor hardware, Xiaomi's driver, or playback latency.

## What changed

Rust score points carry absolute normalized amplitudes. The Android sampler
expects points relative to a phrase peak and multiplies by that peak. The adapter
now converts the points once. The regression case checks that a `0.50` peak
renders as `0.50`, not `0.25`, and that a `0.35` weak phrase is not gated out.

Rust melody normalization now uses a percentile-based reference and bounded
dB range, with a soft-note floor derived from relative energy. Auto melody also
reduces the contribution of bass below about 145 Hz without silencing bass-only
material. This does not change beat-track selection. The shared Rust analysis
cache version changed, so old melody analyses are regenerated on demand.

## Baseline and result

These are host-side measurements on generated signals, not recordings or
device readings. Quiet and loud values are averages over the steady sections.

| Generated clip / metric | Kotlin | Rust before | Rust after |
| --- | ---: | ---: | ---: |
| Clean notes: quiet / loud | 0.144 / 0.999 | 0.098 / 1.000 | 0.163 / 1.000 |
| With a brief very loud accent: quiet / loud | 0.100 / 0.371 | 0.000 / 0.124 | 0.071 / 0.344 |
| With steady bass backing: gap between lead notes | 0.100 | 0.183 | 0.135 |

The final run also kept bass-only notes active and produced no melody events
for silence. These targeted checks do not establish parity across songs.

## Reproduce

The **Compare Android Haptics** GitHub Actions workflow runs the tests without
building an APK. Its `android-haptic-comparison` artifact has the WAV inputs,
timestamped `*-drive.csv` traces, and a summary. To run it locally on a shell
with `python3`, JDK, Kotlin CLI and Rust:

```bash
python3 tools/haptics/clips.py build/haptics-comparison
bash tools/haptics/run.sh build/haptics-comparison
```

To compare a local song without uploading it, use a separate directory and
cut a clip of up to 10 seconds. This option requires FFmpeg:

```bash
python3 tools/haptics/clips.py build/private-haptics --source "song.flac" --start 00:01:04 --seconds 8
bash tools/haptics/run.sh build/private-haptics
```

Open `user-clip-drive.csv` to compare the two envelopes at the same timestamps.

## Optional Rust reaccent mode

On Android, select **Music Haptics > Frequency Analysis > Analysis Engine >
Rust: Reaccent**. Use **Beat** style, preferably at 1x speed for a first A/B
test. Keep the same track, band and output mode when switching back to the
standard **Rust (experimental)** option.

Both options reuse the same Rust analysis cache. Reaccent shortens the tail
before a second strong beat if they overlap or the existing gap is too short.
The new beat retains its original
timestamp and amplitude. The target pause is 36 ms for discrete output and
70 ms for continuous output; closely spaced beats can shorten it. A short
body is retained for the outgoing hit. Isolated and weak hits are not triggers.
This changes the intended envelope only; actual motor spin-down and the
perceived pause depend on the device. Kotlin and the Melody style are unchanged.

## Rust Enhanced

Select **Rust: Enhanced** on Android or iPhone and use **Smart Adaptive**
to try the additional analysis. It has its own cache. Enhanced Beat style
includes Reaccent on both platforms.

All Rust backends use the same crisp-hit detector in Smart Adaptive Beat
style. A selected broadband drum or cymbal attack becomes a short tap rather
than a decaying body. iPhone uses a Core Haptics transient; Android uses a
device tick or short one-shot for discrete output, and preserves the 16 ms
event in a continuous waveform. The comparison check tests a tap straddling
a 28 ms sample boundary. Kotlin does not take this path.

- A 2 ms time-domain envelope can refine an already selected transient near
  its FFT timestamp. Uncertain or strongly tonal attacks keep their base time.
- A stable low spectral peak (about 35-180 Hz) can shape Melody color.
  Additional drive requires confirmed low-note movement, so a stationary bass
  bed does not fill melody gaps. This is not a full pitch tracker.
- Existing hits are emphasized only in regular runs with a repeating accent
  over at least three groups of four. Backbeats require separate timbre
  evidence. Ambiguous runs are not snapped to a grid or filled with extra hits.

The comparison trace includes a separate `rust_enhanced` column. These checks
measure analysis and intended drive, not Android playback latency or the motor.
