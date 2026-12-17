pub(super) struct Delay {
    samples: Box<[f32]>,
    index: usize,
}

impl Delay {
    pub(super) fn new(sample_rate: f32, ms: f32) -> Self {
        Self {
            samples: vec![0.0; (sample_rate * ms / 1000.0).round() as usize].into_boxed_slice(),
            index: 0,
        }
    }

    fn read(&self) -> f32 {
        self.samples[self.index]
    }

    fn write(&mut self, sample: f32) {
        self.samples[self.index] = sample;
        self.index += 1;
        if self.index == self.samples.len() {
            self.index = 0;
        }
    }

    pub(super) fn push(&mut self, sample: f32) -> f32 {
        let delayed = self.read();
        self.write(sample);
        delayed
    }

    pub(super) fn reset(&mut self) {
        self.samples.fill(0.0);
        self.index = 0;
    }
}

pub(super) struct Reverb {
    combs: [Delay; 4],
    damped: [f32; 4],
    diffusers: [Delay; 2],
}

impl Reverb {
    pub(super) fn new(sample_rate: f32, stereo_offset_ms: f32) -> Self {
        Self {
            combs: [29.7, 34.9, 39.3, 44.1]
                .map(|ms| Delay::new(sample_rate, ms + stereo_offset_ms)),
            damped: [0.0; 4],
            diffusers: [3.1, 5.7].map(|ms| Delay::new(sample_rate, ms + stereo_offset_ms)),
        }
    }

    pub(super) fn process(&mut self, input: f32, feedback: f32) -> f32 {
        // Parallel damped feedback combs followed by series all-pass diffusers.
        let mut sum = 0.0;
        let injected = (0.28 * (1.0 - feedback)) * input;
        for (delay, damped) in self.combs.iter_mut().zip(self.damped.iter_mut()) {
            let tail = delay.read();
            *damped = 0.72 * *damped + 0.28 * tail;
            let next = injected + feedback * *damped;
            delay.write(if next.abs() < 1e-20 { 0.0 } else { next });
            sum += tail;
        }
        for delay in &mut self.diffusers {
            let delayed = delay.read();
            let next = sum + 0.5 * delayed;
            delay.write(if next.abs() < 1e-20 { 0.0 } else { next });
            sum = delayed - 0.5 * next;
        }
        sum
    }

    pub(super) fn reset(&mut self) {
        self.combs.iter_mut().for_each(Delay::reset);
        self.diffusers.iter_mut().for_each(Delay::reset);
        self.damped.fill(0.0);
    }
}
