use super::{adaptive::Bands, onset::Onsets, Pulse};
use crate::haptics::{CRISP_TAP, CRISP_TAP_MS};
use std::f32::consts::TAU;

pub(super) struct Crisp {
    follow: f32,
    low: f32,
    edges: Onsets,
}

impl Crisp {
    pub fn new(rate: u32) -> Self {
        Self {
            follow: 1.0 - (-TAU * 1800.0 / rate as f32).exp(),
            low: 0.0,
            edges: Onsets::new(rate),
        }
    }

    pub fn push(&mut self, sample: f32) {
        self.low += self.follow * (sample - self.low);
        self.edges.push(sample - self.low);
    }

    pub fn finish(&mut self) {
        self.edges.finish();
    }

    pub fn shape(&self, beat: &mut Pulse, frame: &Bands, rough: u32, duration: u32) {
        let Some(attack) = bright_attack(frame) else {
            return;
        };
        if beat.intensity < 0.16 {
            return;
        }
        beat.ms = self.edges.refine(rough).min(duration - 1);
        beat.texture = CRISP_TAP;
        beat.duration = CRISP_TAP_MS;
        beat.attack = (0.68 + 0.24 * attack).max(beat.attack).min(0.96);
        beat.intensity = (beat.intensity * 1.18 + 0.03).min(1.0);
        beat.level = super::level(beat.intensity);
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
