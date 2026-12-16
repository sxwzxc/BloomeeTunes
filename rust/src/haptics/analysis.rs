use super::{AnalysisStyle, Band, Point, Pulse, Score, BANDS, MAX_DURATION, STEP};
use std::f32::consts::TAU;
use std::sync::atomic::{AtomicBool, Ordering};

mod adaptive;
mod bass;
mod crisp;
mod meter;
mod onset;
#[cfg(test)]
mod tests;
mod tonal;

#[derive(Clone, Copy, Default)]
struct Frame {
    novelty: f32,
    energy: f32,
    sharpness: f32,
    tonal_share: f32,
    lead_ratio: f32,
}

pub(super) struct Analyzer {
    pub rate: u32,
    band: Band,
    size: usize,
    hop: usize,
    pcm: Vec<f32>,
    total: u64,
    start: u64,
    window: Vec<f32>,
    reversed: Vec<usize>,
    twiddle: Vec<(f32, f32)>,
    fft: Vec<(f32, f32)>,
    past: [Vec<f32>; 2],
    tones: tonal::Detector,
    onsets: Option<onset::Onsets>,
    crisp: Option<crisp::Crisp>,
    low_lead: Option<bass::LowLead>,
    frames: Vec<Frame>,
    adaptive: Vec<adaptive::Bands>,
    contour: Vec<Frame>,
    spectrum: Vec<[u8; BANDS]>,
    spectrum_bins: [(usize, usize); BANDS],
    spectrum_high_hz: u32,
}

impl Analyzer {
    #[cfg(test)]
    pub fn new(rate: u32, band: Band) -> Option<Self> {
        Self::with_style(rate, band, AnalysisStyle::Original)
    }

    pub fn with_style(rate: u32, band: Band, style: AnalysisStyle) -> Option<Self> {
        if !(8000..=384_000).contains(&rate) || band.low as f32 >= rate as f32 * 0.48 {
            return None;
        }
        // Keep Auto's bass resolution and hop duration comparable on hi-res
        // files. In particular, a 2048-point FFT at 192 kHz merges most kicks.
        let size: usize = if band.mode == 0 && rate >= 64_000 {
            4096 << (rate / 64_000).ilog2()
        } else if rate >= 32_000 {
            2048
        } else if rate >= 16_000 {
            1024
        } else {
            512
        };
        let bin = |hz: f32| ((hz * size as f32 / rate as f32).round() as usize).clamp(1, size / 2);
        let spectrum_high_hz = (rate * 48 / 100).min(8000);
        let edge =
            |i: usize| bin(30.0 * (spectrum_high_hz as f32 / 30.0).powf(i as f32 / BANDS as f32));
        let enhanced = style == AnalysisStyle::Enhanced && band.mode == 0;
        Some(Self {
            rate,
            band,
            size,
            hop: size / 4,
            pcm: Vec::with_capacity(2 * size),
            total: 0,
            start: 0,
            window: (0..size)
                .map(|i| 0.54 - 0.46 * (TAU * i as f32 / (size - 1) as f32).cos())
                .collect(),
            reversed: (0..size)
                .map(|i| i.reverse_bits() >> (usize::BITS - size.trailing_zeros()))
                .collect(),
            twiddle: (0..size / 2)
                .map(|i| {
                    let (s, c) = (-TAU * i as f32 / size as f32).sin_cos();
                    (c, s)
                })
                .collect(),
            fft: vec![(0., 0.); size],
            past: [vec![0.; size / 2 + 1], vec![0.; size / 2 + 1]],
            tones: tonal::Detector::default(),
            onsets: enhanced.then(|| onset::Onsets::new(rate)),
            crisp: (style == AnalysisStyle::Crisp && band.mode == 0)
                .then(|| crisp::Crisp::new(rate)),
            low_lead: enhanced.then(|| bass::LowLead::new(rate, size / 4)),
            frames: Vec::new(),
            adaptive: Vec::new(),
            contour: Vec::new(),
            spectrum: Vec::new(),
            spectrum_bins: std::array::from_fn(|i| (edge(i), edge(i + 1))),
            spectrum_high_hz,
        })
    }

