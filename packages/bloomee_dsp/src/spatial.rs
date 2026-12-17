use crate::reverb::Delay;
use std::f64::consts::{FRAC_PI_4, PI, TAU};

const BANDS: usize = 5;
const PHASES: usize = 2 * BANDS;
const TAPS: usize = 2 * PHASES;

// JamesDSP's cos_fib_paraunitary1(5, 2, 20, 0.156756588011550), with
// polyphaseFilterbank.c's sign change on the second phase group.
const PROTOTYPE: [f32; TAPS] = [
    -0.009_565_785,
    -0.015_772_378,
    -0.011_085_196,
    0.017_116_86,
    0.079_369_5,
    0.178_331_9,
    0.304_764_06,
    0.437_617_1,
    0.549_006_1,
    0.612_653_7,
    -0.612_653_7,
    -0.549_006_1,
    -0.437_617_1,
    -0.304_764_06,
    -0.178_331_9,
    -0.079_369_5,
    -0.017_116_86,
    0.011_085_196,
    0.015_772_378,
    0.009_565_785,
];

fn subsampling_periods(warp: f64) -> [usize; BANDS] {
    let alpha = -warp;
    let unwarp = |w: f64| (w - 2.0 * (alpha * w.sin() / (alpha * w.cos() - 1.0)).atan()) / TAU;
    let edges: [f64; BANDS + 1] = std::array::from_fn(|i| unwarp(PI * i as f64 / BANDS as f64));
    std::array::from_fn(|band| {
        let (low, high) = match band {
            0 => (edges[0], unwarp(1.5 * PI / BANDS as f64)),
            b if b == BANDS - 1 => (edges[b - 1], edges[b + 1]),
            b => (edges[b - 1], edges[b + 2]),
        };
        let bandwidth = high - low;
        let mut period = 1;
        // Keep the whole band within a single Nyquist zone after subsampling.
        for zone in 0..(high / bandwidth) as usize {
            let first = if low == 0.0 {
                1
            } else {
                (zone as f64 / (2.0 * low)).ceil().max(1.0) as usize
            };
            let last = ((zone + 1) as f64 / (2.0 * high)) as usize;
            for candidate in first..=last {
                if candidate as f64 * bandwidth <= 0.5 {
                    period = period.max(candidate);
                }
            }
        }
        period
    })
}

// Fixed-size Rust port of the two-channel warped polyphase bank used by
// JamesDSP's StereoEnhancementProcess, dedicated to its five-band layout.
struct Soundstage {
    warp: f32,
    matrix: [[f32; PHASES]; BANDS],
    periods: [usize; BANDS],
    counters: [usize; BANDS],
    ema: [f32; BANDS],
    sum_energy: [f32; BANDS],
    diff_energy: [f32; BANDS],
    analysis: [[f32; 2]; TAPS],
    synthesis_in: [[f32; 2]; TAPS - 1],
    synthesis_out: [[f32; 2]; TAPS - 1],
}

impl Soundstage {
    fn new(sample_rate: u32) -> Self {
        let rate = f64::from(sample_rate);
        let warp =
            (1.048 * ((2.0 / PI) * (0.07212 * rate / 1000.0).atan()).sqrt() - 0.1957).min(0.99);
        let periods = subsampling_periods(warp);
        Self {
            warp: warp as f32,
            matrix: std::array::from_fn(|band| {
                let shift = if band % 2 == 0 { FRAC_PI_4 } else { -FRAC_PI_4 };
                std::array::from_fn(|phase| {
                    let angle = (2 * band + 1) as f64 * PI / PHASES as f64
                        * (phase as f64 - (TAPS as f64 - 1.0) / 2.0);
                    (2.0 * (angle + shift).cos()) as f32
                })
            }),
            periods,
            counters: periods,
            ema: periods.map(|p| (1.0 - 0.5_f64.powf(p as f64 / (0.0012 * rate))) as f32),
            sum_energy: [0.0; BANDS],
            diff_energy: [0.0; BANDS],
            analysis: [[0.0; 2]; TAPS],
            synthesis_in: [[0.0; 2]; TAPS - 1],
            synthesis_out: [[0.0; 2]; TAPS - 1],
        }
    }

    fn reset(&mut self) {
        self.counters = self.periods;
        self.sum_energy.fill(0.0);
        self.diff_energy.fill(0.0);
        self.analysis.fill([0.0; 2]);
        self.synthesis_in.fill([0.0; 2]);
        self.synthesis_out.fill([0.0; 2]);
    }

