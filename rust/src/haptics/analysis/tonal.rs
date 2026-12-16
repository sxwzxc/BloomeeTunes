//! Separate the arrival of new partials from energy still ringing in the
//! same band. Both Auto tracks use the same linear FFT; no second transform.
use super::{smooth, Frame};

#[derive(Clone, Copy, Default)]
pub(super) struct Note {
    pub level: f32,
    pub rise: f32,
    pub sharpness: f32,
}

#[derive(Default)]
pub(super) struct Detector {
    scratch: Vec<f32>,
}

impl Detector {
    pub fn measure(
        &mut self,
        current: &[f32],
        previous: &[f32],
        bin_hz: f32,
        rms: f32,
        melody: &mut Frame,
    ) -> Note {
        // As in Kotlin, estimate the floor inside the lead band. Do not count
        // the shoulders of a single harmonic as additional voices.
        let lo = (180.0 / bin_hz).round() as usize;
        let hi = (2800.0 / bin_hz).round() as usize;
        self.scratch.clear();
        self.scratch.extend_from_slice(&current[lo..=hi]);
        let rank = self.scratch.len() * 45 / 100;
        let floor = 1.65 * *self.scratch.select_nth_unstable_by(rank, f32::total_cmp).1;
        let mut power = 0.0;
        let mut rising = 0.0;
        let mut loudest = (0.0, lo);
        let mut newest = (0.0, lo);
        for k in lo..=hi {
            let m = current[k];
            if m <= floor || m <= current[k - 1] || m < current[k + 1] {
                continue;
            }
            let excess = m - floor;
            // A partial sliding into a neighboring bin is not a fresh key.
            let prior = previous[k - 1].max(previous[k]).max(previous[k + 1]);
            let change = (m - prior).clamp(0.0, excess);
            power += excess * excess;
            rising += change * change;
            if excess > loudest.0 {
                loudest = (excess, k);
            }
            if change > newest.0 {
                newest = (change, k);
            }
        }

        let level = power.sqrt();
        melody.lead_ratio = level / rms.max(1e-9);
        let confidence = smooth((melody.lead_ratio - 0.31) / 0.32);
        let rise = rising.sqrt() * confidence;
        // Follow the entering voice even if a louder chord is still held.
        // This is a spectral peak, not a claim to recover the fundamental.
        let bin = if rise > 0.12 * level {
            newest.1
        } else {
            loudest.1
        };
        let hz = (bin as f32 * bin_hz).clamp(180.0, 2400.0);
        let sharpness = 0.30 + 0.58 * (hz / 180.0).ln() / (2400.0f32 / 180.0).ln();

        // Preserve a bass-only line when there is no clear lead. In a chord,
        // the sum of several clean peaks can open the gate, not just one bin.
        melody.energy = level.max(0.65 * melody.energy);
        melody.tonal_share = melody.tonal_share.max(0.18 * confidence);
        melody.sharpness += confidence * (sharpness - melody.sharpness);
        melody.novelty = rise;
        Note {
            level,
            rise,
            sharpness,
        }
    }
}
