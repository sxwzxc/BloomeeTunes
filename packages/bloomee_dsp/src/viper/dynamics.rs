use super::filters::{pct, quiet, Biquad, Kind, Line};
use crate::output::{db_gain, decay, limit_peak};
use crate::{oversampling::Oversampler, Oversampling};
use std::array::from_fn;
use std::collections::VecDeque;
use std::f32::consts::FRAC_1_SQRT_2;

fn peak(x: [f32; 2]) -> f32 {
    x[0].abs().max(x[1].abs())
}

fn smooth(current: f32, target: f32, alpha: f32) -> f32 {
    target + alpha * (current - target)
}

pub(super) struct Agc {
    target: f32,
    max: f32,
    detector: f32,
    level: f32,
    envelope: f32,
    gain: f32,
}

impl Agc {
    pub(super) fn new(rate: f32, v: &[i32]) -> Self {
        Self {
            target: pct(v[0]),
            max: db_gain(v[1] as f32),
            detector: decay(rate, 300.0),
            level: decay(rate, 1500.0),
            envelope: 0.0,
            gain: 1.0,
        }
    }
    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        self.envelope = quiet(smooth(self.envelope, peak(input), self.detector));
        if self.envelope > 0.002 {
            self.gain = smooth(
                self.gain,
                (self.target / self.envelope).clamp(0.2, self.max),
                self.level,
            );
        }
        input.map(|x| x * self.gain)
    }
    pub(super) fn reset(&mut self) {
        self.envelope = 0.0;
        self.gain = 1.0;
    }
}

pub(super) struct Fet {
    threshold: f32,
    slope: f32,
    attack: f32,
    release: f32,
    makeup: f32,
    envelope: f32,
}

impl Fet {
    pub(super) fn new(rate: f32, v: &[i32]) -> Self {
        Self {
            threshold: db_gain(v[0] as f32 * 0.1),
            slope: 10.0 / v[1] as f32 - 1.0,
            attack: decay(rate, v[2] as f32 * 0.1),
            release: decay(rate, v[3] as f32),
            makeup: db_gain(v[4] as f32 * 0.1),
            envelope: 0.0,
        }
    }
    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        let p = peak(input);
        self.envelope = quiet(smooth(
            self.envelope,
            p,
            if p > self.envelope {
                self.attack
            } else {
                self.release
            },
        ));
        let gain = self.makeup * (self.envelope / self.threshold).max(1.0).powf(self.slope);
        input.map(|x| x * gain)
    }
    pub(super) fn reset(&mut self) {
        self.envelope = 0.0;
    }
}

pub(super) struct Impact {
    splits: [Biquad; 2],
    states: [[f32; 4]; 3],
    rise: [f32; 4],
    fall: [f32; 4],
    amounts: [[f32; 2]; 3],
    range: f32,
    mix: f32,
}

impl Impact {
    pub(super) fn new(rate: f32, v: &[i32]) -> Self {
        Self {
            splits: [v[0], v[1]].map(|hz| Biquad::new(rate, hz as f32, FRAC_1_SQRT_2, Kind::Low)),
            states: [[0.0; 4]; 3],
            rise: [1.0, 22.0, 6.0, 6.0].map(|ms| decay(rate, ms)),
            fall: [45.0, 45.0, 70.0, 650.0].map(|ms| decay(rate, ms)),
            amounts: from_fn(|i| [pct(v[2 + 2 * i]), pct(v[3 + 2 * i])]),
            range: v[8] as f32,
            mix: pct(v[9]),
        }
    }
    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        let low = self.splits[0].process(input);
        let high = self.splits[1].process(input);
        let bands: [[f32; 2]; 3] = [
            low,
            from_fn(|c| high[c] - low[c]),
            from_fn(|c| input[c] - high[c]),
        ];
        let drive = |a: f32, b: f32| {
            let ratio = a.max(1e-7) / b.max(1e-7);
            if ratio < 1.30 {
                0.0
            } else {
                (20.0 * ratio.log10() - 2.5).max(0.0)
            }
        };
        let mut output = input;
        for (i, band) in bands.into_iter().enumerate() {
            let mag = (0.5 * (band[0] + band[1])).abs();
            let state = &mut self.states[i];
            for (k, env) in state.iter_mut().enumerate() {
                *env = quiet(smooth(
                    *env,
                    mag,
                    if mag > *env {
                        self.rise[k]
                    } else {
                        self.fall[k]
                    },
                ));
            }
            let db = self.amounts[i][0] * drive(state[0], state[1])
                + self.amounts[i][1] * drive(state[3], state[2]);
            let g = self.mix * (db_gain(db.clamp(-self.range, self.range)) - 1.0);
            for c in 0..2 {
                output[c] += g * band[c];
            }
        }
        output
    }
    pub(super) fn reset(&mut self) {
        self.splits.iter_mut().for_each(Biquad::reset);
        self.states = [[0.0; 4]; 3];
    }
}

