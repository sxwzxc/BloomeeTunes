use super::filters::{pct, quiet, Biquad, Kind};
use crate::output::{db_gain, decay};
use std::array::from_fn;
use std::f32::consts::{FRAC_1_SQRT_2 as Q, TAU};

pub(super) struct Tone {
    filters: Vec<Biquad>,
    gain: f32,
    wet: f32,
}

impl Tone {
    pub(super) fn low_end(rate: f32, v: &[i32]) -> Self {
        let mut filters = Vec::with_capacity(4);
        if v[0] >= 10 {
            for q in [0.541_196_1, 1.306_563] {
                filters.push(Biquad::new(rate, v[0] as f32, q, Kind::High));
            }
        }
        filters.extend([
            Biquad::new(rate, v[1] as f32, Q, Kind::LowShelf(v[2] as f32 * 0.1)),
            Biquad::new(rate, v[3] as f32, 0.9, Kind::Peak(v[4] as f32 * 0.1)),
        ]);
        Self {
            filters,
            gain: 1.0,
            wet: pct(v[5]),
        }
    }

    pub(super) fn loudness(rate: f32, v: &[i32]) -> Self {
        let difference = (v[1] - v[2] - v[0]) as f32;
        let strength = pct(v[3]);
        let ratio = pct(v[6]);
        let low = if difference > 0.0 {
            difference * ratio / (1.0 - ratio)
        } else {
            difference * ratio * (difference / 90.0).exp()
        };
        let low = (low * strength).clamp(-40.0, 40.0);
        let pre = -low.max(0.0);
        let treble_input = difference - pre;
        let high = if treble_input > 0.0 {
            treble_input * (-treble_input / 100.0).exp()
        } else {
            treble_input * 0.778 * (treble_input / 80.0).exp()
        };
        let high = (high * strength * v[9] as f32 * 0.001).clamp(-40.0, 40.0);
        let low_magnitude = db_gain(low * 0.5);
        let slope = pct(v[5]);
        let low_q = ((low_magnitude + low_magnitude.recip()) * (slope.recip() - 1.0) + 2.0)
            .sqrt()
            .recip();
        let mut filters = Vec::with_capacity(4);
        if v[10] != 0 {
            for q in [0.541_196_1, 1.306_563] {
                filters.push(Biquad::new(rate, v[10] as f32, q, Kind::High));
            }
        }
        filters.extend([
            Biquad::new(rate, v[4] as f32, low_q, Kind::LowShelf(low)),
            Biquad::new(rate, v[7] as f32, pct(v[8]), Kind::HighShelf(high)),
        ]);
        Self {
            filters,
            gain: db_gain(pre),
            wet: 1.0,
        }
    }

    pub(super) fn process(&mut self, dry: [f32; 2]) -> [f32; 2] {
        let wet = self
            .filters
            .iter_mut()
            .fold(dry.map(|x| x * self.gain), |signal, f| f.process(signal));
        if self.wet == 1.0 {
            wet
        } else {
            from_fn(|c| dry[c] + self.wet * (wet[c] - dry[c]))
        }
    }
    pub(super) fn reset(&mut self) {
        self.filters.iter_mut().for_each(Biquad::reset);
    }
}

struct BassBand {
    low: Biquad,
    overtones: Biquad,
    dc: [f32; 2],
    drive: f32,
    gain: f32,
    dc_step: f32,
}

pub(super) struct BassExciter(Vec<BassBand>);

impl BassExciter {
    pub(super) fn new(base_rate: f32, rate: f32, v: &[i32]) -> Self {
        let mut bands = Vec::with_capacity(2);
        for args in [&v[..3], if v[3] != 0 { &v[4..7] } else { &[] }] {
            if args.is_empty() || args[2] == 0 {
                continue;
            }
            let f = args[0] as f32;
            bands.push(BassBand {
                low: Biquad::new(rate, f, Q, Kind::Low),
                overtones: Biquad::new(rate, f * 2.5, 0.8, Kind::Band),
                dc: [0.0; 2],
                drive: 1.0 + 0.07 * args[1] as f32,
                gain: 2.0 * pct(args[2]),
                dc_step: 0.0005 * (base_rate / rate),
            });
        }
        Self(bands)
    }
    pub(super) fn process(&mut self, dry: [f32; 2]) -> [f32; 2] {
        let mut out = dry;
        for band in &mut self.0 {
            let low = band.low.process(dry);
            let u = from_fn(|c| {
                let h = low[c].abs() * band.drive - band.dc[c];
                band.dc[c] = quiet(band.dc[c] + band.dc_step * h);
                h / (1.0 + h.abs())
            });
            let wet = band.overtones.process(u);
            for c in 0..2 {
                out[c] += band.gain * wet[c];
            }
        }
        out
    }
    pub(super) fn reset(&mut self) {
        for band in &mut self.0 {
            band.low.reset();
            band.overtones.reset();
            band.dc = [0.0; 2];
        }
    }
}

