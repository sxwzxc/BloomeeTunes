# Bloomee PCM DSP

The crate processes decoded interleaved stereo PCM. A playback deck owns an
instance, applies parameters between blocks and resets it on seek or stream
change. Processing does not allocate or call an operating-system effect.

## ViPER controls (ABI 4)

Pass `bloomee_dsp_configure_v4` the base ABI 3 struct and an optional
semicolon-separated list of enabled effects, each `id/value/value`. A null
or empty string disables all ViPER stages. Invalid rows, duplicate IDs and
out-of-range values are rejected. Units below are integral (`0.1 ms` and
`0.1 dB` controls use tenths). The table follows wire order, not chain order.
Rows 12–33 need `bloomee_dsp_viper_version() >= 2`; row 34 needs version 3
(`-bloomee-dsp4-viper3` in libmpv). The C ABI and structs are unchanged. The
settings string is capped at 8192 bytes.

| ID | Effect | Values in order |
| --- | --- | --- |
| 0 | ViPER Reverb | model 0-5, room, damping, width, pre-delay ms, decay, diffusion, modulation, bass decay, early reflections, wet, dry (other fields in %) |
| 1 | ViPER Bass | mode 0-2, frequency Hz, gain dB |
| 2 | ViPER Clarity | mode 0-2, gain in tenths of a dB |
| 3 | ViPER Dynamic Bass | profile 0-19 (19 custom), gain %, X1/X2/Y1/Y2 Hz, X/Y side gains % |
| 4 | Headphone Surround+ | strength %, room % |
| 5 | Cure+ | crossfeed level 0-2 |
| 6 | Field Surround | strength %, center image % |
| 7 | Differential Surround | left/right delay in tenths of a ms (0-500 each) |
| 8 | Spectrum Extension | cutoff Hz, strength % |
| 9 | AnalogX Color | mode 0-2 |
| 10 | Tube Simulator | drive in tenths of a dB |
| 11 | Speaker Optimization | strength % |
| 12 | Limiter and Output Gain | mode (0 peak, 1 soft saturation, 2 off, 3 Classic), ceiling 0.1 dBFS, release 0.1 ms, post gain 0.1 dB |
| 13 | Fine Volume | output trim 0.1 dB, after limiter |
| 14 | AGC | target %, max boost dB |
| 15 | FET Compressor | threshold 0.1 dBFS, ratio x10, attack 0.1 ms, release ms, makeup 0.1 dB |
| 16 | Transient Shaper | low/high splits Hz, three attack/sustain pairs %, range dB, mix % |
| 17 | Stereo Imaging | mono-below, low, mid and high frequencies Hz, three widths %, mix % |
| 18 | Balance | balance (-100 left to 100 right), mono %, swap 0/1 |
| 19 | Maximizer | mode, gain/ceiling 0.1 dB, release ms, character/transient/link %, intersample 0/1, oversampling, shape |
| 20 | LUFS | target LUFS, max boost/cut dB, response, peak guard 0/1 |
| 21 | Loudness Compensation | listening/reference/offset dB, strength %, bass frequency/slope/amount, treble frequency/slope/amount, subsonic Hz |
| 22 | Bass Exciter | band 1 cutoff Hz, drive %, mix %, second band 0/1, band 2 cutoff Hz, drive %, mix % |
| 23 | Subharmonic Generator | f/2 through f/10 amounts %, band Hz, mix %, trim 0.1 dB |
| 24 | Harmonic Exciter | three splits Hz, four amounts %, curve, drive x10, mix % |
| 25 | Dynamic EQ | mix %, stereo/mid/side mode, three bands of frequency Hz, Q x10, threshold dBFS, ratio x10, attack 0.1 ms, release ms, range dB, mode |
| 26 | Echo | input %, delay/right offset ms, mode, width/feedback %, cutoff Hz, resonance %, filter mode, sample rate %, bit depth, LFO 0.1 Hz, delay/filter modulation %, diffusion/width %, distortion, drive/tone/wet/dry % |
| 27 | Tape | wow/flutter/saturation/bias %, head bump 0.1 dB, mix % |
| 28 | Vinyl | surface/crackle/size/pops/clicks/sizzle/hiss/prickle/rumble %, wear 0.1 dB, follow/mix % |
| 29 | Multiband Distortion | model, two splits Hz, three band amounts %, drive/bias/tone/sample rate %, bit depth, mix % |
| 30 | Low End | subsonic Hz, shelf Hz/gain 0.1 dB, peak Hz/gain 0.1 dB, mix % |
| 31 | Spectral Shaper | max cut 0.1 dB, sensitivity/speed %, focus, low/high bounds Hz, stereo/mid/side mode, catch tones 0/1, audition cut 0/1 |
| 32 | Parametric EQ | preamp 0.1 dB, followed by up to 32 groups of shape, Hz, gain 0.1 dB, Q x100, channel (0 stereo, 1 left, 2 right) |
| 33 | ViPER-DDC | concatenated 44.1 then 48 kHz banks, equal length, up to 32 sections of five VDC coefficients x100,000,000 per bank |
| 34 | Nonlinear Oversampling | 2 or 4; omit to keep the existing processing paths |

For example, `7/0/100;5/0` delays the right channel by 10 ms and enables the
light Cure+ crossfeed. Differential Surround is intended for headphones;
speaker playback or a later mono downmix can produce comb filtering. Cure+
is crossfeed, not a calibrated sound-level limiter or hearing protection.

The retired Side Ambience option (`differential`) is accepted for compatibility
but ignored. It does not affect ViPER Differential Surround. JamesDSP rooms,
adaptive bass, stereo width and BS2B remain independent. See
[provenance](THIRD_PARTY.md) for implementation differences.

The output gain precedes the selected limiter. With no explicit limiter row,
the original output limiter policy remains in effect. Classic and Maximizer
buffer PCM for lookahead; Spectral Shaper uses frame-based overlap-add. The
fixed-size process interface does not pad EOF to emit buffered tails. Reset
clears the buffers on seek and stream change.

## Oversampling

The graph combines adjacent active waveshapers into one higher-rate run;
linear or timing-sensitive stages continue at the input rate. The shared
polyphase FIR half-band converter returns the original number of frames, with
32 frames of group delay per 2x run and 48 per 4x run. Converted runs are created
at configuration time, not in the PCM loop. The internal rate never exceeds
192 kHz. Requests fall back from 4x to 2x or to native processing as needed.

Spectrum Extension, Pure Bass+, Bass Exciter, Harmonic Exciter, Tube, AnalogX,
Multiband Distortion except Bitcrusher, and Tape with saturation share those
runs. With global oversampling active, the Tube stage does not also run its
legacy local converter. Echo converts its distortion branch only, subtracting
the integer filter delay from its taps; when the delay is too short, it falls
back to a lower factor or native processing. Echo bit-depth and sample-rate
reduction remain unchanged. Soft clipping and Maximizer drive shaping convert
before fine volume and use a sample-peak gain guard after reconstruction.
Maximizer's separate peak-detection settings, reservoir and timing remain at
the base rate. Default/classic limiting, dynamics, reverbs, EQ and spatial
processing do not add oversampling latency.

The same setting covers an [allowlist of catalog waveshapers](../../docs/audio-effect-catalog.md#playback).
Adjacent eligible rack effects share a separate conversion. Unlisted effects
and ineligible parameter modes retain their original processing rate.