pub(super) struct Imaging {
    filters: Vec<Biquad>,
    mix: f32,
}

impl Imaging {
    pub(super) fn new(rate: f32, v: &[i32]) -> Self {
        let mut filters = Vec::with_capacity(5);
        if v[0] >= 20 {
            filters.extend([Biquad::new(rate, v[0] as f32, FRAC_1_SQRT_2, Kind::High); 2]);
        }
        let db = |i: usize| 20.0 * pct(v[i]).max(0.001).log10();
        filters.extend([
            Biquad::new(rate, v[1] as f32, FRAC_1_SQRT_2, Kind::LowShelf(db(4))),
            Biquad::new(rate, v[2] as f32, 1.0, Kind::Peak(db(5))),
            Biquad::new(rate, v[3] as f32, FRAC_1_SQRT_2, Kind::ShelfByQ(db(6))),
        ]);
        Self {
            filters,
            mix: pct(v[7]),
        }
    }
    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        let side = 0.5 * (input[0] - input[1]);
        let wet = self.filters.iter_mut().fold(side, |s, f| f.sample(0, s));
        let delta = self.mix * (wet - side);
        [input[0] + delta, input[1] - delta]
    }
    pub(super) fn reset(&mut self) {
        self.filters.iter_mut().for_each(Biquad::reset);
    }
}

pub(super) struct Balance {
    gain: [f32; 2],
    mono: f32,
    swap: bool,
}

impl Balance {
    pub(super) fn new(v: &[i32]) -> Self {
        let p = pct(v[0]);
        Self {
            gain: [1.0 - p.max(0.0), 1.0 + p.min(0.0)],
            mono: pct(v[1]),
            swap: v[2] != 0,
        }
    }
    pub(super) fn process(&self, mut input: [f32; 2]) -> [f32; 2] {
        if self.swap {
            input.swap(0, 1);
        }
        let mono = 0.5 * (input[0] + input[1]);
        from_fn(|c| self.gain[c] * (input[c] + self.mono * (mono - input[c])))
    }
}

pub(super) struct Lufs {
    filters: [Biquad; 2],
    recent: VecDeque<f32>,
    window: usize,
    stride: usize,
    target: f32,
    min: f32,
    max: f32,
    peak_guard: bool,
    coefficient: f32,
    energy: f64,
    count: usize,
    gain: f32,
    target_gain: f32,
}

impl Lufs {
    pub(super) fn new(rate: f32, v: &[i32]) -> Self {
        let mode = v[3] as usize;
        let window = [96, 64, 32][mode];
        Self {
            filters: [
                Biquad::new(rate, 1681.9745, 0.707_175_25, Kind::KWeightingShelf),
                Biquad::new(rate, 38.13547, 0.500_327, Kind::High),
            ],
            recent: VecDeque::with_capacity(window),
            window,
            stride: (rate * 0.1).round() as usize,
            target: v[0] as f32,
            min: -(v[2] as f32),
            max: v[1] as f32,
            peak_guard: v[4] != 0,
            coefficient: decay(rate, [1800.0, 800.0, 350.0][mode]),
            energy: 0.0,
            count: 0,
            gain: 1.0,
            target_gain: 1.0,
        }
    }
    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        let filtered = self.filters[0].process(input);
        let [l, r] = self.filters[1].process(filtered).map(f64::from);
        self.energy += l * l + r * r;
        self.count += 1;
        if self.count == self.stride {
            if self.recent.len() == self.window {
                self.recent.pop_front();
            }
            self.recent
                .push_back((self.energy / self.count as f64) as f32);
            self.energy = 0.0;
            self.count = 0;
            if self.recent.len() >= 4 {
                let mut blocks = (0..=self.recent.len() - 4)
                    .map(|i| (0..4).map(|k| self.recent[i + k]).sum::<f32>() * 0.25)
                    .filter(|&p| p > 1.172_465_3e-7);
                let (sum, n) = blocks
                    .clone()
                    .fold((0.0, 0), |(sum, n), p| (sum + p, n + 1));
                if n != 0 {
                    let relative = 0.1 * sum / n as f32;
                    let (sum, n) = blocks
                        .by_ref()
                        .filter(|&p| p > relative)
                        .fold((0.0, 0), |(sum, n), p| (sum + p, n + 1));
                    let db = -0.691 + 10.0 * (sum / n.max(1) as f32).max(1e-20).log10();
                    self.target_gain = db_gain((self.target - db).clamp(self.min, self.max));
                } else {
                    self.target_gain = 1.0;
                }
            }
        }
        self.gain = smooth(self.gain, self.target_gain, self.coefficient);
        // The guard limits boosts using sample peaks; this is not true-peak metering.
        let gain = if self.peak_guard && self.gain > 1.0 {
            self.gain
                .min((0.891_250_9 / peak(input).max(1e-6)).max(1.0))
        } else {
            self.gain
        };
        input.map(|x| x * gain)
    }
    pub(super) fn reset(&mut self) {
        self.filters.iter_mut().for_each(Biquad::reset);
        self.recent.clear();
        self.energy = 0.0;
        self.count = 0;
        self.gain = 1.0;
        self.target_gain = 1.0;
    }
}

