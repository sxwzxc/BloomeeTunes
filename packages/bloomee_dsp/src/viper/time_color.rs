use super::filters::{lowpass_step, pct, quiet, Biquad, Kind, Line};
use crate::output::{decay, finite};
use crate::{oversampling::Oversampler, Oversampling};
use std::array::from_fn;
use std::f32::consts::{FRAC_1_SQRT_2 as Q, TAU};

pub(super) struct Echo {
    lines: [Line; 2],
    taps: [f32; 2],
    mode: i32,
    in_gain: f32,
    wet: f32,
    dry: f32,
    feedback: f32,
    filter: Biquad,
    filter_mode: i32,
    rate: f32,
    frequency: f32,
    q: f32,
    diffusion: [Line; 2],
    diffusion_delay: [usize; 2],
    diffusion_gain: f32,
    phase: f32,
    increment: f32,
    modulation: f32,
    filter_modulation: f32,
    clock: u8,
    crush: [f32; 2],
    crush_phase: f32,
    crush_rate: f32,
    resolution: f32,
    tone: f32,
    tone_state: [f32; 2],
    tone_step: f32,
    distortion: i32,
    drive: f32,
    distortion_rate: Option<Box<Oversampler>>,
}

fn filter_kind(mode: i32) -> Kind {
    match mode {
        0 => Kind::Low,
        1 => Kind::High,
        _ => Kind::Band,
    }
}

impl Echo {
    pub(super) fn new(rate: f32, oversampling: Oversampling, v: &[i32]) -> Self {
        let frames = |ms: i32| (f64::from(rate) * f64::from(ms) / 1000.0) as f32;
        let base = frames(v[1]);
        let mut taps = [
            base,
            (base * (1.0 + 0.35 * pct(v[4])) + frames(v[2])).max(2.0),
        ];
        let modulation = pct(v[12]) * 0.004 * rate;
        let distortion_mode = if v[16] != 0 && v[17] != 0 && v[19] != 0 {
            // The latency belongs to the feedback loop as well as the audible
            // echo. Shorten both taps, allowing room for the full delay sweep.
            let budget = (taps[0].min(taps[1]) - modulation - 2.0).max(0.0) as usize;
            oversampling.within_delay(budget)
        } else {
            Oversampling::Off
        };
        for tap in &mut taps {
            *tap -= distortion_mode.delay() as f32;
        }
        let capacity = (taps[0].max(taps[1]) + modulation).ceil() as usize;
        let frequency = v[6] as f32;
        let q = 0.5 + v[7] as f32 * 0.045;
        let ceiling = match v[8] {
            2 => 1.0_f32.max(q),
            0 | 1 if q > Q => q / (1.0 - 0.25 / (q * q)).sqrt(),
            _ => 1.0,
        };
        let allpass = (rate * 0.011) as usize;
        let diffusion_delay = [
            allpass,
            (allpass as f32 * (1.0 + 0.6 * pct(v[15]))) as usize,
        ];
        Self {
            lines: from_fn(|_| Line::new(capacity)),
            taps,
            mode: v[3],
            in_gain: pct(v[0]),
            wet: pct(v[19]),
            dry: pct(v[20]),
            feedback: (0.98 * pct(v[5])).min(0.98 / ceiling),
            filter: Biquad::new(rate, frequency, q, filter_kind(v[8])),
            filter_mode: v[8],
            rate,
            frequency,
            q,
            diffusion: diffusion_delay.map(Line::new),
            diffusion_delay,
            diffusion_gain: 0.75 * pct(v[14]),
            phase: 0.0,
            increment: TAU * (v[11] as f32 * 0.1) / rate,
            modulation,
            filter_modulation: 2.0 * pct(v[13]),
            clock: 0,
            crush: [0.0; 2],
            crush_phase: 0.0,
            crush_rate: pct(v[9]),
            resolution: 2.0_f32.powi(v[10] - 1),
            tone: pct(v[18]),
            tone_state: [0.0; 2],
            tone_step: lowpass_step(rate, 1600.0),
            distortion: v[16],
            drive: 8.0 * pct(v[17]),
            distortion_rate: Oversampler::for_mode(distortion_mode),
        }
    }

