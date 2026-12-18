use super::filters::{pct, quiet};
use crate::output::{db_gain, decay};
use realfft::{num_complex::Complex32, ComplexToReal, RealFftPlanner, RealToComplex};
use std::{array::from_fn, f32::consts::TAU, sync::Arc};

struct BoxAverage(Vec<(usize, usize, f64)>);

impl BoxAverage {
    fn new(size: usize, octaves: f32) -> Self {
        let mut sum = vec![0.0; size + 1];
        for i in 1..size {
            sum[i + 1] = sum[i] + 1.0 / i as f64;
        }
        let radius = (0.5 * octaves).exp2();
        Self(
            (0..size)
                .map(|i| {
                    let lo = ((i as f32 / radius).round() as usize)
                        .min(i.saturating_sub(1))
                        .max(1);
                    let hi = ((i as f32 * radius).round() as usize)
                        .max(i + 1)
                        .min(size - 1)
                        + 1;
                    (lo, hi, (sum[hi] - sum[lo]).recip())
                })
                .collect(),
        )
    }

    fn apply(&self, input: &[f32], prefix: &mut [f64], output: &mut [f32]) {
        for i in 1..input.len() {
            prefix[i + 1] = prefix[i] + f64::from(input[i]) / i as f64;
        }
        for (out, &(lo, hi, weight)) in output.iter_mut().zip(&self.0) {
            *out = ((prefix[hi] - prefix[lo]) * weight) as f32;
        }
    }
}

struct ToneHistory {
    mags: [f32; 2],
    phase: [Complex32; 2],
    error: f32,
    previous: f32,
}

impl Default for ToneHistory {
    fn default() -> Self {
        Self {
            mags: [0.0; 2],
            phase: [Complex32::new(1.0, 0.0); 2],
            error: 1.0,
            previous: 1.0,
        }
    }
}

impl ToneHistory {
    fn evaluate(&mut self, x: Complex32) -> f32 {
        let mag = x.norm();
        let next = (2.0 * self.mags[0] - self.mags[1]).max(0.0);
        let phase = self.phase[0] * self.phase[0] * self.phase[1].conj();
        let error = if mag + next > 1e-20 {
            (x - phase * next).norm() / (mag + next)
        } else {
            1.0
        };
        let both = error.max(self.previous);
        self.error = if both < self.error {
            both
        } else {
            0.5 * (self.error + error)
        };
        self.previous = error;
        self.mags = [mag, self.mags[0]];
        self.phase = [
            if mag > 1e-20 {
                x / mag
            } else {
                Complex32::new(1.0, 0.0)
            },
            self.phase[0],
        ];
        ((0.18 - self.error) * 10.0).clamp(0.0, 1.0)
    }
}

pub(super) struct SpectralShaper {
    forward: Arc<dyn RealToComplex<f32>>,
    inverse: Arc<dyn ComplexToReal<f32>>,
    scratch: Vec<Complex32>,
    time: [Vec<f32>; 2],
    bins: [Vec<Complex32>; 2],
    input: Vec<[f32; 2]>,
    accum: Vec<[f32; 2]>,
    window: Vec<f32>,
    detail_box: BoxAverage,
    ref_box: BoxAverage,
    prefix: Vec<f64>,
    power: Vec<f32>,
    detail: Vec<f32>,
    reference: Vec<f32>,
    work: Vec<f32>,
    mask: Vec<f32>,
    tone: Vec<f32>,
    history: Vec<ToneHistory>,
    age: Vec<u8>,
    target: Vec<f32>,
    gain: Vec<f32>,
    at: usize,
    hop: usize,
    mode: i32,
    listen: bool,
    amount: f32,
    threshold: f32,
    attack: f32,
    release: f32,
    detector: f32,
}

impl SpectralShaper {
    pub(super) fn new(rate: f32, v: &[i32]) -> Self {
        let n = if rate < 64_000.0 {
            1024
        } else if rate < 128_000.0 {
            2048
        } else {
            4096
        };
        let hop = n / 4;
        let mut planner = RealFftPlanner::new();
        let forward = planner.plan_fft_forward(n);
        let inverse = planner.plan_fft_inverse(n);
        let k = n / 2 + 1;
        let edge = (1.0_f32 / 6.0).exp2();
        let hi = (v[5] as f32).min(0.45 * rate);
        let lo = (v[4] as f32).min(hi / 1.5);
        let mask = (0..k)
            .map(|i| {
                let hz = rate * i as f32 / n as f32;
                let distance = if hz < lo {
                    lo / hz
                } else if hz > hi {
                    hz / hi
                } else {
                    1.0
                };
                if distance >= edge {
                    0.0
                } else {
                    0.5 + 0.5 * (3.0 * TAU * distance.log2()).cos()
                }
            })
            .collect();
        let [detail, reference] =
            [[1.0 / 12.0, 2.0 / 3.0], [1.0 / 6.0, 1.0], [1.0 / 3.0, 2.0]][v[3] as usize];
        let speed = pct(v[2]);
        let coefficient = |ms: f32| decay(rate / hop as f32, ms);
        Self {
            scratch: vec![
                Complex32::default();
                forward.get_scratch_len().max(inverse.get_scratch_len())
            ],
            time: from_fn(|_| forward.make_input_vec()),
            bins: from_fn(|_| forward.make_output_vec()),
            forward,
            inverse,
            input: vec![[0.0; 2]; n],
            accum: vec![[0.0; 2]; n],
            window: (0..n)
                .map(|i| 0.5 * (1.0 - (TAU * i as f32 / n as f32).cos()))
                .collect(),
            detail_box: BoxAverage::new(k, detail),
            ref_box: BoxAverage::new(k, reference),
            prefix: vec![0.0; k + 1],
            power: vec![0.0; k],
            detail: vec![0.0; k],
            reference: vec![0.0; k],
            work: vec![0.0; k],
            mask,
            tone: vec![0.0; k],
            history: if v[7] != 0 {
                Vec::new()
            } else {
                (0..k).map(|_| ToneHistory::default()).collect()
            },
            age: vec![0; k],
            target: vec![0.0; k],
            gain: vec![0.0; k],
            at: 0,
            hop,
            mode: v[6],
            listen: v[8] != 0,
            amount: v[0] as f32 * 0.1,
            threshold: 10.0 - v[1] as f32 * 0.1,
            attack: coefficient(20.0 * 0.05_f32.powf(speed)),
            release: coefficient(300.0 * (40.0_f32 / 300.0).powf(speed)),
            detector: coefficient(10.0),
        }
    }