    pub fn push(&mut self, samples: &[f32], channels: usize, canceled: &AtomicBool) -> bool {
        if !(1..=32).contains(&channels) || samples.len() % channels != 0 {
            return false;
        }
        self.total += (samples.len() / channels) as u64;
        if self.total > u64::from(MAX_DURATION / 1000) * u64::from(self.rate) {
            return false;
        }
        for sample in samples.chunks_exact(channels) {
            let mono = (sample
                .iter()
                .copied()
                .filter(|v| v.is_finite())
                .sum::<f32>()
                / channels as f32)
                .clamp(-1., 1.);
            if let Some(onsets) = &mut self.onsets {
                onsets.push(mono);
            }
            if let Some(crisp) = &mut self.crisp {
                crisp.push(mono);
            }
            self.pcm.push(mono);
            if self.pcm.len() == self.size {
                if canceled.load(Ordering::Relaxed) {
                    return false;
                }
                self.frame();
                self.pcm.copy_within(self.hop.., 0);
                self.pcm.truncate(self.size - self.hop);
                self.start += self.hop as u64;
            }
        }
        true
    }

    fn frame(&mut self) {
        for i in 0..self.size {
            self.fft[self.reversed[i]] = (self.pcm[i] * self.window[i], 0.0);
        }
        let mut width = 2;
        while width <= self.size {
            for group in self.fft.chunks_exact_mut(width) {
                let half = width / 2;
                for i in 0..half {
                    let a = group[i];
                    let b = group[i + half];
                    let (c, s) = self.twiddle[i * self.size / width];
                    let re = b.0 * c - b.1 * s;
                    let im = b.0 * s + b.1 * c;
                    group[i] = (a.0 + re, a.1 + im);
                    group[i + half] = (a.0 - re, a.1 - im);
                }
            }
            width *= 2;
        }

        let max_bin = self.size / 2;
        let bin = |hz: u32| {
            ((hz as f32 * self.size as f32 / self.rate as f32).round() as usize).clamp(1, max_bin)
        };
        let lo = bin(self.band.low);
        let hi = bin(self.band.high.min(self.rate * 48 / 100)).max(lo);
        let auto = self.band.mode == 0;
        let melody_bass_edge = if auto { bin(145) } else { 0 };
        let edges = [melody_bass_edge, bin(450), bin(2300)];
        let mut bands = adaptive::Bands::default();
        let mut tonal_peak = 0.0f32;
        let mut novelty = 0.0;
        let mut energy = 0.0;
        let mut centroid = 0.0;
        let mut bass_energy = 0.0;
        let mut bass_centroid = 0.0;
        let (old, recent) = self.past.split_at_mut(1);
        // Only the display bands and the detector's upper neighbor are read.
        let last = self.spectrum_bins[BANDS - 1].1.max((hi + 1).min(max_bin));
        for k in 0..=last {
            let (r, i) = self.fft[k];
            let m = (r * r + i * i).sqrt() * (2.0 / self.size as f32);
            // Reuse the FFT scratch for the display spectrum. Auto compares
            // linear magnitudes so scaling the PCM scales every band equally.
            let log = (40.0 * m).ln_1p();
            self.fft[k].0 = log;
            let magnitude = if auto { m } else { log };
            if (lo..=hi).contains(&k) {
                // Two-frame, three-bin max filter, as in Kotlin's SuperFlux.
                let reference = recent[0][k]
                    .max(recent[0][k - 1])
                    .max(recent[0][(k + 1).min(max_bin)])
                    .max(old[0][k]);
                let change = (magnitude - reference).max(0.0);
                let power = m * m;
                if auto {
                    let b = edges.partition_point(|&edge| edge < k);
                    bands.energy[b] += power;
                    bands.flux[b] += change * change;
                    if self.crisp.is_some() && b >= 2 {
                        bands.brightest_bin_power = bands.brightest_bin_power.max(power);
                    }
                    tonal_peak = tonal_peak.max(if b == 0 { 0.25 * power } else { power });
                } else {
                    novelty += change;
                }
                energy += power;
                centroid += power * k as f32;
                if k <= melody_bass_edge {
                    bass_energy += power;
                    bass_centroid += power * k as f32;
                }
            }
            // The older row is only referenced at k, so it can be overwritten in place.
            old[0][k] = magnitude;
        }
        self.past.swap(0, 1);
        let melody_energy = energy - 0.75 * bass_energy;
        let mut melody = Frame {
            energy: melody_energy.sqrt(),
            sharpness: spectral_sharpness(
                melody_energy,
                centroid - 0.75 * bass_centroid,
                self.rate,
                self.size,
            ),
            tonal_share: tonal_peak / melody_energy.max(1e-12),
            ..Frame::default()
        };
        if auto {
            let bin_hz = self.rate as f32 / self.size as f32;
            bands.note = self.tones.measure(
                &self.past[1],
                &self.past[0],
                bin_hz,
                energy.sqrt(),
                &mut melody,
            );
            if let Some(low) = &mut self.low_lead {
                low.follow(
                    &self.past[1],
                    bin_hz,
                    energy.sqrt(),
                    bands.note.level,
                    &mut melody,
                );
            }
            self.adaptive.push(bands.amplitudes());
        } else {
            self.frames.push(Frame { novelty, ..melody });
        }
        let center = if auto { self.size as u64 / 2 } else { 0 };
        let index = ((self.start + center).min(self.total - 1) * 1000
            / u64::from(self.rate)
            / u64::from(STEP)) as usize;
        if index >= self.contour.len() {
            self.contour.resize(index + 1, Frame::default());
        }
        // The steepest attack often precedes the loudest frame in a 25 ms
        // bucket. Peak-hold the two separately, including the new note's color.
        let slot = &mut self.contour[index];
        let attack = if melody.novelty >= slot.novelty {
            melody
        } else {
            *slot
        };
        if melody.energy >= slot.energy {
            *slot = melody;
        }
        slot.novelty = attack.novelty;
        if attack.novelty > 0.12 * slot.energy {
            slot.sharpness = attack.sharpness;
        }
        if index >= self.spectrum.len() {
            self.spectrum.resize(index + 1, [0; BANDS]);
        }
        for (b, &(lo, hi)) in self.spectrum_bins.iter().enumerate() {
            let mean =
                self.fft[lo..=hi].iter().map(|(x, _)| x * x).sum::<f32>() / (hi + 1 - lo) as f32;
            let value = (mean.sqrt() * 75.0).round().clamp(0., 255.) as u8;
            self.spectrum[index][b] = self.spectrum[index][b].max(value);
        }
    }

