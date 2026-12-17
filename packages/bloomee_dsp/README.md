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

For example, `7/0/100;5/0` delays the right channel by 10 ms and enables the
light Cure+ crossfeed. Differential Surround is intended for headphones;
speaker playback or a later mono downmix can produce comb filtering. Cure+
is crossfeed, not a calibrated sound-level limiter or hearing protection.

The legacy `differential` numeric option remains available as **Side
Ambience**. It mixes a delayed side signal rather than delaying an entire
channel. JamesDSP rooms, adaptive bass, stereo width and BS2B also remain
separate. See [provenance](THIRD_PARTY.md) for implementation differences.
