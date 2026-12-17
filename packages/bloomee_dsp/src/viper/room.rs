use super::filters::{pct, quiet, Line};
use std::array::from_fn;
use std::f32::consts::{FRAC_1_SQRT_2, FRAC_PI_4, TAU};

fn scaled(samples: usize, scale: f32) -> usize {
    ((samples as f32 * scale) as usize).max(1)
}

#[derive(Clone, Copy)]
struct Room {
    rate: f32,
    scale: f32,
    size: f32,
    damping: f32,
    decay: f32,
    diffusion: f32,
    modulation: f32,
    low_decay: f32,
}

pub(super) struct Reverb {
    model: Model,
    pre: Line,
    pre_samples: usize,
    wet_direct: f32,
    wet_cross: f32,
    dry: f32,
}

enum Model {
    Classic(Classic),
    Plate(Plate),
    Network(Box<Network>),
}

impl Reverb {
    pub(super) fn new(rate: f32, v: &[i32]) -> Self {
        let room = Room {
            rate,
            scale: rate / 44100.0,
            size: pct(v[1]),
            damping: pct(v[2]),
            decay: pct(v[5]),
            diffusion: pct(v[6]),
            modulation: pct(v[7]),
            low_decay: 0.5 + 1.5 * pct(v[8]),
        };
        let width = pct(v[3]);
        let wet = pct(v[10]) * if v[0] == 0 { 0.9 } else { 1.0 };
        let pre_samples = if v[0] == 0 || wet == 0.0 {
            0
        } else {
            (rate * v[4] as f32 * 0.001) as usize
        };
        let model = match v[0] {
            0 => Model::Classic(Classic::new(room)),
            1 => Model::Plate(Plate::new(room)),
            model => Model::Network(Box::new(Network::new(room, model, pct(v[9])))),
        };
        Self {
            model,
            pre: Line::new(pre_samples),
            pre_samples,
            wet_direct: wet * (0.5 + 0.5 * width),
            wet_cross: wet * 0.5 * (1.0 - width),
            dry: pct(v[11]),
        }
    }

    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        if self.wet_direct == 0.0 {
            return input.map(|sample| sample * self.dry);
        }
        let mono = 0.5 * (input[0] + input[1]);
        let excitation = if self.pre_samples == 0 {
            mono
        } else {
            let delayed = self.pre.read(self.pre_samples);
            self.pre.write(mono);
            delayed
        };
        let wet = match &mut self.model {
            Model::Classic(classic) => classic.process(excitation),
            Model::Plate(plate) => plate.process(excitation * 0.5),
            Model::Network(network) => network.process(excitation),
        };
        from_fn(|c| {
            input[c] * self.dry
                + quiet(wet[c]) * self.wet_direct
                + quiet(wet[1 - c]) * self.wet_cross
        })
    }

    pub(super) fn reset(&mut self) {
        self.pre.reset();
        match &mut self.model {
            Model::Classic(x) => x.reset(),
            Model::Plate(x) => x.reset(),
            Model::Network(x) => x.reset(),
        }
    }
}

struct Comb {
    line: Line,
    delay: usize,
    low: f32,
}

struct Classic {
    combs: [[Comb; 4]; 2],
    diffusers: [[(Line, usize); 2]; 2],
    feedback: f32,
    damping: f32,
}

impl Classic {
    fn new(room: Room) -> Self {
        Self {
            combs: from_fn(|c| {
                [1116, 1188, 1277, 1356].map(|n| {
                    let delay = scaled(n, room.scale) + c * 23;
                    Comb {
                        line: Line::new(delay),
                        delay,
                        low: 0.0,
                    }
                })
            }),
            diffusers: from_fn(|c| {
                [556, 441].map(|n| {
                    let delay = scaled(n, room.scale) + c * 23;
                    (Line::new(delay), delay)
                })
            }),
            feedback: 0.70 + 0.28 * room.size,
            damping: 0.05 + 0.9 * room.damping,
        }
    }

    fn process(&mut self, mono: f32) -> [f32; 2] {
        from_fn(|c| {
            let mut sum = 0.0;
            for comb in &mut self.combs[c] {
                let tap = comb.line.read(comb.delay);
                comb.low = quiet(tap + self.damping * (comb.low - tap));
                comb.line.write(mono * 0.03 + self.feedback * comb.low);
                sum += tap;
            }
            for (diffuser, delay) in &mut self.diffusers[c] {
                let tap = diffuser.read(*delay);
                diffuser.write(quiet(sum + 0.5 * tap));
                sum = tap - sum;
            }
            sum
        })
    }

