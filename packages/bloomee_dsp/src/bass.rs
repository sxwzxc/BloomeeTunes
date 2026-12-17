// The JamesDSP DBB detector and peaking SVF, adapted from dbb.c (GPL v2).
use std::f64::consts::{PI, TAU};

const WINDOW: usize = 16;
const BINS: usize = WINDOW / 2 + 1;

struct LowPass {
    gain: f64,
    a1: f64,
    a2: f64,
    state: [f64; 2],
}

impl LowPass {
    fn process(&mut self, input: f64) -> f64 {
        let x = input * self.gain;
        let y = x + self.state[0];
        self.state = [2.0 * x + self.a1 * y + self.state[1], x + self.a2 * y];
        y
    }
}

pub(super) struct DynamicBass {
    antialias: [LowPass; 8],
    factor: usize,
    position: usize,
    history: [f32; WINDOW],
    dft: [[(f32, f32); WINDOW]; BINS],
    bin_hz: f32,
    rate: f32,
    smoothing: [f32; 2],
    frequency: f32,
    gain_db: f32,
    filter: [f32; 3],
    svf: [[f32; 2]; 2],
    lookahead: Box<[[f32; 2]]>,
    lookahead_pos: usize,
}

impl DynamicBass {
    pub(super) fn new(rate: f32) -> Self {
        let factor = (rate / 500.0).round() as usize;
        // Same 16th-order Butterworth decimator as JamesDSP, with each
        // section normalized separately to keep 192 kHz intermediates small.
        let cutoff = 2.0 * (PI * 0.89 / (2.0 * factor as f64)).tan();
        let antialias = std::array::from_fn(|i| {
            let angle = (2 * i + 1) as f64 * PI / 32.0;
            let (re, im) = (-cutoff * angle.sin(), cutoff * angle.cos());
            let denom = (2.0 - re).powi(2) + im * im;
            let pole_re = (4.0 - re * re - im * im) / denom;
            let pole_im = 4.0 * im / denom;
            LowPass {
                gain: cutoff * cutoff / denom,
                a1: 2.0 * pole_re,
                a2: -(pole_re * pole_re + pole_im * pole_im),
                state: [0.0; 2],
            }
        });
        Self {
            antialias,
            factor,
            position: 0,
            history: [0.0; WINDOW],
            dft: std::array::from_fn(|bin| {
                std::array::from_fn(|i| {
                    let (sin, cos) = (TAU * (bin * i) as f64 / WINDOW as f64).sin_cos();
                    (cos as f32, sin as f32)
                })
            }),
            bin_hz: rate / factor as f32 / WINDOW as f32,
            rate,
            smoothing: [0.0005, 0.002].map(|seconds| 1.0 - (-1.0 / (seconds * rate)).exp()),
            frequency: 0.0,
            gain_db: 0.0,
            filter: [0.0, 1.0, 0.0],
            svf: [[0.0; 2]; 2],
            lookahead: vec![[0.0; 2]; factor + (0.002 * rate) as usize].into_boxed_slice(),
            lookahead_pos: 0,
        }
    }

    pub(super) fn reset(&mut self) {
        for filter in &mut self.antialias {
            filter.state = [0.0; 2];
        }
        self.position = 0;
        self.history = [0.0; WINDOW];
        self.frequency = 0.0;
        self.gain_db = 0.0;
        self.filter = [0.0, 1.0, 0.0];
        self.svf = [[0.0; 2]; 2];
        self.lookahead.fill([0.0; 2]);
        self.lookahead_pos = 0;
    }

    fn update_filter(&mut self, sample: f32, max_gain: f32) {
        self.history.rotate_right(1);
        self.history[0] = sample;
        let mut peak = 0.0;
        let mut bottom = f32::INFINITY;
        let mut peak_bin = 0;
        for (bin, coefficients) in self.dft.iter().enumerate() {
            let mut re = 0.0;
            let mut im = 0.0;
            for (&x, &(cos, sin)) in self.history.iter().zip(coefficients) {
                re += x * cos;
                im += x * sin;
            }
            let mag = re.hypot(im);
            if mag > peak {
                peak = mag;
                peak_bin = bin;
            }
            bottom = bottom.min(mag);
        }

        let gain =
            (20.0 * ((peak + f32::EPSILON) / (bottom + f32::EPSILON)).log10()).clamp(0.0, max_gain);
        self.frequency += self.smoothing[0] * (peak_bin as f32 * self.bin_hz - self.frequency);
        self.gain_db += self.smoothing[1] * (gain - self.gain_db);
        let g = (std::f32::consts::PI * self.frequency / self.rate).tan();
        self.filter = [
            g,
            1.0 / (1.0 + (0.5 + g) * g),
            10.0_f32.powf(self.gain_db / 20.0) - 1.0,
        ];
    }

    pub(super) fn process(&mut self, input: [f32; 2], max_gain: f32) -> [f32; 2] {
        let mut detector = f64::from((input[0] + input[1]) * 0.5);
        for filter in &mut self.antialias {
            detector = filter.process(detector);
        }
        self.position += 1;
        if self.position == self.factor {
            self.position = 0;
            self.update_filter(detector as f32, max_gain);
        }

        let delayed = std::mem::replace(&mut self.lookahead[self.lookahead_pos], input);
        self.lookahead_pos = (self.lookahead_pos + 1) % self.lookahead.len();
        let [g, normal, gain] = self.filter;
        std::array::from_fn(|i| {
            let [z1, z2] = self.svf[i];
            let high = (delayed[i] - (0.5 + g) * z1 - z2) * normal;
            let band = high * g + z1;
            let low = band * g + z2;
            self.svf[i] = [g * high + band, g * band + low];
            delayed[i] + 0.5 * band * gain
        })
    }
}
