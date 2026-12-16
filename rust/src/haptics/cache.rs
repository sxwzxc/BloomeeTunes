use super::{
    Band, Point, Pulse, Score, ALGORITHM, BANDS, CRISP_TAP, CRISP_TAP_MS, MAX_DURATION, STEP,
};
use sha2::{Digest, Sha256};
use std::fs::{self, File, OpenOptions};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};

const MAGIC: &[u8; 4] = b"BHAP";
const FORMAT: u16 = 2;
pub(super) const MAX_BYTES: u64 = 20 * 1024 * 1024;
const BUDGET: u64 = 128 * 1024 * 1024;
static WRITES: std::sync::Mutex<()> = std::sync::Mutex::new(());

fn path(dir: &Path, key: &str, version: &str, band: Band) -> PathBuf {
    let mut sha = Sha256::new();
    for text in [key, version] {
        sha.update((text.len() as u64).to_le_bytes());
        sha.update(text.as_bytes());
    }
    sha.update(FORMAT.to_le_bytes());
    sha.update(ALGORITHM.to_le_bytes());
    for value in [band.mode, band.low, band.high] {
        sha.update(value.to_le_bytes());
    }
    dir.join(format!("{:x}.bh2", sha.finalize()))
}

pub(super) fn load(dir: &Path, key: &str, version: &str, band: Band) -> Option<Score> {
    let file = File::open(path(dir, key, version, band)).ok()?;
    let mut bytes = Vec::new();
    file.take(MAX_BYTES + 1).read_to_end(&mut bytes).ok()?;
    decode(&bytes).filter(|score| score.band == band)
}

pub(super) fn store(dir: &Path, key: &str, version: &str, score: &Score) {
    let bytes = encode(score);
    if bytes.len() as u64 > MAX_BYTES {
        return;
    }
    let Ok(_guard) = WRITES.lock() else { return };
    let _ = fs::create_dir_all(dir);
    let output = path(dir, key, version, score.band);
    let part = dir.join(format!(".{:016x}.partial", rand::random::<u64>()));
    let result = (|| -> std::io::Result<()> {
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&part)?;
        file.write_all(&bytes)?;
        file.sync_all()?;
        drop(file);
        fs::rename(&part, &output)
    })();
    if result.is_err() {
        let _ = fs::remove_file(part);
        return;
    }
    if let Ok(entries) = fs::read_dir(dir) {
        let mut entries: Vec<_> = entries
            .flatten()
            .filter_map(|e| {
                let p = e.path();
                if p.extension().and_then(|s| s.to_str()) != Some("bh2") {
                    return None;
                }
                let m = e.metadata().ok()?;
                m.is_file().then(|| (m.modified().ok(), m.len(), p))
            })
            .collect();
        entries.sort_by_key(|e| e.0);
        let mut total = entries.iter().map(|e| e.1).sum::<u64>();
        for (_, size, path) in entries {
            if total <= BUDGET {
                break;
            }
            if path != output && fs::remove_file(path).is_ok() {
                total -= size;
            }
        }
    }
}

pub(super) fn encode(score: &Score) -> Vec<u8> {
    let mut bytes = MAGIC.to_vec();
    bytes.extend(FORMAT.to_le_bytes());
    bytes.extend(ALGORITHM.to_le_bytes());
    for value in [
        score.band.mode,
        score.band.low,
        score.band.high,
        score.duration,
        score.spectrum_high_hz,
        score.beats.len() as u32,
        score.melody.len() as u32,
        score.spectrum.len() as u32,
    ] {
        bytes.extend(value.to_le_bytes());
    }
    for pulse in score.beats.iter().chain(&score.melody) {
        bytes.extend(pulse.ms.to_le_bytes());
        bytes.extend(pulse.duration.to_le_bytes());
        bytes.extend([pulse.texture, pulse.level]);
        for value in [pulse.intensity, pulse.sharpness, pulse.attack, pulse.decay] {
            bytes.extend(value.to_le_bytes());
        }
        bytes.extend((pulse.points.len() as u16).to_le_bytes());
        for point in &pulse.points {
            bytes.extend(point.ms.to_le_bytes());
            bytes.extend(point.intensity.to_le_bytes());
            bytes.extend(point.sharpness.to_le_bytes());
        }
    }
    for frame in &score.spectrum {
        bytes.extend(frame);
    }
    let checksum = Sha256::digest(&bytes);
    bytes.extend(checksum);
    bytes
}

