use super::filters::{pct, quiet, Biquad, Kind};
use std::f32::consts::{FRAC_1_SQRT_2 as Q, PI};

pub(super) struct Bass {
    boost: Biquad,
    sub: Biquad,
    harmonic: f32,
    dc: [f32; 2],
    dc_step: f32,
}

impl Bass {
    pub(super) fn new(base_rate: f32, rate: f32, v: &[i32]) -> Self {
        let (mode, hz, db) = (v[0], v[1] as f32, v[2] as f32);
        let (q, kind) = if mode == 2 {
            (1.2, Kind::Peak(db))
        } else {
            (0.707, Kind::LowShelf(db))
        };
        Self {
            boost: Biquad::new(rate, hz, q, kind),
            sub: Biquad::new(rate, hz, Q, Kind::Low),
            harmonic: if mode == 1 { db * 0.03 } else { 0.0 },
            dc: [0.0; 2],
            dc_step: 0.0005 * (base_rate / rate),
        }
    }

    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        let mut output = self.boost.process(input);
        if self.harmonic > 0.0 {
            let low = self.sub.process(input);
            for c in 0..2 {
                let h = low[c].abs() - self.dc[c];
                self.dc[c] = quiet(self.dc[c] + self.dc_step * h);
                output[c] += self.harmonic * h / (1.0 + h.abs());
            }
        }
        output
    }

    pub(super) fn reset(&mut self) {
        self.boost.reset();
        self.sub.reset();
        self.dc = [0.0; 2];
    }
}

pub(super) struct Clarity {
    previous: [f32; 2],
    sharp: f32,
    shelf: Option<Biquad>,
}

impl Clarity {
    pub(super) fn new(rate: f32, v: &[i32]) -> Self {
        let db = v[1] as f32 / 10.0;
        Self {
            previous: [0.0; 2],
            sharp: if v[0] == 2 { 0.0 } else { db * 0.10 },
            shelf: (v[0] != 0).then(|| {
                let shelf_db = db * if v[0] == 2 { 0.8 } else { 0.5 };
                Biquad::new(rate, 4500.0, 0.9, Kind::HighShelf(shelf_db))
            }),
        }
    }

    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        let sharpened =
            std::array::from_fn(|c| input[c] + self.sharp * (input[c] - self.previous[c]));
        self.previous = input;
        self.shelf
            .as_mut()
            .map_or(sharpened, |shelf| shelf.process(sharpened))
    }

    pub(super) fn reset(&mut self) {
        self.previous = [0.0; 2];
        if let Some(shelf) = &mut self.shelf {
            shelf.reset();
        }
    }
}

// The nineteen device presets are frequency/side-gain tuples, not headphone IRs.
const DYNAMIC_PRESETS: [[i32; 6]; 19] = [
    [140, 6200, 40, 60, 10, 80],
    [180, 5800, 55, 80, 10, 70],
    [300, 5600, 60, 105, 10, 50],
    [600, 5400, 60, 105, 10, 20],
    [100, 5600, 40, 80, 50, 50],
    [1200, 6200, 40, 80, 0, 20],
    [1000, 6200, 40, 80, 0, 10],
    [800, 6200, 40, 80, 10, 0],
    [400, 6200, 40, 80, 10, 0],
    [1200, 6200, 50, 90, 15, 10],
    [1000, 6200, 50, 90, 30, 10],
    [1100, 6200, 60, 100, 20, 0],
    [1200, 6200, 50, 100, 10, 50],
    [1200, 6200, 60, 100, 0, 30],
    [1200, 6200, 40, 80, 0, 30],
    [1000, 6200, 60, 100, 0, 0],
    [1000, 6200, 60, 120, 0, 0],
    [1000, 6200, 80, 140, 0, 0],
    [800, 6200, 80, 140, 0, 0],
];

#[derive(Clone, Copy, Default)]
struct PoleBank {
    stages: [[f32; 4]; 2],
    input: [f32; 3],
}

impl PoleBank {
    fn split(&mut self, x: f32, angles: [f32; 2]) -> [f32; 3] {
        let delayed = self.input[2];
        self.input = [x, self.input[0], self.input[1]];
        let tails: [f32; 2] = std::array::from_fn(|b| {
            let mut sample = x;
            for state in &mut self.stages[b] {
                *state = quiet(*state + angles[b] * (sample - *state));
                sample = *state;
            }
            sample
        });
        [tails[0], delayed - tails[1], tails[1] - tails[0]]
    }
}

pub(super) struct DynamicBass {
    small: Option<Biquad>,
    x: [PoleBank; 2],
    y: [PoleBank; 2],
    x_angles: [f32; 2],
    y_angles: [f32; 2],
    gain: f32,
    side: [f32; 2],
}