pub(super) struct SubHarmonic {
    sense: [Biquad; 2],
    generated: [Biquad; 2],
    rate: f32,
    min_period: f32,
    since: u32,
    period: f32,
    phase: [f32; 9],
    increment: [f32; 9],
    weight: [f32; 9],
    armed: bool,
    stable: u8,
    level: f32,
    dc: f32,
    envelope: f32,
    release: f32,
    shape: [f32; 9],
    output: f32,
    mix: f32,
}

impl SubHarmonic {
    pub(super) fn new(rate: f32, v: &[i32]) -> Self {
        let cutoff = v[9] as f32;
        Self {
            sense: [
                Biquad::new(rate, 25.0, Q, Kind::High),
                Biquad::new(rate, cutoff, Q, Kind::Low),
            ],
            generated: [
                Biquad::new(rate, 16.0, Q, Kind::High),
                Biquad::new(rate, cutoff * 0.55, Q, Kind::Low),
            ],
            rate,
            min_period: rate / (cutoff * 1.5).min(450.0),
            since: 0,
            period: 0.0,
            phase: [0.0; 9],
            increment: [0.0; 9],
            weight: [0.0; 9],
            armed: false,
            stable: 0,
            level: 0.0,
            dc: decay(rate, 8.0),
            envelope: 0.0,
            release: decay(rate, 50.0),
            shape: from_fn(|i| pct(v[i])),
            output: db_gain(v[11] as f32 * 0.1),
            mix: pct(v[10]),
        }
    }
    pub(super) fn process(&mut self, dry: [f32; 2]) -> [f32; 2] {
        let mono = 0.5 * (dry[0] + dry[1]);
        let x = self.sense.iter_mut().fold(mono, |s, f| f.sample(0, s));
        self.since = self.since.saturating_add(1);
        self.envelope = quiet(self.envelope.mul_add(self.dc, x.abs() * (1.0 - self.dc)));
        let gate = (self.envelope * 0.25).max(0.0001);
        if x < -gate {
            self.armed = true;
        }
        if x > gate && self.armed {
            self.armed = false;
            let samples = self.since as f32;
            self.since = 0;
            if samples >= self.min_period && samples <= self.rate / 25.0 {
                if self.period > 0.0 && (0.7..=1.43).contains(&(samples / self.period)) {
                    self.stable = self.stable.saturating_add(1);
                    self.period += 0.35 * (samples - self.period);
                } else {
                    self.period = samples;
                    self.stable = 1;
                }
                for i in 0..self.phase.len() {
                    let sub_period = self.period * (i + 2) as f32;
                    self.increment[i] = TAU / sub_period;
                    self.weight[i] =
                        self.shape[i] * ((self.rate / sub_period - 16.0) / 8.0).clamp(0.0, 1.0);
                }
            }
        }
        let locked =
            self.stable >= 2 && self.since as f32 <= self.period * 2.0 && self.envelope >= 0.0001;
        self.level = quiet(
            self.level * self.release
                + if locked {
                    (1.0 - self.release) * self.envelope
                } else {
                    0.0
                },
        );
        let mut sub = 0.0;
        for (i, phase) in self.phase.iter_mut().enumerate() {
            *phase += self.increment[i];
            if *phase >= TAU {
                *phase -= TAU;
            }
            if self.weight[i] != 0.0 && self.level != 0.0 {
                sub += self.weight[i] * phase.sin();
            }
        }
        let sub = self
            .generated
            .iter_mut()
            .fold(sub * self.level, |s, f| f.sample(0, s));
        dry.map(|x| (x + self.mix * sub) * self.output)
    }
    pub(super) fn reset(&mut self) {
        self.sense
            .iter_mut()
            .chain(&mut self.generated)
            .for_each(Biquad::reset);
        self.since = 0;
        self.period = 0.0;
        self.phase = [0.0; 9];
        self.armed = false;
        self.increment = [0.0; 9];
        self.weight = [0.0; 9];
        self.stable = 0;
        self.level = 0.0;
        self.envelope = 0.0;
    }
}

pub(super) struct Exciter {
    splits: [Biquad; 3],
    filter: [Biquad; 4],
    amounts: [f32; 4],
    mode: i32,
    drive: f32,
}