    fn reset(&mut self) {
        for comb in self.combs.iter_mut().flatten() {
            comb.line.reset();
            comb.low = 0.0;
        }
        for (line, _) in self.diffusers.iter_mut().flatten() {
            line.reset();
        }
    }
}

struct Allpass {
    line: Line,
    delay: f32,
    gain: f32,
}

impl Allpass {
    fn new(delay: usize, modulation: f32, gain: f32) -> Self {
        Self {
            line: Line::new(delay + modulation.ceil() as usize),
            delay: delay as f32,
            gain,
        }
    }

    fn process(&mut self, input: f32, modulation: f32) -> f32 {
        let tap = self.line.fractional((self.delay + modulation).max(1.0));
        let recirculated = quiet(input + self.gain * tap);
        self.line.write(recirculated);
        tap - self.gain * recirculated
    }
}

struct Lfo {
    rotation: [f32; 2],
    phase: [f32; 2],
    initial: [f32; 2],
}

impl Lfo {
    fn new(rate: f32, hz: f32, phase: f32) -> Self {
        let (s, c) = (TAU * hz / rate).sin_cos();
        let (p, q) = phase.sin_cos();
        Self {
            rotation: [s, c],
            phase: [p, q],
            initial: [p, q],
        }
    }

    fn next(&mut self) -> f32 {
        let [p, q] = self.phase;
        let [s, c] = self.rotation;
        let next = [p * c + q * s, q * c - p * s];
        let norm = 1.5 - 0.5 * (next[0] * next[0] + next[1] * next[1]);
        self.phase = next.map(|x| x * norm);
        self.phase[0]
    }
}

struct PlateBranch {
    entrance: Allpass,
    tank: Line,
    tank_delay: usize,
    exit: Allpass,
    damped: f32,
}

struct Plate {
    input: [Allpass; 4],
    branches: [PlateBranch; 2],
    oscillator: Lfo,
    mod_amount: f32,
    decay: f32,
    damping: f32,
    feedback: [f32; 2],
}

impl Plate {
    fn new(room: Room) -> Self {
        let size = room.scale * (0.55 + 0.9 * room.size);
        let mod_amount = 12.0 * room.modulation * room.scale;
        Self {
            input: [142, 107, 379, 277]
                .map(|n| Allpass::new(scaled(n + 7, room.scale), 0.0, 0.55 + 0.4 * room.diffusion)),
            branches: [[672, 4453, 1800], [908, 4217, 2656]].map(|[a, b, c]| PlateBranch {
                entrance: Allpass::new(scaled(a, size), mod_amount, 0.7),
                tank: Line::new(scaled(b, size)),
                tank_delay: scaled(b, size),
                exit: Allpass::new(scaled(c, size), 0.0, 0.5),
                damped: 0.0,
            }),
            oscillator: Lfo::new(room.rate, 0.7, 0.0),
            mod_amount,
            decay: 0.20 + 0.62 * room.decay,
            damping: 0.05 + 0.9 * room.damping,
            feedback: [0.0; 2],
        }
    }

    fn process(&mut self, input: f32) -> [f32; 2] {
        let x = self
            .input
            .iter_mut()
            .fold(input, |x, stage| stage.process(x, 0.0));
        let modulation = self.oscillator.next() * self.mod_amount;
        let feedback = self.feedback;
        for (c, path) in self.branches.iter_mut().enumerate() {
            let driven = x + self.decay * feedback[1 - c];
            let reflected = path
                .entrance
                .process(driven, if c == 0 { modulation } else { -modulation });
            let late = path.tank.read(path.tank_delay);
            path.tank.write(reflected);
            path.damped = quiet(late + self.damping * (path.damped - late));
            self.feedback[c] = path.exit.process(path.damped * self.decay, 0.0);
        }
        from_fn(|c| {
            let near = &self.branches[c];
            let far = &self.branches[1 - c];
            let divisor = if c == 0 { 5 } else { 7 };
            0.6 * (near.tank.read(near.tank_delay / 3)
                + 0.7 * far.tank.read(far.tank_delay / divisor))
        })
    }