    fn process(&mut self, mut input: [f32; 2], width: f32) -> [f32; 2] {
        let mut previous = std::mem::replace(&mut self.analysis[0], input);
        for state in &mut self.analysis[1..] {
            let held = *state;
            for channel in 0..2 {
                input[channel] = (held[channel] - input[channel]) * self.warp + previous[channel];
            }
            *state = input;
            previous = held;
        }

        let ready: [bool; BANDS] = std::array::from_fn(|i| self.counters[i] == self.periods[i]);
        let mut bands = [[0.0; 2]; BANDS];
        for phase in 0..PHASES {
            let phase_data: [f32; 2] = std::array::from_fn(|channel| {
                self.analysis[phase][channel] * PROTOTYPE[phase]
                    + self.analysis[phase + PHASES][channel] * PROTOTYPE[phase + PHASES]
            });
            for (band, band_data) in bands
                .iter_mut()
                .enumerate()
                .filter(|(band, _)| ready[*band])
            {
                let coefficient = self.matrix[band][phase];
                for (sample, input) in band_data.iter_mut().zip(phase_data) {
                    *sample += coefficient * input;
                }
            }
        }

        for (i, pair) in bands.iter_mut().enumerate().filter(|(i, _)| ready[*i]) {
            let [left, right] = pair.map(|sample| sample * self.periods[i] as f32);
            let sum = left + right;
            let sum_sq = sum * sum;
            let diff_sq = (left - right).powi(2);
            let alpha = self.ema[i];
            self.sum_energy[i] = (1.0 - alpha) * self.sum_energy[i] + sum_sq * alpha;
            self.diff_energy[i] = (1.0 - alpha) * self.diff_energy[i] + diff_sq * alpha;
            let centre = if sum_sq > f32::EPSILON {
                0.5 * (1.0 - (self.diff_energy[i] / self.sum_energy[i]).sqrt()) * sum
            } else {
                0.0
            };
            *pair = [left, right].map(|sample| (sample - centre) * width + centre * (1.0 - width));
        }

        let mut synthesis = [[0.0; 2]; TAPS];
        for phase in 0..PHASES {
            let mut lane = [0.0; 2];
            for (band, pair) in bands.iter().enumerate().filter(|(band, _)| ready[*band]) {
                for (sample, input) in lane.iter_mut().zip(*pair) {
                    *sample += self.matrix[band][phase] * input;
                }
            }
            synthesis[phase] = lane.map(|sample| sample * PROTOTYPE[phase]);
            synthesis[phase + PHASES] = lane.map(|sample| sample * PROTOTYPE[phase + PHASES]);
        }

        let mut output = synthesis[0];
        for i in 0..TAPS - 1 {
            for (channel, sample) in output.iter_mut().enumerate() {
                let previous_input = std::mem::replace(&mut self.synthesis_in[i][channel], *sample);
                let dewarped =
                    (self.synthesis_out[i][channel] - *sample) * self.warp + previous_input;
                self.synthesis_out[i][channel] = dewarped;
                *sample = dewarped + synthesis[i + 1][channel];
            }
        }
        for (counter, period) in self.counters.iter_mut().zip(self.periods) {
            *counter = if *counter == period { 1 } else { *counter + 1 };
        }
        let gain = 2.0 - 2.0 * (width - 0.5).abs();
        output.map(|sample| sample * (gain / (2 * PHASES) as f32))
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
#[repr(u32)]
pub enum CrossfeedPreset {
    #[default]
    Off = 0,
    Bs2bWeak = 1,
    Bs2bStrong = 2,
}

impl CrossfeedPreset {
    pub(super) fn from_id(id: u32) -> Option<Self> {
        match id {
            0 => Some(Self::Off),
            1 => Some(Self::Bs2bWeak),
            2 => Some(Self::Bs2bStrong),
            _ => None,
        }
    }
}

// The two single-pole BS2B paths in JamesDSP's bs2b.c, without the HRTF bank.
struct Crossfeed {
    low_in: f64,
    low_feedback: f64,
    high_in: f64,
    high_feedback: f64,
    gain: f64,
    history: [[f64; 2]; 3],
}

impl Crossfeed {
    fn new(rate: u32, preset: CrossfeedPreset) -> Option<Self> {
        let (cutoff, level) = match preset {
            CrossfeedPreset::Off => return None,
            CrossfeedPreset::Bs2bWeak => (700.0, 4.5),
            CrossfeedPreset::Bs2bStrong => (650.0, 9.5),
        };
        let low_db = -5.0 * level / 6.0 - 3.0;
        let low_gain = 10.0_f64.powf(low_db / 20.0);
        let high_gain = 1.0 - 10.0_f64.powf((level / 6.0 - 3.0) / 20.0);
        let high_cutoff = cutoff * 2.0_f64.powf((low_db - 20.0 * high_gain.log10()) / 12.0);
        let low_feedback = (-TAU * cutoff / f64::from(rate)).exp();
        let high_feedback = (-TAU * high_cutoff / f64::from(rate)).exp();
        Some(Self {
            low_in: low_gain * (1.0 - low_feedback),
            low_feedback,
            high_in: 1.0 - high_gain * (1.0 - high_feedback),
            high_feedback,
            gain: 1.0 / (1.0 - high_gain + low_gain),
            history: [[0.0; 2]; 3],
        })
    }

    fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        let input = input.map(f64::from);
        let [previous, low, high] = &mut self.history;
        for (i, sample) in input.into_iter().enumerate() {
            low[i] = self.low_in * sample + self.low_feedback * low[i];
            high[i] = self.high_in * sample - self.high_feedback * previous[i]
                + self.high_feedback * high[i];
        }
        *previous = input;
        [
            ((high[0] + low[1]) * self.gain) as f32,
            ((high[1] + low[0]) * self.gain) as f32,
        ]
    }
}

struct DifferentialSurround {
    delay: Delay,
    low_cut_step: f32,
    high_cut_step: f32,
    low_state: f32,
    high_state: f32,
}

impl DifferentialSurround {
    fn new(rate: u32) -> Self {
        let rate = rate as f32;
        let step = |hz: f32| 1.0 - (-std::f32::consts::TAU * hz / rate).exp();
        Self {
            delay: Delay::new(rate, 12.0),
            low_cut_step: step(180.0),
            high_cut_step: step(6_000.0_f32.min(0.45 * rate)),
            low_state: 0.0,
            high_state: 0.0,
        }
    }

