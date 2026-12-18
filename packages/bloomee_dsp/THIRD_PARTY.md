# DaisySP and Airwindows

- `native/catalog/vendor/daisysp` is the MIT `Source/` directory from
  Electrosmith DaisySP, revision `2c72eaf9eac5fc0dca1919d65d606da907832618`.
  `DAISYSP-LICENSE.txt` contains the Electrosmith, Plaits, and Soundpipe notices.
  The import makes the pitch shifter's random seed thread-local, initializes its
  state, and drops a compiler-specific optimization annotation from the ladder
  filter. The separate, unpopulated DaisySP-LGPL submodule is not bundled.
- `native/catalog/vendor/airwindows` imports the 540 Linux VST DSP kernels and
  27 distinct Mac AU-only kernels from Chris Johnson's Airwindows, revision
  `6d87013e5091dbc907af7d62ab9451c0afb44b6e`. See `AIRWINDOWS-LICENSE.txt` and
  the preserved notices in each source group. The equivalent Windows and Mac
  versions are not duplicated. `host.hpp` is an independent stereo PCM host;
  no VST SDK, Apple Audio Unit host code, or platform effect binaries are
  linked. The unused double-precision buffer entry points are not built.
- The app's effect metadata is generated from the compiled factories, with
  categories and summaries from Airwindopedia and `what.txt`.

# JamesDSP effect provenance

The algorithm reference is `ThePBone/JamesDSPManager` at
`1b9f89dbd4b332a07724beb41d58bc2ffcb05395`, the `libjamesdsp` submodule pinned
by the referenced RootlessJamesDSP checkout. Its `Main/LICENSE` is GPL v2.
The Android application, capture services, JNI wrapper and GPL v3 app code
are not included.

- `native/james_reverb.c` adapts `Effects/reverb.c` (upstream source marked
  MIT, copyright Sean Connelly, modified upstream by James34602) and uses the
  corresponding reverb state from `jdsp_header.h`. The tank and preset table
  are retained. Changes isolate the modulation RNG per deck, make resets
  deterministic, stabilize cutoffs below Nyquist, and expose wet-only output.
- `src/bass.rs` ports `Effects/dbb.c` and the anti-alias filter in
  `generalDSP/digitalFilters.c`. It applies the detector's coefficient
  updates at their actual positions in the PCM stream instead of once per
  caller block. The 16-point DFT supplies the same magnitude bins as the FHT.
- `src/compander.rs` ports the time-domain mode in `Effects/dynamic.c`. It uses
  a uniform compression curve and does not carry the STFT, wavelet modes or
  the original seven-point curve editor. `src/output.rs` adapts the stereo-linked
  output limiter from `jdspController.c`.
- `src/spatial.rs` ports `Effects/stereoEnhancement.c` and the five-band warped
  filter bank in `Effects/eel2/numericSys/FilterDesign/polyphaseFilterbank.c`.
  The fixed prototype comes from the upstream `cos_fib_paraunitary.c` solver
  with the original five-band design parameters. Width 50 bypasses the bank.
- `src/spatial.rs` also ports `Effects/bs2b.c` and the BS2B weak and strong
  presets selected by `Effects/crossfeed.c` (700 Hz / 4.5 dB and 650 Hz /
  9.5 dB). BS2B is by Boris Mikhaylov. No HRTF/impulse-response data or FFT
  convolution from the other presets is included.

## ViPER-style effect references

The Rust `src/viper/` module uses the algorithms, parameter ranges and tuning
in `alienware377/RootlessViPER4Android` at
`74afb33150c83334738a9efdc32681735c7a549f`. No code from its Android wrapper,
capture pipeline, HAL or a ViPER binary is bundled.

- `diffsurround.c` and `hpsurround.c` are the references for channel delay and
  headphone externalization. `viperextras.c` covers Clarity and Field Surround;
  `viperextras2.c` covers Bass, Cure+, Speaker Optimization and the room models.
- `vdynbass.c` and the `vdynBassPresets` coefficient table supply the Dynamic
  Bass filter-bank paths and device settings. `spectrumExtension.c` supplies
  the rectified-harmonic exciter design.
- Room processing uses a classic comb/allpass bank, a figure-eight plate,
  and both generations of eight-line hall/room networks. Tube processing uses
  the six-band shaping and asymmetric saturation of `vacuumTube.c`, with
  Bloomee's portable oversampler. Filter forms and delay interpolation are
  implemented in Rust, so the results are not bit-exact upstream renders.
- RootlessViPER4Android does not implement AnalogX. The optional AnalogX Color
  stage is an independent Rust harmonic/tonal simulation, informed by the
  three profiles described by `AndroidAudioMods/ViPERFX_RE` at
  `eb65772bb01ef9040f8be034bd9315460f31394c`. It does not copy native source
  or apply the reference's initial mute. No claim of hardware emulation or
  equivalence to the original ViPER4Android binary is made.
- `src/output.rs` also uses the fork's four output modes and the ViPER Classic
  circular lookahead and max tree from `jdspController.c`. `src/viper/dynamics.rs`,
  `tone.rs` and `time_color.rs` adapt the fork's dynamics, tone and time-effect
  designs, with bounded per-deck state. The LUFS window, maximizer peak estimate
  and several nonlinear color models differ from the fork.
- `src/viper/correction.rs` uses the VDC convention from `Effects/vdc.c` and
  the five parametric filter types; no correction presets are bundled.
  `src/viper/spectral.rs` follows `Effects/spectralShaper.c`'s Hann overlap-add,
  fractional-octave reference, gain smoothing and tonal gate, using RealFFT
  and RustFFT (MIT) instead of the fork's Hartley codelets.

## MIT notices for reverb, BS2B and FFT dependencies

Copyright (c) 2016 Sean Connelly (@voidqk)

Copyright (c) 2005 Boris Mikhaylov

Copyright (c) 2020 Henrik Enquist and RealFFT contributors

Copyright (c) 2015 The RustFFT Developers (RustFFT, strength_reduce)

Copyright (c) 2022 The transpose Developers

Copyright (c) 2014 Huon Wilson (primal-check)

Copyright (c) 2014 The Rust Project Developers (num-complex, num-integer,
num-traits)

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