impl Exciter {
    pub(super) fn new(base_rate: f32, rate: f32, v: &[i32]) -> Self {
        let freqs = [v[0], v[1].max(v[0]), v[2].max(v[1]).max(v[0])];
        Self {
            splits: freqs
                .map(|hz| Biquad::new(rate, (hz as f32).min(base_rate * 0.45), Q, Kind::Low)),
            filter: [Biquad::new(rate, 12.0, Q, Kind::High); 4],
            amounts: from_fn(|i| pct(v[3 + i]) * pct(v[9])),
            mode: v[7],
            drive: v[8] as f32 * 0.1,
        }
    }
    pub(super) fn process(&mut self, dry: [f32; 2]) -> [f32; 2] {
        let [low, mid, high] = self.splits.each_mut().map(|f| f.process(dry));
        let bands = [
            low,
            from_fn(|c| mid[c] - low[c]),
            from_fn(|c| high[c] - mid[c]),
            from_fn(|c| dry[c] - high[c]),
        ];
        let mut out = dry;
        for (i, x) in bands
            .into_iter()
            .enumerate()
            .filter(|(i, _)| self.amounts[*i] != 0.0)
        {
            let delta =
                x.map(|d| (shape(self.mode, d * self.drive) / self.drive - d) * self.amounts[i]);
            let wet = self.filter[i].process(delta);
            for c in 0..2 {
                out[c] += wet[c];
            }
        }
        out
    }
    pub(super) fn reset(&mut self) {
        self.splits
            .iter_mut()
            .chain(&mut self.filter)
            .for_each(Biquad::reset);
    }
}

pub(super) fn shape(mode: i32, x: f32) -> f32 {
    match mode {
        1 => {
            let x = x.clamp(-1.0, 1.0);
            x - x * x * x / 3.0
        }
        2 => x / (1.0 + x.abs()),
        3 => {
            let k = if x >= 0.0 { 1.35 } else { 0.8 };
            (k * x).tanh() / k
        }
        4 => {
            let k = if x >= 0.0 { 1.0 } else { 0.55 };
            (k * x).tanh() / k
        }
        _ => x.tanh(),
    }
}

struct DynamicBand {
    sc: Biquad,
    filter: Biquad,
    frequency: f32,
    q: f32,
    threshold: f32,
    ratio: f32,
    attack: f32,
    release: f32,
    bound: f32,
    expand: bool,
    env: f32,
    applied: f32,
}

pub(super) struct DynamicEq {
    bands: Vec<DynamicBand>,
    rate: f32,
    mix: f32,
    mode: i32,
    clock: u8,
}

impl DynamicEq {
    pub(super) fn new(rate: f32, v: &[i32]) -> Self {
        let bands = v[2..]
            .chunks_exact(8)
            .filter(|b| b[6] != 0 && b[3] != 10)
            .map(|b| {
                let frequency = b[0] as f32;
                let q = b[1] as f32 * 0.1;
                DynamicBand {
                    sc: Biquad::new(rate, frequency, q, Kind::Band),
                    filter: Biquad::new(rate, frequency, q, Kind::Peak(0.0)),
                    frequency,
                    q,
                    threshold: b[2] as f32,
                    ratio: 1.0 - 10.0 / b[3] as f32,
                    attack: decay(rate, b[4] as f32 * 0.1),
                    release: decay(rate, b[5] as f32),
                    bound: b[6] as f32,
                    expand: b[7] != 0,
                    env: 0.0,
                    applied: 0.0,
                }
            })
            .collect();
        Self {
            bands,
            rate,
            mix: pct(v[0]),
            mode: v[1],
            clock: 0,
        }
    }

    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        let mid = 0.5 * (input[0] + input[1]);
        let side = 0.5 * (input[0] - input[1]);
        let [mut l, mut r] = match self.mode {
            1 => [mid, side],
            2 => [side, mid],
            _ => input,
        };
        self.clock = (self.clock + 1) % 32;
        for b in &mut self.bands {
            let x = if self.mode == 0 {
                let [a, b] = b.sc.process(input);
                a.abs().max(b.abs())
            } else {
                b.sc.sample(0, l).abs()
            };
            let k = if x > b.env { b.attack } else { b.release };
            b.env = quiet(x + k * (b.env - x));
            if self.clock == 0 {
                let over = 20.0 * b.env.max(1e-6).log10() - b.threshold;
                let request = -b.ratio
                    * if b.expand {
                        over.min(0.0)
                    } else {
                        over.max(0.0)
                    };
                let gain = request.clamp(0.0_f32.min(b.bound), 0.0_f32.max(b.bound));
                if (gain - b.applied).abs() > 0.02 {
                    b.applied = gain;
                    b.filter
                        .retune(Biquad::new(self.rate, b.frequency, b.q, Kind::Peak(gain)));
                }
            }
            l = b.filter.sample(0, l);
            if self.mode == 0 {
                r = b.filter.sample(1, r);
            }
        }
        let wet = match self.mode {
            1 => [l + r, l - r],
            2 => [r + l, r - l],
            _ => [l, r],
        };
        from_fn(|c| input[c] + self.mix * (wet[c] - input[c]))
    }
    pub(super) fn reset(&mut self) {
        self.clock = 0;
        for b in &mut self.bands {
            b.env = 0.0;
            b.applied = 0.0;
            b.sc.reset();
            b.filter = Biquad::new(self.rate, b.frequency, b.q, Kind::Peak(0.0));
        }
    }
}