pub(super) struct Maximizer {
    lines: [Line; 2],
    peaks: [VecDeque<(usize, f32)>; 2],
    history: [[f32; 3]; 2],
    count: usize,
    look: usize,
    drive: f32,
    ceiling: f32,
    previous: [f32; 2],
    attack: f32,
    release: f32,
    character: f32,
    link: f32,
    detector_points: usize,
    shape: i32,
    clip_rate: Option<Box<Oversampler>>,
    clip_envelope: f32,
}

impl Maximizer {
    pub(super) fn new(rate: f32, oversampling: Oversampling, v: &[i32]) -> Self {
        let mode = v[0] as usize;
        let look = (rate * 0.001 * [3.0, 1.5, 4.0, 0.7][mode] * (1.0 - 0.75 * pct(v[5]))).max(4.0)
            as usize;
        Self {
            lines: from_fn(|_| Line::new(look + 1)),
            peaks: from_fn(|_| VecDeque::with_capacity(look + 2)),
            history: [[0.0; 3]; 2],
            count: 0,
            look,
            drive: db_gain(v[1] as f32 * 0.1),
            ceiling: db_gain(v[2] as f32 * 0.1),
            previous: [1.0; 2],
            attack: (-1.0 / (0.35 * look as f32 + 1.0)).exp(),
            release: decay(rate, (v[3] as f32 * [1.0, 0.35, 1.6, 0.2][mode]).max(0.5)),
            character: pct(v[4]),
            link: pct(v[6]),
            detector_points: [1, 2, 4][v[8] as usize].max(if v[7] != 0 { 2 } else { 1 }),
            shape: v[9],
            clip_rate: Oversampler::for_mode(oversampling),
            clip_envelope: 0.0,
        }
    }
    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        let input = input.map(|x| x * self.drive);
        let ceiling = self.ceiling;
        let delayed: [f32; 2] = from_fn(|c| {
            let queue = &mut self.peaks[c];
            while queue
                .front()
                .is_some_and(|x| self.count.wrapping_sub(x.0) > self.look)
            {
                queue.pop_front();
            }
            let mut pk = input[c].abs();
            let [a, b, d] = self.history[c];
            if self.detector_points > 1 {
                // Cubic interpolation estimates the inter-sample peak. The observation
                // is one frame late, still inside even the shortest lookahead.
                for step in 1..self.detector_points {
                    let t = step as f32 / self.detector_points as f32;
                    let y = b + 0.5
                        * t
                        * ((d - a)
                            + t * ((2.0 * a - 5.0 * b + 4.0 * d - input[c])
                                + t * (3.0 * (b - d) + input[c] - a)));
                    pk = pk.max(y.abs());
                }
            }
            self.history[c] = [b, d, input[c]];
            while queue.back().is_some_and(|x| x.1 <= pk) {
                queue.pop_back();
            }
            queue.push_back((self.count, pk));
            let target = ceiling / ceiling.max(queue[0].1);
            let state = &mut self.previous[c];
            *state = smooth(
                *state,
                target,
                if target < *state {
                    self.attack
                } else {
                    self.release
                },
            );
            let output = self.lines[c].read(self.look);
            self.lines[c].write(input[c]);
            output
        });
        self.count = self.count.wrapping_add(1);
        let link = self.previous[0].min(self.previous[1]);
        let gained =
            from_fn(|c| delayed[c] * (self.link * link + (1.0 - self.link) * self.previous[c]));
        let shape = self.shape;
        let character = self.character;
        let clip = |frame: [f32; 2]| {
            frame.map(|y| {
                let u = y / ceiling;
                let shaped = match shape {
                    1 => u.tanh() / 0.761_594_2,
                    2 => {
                        let k = (u.abs() - 0.5).clamp(0.0, 1.0);
                        u.signum() * (u.abs().min(0.5) + k - k * k * k / 3.0).min(1.0) / 0.958_333_3
                    }
                    _ => u.hypot(1.0).recip() * u * std::f32::consts::SQRT_2,
                };
                (y + character * (ceiling * shaped - y)).clamp(-ceiling, ceiling)
            })
        };
        if let Some(os) = &mut self.clip_rate {
            limit_peak(
                os.process(gained, clip),
                ceiling,
                self.release,
                &mut self.clip_envelope,
            )
        } else {
            clip(gained)
        }
    }
    pub(super) fn reset(&mut self) {
        self.lines.iter_mut().for_each(Line::reset);
        self.peaks.iter_mut().for_each(VecDeque::clear);
        self.history = [[0.0; 3]; 2];
        self.count = 0;
        self.previous = [1.0; 2];
        self.clip_envelope = 0.0;
        if let Some(os) = &mut self.clip_rate {
            os.reset();
        }
    }
}