    pub(super) fn process(&mut self, dry: [f32; 2]) -> [f32; 2] {
        let lfo = if self.modulation != 0.0 || self.filter_modulation != 0.0 {
            self.phase.sin()
        } else {
            0.0
        };
        self.phase = (self.phase + self.increment) % TAU;
        self.clock = (self.clock + 1) % 32;
        if self.clock == 0 && self.filter_modulation != 0.0 && self.filter_mode != 3 {
            let f = (self.frequency * (lfo * self.filter_modulation).exp2()).max(20.0);
            self.filter.retune(Biquad::new(
                self.rate,
                f,
                self.q,
                filter_kind(self.filter_mode),
            ));
        }
        let mut echos: [f32; 2] = from_fn(|c| {
            let modulated = self.taps[c]
                + if c == 0 {
                    lfo * self.modulation
                } else {
                    -lfo * self.modulation
                };
            let mut tap = self.lines[c].fractional(modulated.max(2.0));
            if self.diffusion_gain != 0.0 {
                let previous = self.diffusion[c].read(self.diffusion_delay[c]);
                let ring = quiet(tap + self.diffusion_gain * previous);
                self.diffusion[c].write(ring);
                tap = previous - self.diffusion_gain * ring;
            }
            tap
        });
        if self.filter_mode != 3 {
            echos = self.filter.process(echos);
        }
        self.crush_phase += self.crush_rate;
        if self.crush_phase >= 1.0 {
            self.crush_phase -= 1.0;
            self.crush = echos;
        }
        if self.crush_rate < 1.0 {
            echos = self.crush;
        }
        if self.resolution < 8_388_608.0 {
            echos = echos.map(|x| (x * self.resolution).round() / self.resolution);
        }
        if self.distortion != 0 && self.drive > 0.0 {
            let drive = 1.0 + self.drive;
            let mode = self.distortion;
            let shape = |frame: [f32; 2]| {
                frame.map(|x| {
                    let v = x * drive;
                    let y = match mode {
                        1 => v.tanh(),
                        2 => v.clamp(-1.0, 1.0),
                        _ => super::tone::shape(3, v),
                    };
                    y / drive
                })
            };
            echos = if let Some(os) = &mut self.distortion_rate {
                os.process(echos, shape)
            } else {
                shape(echos)
            };
        }
        if self.mode == 0 {
            echos = [0.5 * (echos[0] + echos[1]); 2];
        }
        from_fn(|c| {
            let fb = echos[if self.mode == 2 { 1 - c } else { c }];
            self.lines[c].write(quiet(dry[c] * self.in_gain + self.feedback * fb).clamp(-8.0, 8.0));
            self.tone_state[c] =
                quiet(self.tone_state[c] + self.tone_step * (echos[c] - self.tone_state[c]));
            let lo = self.tone_state[c];
            let y = if self.tone >= 0.0 {
                echos[c] - 0.9 * self.tone * lo
            } else {
                echos[c] + self.tone * (echos[c] - lo)
            };
            self.dry * dry[c] + self.wet * finite(y)
        })
    }

    pub(super) fn reset(&mut self) {
        self.lines
            .iter_mut()
            .chain(&mut self.diffusion)
            .for_each(Line::reset);
        self.filter = Biquad::new(
            self.rate,
            self.frequency,
            self.q,
            filter_kind(self.filter_mode),
        );
        self.phase = 0.0;
        self.clock = 0;
        self.crush_phase = 0.0;
        self.crush = [0.0; 2];
        self.tone_state = [0.0; 2];
        if let Some(os) = &mut self.distortion_rate {
            os.reset();
        }
    }
}

pub(super) struct Tape {
    lines: Option<[Line; 2]>,
    filters: [Biquad; 2],
    base: f32,
    sine: [f32; 2],
    increment: [f32; 2],
    depths: [f32; 2],
    mix: f32,
    drive: f32,
    saturation: f32,
    fill: usize,
    fade: f32,
    ramp: f32,
}

