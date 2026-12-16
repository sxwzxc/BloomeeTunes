//! Auto works in relative acoustic units. The score stores tactile salience,
//! not a decision made at one user's sensitivity. Both native renderers can
//! therefore apply the same sensitivity scale without another analysis pass.
use super::{
    crisp::Crisp, level, middle, onset::Onsets, percentile, smooth, tonal::Note, Frame, Pulse, STEP,
};

// Absolute guard only for near-silence (about -76 dBFS). All musical gates
// below are relative to the recording and the surrounding passage.
const SILENCE: f32 = 0.00016;
const WEIGHT: [f32; 4] = [1.12, 0.96, 0.86, 0.72];
const SHARPNESS: [f32; 4] = [0.18, 0.40, 0.64, 0.88];

#[derive(Clone, Copy, Default)]
pub(super) struct Bands {
    pub energy: [f32; 4],
    pub flux: [f32; 4],
    pub brightest_bin_power: f32,
    pub note: Note,
}

impl Bands {
    pub fn amplitudes(self) -> Self {
        Self {
            energy: self.energy.map(f32::sqrt),
            flux: self.flux.map(f32::sqrt),
            ..self
        }
    }
}

fn db(ratio: f32) -> f32 {
    20.0 * ratio.max(1e-6).log10()
}

// Use a real observation, not an interpolation toward a single abnormally
// loud hit. A pair of notes still needs its louder member as a reference.
fn upper(values: &mut [f32]) -> f32 {
    let index = if values.len() < 3 {
        values.len() - 1
    } else {
        (values.len() - 1) * 9 / 10
    };
    *values.select_nth_unstable_by(index, f32::total_cmp).1
}

// Peak-hold per quarter second keeps sparse kick drums represented, without
// giving an unusually long decay more votes than a short attack.
fn references(frames: &[Bands], block: usize) -> Option<[f32; 4]> {
    let mut peaks: [Vec<f32>; 4] = Default::default();
    for chunk in frames.chunks(block) {
        let mut peak = [0.0f32; 4];
        for frame in chunk {
            for (value, &amplitude) in peak.iter_mut().zip(&frame.energy) {
                *value = (*value).max(amplitude);
            }
        }
        if peak.iter().any(|&x| x >= SILENCE) {
            for (values, x) in peaks.iter_mut().zip(peak) {
                values.push(x);
            }
        }
    }
    if peaks[0].is_empty() {
        return None;
    }
    let typical = peaks.map(|mut values| upper(&mut values));
    let strongest = typical.into_iter().fold(0.0, f32::max);
    // Do not give codec residue in an almost empty band the weight of a kick.
    Some(typical.map(|x| x.max(0.075 * strongest).max(SILENCE)))
}

#[derive(Clone, Copy, Default)]
struct Attack {
    novelty: f32,
    mass: f32,
    sharpness: f32,
    lead: f32,
}

fn attacks(frames: &[Bands], reference: [f32; 4], fps: f32, dynamics: &Dynamics) -> Vec<Attack> {
    let radius = (fps * 1.2).round() as usize;
    let near = (fps * 0.025).round() as usize;
    let far = (fps * 0.070).round() as usize;
    let mut sum = [0.0f64; 4];
    let mut right = 0;
    let mut result = Vec::with_capacity(frames.len());
    for (i, frame) in frames.iter().enumerate() {
        // Symmetric, winsorized context: a drop must not duck the next bar.
        let left = i.saturating_sub(radius);
        while right < (i + radius + 1).min(frames.len()) {
            for b in 0..4 {
                sum[b] += f64::from(frames[right].energy[b].min(2.0 * reference[b]));
            }
            right += 1;
        }
        if i > radius {
            for b in 0..4 {
                sum[b] -= f64::from(frames[left - 1].energy[b].min(2.0 * reference[b]));
            }
        }
        let before = &frames[i.saturating_sub(far)..i.saturating_sub(near)];
        let mut strongest = 0.0f32;
        let mut total = 0.0;
        let mut mass = 0.0;
        let mut color = 0.0;
        let mut mid_power = 0.0;
        for b in 0..4 {
            let now = frame.energy[b];
            let local = (sum[b] / (right - left) as f64) as f32;
            let base = 0.12 * reference[b] + 0.88 * local;
            if b == 1 || b == 2 {
                mid_power += base * base;
            }
            let prior = if before.is_empty() {
                frames[0].energy[b]
            } else {
                before.iter().map(|f| f.energy[b]).sum::<f32>() / before.len() as f32
            };
            let rise = (now - prior).max(0.0);
            // A spectral change without a rise can still be a note change,
            // but should not compete equally with a percussive attack.
            let edge = frame.flux[b] + 0.22 * rise;
            let impact = 0.35 + 0.65 * rise / (now + 0.1 * base);
            let evidence = WEIGHT[b] * impact * edge / (base + 0.20 * now);
            strongest = strongest.max(evidence);
            total += evidence;
            color += evidence * SHARPNESS[b];
            mass += (edge * WEIGHT[b]).powi(2);
        }
        // Soft coincidence bonus, not a sum over bins (which favors cymbals).
        let rhythm = strongest + 0.28 * (total - strongest);
        let mass = mass.sqrt();
        let color = color / total.max(1e-9);
        // A new key can replace a fading one without any net band rise.
        // Compete with the drum estimate, never count both as two attacks.
        let note = frame.note;
        let mid = mid_power.sqrt();
        let passage = dynamics.at((i + 2) as f32 * 1000.0 / fps);
        let change = 3.8 * note.rise / (mid + 0.20 * note.level);
        // Be conservative in mixed passages. A simultaneous kick should
        // retain its texture if the pitched attack is much weaker.
        let lead = passage.lead.powi(2)
            * articulation(note.rise, note.level + 0.06 * mid)
            * (change / rhythm.max(1e-9)).min(1.0);
        result.push(Attack {
            novelty: (rhythm + lead * (change - rhythm).max(0.0)).ln_1p(),
            mass: mass + lead * (2.2 * note.rise - mass).max(0.0),
            sharpness: color + lead * (note.sharpness - color),
            lead,
        });
    }
    result
}