    fn spectral_frame(&mut self, at: usize) {
        let n = self.input.len();
        let mask = n - 1;
        for (i, &w) in self.window.iter().enumerate() {
            let [l, r] = self.input[(at + i + 1) & mask];
            let [a, b] = if self.mode == 0 {
                [l, r]
            } else {
                [0.5 * (l + r), 0.5 * (l - r)]
            };
            self.time[0][i] = w * a;
            self.time[1][i] = w * b;
        }
        for c in 0..2 {
            if self
                .forward
                .process_with_scratch(&mut self.time[c], &mut self.bins[c], &mut self.scratch)
                .is_err()
            {
                return;
            }
        }
        let k = self.bins[0].len();
        let floor = 1e-11 * (n * n) as f32;
        for i in 0..k {
            let (a, b) = (self.bins[0][i], self.bins[1][i]);
            let (pa, pb) = (a.norm_sqr(), b.norm_sqr());
            let (p, source) = match self.mode {
                1 => (pa, a),
                2 => (pb, b),
                _ => (0.5 * (pa + pb), if pa >= pb { a } else { b }),
            };
            self.power[i] = quiet(p + self.detector * (self.power[i] - p));
            if let Some(history) = self.history.get_mut(i) {
                self.tone[i] = history.evaluate(source);
            }
        }
        self.detail_box
            .apply(&self.power, &mut self.prefix, &mut self.detail);
        self.detail
            .iter_mut()
            .for_each(|x| *x = 10.0 * (*x + floor).log10());
        self.ref_box
            .apply(&self.detail, &mut self.prefix, &mut self.reference);
        for _ in 0..8 {
            for i in 0..k {
                self.work[i] = self.detail[i].min(self.reference[i]);
            }
            self.ref_box
                .apply(&self.work, &mut self.prefix, &mut self.reference);
        }
        for i in 0..k {
            if self.mask[i] == 0.0 {
                continue;
            }
            let excess = self.detail[i] - self.reference[i] - self.threshold;
            let cut = if excess >= 1.5 {
                excess
            } else {
                (excess + 1.5).max(0.0).powi(2) / 6.0
            };
            let tonal = self.tone[i.saturating_sub(2)..=(i + 2).min(k - 1)]
                .iter()
                .copied()
                .fold(0.0_f32, f32::max);
            let cut = -cut.min(self.amount) * self.mask[i] * (1.0 - tonal);
            self.age[i] = if cut < -0.5 {
                self.age[i].saturating_add(1)
            } else {
                0
            };
            self.target[i] = if self.age[i] < 5 {
                cut.max(self.gain[i])
            } else {
                cut
            };
        }
        let mut prev = 0.0;
        let pass = if self.listen { 0.0 } else { 1.0 };
        for i in 0..k {
            let current = self.target[i];
            let target =
                0.25 * (prev + 2.0 * current + self.target.get(i + 1).copied().unwrap_or_default());
            let g = &mut self.gain[i];
            let c = if target < *g {
                self.attack
            } else {
                self.release
            };
            *g = quiet(target + c * (*g - target));
            let wet = db_gain(*g);
            let wet = if self.listen { 1.0 - wet } else { wet };
            self.bins[0][i] *= if self.mode == 2 { pass } else { wet };
            self.bins[1][i] *= if self.mode == 1 { pass } else { wet };
            prev = current;
        }
        for c in 0..2 {
            if self
                .inverse
                .process_with_scratch(&mut self.bins[c], &mut self.time[c], &mut self.scratch)
                .is_err()
            {
                return;
            }
        }
        for (i, &w) in self.window.iter().enumerate() {
            let w = w * (2.0 / (3.0 * n as f32));
            let (a, b) = (self.time[0][i] * w, self.time[1][i] * w);
            let y = &mut self.accum[(at + i) & mask];
            if self.mode == 0 {
                y[0] += a;
                y[1] += b;
            } else {
                y[0] += a + b;
                y[1] += a - b;
            }
        }
    }

    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        self.input[self.at] = input.map(|x| x.clamp(-64.0, 64.0));
        if (self.at + 1) % self.hop == 0 {
            self.spectral_frame(self.at);
        }
        let out = std::mem::take(&mut self.accum[self.at]);
        self.at = (self.at + 1) & (self.input.len() - 1);
        out
    }

    pub(super) fn reset(&mut self) {
        self.input.fill([0.0; 2]);
        self.accum.fill([0.0; 2]);
        self.power.fill(0.0);
        self.target.fill(0.0);
        self.gain.fill(0.0);
        self.age.fill(0);
        self.tone.fill(0.0);
        self.history
            .iter_mut()
            .for_each(|h| *h = ToneHistory::default());
        self.at = 0;
    }
}