    pub fn finish(mut self) -> Option<Score> {
        if self.total == 0 {
            return None;
        }
        if self.frames.is_empty() && self.adaptive.is_empty() {
            self.pcm.resize(self.size, 0.);
            self.frame();
        }
        let duration = (self.total * 1000 / u64::from(self.rate)).max(1) as u32;
        if let Some(onsets) = &mut self.onsets {
            onsets.finish();
        }
        let (beats, melody) = if self.band.mode == 0 {
            let dynamics = adaptive::Dynamics::measure(&self.contour);
            let mut beats = adaptive::beats(
                &self.adaptive,
                self.hop,
                self.rate,
                duration,
                &dynamics,
                self.onsets.as_ref(),
            );
            if let Some(crisp) = self.crisp.take() {
                crisp.apply(&mut beats, &self.adaptive, self.hop, duration);
            }
            dynamics.shape_contour(&mut self.contour);
            let melody = self.phrases(duration, 0.04, |frame| frame.energy);
            (beats, melody)
        } else {
            (self.beat_track(duration), self.melody_track(duration))
        };
        Some(Score {
            band: self.band,
            duration,
            beats,
            melody,
            spectrum: self.spectrum,
            spectrum_high_hz: self.spectrum_high_hz,
        })
    }

    fn beat_track(&self, duration: u32) -> Vec<Pulse> {
        let step = self.hop as f32 * 1000.0 / self.rate as f32;
        let region = (230. / step).ceil() as usize;
        let mut picked: Vec<(u32, Frame)> = Vec::new();
        let mut local = Vec::with_capacity(region * 2 + 1);
        for (i, &frame) in self.frames.iter().enumerate() {
            if frame.energy < 0.0018 || frame.novelty < 0.09 {
                continue;
            }
            let lo = i.saturating_sub(2);
            let hi = (i + 3).min(self.frames.len());
            if self.frames[lo..hi]
                .iter()
                .any(|f| f.novelty > frame.novelty)
            {
                continue;
            }
            local.clear();
            local.extend(
                self.frames[i.saturating_sub(region)..=(i + region).min(self.frames.len() - 1)]
                    .iter()
                    .map(|f| f.novelty),
            );
            let median = middle(&mut local);
            local.iter_mut().for_each(|f| *f = (*f - median).abs());
            if frame.novelty < median + 2.5 * middle(&mut local) + 0.07 {
                continue;
            }
            let ms = ((i * self.hop) as u64 * 1000 / u64::from(self.rate)) as u32;
            if let Some(previous) = picked.last_mut().filter(|p| ms - p.0 < 72) {
                if frame.novelty > previous.1.novelty {
                    *previous = (ms, frame);
                }
                continue;
            }
            picked.push((ms, frame));
        }
        let peak = picked.iter().map(|p| p.1.energy).fold(0.0018, f32::max);
        picked
            .into_iter()
            .filter(|(ms, _)| *ms < duration)
            .map(|(ms, frame)| {
                let intensity = (frame.energy / peak).powf(0.65).clamp(0.04, 1.);
                let punch = frame.sharpness < 0.50 || intensity >= 0.66;
                Pulse {
                    ms,
                    duration: if punch {
                        (46. + 96. * intensity) as u16
                    } else {
                        24
                    },
                    intensity,
                    sharpness: frame.sharpness,
                    attack: (frame.sharpness + 0.28).min(1.),
                    decay: 0.65,
                    texture: u8::from(punch),
                    level: level(intensity),
                    points: Vec::new(),
                }
            })
            .collect()
    }

