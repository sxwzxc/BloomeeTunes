use crate::{oversampling::Oversampler, Oversampling};

const DEFAULT_CEILING: f32 = 0.988_553_1;
const WINDOW: usize = 256;

pub(crate) fn db_gain(db: f32) -> f32 {
    10.0_f32.powf(db / 20.0)
}

pub(crate) fn decay(rate: f32, ms: f32) -> f32 {
    (-1000.0 / (rate * ms)).exp()
}

fn peak(stereo: [f32; 2]) -> f32 {
    stereo[0].abs().max(stereo[1].abs())
}

pub(crate) fn limit_peak(
    input: [f32; 2],
    ceiling: f32,
    release: f32,
    envelope: &mut f32,
) -> [f32; 2] {
    let instant = peak(input).max(ceiling);
    let next = instant.max(instant + release * (*envelope - instant));
    *envelope = next.min(64.0 * ceiling);
    input.map(|x| x * (ceiling / next))
}

pub(crate) fn finite(x: f32) -> f32 {
    if x.is_finite() {
        x
    } else {
        0.0
    }
}

pub(super) struct Output {
    mode: i32,
    explicit: bool,
    classic: Option<Box<Classic>>,
    soft: Option<Box<Oversampler>>,
    ceiling: f32,
    release: f32,
    envelope: f32,
    post: f32,
    trim: f32,
    trim_target: f32,
    trim_decay: f32,
    started: bool,
}

impl Output {
    pub(super) fn new(rate: f32) -> Self {
        Self {
            mode: 0,
            explicit: false,
            classic: None,
            soft: None,
            ceiling: DEFAULT_CEILING,
            release: decay(rate, 60.0),
            envelope: 0.0,
            post: 1.0,
            trim: 1.0,
            trim_target: 1.0,
            trim_decay: decay(rate, 25.0),
            started: false,
        }
    }

    pub(super) fn configure(
        &mut self,
        rate: f32,
        limiter: Option<&[i32]>,
        volume: Option<&[i32]>,
        oversampling: Oversampling,
    ) {
        let (mode, ceiling, release, post) = limiter.map_or((0, DEFAULT_CEILING, 60.0, 1.0), |v| {
            (
                v[0],
                db_gain(v[1] as f32 * 0.1),
                v[2] as f32 * 0.1,
                db_gain(v[3] as f32 * 0.1),
            )
        });
        if self.mode != mode || self.ceiling != ceiling || self.explicit != limiter.is_some() {
            self.envelope = 0.0;
            self.classic = (mode == 3).then(|| Box::new(Classic::new()));
        }
        let soft_mode = if mode == 1 {
            oversampling
        } else {
            Oversampling::Off
        };
        if self.soft.as_ref().map_or(Oversampling::Off, |os| os.mode()) != soft_mode {
            self.soft = Oversampler::for_mode(soft_mode);
            self.envelope = 0.0;
        }
        self.mode = mode;
        self.explicit = limiter.is_some();
        self.ceiling = ceiling;
        self.release = decay(rate, release);
        self.post = post;
        self.trim_target = volume.map_or(1.0, |v| db_gain(v[0] as f32 * 0.1));
        if !self.started {
            self.trim = self.trim_target;
        }
    }

    pub(super) fn enabled(&self) -> bool {
        self.explicit || self.trim != 1.0 || self.trim_target != 1.0
    }

    pub(super) fn start_block(&mut self) {
        self.started = true;
    }

    pub(super) fn process(&mut self, input: [f32; 2], has_effects: bool) -> [f32; 2] {
        let input = input.map(|x| finite(x * self.post));
        let ceiling = self.ceiling;
        let out = if let Some(classic) = &mut self.classic {
            classic.process(input, ceiling, self.release)
        } else if self.mode == 1 {
            let clip = |frame: [f32; 2]| frame.map(|x| ceiling * (x / ceiling).tanh());
            if let Some(os) = &mut self.soft {
                // Reconstruction can overshoot the shape's ceiling. Use gain
                // reduction here; another hard clip would reintroduce aliasing.
                limit_peak(
                    os.process(input, clip),
                    ceiling,
                    self.release,
                    &mut self.envelope,
                )
            } else {
                clip(input)
            }
        } else if self.mode == 2 {
            input
        } else if self.explicit || has_effects {
            limit_peak(input, ceiling, self.release, &mut self.envelope)
        } else {
            self.envelope = 0.0;
            input.map(|sample| sample.clamp(-1.0, 1.0))
        };
        if self.trim != self.trim_target {
            self.trim = self.trim_target + self.trim_decay * (self.trim - self.trim_target);
            if (self.trim - self.trim_target).abs() <= f32::EPSILON * 512.0 * self.trim_target {
                self.trim = self.trim_target;
            }
        }
        out.map(|x| x * self.trim)
    }

    pub(super) fn reset(&mut self) {
        self.envelope = 0.0;
        self.trim = self.trim_target;
        self.started = false;
        if let Some(classic) = &mut self.classic {
            **classic = Classic::new();
        }
        if let Some(os) = &mut self.soft {
            os.reset();
        }
    }
}

struct Classic {
    tree: [f32; WINDOW * 2],
    look: [[f32; 2]; WINDOW],
    position: usize,
    attack: f32,
    gain: f32,
}

impl Classic {
    fn new() -> Self {
        Self {
            tree: [0.0; WINDOW * 2],
            look: [[0.0; 2]; WINDOW],
            position: 0,
            attack: 1.0,
            gain: 1.0,
        }
    }

    fn process(&mut self, input: [f32; 2], ceiling: f32, release: f32) -> [f32; 2] {
        // The binary max tree retains exactly the peaks in the lookahead window.
        let mut leaf = WINDOW + self.position;
        self.tree[leaf] = peak(input);
        while leaf > 1 {
            leaf /= 2;
            self.tree[leaf] = self.tree[2 * leaf].max(self.tree[2 * leaf + 1]);
        }
        let target = ceiling / self.tree[1].max(ceiling);
        self.attack = 0.0999 * target + 0.8999 * self.attack;
        self.gain = self.attack.min(1.0 + release * (self.gain - 1.0));
        let next = (self.position + 1) % WINDOW;
        let delayed = self.look[next];
        self.look[self.position] = input;
        self.position = next;
        let level = peak(delayed);
        if self.gain * level >= ceiling {
            self.gain = ceiling / level;
        }
        delayed.map(|x| x * self.gain)
    }
}