#[derive(Clone, Copy)]
struct Hit {
    frame: usize,
    ms: u32,
    attack: Attack,
    confidence: f32,
}

fn frame_ms(i: usize, hop: usize, rate: u32) -> u32 {
    // Center of the four-hop Hamming window; preserve the opening beat.
    let sample = if i == 0 { 0 } else { (i + 2) * hop };
    (sample as u64 * 1000 / u64::from(rate)) as u32
}

fn pick(attacks: &[Attack], hop: usize, rate: u32, duration: u32) -> Vec<Hit> {
    let fps = rate as f32 / hop as f32;
    let radius = (fps * 0.30).ceil() as usize;
    let close = (fps * 0.024).round() as usize;
    let mut local = Vec::with_capacity(2 * radius + 1);
    let mut hits: Vec<Hit> = Vec::new();
    for (i, &attack) in attacks.iter().enumerate() {
        if attack.novelty < 0.055 || attack.mass < SILENCE {
            continue;
        }
        let lo = i.saturating_sub(close);
        let hi = (i + close + 1).min(attacks.len());
        if attacks[lo..i].iter().any(|a| a.novelty >= attack.novelty)
            || attacks[i + 1..hi]
                .iter()
                .any(|a| a.novelty > attack.novelty)
        {
            continue;
        }
        local.clear();
        let window = &attacks[i.saturating_sub(radius)..(i + radius + 1).min(attacks.len())];
        local.extend(window.iter().map(|a| a.novelty));
        let (median, mad) = if local.len() >= 5 {
            let median = middle(&mut local);
            local.iter_mut().for_each(|v| *v = (*v - median).abs());
            (median, middle(&mut local))
        } else {
            (0.0, 0.0)
        };
        let excess = attack.novelty - 1.35 * median - 2.8 * mad;
        if excess < 0.035 {
            continue;
        }
        let ms = frame_ms(i, hop, rate);
        if ms >= duration {
            break;
        }
        let hit = Hit {
            frame: i,
            ms,
            attack,
            confidence: smooth(excess / (0.20 + median + 3.0 * mad)),
        };
        if let Some(last) = hits.last_mut().filter(|h| ms - h.ms < 80) {
            if attack.novelty * hit.confidence > last.attack.novelty * last.confidence {
                *last = hit;
            }
        } else {
            hits.push(hit);
        }
    }
    hits
}

// Local rhythmic support: look for a matching attack on either side at the
// same period. Similar timbre matters; alternating hats must not promote
// every incidental sound. Only reinforces existing hits, including rubato.
fn recurrence(hit: Hit, neighbors: &[Hit]) -> f32 {
    let mut support = 0.0f32;
    for prior in neighbors.iter().take_while(|h| h.ms < hit.ms) {
        let period = hit.ms - prior.ms;
        if !(220..=960).contains(&period) {
            continue;
        }
        let target = hit.ms + period;
        let tolerance = (period / 14).max(24);
        let first = neighbors.partition_point(|h| h.ms < target - tolerance);
        for next in neighbors[first..]
            .iter()
            .take_while(|h| h.ms <= target + tolerance)
        {
            let timing = 1.0 - next.ms.abs_diff(target) as f32 / tolerance as f32;
            let color = (hit.attack.sharpness - prior.attack.sharpness).abs()
                + (hit.attack.sharpness - next.attack.sharpness).abs();
            let trust = prior.confidence.min(next.confidence);
            support = support.max(timing * (1.0 - color).max(0.0) * trust);
        }
    }
    support
}