impl DynamicBass {
    pub(super) fn new(rate: f32, v: &[i32]) -> Self {
        let params = DYNAMIC_PRESETS
            .get(v[0] as usize)
            .map_or(&v[2..], |p| p.as_slice());
        // Keep the one-pole recursion stable at this crate's 8 kHz floor.
        let angle = |f: i32| PI * (f as f32).min(0.45 * rate) / rate;
        let gain = 1.0 + 20.0 * pct(v[1]);
        let q = 0.5 + (gain - 1.0) * 80.0 / 666.0;
        Self {
            small: (params[0] <= 120).then(|| Biquad::new(rate, 55.0, q, Kind::Low)),
            x: [PoleBank::default(); 2],
            y: [PoleBank::default(); 2],
            x_angles: [angle(params[0]), angle(params[1])],
            y_angles: [angle(params[2]), angle(params[3])],
            gain,
            side: [pct(params[4]), pct(params[5])],
        }
    }

    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        if let Some(small) = &mut self.small {
            let shared = small.sample(0, input[0] + input[1]);
            return input.map(|x| x + shared);
        }
        std::array::from_fn(|c| {
            let [lo, hi, mid] = self.x[c].split(input[c], self.x_angles);
            let [bass, edge, punch] = self.y[c].split(lo * self.gain, self.y_angles);
            hi + mid + punch + edge * self.side[0] + bass * self.side[1]
        })
    }

    pub(super) fn reset(&mut self) {
        if let Some(small) = &mut self.small {
            small.reset();
        }
        self.x = [PoleBank::default(); 2];
        self.y = [PoleBank::default(); 2];
    }
}

pub(super) struct Spectrum {
    pre: Biquad,
    post: Biquad,
    strength: f32,
    dc: [f32; 2],
    dc_step: f32,
}

impl Spectrum {
    pub(super) fn new(base_rate: f32, rate: f32, v: &[i32]) -> Self {
        let frequency = (v[0] as f32).min(base_rate * 0.45);
        Self {
            pre: Biquad::new(rate, frequency * 0.5, Q, Kind::High),
            post: Biquad::new(rate, frequency, Q, Kind::High),
            strength: pct(v[1]),
            dc: [0.0; 2],
            dc_step: 0.001 * (base_rate / rate),
        }
    }

    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        let filtered = self.pre.process(input);
        let harmonic = std::array::from_fn(|c| {
            let h = filtered[c].abs() - self.dc[c];
            self.dc[c] = quiet(self.dc[c] + self.dc_step * h);
            let h = h.clamp(-2.0, 2.0);
            h * (2.0 - h.abs())
        });
        let air = self.post.process(harmonic);
        std::array::from_fn(|c| input[c] + self.strength * air[c])
    }

    pub(super) fn reset(&mut self) {
        self.pre.reset();
        self.post.reset();
        self.dc = [0.0; 2];
    }
}

pub(super) struct Speaker([Biquad; 4]);

impl Speaker {
    pub(super) fn new(rate: f32, strength: i32) -> Self {
        let k = pct(strength);
        Self([
            Biquad::new(rate, 110.0, Q, Kind::High),
            Biquad::new(rate, 400.0, 1.1, Kind::Peak(-4.0 * k)),
            Biquad::new(rate, 3000.0, 0.9, Kind::Peak(8.0 * k)),
            Biquad::new(rate, 9000.0, 0.8, Kind::Peak(5.0 * k)),
        ])
    }

    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        self.0
            .iter_mut()
            .fold(input, |signal, filter| filter.process(signal))
    }

    pub(super) fn reset(&mut self) {
        self.0.iter_mut().for_each(Biquad::reset);
    }
}

/// AnalogX-inspired coloration: prefilter the harmonic generator, then shape
/// the complete signal. Unlike the external reference it never mutes startup.
pub(super) struct Analog {
    pre: Biquad,
    low: Biquad,
    presence: Biquad,
    amount: f32,
    dc: [f32; 2],
    dc_step: f32,
}

