/// A compact time-domain envelope. The original FFT still chooses whether
/// there is a beat; this only moves a confirmed beat toward a nearby edge.
pub(super) struct Onsets {
    rate: u32,
    block: u32,
    filled: u32,
    power: f32,
    rms: Vec<f32>,
}

impl Onsets {
    pub fn new(rate: u32) -> Self {
        Self {
            rate,
            block: rate * 2 / 1000,
            filled: 0,
            power: 0.0,
            rms: Vec::new(),
        }
    }

    pub fn push(&mut self, sample: f32) {
        self.power += sample * sample;
        self.filled += 1;
        if self.filled == self.block {
            self.finish();
        }
    }

    pub fn finish(&mut self) {
        if self.filled == 0 {
            return;
        }
        self.rms.push((self.power / self.filled as f32).sqrt());
        self.filled = 0;
        self.power = 0.0;
    }

    pub fn refine(&self, rough: u32) -> u32 {
        if rough < 20 {
            return rough;
        }
        let block_ms = |index: usize| {
            ((index as u64 * u64::from(self.block) + u64::from(self.block / 2)) * 1000
                + u64::from(self.rate / 2))
                / u64::from(self.rate)
        };
        let block_at = |ms: u32| {
            (u64::from(ms) * u64::from(self.rate) / (1000 * u64::from(self.block))) as usize
        };
        let from = block_at(rough - 18).max(1);
        let to = (block_at(rough + 18) + 1).min(self.rms.len());
        let mut best = (0.0, rough);
        for i in from..to {
            let at = block_ms(i) as u32;
            if at.abs_diff(rough) > 18 {
                continue;
            }
            let peak = |frames: &[f32]| frames.iter().copied().fold(0.0, f32::max);
            let before = peak(&self.rms[i.saturating_sub(4)..i]);
            let after = peak(&self.rms[i..(i + 8).min(self.rms.len())]);
            let edge = self.rms[i] - before;
            // Require a fast increase, not just a loud region or a gradual
            // attack. Use a relative gate so gain alone does not move beats.
            if edge < 0.00016 || edge < 0.45 * after || self.rms[i] < 1.65 * before {
                continue;
            }
            let confidence = edge / after;
            if confidence > best.0 + 0.08 {
                best = (confidence, at);
            }
        }
        best.1
    }
}
