use std::f32::consts::TAU;

pub(super) fn pct(value: i32) -> f32 {
    value as f32 * 0.01
}

pub(super) fn lowpass_step(rate: f32, hz: f32) -> f32 {
    1.0 - (-TAU * hz / rate).exp()
}

pub(super) fn quiet(x: f32) -> f32 {
    if x.is_finite() && x.abs() >= 1e-20 {
        x
    } else {
        0.0
    }
}

#[derive(Clone, Copy)]
pub(super) enum Kind {
    Low,
    High,
    Band,
    CrossoverPhase,
    Peak(f32),
    LowShelf(f32),
    HighShelf(f32),
    ShelfByQ(f32),
    KWeightingShelf,
}

#[derive(Clone, Copy)]
pub(super) struct Biquad {
    b: [f32; 3],
    a: [f32; 2],
    state: [[f32; 2]; 2],
}

impl Biquad {
    pub(super) fn new(rate: f32, frequency: f32, q: f32, kind: Kind) -> Self {
        let (sin, cos) = (TAU * frequency.min(0.45 * rate) / rate).sin_cos();
        let u = sin / (2.0 * q);
        let (b, a) = match kind {
            Kind::Low => {
                let g = 1.0 - cos;
                ([0.5 * g, g, 0.5 * g], [1.0 + u, -2.0 * cos, 1.0 - u])
            }
            Kind::High => {
                let g = 1.0 + cos;
                ([0.5 * g, -g, 0.5 * g], [1.0 + u, -2.0 * cos, 1.0 - u])
            }
            Kind::Band => ([u, 0.0, -u], [1.0 + u, -2.0 * cos, 1.0 - u]),
            Kind::KWeightingShelf => {
                let k = (0.5 * TAU * frequency / rate).tan();
                let vh = 10.0_f32.powf(3.999_844 / 20.0);
                let vb = vh.powf(0.499_666_78);
                let k2 = k * k;
                (
                    [vh + vb * k / q + k2, 2.0 * (k2 - vh), vh - vb * k / q + k2],
                    [1.0 + k / q + k2, 2.0 * (k2 - 1.0), 1.0 - k / q + k2],
                )
            }
            Kind::CrossoverPhase => ([-cos, 2.0, -cos], [1.0 + sin, -2.0 * cos, 1.0 - sin]),
            Kind::Peak(db) => {
                let m = 10.0_f32.powf(db / 40.0);
                (
                    [1.0 + u * m, -2.0 * cos, 1.0 - u * m],
                    [1.0 + u / m, -2.0 * cos, 1.0 - u / m],
                )
            }
            Kind::LowShelf(db) | Kind::HighShelf(db) | Kind::ShelfByQ(db) => {
                let m = 10.0_f32.powf(db / 40.0);
                let p = m + 1.0;
                let d = m - 1.0;
                if matches!(kind, Kind::HighShelf(_) | Kind::ShelfByQ(_)) {
                    let gain_term = m + 1.0 / m;
                    let k = if matches!(kind, Kind::ShelfByQ(_)) {
                        2.0 * m.sqrt() * u
                    } else {
                        m.sqrt() * sin * (gain_term * (1.0 / q - 1.0) + 2.0).max(0.0).sqrt()
                    };
                    (
                        [
                            m * (p + d * cos + k),
                            -2.0 * m * (d + p * cos),
                            m * (p + d * cos - k),
                        ],
                        [p - d * cos + k, 2.0 * (d - p * cos), p - d * cos - k],
                    )
                } else {
                    let k = 2.0 * m.sqrt() * u;
                    (
                        [
                            m * (p - d * cos + k),
                            2.0 * m * (d - p * cos),
                            m * (p - d * cos - k),
                        ],
                        [p + d * cos + k, -2.0 * (d + p * cos), p + d * cos - k],
                    )
                }
            }
        };
        Self {
            b: b.map(|x| x / a[0]),
            a: [a[1] / a[0], a[2] / a[0]],
            state: [[0.0; 2]; 2],
        }
    }

    pub(super) fn sample(&mut self, channel: usize, input: f32) -> f32 {
        let s = &mut self.state[channel];
        let output = self.b[0] * input + s[0];
        s[0] = quiet(self.b[1] * input - self.a[0] * output + s[1]);
        s[1] = quiet(self.b[2] * input - self.a[1] * output);
        output
    }

    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        [self.sample(0, input[0]), self.sample(1, input[1])]
    }

    pub(super) fn reset(&mut self) {
        self.state = [[0.0; 2]; 2];
    }

    pub(super) fn retune(&mut self, filter: Self) {
        self.b = filter.b;
        self.a = filter.a;
    }
}

pub(super) struct Line {
    samples: Box<[f32]>,
    head: usize,
    mask: usize,
}

impl Line {
    pub(super) fn new(max_delay: usize) -> Self {
        let len = (max_delay + 2).next_power_of_two();
        Self {
            samples: vec![0.0; len].into_boxed_slice(),
            head: 0,
            mask: len - 1,
        }
    }

    // Offset counts samples behind the next write (1 is the latest sample).
    pub(super) fn read(&self, delay: usize) -> f32 {
        self.samples[self.head.wrapping_sub(delay) & self.mask]
    }

    pub(super) fn fractional(&self, delay: f32) -> f32 {
        let a = delay as usize;
        let f = delay - a as f32;
        let x = self.read(a);
        x + f * (self.read(a + 1) - x)
    }

    pub(super) fn write(&mut self, value: f32) {
        self.samples[self.head] = value;
        self.head = (self.head + 1) & self.mask;
    }

    pub(super) fn reset(&mut self) {
        self.samples.fill(0.0);
        self.head = 0;
    }
}
