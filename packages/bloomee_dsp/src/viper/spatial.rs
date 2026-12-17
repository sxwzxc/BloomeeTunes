use super::filters::{lowpass_step, pct, quiet, Line};

pub(super) struct Differential {
    delays: [f32; 2],
    lines: [Line; 2],
}

impl Differential {
    pub(super) fn new(rate: f32, values: &[i32]) -> Self {
        let delays = [values[0], values[1]].map(|ms10| rate * ms10 as f32 / 10_000.0);
        Self {
            delays,
            lines: delays.map(|delay| Line::new(delay.ceil() as usize + 1)),
        }
    }

    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        std::array::from_fn(|c| {
            self.lines[c].write(input[c]);
            self.lines[c].fractional(1.0 + self.delays[c])
        })
    }

    pub(super) fn reset(&mut self) {
        self.lines.iter_mut().for_each(Line::reset);
    }
}

pub(super) struct Field {
    side: f32,
    mid: f32,
}

impl Field {
    pub(super) fn new(values: &[i32]) -> Self {
        Self {
            side: 1.0 + 2.0 * pct(values[0]),
            mid: 0.5 + pct(values[1]),
        }
    }

    pub(super) fn process(&self, [l, r]: [f32; 2]) -> [f32; 2] {
        let m = (l + r) * (0.5 * self.mid);
        let s = (l - r) * (0.5 * self.side);
        [m + s, m - s]
    }
}

pub(super) struct Cure {
    cross: [f32; 2],
    step: f32,
    amount: f32,
}

impl Cure {
    pub(super) fn new(rate: f32, mode: i32) -> Self {
        let (hz, amount) = [(700.0, 0.30), (700.0, 0.40), (650.0, 0.55)][mode as usize];
        Self {
            cross: [0.0; 2],
            step: lowpass_step(rate, hz),
            amount,
        }
    }

    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        std::array::from_fn(|c| {
            self.cross[c] = quiet(self.cross[c] + self.step * (input[1 - c] - self.cross[c]));
            (input[c] + self.amount * self.cross[c]) / (1.0 + self.amount)
        })
    }

    pub(super) fn reset(&mut self) {
        self.cross = [0.0; 2];
    }
}

pub(super) struct Headphone {
    lines: [Line; 2],
    taps: [usize; 4],
    shadow: [f32; 2],
    feedback: [f32; 2],
    cross: f32,
    room: f32,
    width: f32,
    decay: f32,
    shadow_step: f32,
    damp_step: f32,
    trim: f32,
}

impl Headphone {
    pub(super) fn new(rate: f32, values: &[i32]) -> Self {
        let strength = pct(values[0]);
        let size = pct(values[1]);
        let cross = strength * 0.95;
        let room = size * 0.75;
        let taps = [0.00030, 0.009, 0.017, 0.029].map(|time| (rate * time) as usize);
        Self {
            lines: std::array::from_fn(|_| Line::new(taps[3] + 1)),
            taps,
            shadow: [0.0; 2],
            feedback: [0.0; 2],
            cross,
            room,
            width: 1.0 + 1.2 * strength,
            decay: 0.42 * size,
            shadow_step: lowpass_step(rate, 1100.0),
            damp_step: lowpass_step(rate, 3500.0),
            trim: (1.0 + 0.30 * cross + 0.28 * room).recip(),
        }
    }

    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        for (channel, line) in self.lines.iter_mut().enumerate() {
            line.write(input[channel] + self.feedback[channel]);
        }
        let [itd, first, second, third] = self.taps.map(|delay| delay + 1);
        let out: [f32; 2] = std::array::from_fn(|c| {
            let near = &self.lines[c];
            let far = &self.lines[1 - c];
            let reflection =
                0.62 * near.read(first) + 0.48 * far.read(second) + 0.34 * near.read(third);
            self.shadow[c] =
                quiet(self.shadow[c] + self.shadow_step * (far.read(itd) - self.shadow[c]));
            self.feedback[c] = quiet(
                self.feedback[c] + self.damp_step * (self.decay * reflection - self.feedback[c]),
            );
            input[c] + self.cross * self.shadow[c] + self.room * reflection
        });
        let mid = 0.5 * (out[0] + out[1]);
        let side = 0.5 * self.width * (out[0] - out[1]);
        [(mid + side) * self.trim, (mid - side) * self.trim]
    }

    pub(super) fn reset(&mut self) {
        self.lines.iter_mut().for_each(Line::reset);
        self.shadow = [0.0; 2];
        self.feedback = [0.0; 2];
    }
}