    fn reset(&mut self) {
        self.delay.reset();
        self.low_state = 0.0;
        self.high_state = 0.0;
    }

    fn process(&mut self, input: [f32; 2], strength: f32) -> [f32; 2] {
        let side = 0.5 * (input[0] - input[1]);
        self.low_state += (side - self.low_state) * self.low_cut_step;
        self.high_state += (side - self.low_state - self.high_state) * self.high_cut_step;
        let surround = 0.45 * strength * self.delay.push(self.high_state);
        [input[0] + surround, input[1] - surround]
    }
}

pub(super) struct SpatialDsp {
    rate: u32,
    soundstage: Soundstage,
    width: f32,
    crossfeed: Option<Crossfeed>,
    preset: CrossfeedPreset,
    differential: DifferentialSurround,
    differential_strength: f32,
}

impl SpatialDsp {
    pub(super) fn new(rate: u32) -> Self {
        Self {
            rate,
            soundstage: Soundstage::new(rate),
            width: 0.5,
            crossfeed: None,
            preset: CrossfeedPreset::Off,
            differential: DifferentialSurround::new(rate),
            differential_strength: 0.0,
        }
    }

    pub(super) fn configure(
        &mut self,
        width: f32,
        preset: CrossfeedPreset,
        differential_strength: f32,
    ) {
        if width != 0.5 && self.width == 0.5 {
            self.soundstage.reset();
        }
        if self.preset != preset {
            self.crossfeed = Crossfeed::new(self.rate, preset);
        }
        if self.differential_strength == 0.0 && differential_strength > 0.0 {
            self.differential.reset();
        }
        self.width = width;
        self.preset = preset;
        self.differential_strength = differential_strength;
    }

    pub(super) fn reset(&mut self) {
        self.soundstage.reset();
        self.differential.reset();
        if let Some(crossfeed) = &mut self.crossfeed {
            crossfeed.history = [[0.0; 2]; 3];
        }
    }

    pub(super) fn enabled(&self) -> bool {
        self.width != 0.5 || self.crossfeed.is_some() || self.differential_strength > 0.0
    }

    pub(super) fn process(&mut self, mut input: [f32; 2]) -> [f32; 2] {
        if let Some(crossfeed) = &mut self.crossfeed {
            input = crossfeed.process(input);
        }
        if self.width != 0.5 {
            input = self.soundstage.process(input, self.width);
        }
        if self.differential_strength > 0.0 {
            input = self.differential.process(input, self.differential_strength);
        }
        input
    }
}
