use super::{adaptive::Bands, onset::Onsets, Pulse};
use std::f32::consts::TAU;

pub(super) struct Crisp {
    rate: u32,
    follow: f32,
    low: f32,
    edges: Onsets,
}

impl Crisp {
    pub fn new(rate: u32) -> Self {
        Self {
            rate,
            follow: 1.0 - (-TAU * 1800.0 / rate as f32).exp(),
            low: 0.0,
            edges: Onsets::new(rate),
        }
    }

    pub fn push(&mut self, sample: f32) {
        self.low += self.follow * (sample - self.low);
        self.edges.push(sample - self.low);
    }

    pub fn apply(mut self, beats: &mut [Pulse], frames: &[Bands], hop: usize, duration: u32) {
        self.edges.finish();
        for beat in beats {
            // Use the same centered frame clock as the Auto beat picker.
            let center = (u64::from(beat.ms) * u64::from(self.rate) + 500 * hop as u64)
                / (1000 * hop as u64);
            let frame = (center as usize).saturating_sub(2);
            let Some(attack) = frames.get(frame).and_then(bright_attack) else {
                continue;
            };
            if beat.intensity < 0.16 {
                continue;
            }
            // The detector's +/-18 ms bound cannot reorder Auto's hits,
            // which are picked at least 80 ms apart.
            beat.ms = self.edges.refine(beat.ms).min(duration - 1);
            beat.texture = 0; // Core Haptics transient only, no continuous body.
            beat.duration = 16;
            beat.attack = (0.68 + 0.24 * attack).max(beat.attack).min(0.96);
            beat.intensity = (beat.intensity * 1.18 + 0.03).min(1.0);
            beat.level = super::level(beat.intensity);
        }
    }
}

fn bright_attack(frame: &Bands) -> Option<f32> {
    let [bass, low, mid, high] = frame.flux;
    let bright_flux = mid.hypot(high);
    let bright_body = frame.energy[2].hypot(frame.energy[3]);
    // Reject steady hiss, isolated pitched tones, and bass-led attacks.
    // A cymbal need not be louder than a sustained bass note in the mix.
    if bright_flux < 0.00030
        || bright_flux < 0.29 * bright_body
        || bright_flux < 0.84 * bass.hypot(low)
        || frame.brightest_bin_power > 0.24 * bright_body.powi(2)
    {
        return None;
    }
    Some(high / bright_flux)
}