struct Reader<'a>(&'a [u8]);
impl Reader<'_> {
    fn bytes<const N: usize>(&mut self) -> Option<[u8; N]> {
        let value = self.0.get(..N)?.try_into().ok()?;
        self.0 = &self.0[N..];
        Some(value)
    }
    fn u16(&mut self) -> Option<u16> {
        Some(u16::from_le_bytes(self.bytes()?))
    }
    fn u32(&mut self) -> Option<u32> {
        Some(u32::from_le_bytes(self.bytes()?))
    }
    fn normalized(&mut self) -> Option<f32> {
        let x = f32::from_le_bytes(self.bytes()?);
        (0.0..=1.0).contains(&x).then_some(x)
    }
    fn track(&mut self, count: u32, duration: u32) -> Option<Vec<Pulse>> {
        if count > duration / 40 + 1 || count as usize > self.0.len() / 26 {
            return None;
        }
        let mut track = Vec::with_capacity(count as usize);
        let mut last = 0;
        for index in 0..count {
            let ms = self.u32()?;
            let length = self.u16()?;
            let [texture, level] = self.bytes()?;
            let intensity = self.normalized()?;
            let sharpness = self.normalized()?;
            let attack = self.normalized()?;
            let decay = self.normalized()?;
            let count = self.u16()?;
            if ms >= duration
                || (index > 0 && ms <= last)
                || !(1..=2200).contains(&length)
                || texture > CRISP_TAP
                || (texture == CRISP_TAP && length != CRISP_TAP_MS)
                || !(1..=32).contains(&level)
                || count > 100
                || (texture == 2 && count < 2)
                || (texture != 2 && count != 0)
            {
                return None;
            }
            let mut points: Vec<Point> = Vec::with_capacity(count as usize);
            for _ in 0..count {
                let ms = self.u16()?;
                if ms > length || points.last().is_some_and(|point| ms <= point.ms) {
                    return None;
                }
                points.push(Point {
                    ms,
                    intensity: self.normalized()?,
                    sharpness: self.normalized()?,
                });
            }
            last = ms;
            track.push(Pulse {
                ms,
                duration: length,
                intensity,
                sharpness,
                attack,
                decay,
                texture,
                level,
                points,
            });
        }
        Some(track)
    }
}

pub(super) fn decode(bytes: &[u8]) -> Option<Score> {
    if bytes.len() as u64 > MAX_BYTES {
        return None;
    }
    let (data, checksum) = bytes.split_at(bytes.len().checked_sub(32)?);
    if Sha256::digest(data).as_slice() != checksum {
        return None;
    }
    let mut r = Reader(data);
    if r.bytes::<4>()? != *MAGIC || r.u16()? != FORMAT || r.u16()? != ALGORITHM {
        return None;
    }
    let mode = r.u32()?;
    let low = r.u32()?;
    let high = r.u32()?;
    let band = Band::new(mode, low, high);
    if [band.mode, band.low, band.high] != [mode, low, high] {
        return None;
    }
    let duration = r.u32()?;
    let spectrum_high_hz = r.u32()?;
    let beat_count = r.u32()?;
    let melody_count = r.u32()?;
    let frame_count = r.u32()?;
    if !(1..=MAX_DURATION).contains(&duration)
        || !(3840..=8000).contains(&spectrum_high_hz)
        || frame_count > duration / STEP + 1
    {
        return None;
    }
    let beats = r.track(beat_count, duration)?;
    let melody = r.track(melody_count, duration)?;
    if r.0.len() != frame_count as usize * BANDS {
        return None;
    }
    let spectrum = (0..frame_count)
        .map(|_| r.bytes())
        .collect::<Option<Vec<_>>>()?;
    Some(Score {
        band,
        duration,
        spectrum_high_hz,
        beats,
        melody,
        spectrum,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::haptics::analysis::Analyzer;
    use crate::haptics::RenderProfile;
    use std::sync::atomic::AtomicBool;

    #[test]
    fn haptics_score_rejects_corruption_and_is_chunk_independent() {
        let s: Vec<f32> = (0..48_000)
            .map(|i| {
                if (4000..=8000).contains(&i) || (16_000..=38_000).contains(&i) {
                    (i as f32 * 0.11).sin() * 0.5
                } else {
                    0.0
                }
            })
            .collect();
        let mut a = Analyzer::new(16_000, Band::new(0, 0, 0)).unwrap();
        let mut b = Analyzer::new(16_000, Band::new(0, 0, 0)).unwrap();
        let no = AtomicBool::new(false);
        assert!(a.push(&s, 1, &no));
        for chunk in s.chunks(733) {
            assert!(b.push(chunk, 1, &no));
        }
        let score = a.finish().unwrap();
        assert_eq!(score, b.finish().unwrap());
        assert!(!score.beats.is_empty() && !score.melody.is_empty());
        let mut bytes = encode(&score);
        assert_eq!(decode(&bytes), Some(score));
        bytes[24] ^= 1;
        assert!(decode(&bytes).is_none());
    }

    #[test]
    fn haptics_render_resumes_contour_without_retriggering_onset() {
        let mut a = Analyzer::new(16_000, Band::new(0, 0, 0)).unwrap();
        let samples: Vec<f32> = (0..16_000).map(|i| (i as f32 * 0.12).sin() * 0.5).collect();
        assert!(a.push(&samples, 1, &AtomicBool::new(false)));
        let score = a.finish().unwrap();
        let config = RenderProfile {
            melody: 1,
            linear: 1,
            strength: 100,
            sensitivity: 100,
            length: 100,
            offset: 0,
        };
        let mut events = Vec::new();
        score.render(config, 293, 451, |event| events.push(event));
        assert_eq!(events.first().unwrap().start, 293);
        assert!(events
            .iter()
            .all(|e| e.onset == 0 && e.start + e.duration <= 451));
    }
}