// Distinguish a staccato key from one left ringing under the pedal. Compare
// the early tail with the peak, not the absolute volume of the recording.
fn sustain(frames: &[Bands], fps: f32) -> f32 {
    let split = ((0.050 * fps).round() as usize).min(frames.len());
    let end = ((0.120 * fps).round() as usize).min(frames.len());
    if split == end {
        return 0.0;
    }
    let peak = frames[..split]
        .iter()
        .map(|f| f.note.level)
        .fold(SILENCE, f32::max);
    let tail = frames[split..end].iter().map(|f| f.note.level).sum::<f32>() / (end - split) as f32;
    (tail / peak).min(1.0)
}

pub(super) fn beats(
    frames: &[Bands],
    hop: usize,
    rate: u32,
    duration: u32,
    dynamics: &Dynamics,
    onsets: Option<&Onsets>,
    crisp: Option<&Crisp>,
) -> Vec<Pulse> {
    let fps = rate as f32 / hop as f32;
    let Some(reference) = references(frames, (fps / 4.0).round() as usize) else {
        return Vec::new();
    };
    let mut hits = pick(
        &attacks(frames, reference, fps, dynamics),
        hop,
        rate,
        duration,
    );
    if let Some(onsets) = onsets {
        // Adjacent selected peaks start at least 80 ms apart; bounded 18 ms
        // corrections preserve their order and leave room for the release.
        for hit in &mut hits {
            if hit.attack.lead < 0.65 {
                hit.ms = onsets.refine(hit.ms).min(duration - 1);
            }
        }
    }
    if hits.is_empty() {
        return Vec::new();
    }

    // Calibrate on clear attacks, not on every tick of the noise floor.
    let mut masses: Vec<_> = hits
        .iter()
        .filter(|h| h.confidence >= 0.5)
        .map(|h| h.attack.mass)
        .collect();
    if masses.is_empty() {
        masses.extend(hits.iter().map(|h| h.attack.mass));
    }
    let anchor = upper(&mut masses);
    let low = masses.len() / 6;
    let quiet = *masses.select_nth_unstable_by(low, f32::total_cmp).1;
    // Expand the accents of limited masters, but never turn tiny differences
    // in an even pulse train into a manufactured strong/weak alternation.
    let span = (db(anchor / quiet) + 4.0).clamp(7.0, 32.0);
    let mut local = Vec::new();
    let mut pulses = Vec::with_capacity(hits.len());
    for (i, &hit) in hits.iter().enumerate() {
        let left = hits.partition_point(|h| h.ms + 1600 < hit.ms);
        let right = hits.partition_point(|h| h.ms <= hit.ms + 1600);
        let neighbors = &hits[left..right];
        local.clear();
        local.extend(
            neighbors
                .iter()
                .filter(|h| h.confidence >= 0.5)
                .map(|h| h.attack.mass),
        );
        let section = if local.len() >= 3 {
            upper(&mut local)
        } else {
            anchor
        };
        // Partial compensation preserves verse/chorus contrast while allowing
        // the leading pulse of a quiet verse to clear the same perceptual gate.
        let relief = 0.38 * db(anchor / section).clamp(0.0, 20.0);
        let relative_db = db(hit.attack.mass / anchor);
        let loudness = smooth(1.0 + (relative_db + relief) / span);
        // The normal downbeat is not the motor ceiling. Reserve the last
        // four of 32 levels for a real accent above the robust reference.
        let crest = smooth(relative_db / 6.0);
        let articulation = smooth(hit.attack.novelty / 0.9);
        let support = recurrence(hit, neighbors);
        let salience = 0.10
            + 0.54 * loudness
            + 0.18 * articulation
            + 0.055 * support
            + 0.125 * crest
            + 0.08 * hit.attack.lead * (1.0 - loudness);
        let confidence = (hit.confidence + 0.26 * support).min(1.0);
        let mut intensity = salience * (0.12 + 0.88 * confidence);
        let sharpness = hit.attack.sharpness.clamp(0.0, 1.0);

        // Estimate tactile occupancy with a triangular, one-second kernel.
        // A fast hat roll should not feel like a succession of downbeats.
        // Discount unreliable peaks and protect genuine accents above P90.
        let load: f32 = neighbors
            .iter()
            .filter(|h| h.ms != hit.ms)
            .map(|h| h.confidence * (1.0 - h.ms.abs_diff(hit.ms) as f32 / 500.0).max(0.0))
            .sum();
        let crowding = smooth((load - 1.5) / 2.4);
        let detail = 0.15 + 0.48 * sharpness + 0.27 * (1.0 - loudness);
        intensity *= 1.0 - crowding * detail * (1.0 - crest);

        // Forward masking is asymmetric: soften a ghost following a kick,
        // never suppress a louder beat just because it follows a pickup.
        if let Some(previous) = hits[..i].last() {
            let gap = hit.ms - previous.ms;
            let mask = smooth((190.0 - gap as f32) / 110.0)
                * smooth(db(previous.attack.mass / hit.attack.mass) / 10.0);
            intensity *= 1.0 - 0.65 * mask * previous.confidence;
        }
        if intensity < 0.04 {
            continue;
        }
        let intensity = intensity.min(1.0);
        let tonal = hit.attack.lead >= 0.5;
        let punch = tonal || sharpness < 0.48 || intensity > 0.69;
        let tail = if tonal {
            let end = hits.get(i + 1).map_or(frames.len(), |next| next.frame);
            sustain(&frames[hit.frame..end], fps)
        } else {
            0.0
        };
        let length = if tonal {
            42.0 + 54.0 * intensity + 60.0 * tail
        } else if punch {
            36.0 + (110.0 - 52.0 * sharpness) * intensity
        } else {
            18.0 + 15.0 * intensity
        };
        let mut pulse = Pulse {
            ms: hit.ms,
            duration: length.round() as u16,
            intensity,
            sharpness,
            attack: (sharpness + 0.12 + 0.22 * articulation).min(1.0),
            decay: if tonal {
                0.40 + 0.42 * tail
            } else {
                0.78 - 0.36 * sharpness
            },
            texture: u8::from(punch),
            level: level(intensity),
            points: Vec::new(),
        };
        if let Some(crisp) = crisp.filter(|_| !tonal) {
            // Both refinements stay within +/-18 ms of this same FFT frame.
            // A sharp attack must not be refined a second time from a shifted center.
            crisp.shape(
                &mut pulse,
                &frames[hit.frame],
                frame_ms(hit.frame, hop, rate),
                duration,
            );
        }
        pulses.push(pulse);
    }
    // Leave a release gap even on fast subdivisions. No fixed events-per-song
    // target: a sparse piano performance should stay sparse.
    for i in 1..pulses.len() {
        let room = pulses[i].ms - pulses[i - 1].ms - 18;
        pulses[i - 1].duration = room.min(u32::from(pulses[i - 1].duration)) as u16;
    }
    if onsets.is_some() {
        super::meter::emphasize(&mut pulses);
    }
    pulses
}

