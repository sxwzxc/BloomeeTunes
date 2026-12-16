mod analysis;
mod cache;
#[cfg(test)]
mod comparison;
mod native;
mod reaccent;

use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use symphonia::core::audio::SampleBuffer;
use symphonia::core::codecs::DecoderOptions;
use symphonia::core::errors::Error;
use symphonia::core::formats::FormatOptions;
use symphonia::core::io::MediaSourceStream;
use symphonia::core::meta::MetadataOptions;
use symphonia::core::probe::Hint;

// Regenerate Auto scores to carry the shared, fixed-length crisp hit marker.
const ALGORITHM: u16 = 5;
const CRISP_TAP: u8 = 3;
const CRISP_TAP_MS: u16 = 16;
const BANDS: usize = 24;
const STEP: u32 = 25;
const MAX_DURATION: u32 = 60 * 60 * 1000;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Band {
    mode: u32,
    low: u32,
    high: u32,
}

impl Band {
    fn new(mode: u32, low: u32, high: u32) -> Self {
        let (mode, low, high) = match mode {
            1 => (1, 0, 200),
            2 => (2, 250, 3500),
            3 => (3, 40, 8000),
            4 => {
                let low = low.clamp(40, 7960);
                (4, low, high.clamp(low + 40, 8000))
            }
            _ => (0, 30, 8500),
        };
        Self { mode, low, high }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct Point {
    ms: u16,
    intensity: f32,
    sharpness: f32,
}

#[derive(Clone, Debug, PartialEq)]
struct Pulse {
    ms: u32,
    duration: u16,
    intensity: f32,
    sharpness: f32,
    attack: f32,
    decay: f32,
    texture: u8,
    level: u8,
    points: Vec<Point>,
}

#[derive(Clone, Debug, PartialEq)]
struct Score {
    band: Band,
    duration: u32,
    beats: Vec<Pulse>,
    melody: Vec<Pulse>,
    spectrum: Vec<[u8; BANDS]>,
    spectrum_high_hz: u32,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum AnalysisStyle {
    Original,
    Standard,
    Enhanced,
}

impl AnalysisStyle {
    fn shared(enhanced: bool) -> Self {
        if enhanced {
            Self::Enhanced
        } else {
            Self::Standard
        }
    }
}

fn decode(path: &Path, band: Band, canceled: &AtomicBool, style: AnalysisStyle) -> Option<Score> {
    let mut hint = Hint::new();
    if let Some(ext) = path.extension().and_then(|s| s.to_str()) {
        hint.with_extension(ext);
    }
    let source = MediaSourceStream::new(
        Box::new(std::fs::File::open(path).ok()?),
        Default::default(),
    );
    let mut format = symphonia::default::get_probe()
        .format(
            &hint,
            source,
            &FormatOptions {
                enable_gapless: true,
                ..Default::default()
            },
            &MetadataOptions::default(),
        )
        .ok()?
        .format;
    let track = format.default_track()?;
    let track_id = track.id;
    let mut decoder = symphonia::default::get_codecs()
        .make(&track.codec_params, &DecoderOptions::default())
        .ok()?;
    let mut analyzer: Option<analysis::Analyzer> = None;
    let mut buffer = None;
    while !canceled.load(Ordering::Relaxed) {
        let packet = match format.next_packet() {
            Ok(packet) => packet,
            Err(Error::IoError(e)) if e.kind() == std::io::ErrorKind::UnexpectedEof => break,
            Err(_) => return None,
        };
        if packet.track_id() != track_id {
            continue;
        }
        let audio = decoder.decode(&packet).ok()?;
        let spec = *audio.spec();
        if analyzer.is_none() {
            analyzer = Some(analysis::Analyzer::with_style(spec.rate, band, style)?);
        }
        let active = analyzer.as_mut()?;
        if active.rate != spec.rate {
            return None;
        }
        let samples =
            buffer.get_or_insert_with(|| SampleBuffer::<f32>::new(audio.capacity() as u64, spec));
        if audio.capacity().checked_mul(spec.channels.count())? > samples.capacity() {
            return None;
        }
        samples.copy_interleaved_ref(audio);
        if !active.push(samples.samples(), spec.channels.count(), canceled) {
            return None;
        }
    }
    if canceled.load(Ordering::Relaxed) {
        return None;
    }
    analyzer?.finish()
}

#[repr(C)]
#[derive(Clone, Copy)]
struct RenderProfile {
    melody: u32,
    linear: u32,
    strength: u32,
    sensitivity: u32,
    length: u32,
    offset: i32,
}

impl RenderProfile {
    fn threshold(self) -> f32 {
        0.92 - 0.88 * self.sensitivity.min(100) as f32 / 100.0
    }
}

#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq)]
struct RenderEvent {
    start: u32,
    duration: u32,
    intensity: f32,
    end_intensity: f32,
    sharpness: f32,
    end_sharpness: f32,
    texture: u32,
    onset: u32,
}

impl Score {
    fn pulses(&self, profile: RenderProfile) -> &[Pulse] {
        if profile.melody != 0 {
            &self.melody
        } else {
            &self.beats
        }
    }

    fn render(&self, profile: RenderProfile, from: u32, to: u32, follow: impl FnMut(RenderEvent)) {
        render(
            self.pulses(profile),
            profile,
            from,
            to,
            self.band.mode == 0,
            follow,
        );
    }
}

fn scaled_pulse_duration(nominal: u16, length: u32) -> u32 {
    (u32::from(nominal) * length.clamp(50, 175) / 100).clamp(16, 450)
}

fn render(
    pulses: &[Pulse],
    config: RenderProfile,
    from: u32,
    to: u32,
    adaptive: bool,
    mut follow: impl FnMut(RenderEvent),
) {
    let threshold = config.threshold();
    let offset = config.offset.clamp(-200, 1000);
    let strength = config.strength.clamp(10, 200) as f32 / 100.0;
    let mapped = |x: f32| {
        let x = if config.linear != 0 { x } else { x.powf(1.6) };
        (x * strength).clamp(0.0, 1.0)
    };
    let start_of = |pulse: &Pulse| pulse.ms.saturating_add_signed(offset);
    let first = pulses.partition_point(|p| start_of(p).saturating_add(2200) < from);
    for pulse in pulses[first..].iter().take_while(|p| start_of(p) < to) {
        if pulse.intensity < threshold {
            continue;
        }
        let start = start_of(pulse);
        let duration = if pulse.texture == CRISP_TAP {
            u32::from(CRISP_TAP_MS)
        } else if pulse.points.is_empty() {
            scaled_pulse_duration(pulse.duration, config.length)
        } else {
            u32::from(pulse.duration)
        };
        let end = start + duration;
        let from = from.max(start);
        let to = to.min(end);
        if from >= to {
            continue;
        }
        if pulse.texture == 0 || pulse.texture == CRISP_TAP {
            if from == start {
                follow(RenderEvent {
                    start,
                    duration: to - from,
                    intensity: mapped(pulse.intensity),
                    end_intensity: 0.0,
                    sharpness: pulse.attack,
                    end_sharpness: pulse.sharpness,
                    texture: 0,
                    onset: 1,
                });
            }
            continue;
        }
        // Gate absolute contour points, not the peak of a whole two-second
        // phrase. As on Android, apply the knee after the response curve.
        let gate_contour = adaptive && pulse.texture == 2;
        let drive = |x: f32| {
            if !gate_contour {
                mapped(x)
            } else if x < threshold {
                0.0
            } else {
                mapped(x) * ((x - threshold) / 0.045).clamp(0.25, 1.0)
            }
        };
        let at = |t: u32| -> (f32, f32) {
            let ms = (t - start) as u16;
            if pulse.points.len() < 2 {
                let frac = f32::from(ms) / duration as f32;
                (
                    pulse.intensity * (1.0 - frac).powf(1.0 / pulse.decay.max(0.1)),
                    pulse.attack + frac * (pulse.sharpness - pulse.attack),
                )
            } else {
                let right = pulse
                    .points
                    .partition_point(|p| p.ms < ms)
                    .clamp(1, pulse.points.len() - 1);
                let a = pulse.points[right - 1];
                let b = pulse.points[right];
                let frac = f32::from(ms.saturating_sub(a.ms)) / f32::from(b.ms - a.ms);
                (
                    a.intensity + frac.min(1.0) * (b.intensity - a.intensity),
                    a.sharpness + frac.min(1.0) * (b.sharpness - a.sharpness),
                )
            }
        };
        let mut left = from;
        while left < to {
            // Preserve peaks between scheduler windows even after a seek.
            let right = if gate_contour {
                left + STEP - (left - start) % STEP
            } else {
                left + STEP
            }
            .min(to);
            let (a, sharpness) = at(left);
            let (b, end_sharpness) = at(right);
            let intensity = drive(a);
            let end_intensity = drive(b);
            if gate_contour && intensity == 0.0 && end_intensity == 0.0 {
                left = right;
                continue;
            }
            follow(RenderEvent {
                start: left,
                duration: right - left,
                intensity,
                end_intensity,
                sharpness,
                end_sharpness,
                texture: u32::from(pulse.texture),
                onset: u32::from(left == start),
            });
            left = right;
        }
    }
}