impl Tape {
    pub(super) fn new(rate: f32, v: &[i32]) -> Self {
        let depths = [0.004 * rate * pct(v[0]), 0.00035 * rate * pct(v[1])];
        let base = (rate * 0.012).max(4.0);
        let capacity = (base + depths.iter().sum::<f32>()).ceil() as usize + 1;
        Self {
            lines: (depths != [0.0; 2]).then(|| from_fn(|_| Line::new(capacity))),
            filters: [
                Biquad::new(rate, 4500.0, Q, Kind::ShelfByQ(-6.0 * pct(v[3]))),
                Biquad::new(rate, 60.0, 1.1, Kind::Peak(v[4] as f32 * 0.1)),
            ],
            base,
            sine: [0.0; 2],
            increment: [0.7, 9.0].map(|hz| TAU * hz / rate),
            depths,
            mix: pct(v[5]),
            drive: 1.0 + 7.0 * pct(v[2]),
            saturation: pct(v[2]),
            fill: capacity,
            fade: 0.0,
            ramp: 100.0 / rate,
        }
    }
    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        let mut signal = input;
        let wet = if let Some(lines) = &mut self.lines {
            let delay = self.base
                + self.sine[0].sin() * self.depths[0]
                + self.sine[1].sin() * self.depths[1];
            for (phase, inc) in self.sine.iter_mut().zip(self.increment) {
                *phase = (*phase + inc) % TAU;
            }
            signal = from_fn(|c| {
                let before = lines[c].fractional(delay);
                lines[c].write(input[c]);
                before
            });
            if self.fill == 0 {
                self.fade = (self.fade + self.ramp).min(1.0);
            } else {
                self.fill -= 1;
            }
            self.mix * self.fade
        } else {
            self.mix
        };
        signal =
            signal.map(|x| x + self.saturation * ((x * self.drive).tanh() / self.drive.sqrt() - x));
        let y = self.filters[0].process(signal);
        let y = self.filters[1].process(y);
        from_fn(|c| input[c] + wet * (y[c] - input[c]))
    }
    pub(super) fn reset(&mut self) {
        if let Some(lines) = &mut self.lines {
            lines.iter_mut().for_each(Line::reset);
        }
        self.filters.iter_mut().for_each(Biquad::reset);
        self.fill = (self.base + self.depths.iter().sum::<f32>()).ceil() as usize + 1;
        self.fade = 0.0;
        self.sine = [0.0; 2];
    }
}

pub(super) struct Vinyl {
    rng: u32,
    rates: [f32; 5],
    amplitudes: [f32; 5],
    envelopes: [f32; 5],
    decays: [f32; 5],
    stages: [Biquad; 7],
    surface: f32,
    hiss: f32,
    rumble: f32,
    follow: f32,
    gate: f32,
    attack: f32,
    release: f32,
    wear: bool,
    mix: f32,
}

impl Vinyl {
    pub(super) fn new(rate: f32, v: &[i32]) -> Self {
        let mk = |hz, kind| Biquad::new(rate, hz, Q, kind);
        let p = |i: usize, count: f32| pct(v[i]) * count / rate;
        Self {
            rng: 22222,
            rates: [
                p(1, 900.0),
                p(3, 3.0),
                p(4, 60.0),
                p(5, 7000.0),
                p(7, 220.0),
            ],
            amplitudes: [0.05 + pct(v[2]) * 0.55, 0.9, 0.6, 0.18, 0.5],
            envelopes: [0.0; 5],
            decays: [1.2, 4.0, 0.12, 0.12, 0.8].map(|ms| decay(rate, ms)),
            stages: [
                mk(6500.0, Kind::Low),
                mk(170.0, Kind::High),
                mk(9500.0, Kind::Low),
                mk(42.0, Kind::Low),
                mk(3900.0, Kind::Low),
                mk(3200.0, Kind::Band),
                mk(5000.0, Kind::ShelfByQ(-0.1 * v[9] as f32)),
            ],
            surface: 0.06 * pct(v[0]),
            hiss: 0.03 * pct(v[6]),
            rumble: 0.5 * pct(v[8]),
            follow: pct(v[10]),
            gate: 0.0,
            attack: decay(rate, 10.0),
            release: decay(rate, 400.0),
            wear: v[9] != 0,
            mix: pct(v[11]),
        }
    }
    fn random(&mut self) -> f32 {
        let mut k = self.rng;
        k ^= k << 13;
        k ^= k >> 17;
        k ^= k << 5;
        self.rng = k;
        (k >> 8) as f32 / 16_777_216.0
    }
    pub(super) fn process(&mut self, dry: [f32; 2]) -> [f32; 2] {
        let mag = (0.5 * (dry[0] + dry[1])).abs();
        let step = if mag > self.gate {
            self.attack
        } else {
            self.release
        };
        self.gate = quiet(mag + step * (self.gate - mag));
        let gate = 1.0 - self.follow + self.follow * (100.0 * self.gate).min(1.0);
        for i in 0..5 {
            if self.rates[i] > 0.0 && self.random() < self.rates[i] {
                self.envelopes[i] = (2.0 * self.random() - 1.0) * self.amplitudes[i];
            }
            self.envelopes[i] = quiet(self.envelopes[i] * self.decays[i]);
        }
        let [crackle, pop, click, sizzle, prickle] = self.envelopes;
        from_fn(|c| {
            let white = 2.0 * self.random() - 1.0;
            let surface = self.stages[0].sample(c, white);
            let noise = self.surface * self.stages[1].sample(c, surface)
                + self.hiss * self.stages[2].sample(c, white)
                + self.rumble * self.stages[3].sample(c, white)
                + self.stages[4].sample(c, crackle + pop + sizzle)
                + click
                + self.stages[5].sample(c, prickle);
            let color = if self.wear {
                self.stages[6].sample(c, dry[c])
            } else {
                dry[c]
            };
            dry[c] + self.mix * (color + gate * noise - dry[c])
        })
    }
    pub(super) fn reset(&mut self) {
        self.stages.iter_mut().for_each(Biquad::reset);
        self.rng = 22222;
        self.gate = 0.0;
        self.envelopes = [0.0; 5];
    }
}