fn articulation(rise: f32, level: f32) -> f32 {
    smooth((rise / level.max(SILENCE) - 0.055) / 0.20)
}

const GRID_MS: u32 = 250;

#[derive(Clone, Copy, Default)]
struct Passage {
    level: f32,
    lead: f32,
    motion: f32,
}

#[derive(Default)]
pub(super) struct Dynamics {
    anchor: f32,
    floor: f32,
    span: f32,
    headroom: f32,
    passages: Vec<Passage>,
    attacks: Vec<f32>,
}

impl Dynamics {
    pub fn measure(contour: &[Frame]) -> Self {
        let mut active: Vec<_> = contour
            .iter()
            .map(|f| f.energy)
            .filter(|&x| x >= SILENCE)
            .collect();
        if active.is_empty() {
            return Self::default();
        }
        active.sort_unstable_by(f32::total_cmp);
        let anchor = active[(active.len() - 1) * 9 / 10];
        let spread = db(anchor / percentile(&active, 0.15));
        let span = (spread + 3.5).clamp(6.0, 28.0);
        let floor = (anchor * 0.023).max(SILENCE);
        // Leave room for real accents above an ordinary sustained level.
        let compressed = 0.22 * smooth((7.0 - spread) / 6.0);
        let crest = 0.14 * smooth(db(percentile(&active, 0.99) / anchor) / 8.0);
        let headroom = 1.0 - compressed.max(crest);

        // A hammer strike may span several frames. Keep its first maximum
        // within +/-50 ms and grade it relative to the notes still ringing.
        let mut attacks = vec![0.0; contour.len()];
        for (i, f) in contour.iter().enumerate() {
            if f.energy < floor || f.novelty == 0.0 {
                continue;
            }
            let before = &contour[i.saturating_sub(2)..i];
            let after = &contour[i + 1..(i + 3).min(contour.len())];
            if !before.iter().any(|v| v.novelty >= f.novelty)
                && !after.iter().any(|v| v.novelty > f.novelty)
            {
                attacks[i] = articulation(f.novelty, f.energy + 0.04 * anchor);
            }
        }

        // Share the same passage decision between the two tracks. Sample a
        // robust 2.4 s context on a coarse grid, then interpolate; following
        // each frame directly would turn a quiet note's decay into a plateau.
        let radius = (1200 / STEP) as usize;
        let stride = (GRID_MS / STEP) as usize;
        let mut passages = Vec::new();
        for center in (0..contour.len() + stride).step_by(stride) {
            let lo = center.saturating_sub(radius);
            let hi = (center + radius + 1).min(contour.len());
            let mut lead = 0.0;
            active.clear();
            for f in &contour[lo..hi] {
                if f.energy >= SILENCE {
                    active.push(f.energy);
                    lead += f.lead_ratio;
                }
            }
            if active.is_empty() {
                passages.push(Passage::default());
                continue;
            }
            let lead = smooth((lead / active.len() as f32 - 0.48) / 0.20);
            let keys = attacks[lo..hi].iter().sum::<f32>();
            passages.push(Passage {
                level: upper(&mut active),
                lead,
                // One long tone must not be ducked just because it started.
                motion: lead * smooth((keys - 1.0) / 2.0),
            });
        }
        Self {
            anchor,
            floor,
            span,
            headroom,
            passages,
            attacks,
        }
    }