    fn reset(&mut self) {
        for diffuser in &mut self.input {
            diffuser.line.reset();
        }
        for branch in &mut self.branches {
            branch.entrance.line.reset();
            branch.tank.reset();
            branch.exit.line.reset();
            branch.damped = 0.0;
        }
        self.oscillator.phase = self.oscillator.initial;
        self.feedback = [0.0; 2];
    }
}

const IN: [f32; 8] = [
    0.42727, -0.30989, 0.24885, 0.39441, -0.27233, 0.45544, -0.37093, 0.29111,
];
const OUT: [[f32; 8]; 2] = [
    [
        0.55964, 0.23370, -0.31980, 0.41204, 0.17835, -0.45509, 0.28290, -0.20295,
    ],
    [
        0.22856, -0.45077, 0.39363, 0.17142, -0.34919, 0.26030, 0.52695, -0.30475,
    ],
];

struct NetworkLine {
    line: Line,
    delay: f32,
    scatter: Option<Allpass>,
    lfo: Lfo,
    low_gain: f32,
    high_gain: f32,
    low: f32,
    damped: f32,
}

struct Early {
    line: Line,
    taps: [Vec<(usize, f32)>; 2],
    level: f32,
}

impl Early {
    fn new(room: Room, smooth: bool, level: f32) -> Self {
        let scale = room.scale * (0.5 + room.size);
        let taps: [Vec<(usize, f32)>; 2] = if smooth {
            let delays = [
                [
                    173, 255, 291, 336, 369, 400, 500, 549, 606, 685, 836, 880, 932, 1357, 1489,
                    1581, 1807, 1900,
                ],
                [
                    391, 438, 474, 506, 558, 623, 682, 716, 751, 789, 919, 1025, 1141, 1186, 1420,
                    1595, 1636, 1972,
                ],
            ];
            let weights = [
                [
                    -0.42317, 0.39774, -0.38706, 0.37412, 0.36490, -0.35645, 0.33050, -0.31849,
                    -0.30506, -0.28737, 0.25638, 0.24799, 0.23843, 0.17292, -0.15650, 0.14599,
                    0.12306, 0.11471,
                ],
                [
                    0.40349, 0.38941, -0.37896, -0.36990, 0.35564, -0.33859, -0.32382, -0.31561,
                    -0.30737, 0.29867, 0.27071, -0.24987, 0.22890, -0.22124, -0.18537, -0.16241,
                    0.15745, -0.12214,
                ],
            ];
            from_fn(|c| {
                delays[c]
                    .into_iter()
                    .zip(weights[c])
                    .map(|(d, g)| (scaled(d, scale), g))
                    .collect()
            })
        } else {
            let delays = [
                113, 271, 421, 613, 787, 947, 1097, 1259, 1427, 1583, 1741, 1901,
            ];
            from_fn(|c| {
                delays
                    .iter()
                    .enumerate()
                    .filter(|(i, _)| i % 2 == c)
                    .map(|(i, d)| (scaled(*d, scale), 1.0 / (1.0 + 0.45 * i as f32)))
                    .collect()
            })
        };
        let len = taps
            .iter()
            .flatten()
            .map(|&(delay, _)| delay)
            .max()
            .unwrap_or(1);
        Self {
            line: Line::new(len + 1),
            taps,
            level: level * 0.5,
        }
    }

    fn process(&mut self, input: f32) -> [f32; 2] {
        self.line.write(input);
        from_fn(|c| {
            self.level
                * self.taps[c]
                    .iter()
                    .map(|&(delay, gain)| gain * self.line.read(delay + 1))
                    .sum::<f32>()
        })
    }
}

struct Network {
    lines: [NetworkLine; 8],
    input_diffusion: Option<[Allpass; 4]>,
    early: Option<Early>,
    smooth: bool,
    modulation: f32,
    damping: f32,
    injection: f32,
}

