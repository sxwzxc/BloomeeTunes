// JamesDSP's time-domain compander (dynamic.c, transform 3, GPL v2).
use std::f64::consts::{FRAC_1_SQRT_2, PI, TAU};

const BANDS: usize = 16;
const UNITY: [f32; 4] = [0.0, 0.0, 1.0, 1.0];

struct Detector {
    feed: f32,
    pole: [f32; 2],
    state: [[f32; 2]; 2],
    envelope_db: f32,
}

impl Detector {
    fn new(rate: f64, frequency: f64) -> Self {
        let radius = (-TAU * 3.0 * (24.7 + 0.108 * frequency) / rate).exp();
        let (sin, cos) = (-TAU * frequency / rate).sin_cos();
        Self {
            feed: (1.0 - radius) as f32,
            pole: [(radius * cos) as f32, (radius * sin) as f32],
            state: [[0.0; 2]; 2],
            envelope_db: -20.0,
        }
    }

    fn transient_db(&mut self, input: [f32; 2], smoothing: f32) -> f32 {
        let [a_re, a_im] = self.pole;
        let mut magnitude = 0.0;
        for (x, z) in input.into_iter().zip(&mut self.state) {
            let re = self.feed * x + z[0];
            let im = z[1];
            *z = [a_re * re - a_im * im, a_re * im + a_im * re];
            magnitude += (re * re + im * im).sqrt();
        }
        let db = 20.0 * (0.5 * magnitude + 1e-5).log10();
        self.envelope_db += smoothing * (db - self.envelope_db);
        (db - self.envelope_db).max(0.0)
    }
}

struct Shelf {
    trig: [f64; 4],
    state: [[f32; 2]; 2],
    coeffs: [f32; 4],
    step: [f32; 4],
}

impl Shelf {
    fn new(rate: f64, frequency: f64) -> Self {
        let angle = PI * (frequency / rate - 0.5);
        let tangent = angle.tan();
        let (sin, cos) = angle.sin_cos();
        Self {
            trig: [tangent, tangent * tangent, sin, cos],
            state: [[0.0; 2]; 2],
            coeffs: UNITY,
            step: [0.0; 4],
        }
    }

    fn target(&mut self, gain_db: f32, alpha: f32) {
        let mut target = UNITY;
        if gain_db.abs() > 1e-5 {
            let [tangent, tangent_sq, sin, cos] = self.trig;
            let gain = 10.0_f64.powf(f64::from(gain_db) / 20.0);
            let band_gain_sq = gain.powf(2.0 * FRAC_1_SQRT_2);
            let ratio = ((gain * gain - band_gain_sq) / (band_gain_sq - 1.0)).max(0.0);
            let root = ratio.sqrt();
            let fourth = root.sqrt();
            let root_gain = gain.sqrt();
            let weighted = fourth * tangent * FRAC_1_SQRT_2;
            let denom = tangent_sq + root - 2.0 * weighted;
            let a = fourth * cos;
            let b = sin * FRAC_1_SQRT_2;
            target = [
                (2.0 - 2.0 * (tangent_sq - root) / denom) as f32,
                (a / (a - b)) as f32,
                ((root + gain * tangent_sq - 2.0 * root_gain * weighted) / denom) as f32,
                ((a - root_gain * b) / (a - b)) as f32,
            ];
        }
        self.step = std::array::from_fn(|i| (target[i] - self.coeffs[i]) * alpha);
    }

    fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        for (coefficient, step) in self.coeffs.iter_mut().zip(self.step) {
            *coefficient += step;
        }
        let [c1, c2, d0, d1] = self.coeffs;
        std::array::from_fn(|i| {
            let [z1, z2] = self.state[i];
            let y = input[i] - z1 - z2;
            self.state[i] = [z1 + c1 * y, z2 + c2 * z1];
            d0 * y + d1 * z1 + z2
        })
    }
}

pub(super) struct Compander {
    detectors: [Detector; BANDS],
    shelves: [Shelf; BANDS - 1],
    difference_db: [f32; BANDS],
    rate: f32,
    response: f32,
    coefficient: f32,
    alpha: f32,
    overall_gain: f32,
    gain_step: f32,
    update: bool,
}

impl Compander {
    pub(super) fn new(rate: f32) -> Self {
        let r = f64::from(rate);
        let erb = |hz: f64| 9.265 * (1.0 + hz / (24.7 * 9.265)).ln();
        let low = erb(40.0);
        let high = erb(20_000.0_f64.min(r * 0.45));
        let frequencies: [f64; BANDS] = std::array::from_fn(|i| {
            let centre = low + (high - low) * i as f64 / (BANDS - 1) as f64;
            24.7 * 9.265 * (centre / 9.265).exp_m1()
        });
        Self {
            detectors: frequencies.map(|frequency| Detector::new(r, frequency)),
            shelves: std::array::from_fn(|i| {
                let centre = if i == 0 {
                    frequencies[0]
                } else {
                    (frequencies[i] + frequencies[i + 1]) * 0.5
                };
                Shelf::new(r, centre)
            }),
            difference_db: [0.0; BANDS],
            rate,
            response: 0.0,
            coefficient: 0.0,
            alpha: 0.0,
            overall_gain: 1.0,
            gain_step: 0.0,
            update: false,
        }
    }

    pub(super) fn configure(&mut self, amount: f32, time_ms: u32) {
        self.response = 1.0 - (-1000.0 / (time_ms as f32 * self.rate)).exp();
        self.coefficient = -1.2 * amount;
        // A uniform curve over the original seven control points. These
        // are the reference time-domain update rates on the compression side.
        let curve = [
            (-1.2, 0.05),
            (-0.8, 0.09),
            (-0.6, 0.15),
            (-0.4, 0.17),
            (-0.2, 0.20),
            (0.0, 0.25),
        ];
        for pair in curve.windows(2) {
            let [(x1, y1), (x2, y2)] = [pair[0], pair[1]];
            if self.coefficient <= x2 {
                self.alpha = 0.5 * (y1 + (self.coefficient - x1) / (x2 - x1) * (y2 - y1));
                break;
            }
        }
    }

    pub(super) fn reset(&mut self) {
        for detector in &mut self.detectors {
            detector.state = [[0.0; 2]; 2];
            detector.envelope_db = -20.0;
        }
        for shelf in &mut self.shelves {
            shelf.state = [[0.0; 2]; 2];
            shelf.coeffs = UNITY;
            shelf.step = [0.0; 4];
        }
        self.difference_db = [0.0; BANDS];
        self.overall_gain = 1.0;
        self.gain_step = 0.0;
        self.update = false;
    }

    pub(super) fn process(&mut self, mut input: [f32; 2]) -> [f32; 2] {
        let mut previous_db = 0.0;
        for (i, detector) in self.detectors.iter_mut().enumerate() {
            let gain_db = detector.transient_db(input, self.response) * self.coefficient;
            self.difference_db[i] += (2.0 / 3.0) * (gain_db - previous_db - self.difference_db[i]);
            previous_db = gain_db;
        }
        self.update = !self.update;
        if !self.update {
            let gain = 10.0_f32.powf(self.difference_db[0] / 20.0);
            self.gain_step = (gain - self.overall_gain) * self.alpha;
            for (shelf, &db) in self.shelves.iter_mut().zip(&self.difference_db[1..]) {
                shelf.target(db, self.alpha);
            }
        }
        for shelf in &mut self.shelves {
            input = shelf.process(input);
        }
        self.overall_gain += self.gain_step;
        input.map(|sample| sample * self.overall_gain)
    }
}
