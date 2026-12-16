use super::{smooth, Frame};

/// Low-register lead evidence, kept separate from the drum picker. A short
/// kick or a weak bass bed does not replace a confident higher lead.
pub(super) struct LowLead {
    held_hz: f32,
    frames: u32,
    min_frames: u32,
    last_note_hz: f32,
    motion_left: u32,
    motion_frames: u32,
}

impl LowLead {
    pub fn new(rate: u32, hop: usize) -> Self {
        Self {
            held_hz: 0.0,
            frames: 0,
            min_frames: (rate as f32 * 0.045 / hop as f32).ceil() as u32,
            last_note_hz: 0.0,
            motion_left: 0,
            motion_frames: (rate as f32 * 0.60 / hop as f32).ceil() as u32,
        }
    }

    pub fn follow(
        &mut self,
        spectrum: &[f32],
        bin_hz: f32,
        rms: f32,
        lead: f32,
        melody: &mut Frame,
    ) {
        self.motion_left = self.motion_left.saturating_sub(1);
        let first = ((35.0 / bin_hz).ceil() as usize).max(2);
        let last = ((180.0 / bin_hz).floor() as usize).min(spectrum.len().saturating_sub(2));
        let mut best = (0.0f32, 0.0f32, 0.0f32);
        for k in first..=last {
            let (left, peak, right) = (spectrum[k - 1], spectrum[k], spectrum[k + 1]);
            if peak <= left || peak < right || peak < (0.28 * rms).max(0.00016) {
                continue;
            }
            let curve = 2.0 * peak - left - right;
            let shift = (0.5 * (right - left) / curve).clamp(-0.5, 0.5);
            let hz = (k as f32 + shift) * bin_hz;
            if !(35.0..180.0).contains(&hz) {
                continue;
            }
            let partial = |harmonic: f32| {
                let at = (hz * harmonic / bin_hz).round() as usize;
                if at <= k + 1 {
                    0.0
                } else {
                    spectrum.get(at).copied().unwrap_or(0.0).min(peak)
                }
            };
            let evidence = peak + 0.35 * partial(2.0) + 0.18 * partial(3.0);
            if evidence > best.0 {
                best = (evidence, hz, peak);
            }
        }
        let (evidence, hz, peak) = best;
        if evidence == 0.0 {
            self.frames = 0;
            return;
        }
        if (hz - self.held_hz).abs() <= (hz * 0.12).max(5.0) {
            self.frames = self.frames.saturating_add(1);
            self.held_hz += 0.35 * (hz - self.held_hz);
        } else {
            self.held_hz = hz;
            self.frames = 1;
        }
        if self.frames < self.min_frames {
            return;
        }

        let focus = smooth((evidence / lead.max(1e-9) - 0.85) / 0.65)
            * smooth((peak / rms.max(1e-9) - 0.30) / 0.28);
        let color = 0.06 + 0.30 * (self.held_hz / 35.0).ln() / (180.0f32 / 35.0).ln();
        melody.sharpness += focus * (color - melody.sharpness);
        if focus >= 0.5 {
            if self.last_note_hz == 0.0 {
                self.last_note_hz = self.held_hz;
            } else if (self.held_hz - self.last_note_hz).abs()
                >= (self.last_note_hz * 0.10).max(8.0)
            {
                self.last_note_hz = self.held_hz;
                self.motion_left = self.motion_frames;
            }
        }
        // Pitch color can follow a stable low note, but only confirmed motion
        // should lift its drive. Otherwise a constant backing fills every gap.
        if self.motion_left != 0 {
            let lift = focus * self.motion_left as f32 / self.motion_frames as f32;
            melody.energy += lift * (peak - melody.energy).max(0.0);
            melody.tonal_share = melody.tonal_share.max(0.36 * lift);
        }
    }
}