impl Network {
    fn new(room: Room, model: i32, early_level: f32) -> Self {
        let smooth = model >= 4;
        let small = model == 3 || model == 5;
        let bases = if smooth {
            [1637, 1871, 2069, 2347, 2593, 2927, 3271, 3733]
        } else {
            [1153, 1319, 1499, 1657, 1801, 1949, 2111, 2273]
        };
        let size = room.scale * (0.55 + 0.9 * room.size) * if model == 5 { 0.5 } else { 1.0 };
        let t60 = 0.25 + 11.75 * room.decay;
        let modulation = if smooth {
            20.0 * room.modulation * room.scale
        } else {
            0.0
        };
        Self {
            lines: from_fn(|k| {
                let delay = (bases[k] as f32 * size).max(32.0);
                let ap_delay = scaled([109, 163, 211, 271, 337, 401, 467, 541][k], room.scale);
                let seconds = (delay + if smooth { ap_delay as f32 } else { 0.0 }) / room.rate;
                let gain = |t: f32| 10.0_f32.powf(-3.0 * seconds / t).min(0.995);
                let sign = if k % 2 == 0 { 1.0 } else { -1.0 };
                NetworkLine {
                    line: Line::new((delay + modulation).ceil() as usize),
                    delay,
                    scatter: smooth.then(|| {
                        Allpass::new(ap_delay, 0.0, sign * (0.25 + 0.40 * room.diffusion))
                    }),
                    lfo: Lfo::new(
                        room.rate,
                        [0.31, 0.43, 0.57, 0.67, 0.79, 0.89, 1.03, 1.13][k],
                        FRAC_PI_4 * k as f32,
                    ),
                    low_gain: gain(t60 * room.low_decay),
                    high_gain: gain(t60),
                    low: 0.0,
                    damped: 0.0,
                }
            }),
            input_diffusion: smooth.then(|| {
                [199, 151, 431, 331]
                    .map(|n| Allpass::new(scaled(n, room.scale), 0.0, 0.40 + 0.35 * room.diffusion))
            }),
            early: small.then(|| Early::new(room, smooth, early_level)),
            smooth,
            modulation,
            damping: if smooth {
                0.10 + 0.60 * room.damping
            } else {
                0.03 + 0.54 * room.damping
            },
            injection: match model {
                2 => 0.25,
                3 => 0.22,
                4 => 0.50,
                _ => 0.40,
            },
        }
    }

    fn process(&mut self, input: f32) -> [f32; 2] {
        let reflections = self
            .early
            .as_mut()
            .map_or([0.0; 2], |room| room.process(input));
        let mut excitation = input * self.injection;
        if let Some(stages) = &mut self.input_diffusion {
            for stage in stages {
                excitation = stage.process(excitation, 0.0);
            }
        }
        let taps: [f32; 8] = from_fn(|k| {
            let state = &mut self.lines[k];
            let d = state.delay
                + if self.smooth {
                    self.modulation * state.lfo.next()
                } else {
                    0.0
                };
            let wet = state.line.fractional(d);
            state
                .scatter
                .as_mut()
                .map_or(wet, |ap| ap.process(wet, 0.0))
        });
        // Orthonormal Hadamard mixing with an extra reflection in smooth rooms.
        let mut mixed = taps;
        for stride in [1, 2, 4] {
            for pair in mixed.chunks_exact_mut(2 * stride) {
                let (a, b) = pair.split_at_mut(stride);
                for (p, q) in a.iter_mut().zip(b) {
                    let (x, y) = (*p, *q);
                    (*p, *q) = (x + y, x - y);
                }
            }
        }
        for x in &mut mixed {
            *x *= 0.5 * FRAC_1_SQRT_2;
        }
        let reflection = if self.smooth {
            0.25 * mixed.iter().sum::<f32>()
        } else {
            0.0
        };
        for (k, state) in self.lines.iter_mut().enumerate() {
            let s = mixed[k] - reflection;
            state.low = quiet(s + 0.985 * (state.low - s));
            let returned = state.low * state.low_gain + (s - state.low) * state.high_gain;
            state.damped = quiet(returned + self.damping * (state.damped - returned));
            let inject = excitation * if self.smooth { IN[k] } else { 1.0 };
            state.line.write(quiet(state.damped + inject));
        }
        from_fn(|c| {
            reflections[c]
                + if self.smooth {
                    taps.iter()
                        .zip(OUT[c])
                        .map(|(tap, gain)| tap * gain)
                        .sum::<f32>()
                } else {
                    0.25 * taps.iter().skip(c).step_by(2).sum::<f32>()
                }
        })
    }

    fn reset(&mut self) {
        if let Some(early) = &mut self.early {
            early.line.reset();
        }
        if let Some(stages) = &mut self.input_diffusion {
            for stage in stages {
                stage.line.reset();
            }
        }
        for stage in &mut self.lines {
            stage.line.reset();
            if let Some(scatter) = &mut stage.scatter {
                scatter.line.reset();
            }
            stage.lfo.phase = stage.lfo.initial;
            stage.low = 0.0;
            stage.damped = 0.0;
        }
    }
}