    fn melody_track(&self, duration: u32) -> Vec<Pulse> {
        let mut active: Vec<f32> = self
            .contour
            .iter()
            .map(|frame| frame.energy)
            .filter(|energy| *energy >= 0.0018)
            .collect();
        if active.is_empty() {
            return Vec::new();
        }
        active.sort_unstable_by(f32::total_cmp);
        let ceiling = percentile(&active, 0.98).max(0.0036);
        let low = (percentile(&active, 0.12) * 0.65).clamp(0.0009, ceiling * 0.65);
        let range_db = (20.0 * (ceiling / low).max(1.3).log10()).clamp(14.0, 26.0);
        let amplitude = |frame: Frame| {
            let relative = (frame.energy / ceiling).clamp(0.0, 1.0);
            let db = 20.0 * relative.max(0.0001).log10();
            // Keep soft notes perceptible when a louder phrase stretches the dB range.
            (1.0 + db / range_db).max(0.80 * relative.powf(0.65))
        };
        let floor = (ceiling * 0.035).max(0.0018);
        self.phrases(duration, floor, amplitude)
    }

    fn phrases(&self, duration: u32, floor: f32, amplitude: impl Fn(Frame) -> f32) -> Vec<Pulse> {
        let mut pulses = Vec::new();
        let mut start = 0;
        while start < self.contour.len() {
            if self.contour[start].energy < floor {
                start += 1;
                continue;
            }
            let mut end = start + 1;
            while end < self.contour.len()
                && end - start < 80
                && self.contour[end].energy >= floor * 0.70
            {
                end += 1;
            }
            let start_ms = start as u32 * STEP;
            let duration_ms = (end as u32 * STEP).min(duration).saturating_sub(start_ms);
            if duration_ms >= 40 {
                let mut points: Vec<_> = self.contour[start..end]
                    .iter()
                    .enumerate()
                    .filter_map(|(i, &frame)| {
                        let ms = i as u32 * STEP;
                        (ms < duration_ms).then(|| Point {
                            ms: ms as u16,
                            intensity: amplitude(frame),
                            sharpness: frame.sharpness,
                        })
                    })
                    .collect();
                let next = self.contour.get(end).copied().filter(|f| f.energy >= floor);
                let last = points.last().copied().unwrap_or(Point {
                    ms: 0,
                    intensity: 0.,
                    sharpness: 0.5,
                });
                points.push(Point {
                    ms: duration_ms as u16,
                    intensity: next.map(&amplitude).unwrap_or(0.0),
                    sharpness: next.map(|f| f.sharpness).unwrap_or(last.sharpness),
                });
                let intensity = points.iter().map(|p| p.intensity).fold(0.0, f32::max);
                pulses.push(Pulse {
                    ms: start_ms,
                    duration: duration_ms as u16,
                    intensity,
                    sharpness: points[0].sharpness,
                    attack: points[0].sharpness,
                    decay: 0.65,
                    texture: 2,
                    level: level(intensity),
                    points,
                });
            }
            start = end;
        }
        pulses
    }
}

fn middle(values: &mut [f32]) -> f32 {
    let middle = values.len() / 2;
    *values.select_nth_unstable_by(middle, f32::total_cmp).1
}

fn smooth(x: f32) -> f32 {
    let t = x.clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

fn spectral_sharpness(energy: f32, centroid: f32, rate: u32, size: usize) -> f32 {
    if energy <= 1e-8 {
        return 0.5;
    }
    let hz = centroid / energy * rate as f32 / size as f32;
    ((hz.max(30.0) / 30.0).ln() / (8000.0f32 / 30.0).ln()).clamp(0.0, 1.0)
}

fn percentile(sorted: &[f32], fraction: f32) -> f32 {
    let position = (sorted.len() - 1) as f32 * fraction;
    let lower = position as usize;
    let upper = (lower + 1).min(sorted.len() - 1);
    sorted[lower] + (sorted[upper] - sorted[lower]) * position.fract()
}

fn level(intensity: f32) -> u8 {
    (intensity * 31.).round() as u8 + 1
}