    fn at(&self, ms: f32) -> Passage {
        let position = ms / GRID_MS as f32;
        let i = position as usize;
        let Some(&a) = self.passages.get(i) else {
            return Passage::default();
        };
        let b = self.passages.get(i + 1).copied().unwrap_or(a);
        let mix = |x: f32, y: f32| x + position.fract() * (y - x);
        Passage {
            level: mix(a.level, b.level),
            lead: mix(a.lead, b.lead),
            motion: mix(a.motion, b.motion),
        }
    }

    pub fn shape_contour(&self, contour: &mut [Frame]) {
        let anchor = self.anchor;
        if anchor == 0.0 {
            contour.iter_mut().for_each(|f| f.energy = 0.0);
            return;
        }
        let floor = self.floor;
        let mut envelope = 0.0f32;
        let mut accent = 0.0f32;
        let mut color = 0.5;
        let mut bed = contour[0].energy.min(anchor);
        let follow = 1.0 - (-(STEP as f32) / 520.0).exp();
        let release = (-(STEP as f32) / 85.0).exp();
        for (i, frame) in contour.iter_mut().enumerate() {
            let energy = frame.energy;
            let passage = self.at(i as f32 * STEP as f32);
            let ratio = anchor / passage.level.max(floor);
            let relative = energy / anchor * (0.25 * ratio).clamp(1.0, 4.0);
            let target = if energy < floor {
                accent = 0.0;
                0.0
            } else {
                let focus = smooth((frame.tonal_share - 0.015) / 0.16);
                let lift = smooth((energy - bed) / (0.65 * bed + 0.1 * anchor));
                let presence = 0.10 + 0.90 * focus.max(lift);
                let drive = (1.0 + db(relative) / self.span).max(0.72 * relative.powf(0.74));
                let body = (self.headroom * drive).min(1.0) * presence;
                // Give successive keys room to speak. The strike uses the
                // newly arrived partials, not the volume of the entire chord.
                let body = body * (1.0 - passage.motion * (0.50 - 0.30 * body));
                let gain = ratio.powf(0.42).clamp(1.0, 3.0);
                let strike = self.attacks[i] * (1.55 * frame.novelty / anchor * gain).sqrt();
                accent = (accent * release).max(strike.min(0.90));
                body + (1.0 - body) * accent
            };
            bed += follow * (energy.min(1.5 * anchor) - bed);
            let color_rate = if envelope < 0.04 { 1.0 } else { 0.45 };
            let rate = if target > envelope { 0.82 } else { 0.49 };
            color += color_rate * (frame.sharpness - color);
            envelope += rate * (target - envelope);
            frame.energy = envelope.clamp(0.0, 1.0);
            frame.sharpness = color.clamp(0.0, 1.0);
        }
    }
}