pub(super) struct Multiband {
    filters: [Biquad; 2],
    blockers: [Biquad; 3],
    strengths: [f32; 3],
    tone: Biquad,
    model: i32,
    drive: f32,
    bias: f32,
    crush: f32,
    scale: f32,
    wet: f32,
    held: [[f32; 2]; 3],
    phase: f32,
}

impl Multiband {
    pub(super) fn new(base_rate: f32, rate: f32, v: &[i32]) -> Self {
        Self {
            filters: [v[1], v[2]]
                .map(|hz| Biquad::new(rate, (hz as f32).min(base_rate * 0.45), Q, Kind::Low)),
            blockers: [Biquad::new(rate, 13.0, Q, Kind::High); 3],
            strengths: from_fn(|i| pct(v[3 + i])),
            model: v[0],
            drive: 1.0 + 14.0 * pct(v[6]),
            bias: 0.3 * pct(v[7]),
            tone: Biquad::new(rate, 2300.0, Q, Kind::ShelfByQ(pct(v[8]) * 8.0)),
            crush: pct(v[9]),
            scale: 2.0_f32.powi(v[10] - 1),
            wet: pct(v[11]),
            held: [[0.0; 2]; 3],
            phase: 0.0,
        }
    }
    pub(super) fn process(&mut self, dry: [f32; 2]) -> [f32; 2] {
        let lo = self.filters[0].process(dry);
        let hi = self.filters[1].process(dry);
        let bands = [lo, from_fn(|c| hi[c] - lo[c]), from_fn(|c| dry[c] - hi[c])];
        self.phase += self.crush;
        let refresh = self.phase >= 1.0;
        if refresh {
            self.phase -= 1.0;
        }
        let mut delta = [0.0; 2];
        for (i, band) in bands.into_iter().enumerate() {
            let mix = self.strengths[i];
            if mix == 0.0 {
                continue;
            }
            let dist = band.map(|x| {
                let z = (x + self.bias) * self.drive;
                let shaped = match self.model {
                    1 => z.clamp(-1.0, 1.0),
                    2 => super::tone::shape(3, z),
                    3 => z / (1.0 + z.abs()),
                    4 => 1.0 - ((z + 1.0).rem_euclid(4.0) - 2.0).abs(),
                    5 => z.tanh().signum() * z.abs().sqrt().min(1.0),
                    6 => z.abs().min(1.0),
                    7 => (z.clamp(-1.0, 1.0) * self.scale).round() / self.scale,
                    _ => z.tanh(),
                };
                shaped / self.drive.sqrt()
            });
            let dist = if self.model == 7 {
                if refresh {
                    self.held[i] = dist;
                }
                self.held[i]
            } else {
                dist
            };
            let colored = self.blockers[i].process(dist);
            for c in 0..2 {
                delta[c] += mix * (colored[c] - band[c]);
            }
        }
        let delta = self.tone.process(delta);
        from_fn(|c| dry[c] + self.wet * delta[c])
    }
    pub(super) fn reset(&mut self) {
        self.filters
            .iter_mut()
            .chain(&mut self.blockers)
            .for_each(Biquad::reset);
        self.tone.reset();
        self.held = [[0.0; 2]; 3];
        self.phase = 0.0;
    }
}