impl Analog {
    pub(super) fn new(base_rate: f32, rate: f32, mode: usize) -> Self {
        let (amount, cutoff): (f32, f32) = [(0.6, 19650.0), (1.2, 18233.0), (2.4, 16307.0)][mode];
        Self {
            pre: Biquad::new(rate, 240.0, 0.717, Kind::High),
            low: Biquad::new(rate, cutoff.min(base_rate * 0.45), 0.717, Kind::Low),
            presence: Biquad::new(rate, 633.0, 6.28, Kind::Peak(0.58)),
            amount,
            dc: [0.0; 2],
            dc_step: 0.001 * (base_rate / rate),
        }
    }

    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        let mid = self.pre.process(input);
        let colored = std::array::from_fn(|c| {
            // The Chebyshev basis sets the relative harmonic levels at full scale.
            let t1 = mid[c].clamp(-1.0, 1.0);
            let t2 = 2.0 * t1 * t1 - 1.0;
            let t3 = 2.0 * t1 * t2 - t1;
            let t4 = 2.0 * t1 * t3 - t2;
            let harmonics = 0.01 * t1 + 0.02 * (t2 + 1.0) + 0.0001 * t3 + 0.001 * (t4 - 1.0);
            let ac = harmonics - self.dc[c];
            self.dc[c] = quiet(self.dc[c] + self.dc_step * ac);
            input[c] + self.amount * ac
        });
        let toned = self.low.process(colored);
        self.presence.process(toned)
    }

    pub(super) fn reset(&mut self) {
        self.pre.reset();
        self.low.reset();
        self.presence.reset();
        self.dc = [0.0; 2];
    }
}

pub(super) struct Tube {
    lo: [Biquad; 5],
    hi: [Biquad; 5],
    phase: [[Biquad; 5]; 4],
    anti_alias: [Biquad; 2],
    oversample: usize,
    direct: bool,
    previous: [f32; 2],
    overtone_gain: f32,
    drive: f32,
    trim: f32,
}

impl Tube {
    pub(super) fn new(base_rate: f32, rate: f32, db: f32) -> Self {
        // Keep the existing tube-only interpolator unless the graph already
        // supplies a high-rate stream through its shared converter.
        let at_high_rate = rate > base_rate;
        let factor = if at_high_rate || rate >= 65000.0 {
            1
        } else if rate >= 30000.0 {
            2
        } else if rate >= 20000.0 {
            3
        } else if rate >= 14000.0 {
            4
        } else {
            5
        };
        let oversampled_rate = rate * factor as f32;
        let frequencies = [300.0, 950.0, 2200.0, 4000.0, 6000.0];
        let drive = 10.0_f32.powf(db / 20.0);
        Self {
            lo: frequencies.map(|hz| Biquad::new(oversampled_rate, hz, 0.5, Kind::Low)),
            hi: frequencies.map(|hz| Biquad::new(oversampled_rate, hz, 0.5, Kind::High)),
            phase: std::array::from_fn(|_| {
                frequencies.map(|hz| Biquad::new(oversampled_rate, hz, 0.5, Kind::CrossoverPhase))
            }),
            anti_alias: [0.5412, 1.3066]
                .map(|q| Biquad::new(oversampled_rate, rate * 0.42, q, Kind::Low)),
            oversample: factor,
            direct: at_high_rate,
            previous: [0.0; 2],
            overtone_gain: if at_high_rate || factor > 1 {
                0.2
            } else {
                0.25
            },
            drive,
            trim: drive.powf(-0.60),
        }
    }

    fn saturate(&mut self, channel: usize, input: f32) -> f32 {
        let mut signal = input * self.drive;
        let mut sum = 0.0;
        let mut overtones = 0.0;
        for band in 0..5 {
            let mut low = self.lo[band].sample(channel, signal);
            signal = self.hi[band].sample(channel, signal);
            if band < 4 {
                for correction in &mut self.phase[band][band + 1..] {
                    low = correction.sample(channel, low);
                }
            }
            if band != 0 {
                overtones += low * low;
            }
            sum += if band % 2 == 0 { low } else { -low };
        }
        let x = sum - signal + overtones * self.overtone_gain;
        x / (1.0 + x.abs() * if x >= 0.0 { 0.85 } else { 0.55 })
    }

    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        if self.direct {
            return std::array::from_fn(|c| self.saturate(c, input[c]) * self.trim);
        }
        let mut output = [0.0; 2];
        for step in 1..=self.oversample {
            let fraction = step as f32 / self.oversample as f32;
            let distorted = std::array::from_fn(|c| {
                let point = self.previous[c] + fraction * (input[c] - self.previous[c]);
                self.saturate(c, point)
            });
            output = if self.oversample == 1 {
                distorted
            } else {
                self.anti_alias
                    .iter_mut()
                    .fold(distorted, |frame, eq| eq.process(frame))
            };
        }
        self.previous = input;
        output.map(|x| x * self.trim)
    }

    pub(super) fn reset(&mut self) {
        for filter in self
            .lo
            .iter_mut()
            .chain(&mut self.hi)
            .chain(self.phase.iter_mut().flatten())
            .chain(&mut self.anti_alias)
        {
            filter.reset();
        }
        self.previous = [0.0; 2];
    }
}
