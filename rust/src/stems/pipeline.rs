use std::{
    f32::consts::PI,
    fs::{self, File, OpenOptions},
    io::{BufReader, BufWriter, ErrorKind, Read, Write},
    path::Path,
};

use anyhow::{ensure, Result};

use super::{
    audio::Source,
    flac::{self, Flac},
    inference::{file_hash, Model},
    spectral::{SEGMENT, STEP, TRIM},
    Cancel,
};

const OVERLAP: usize = SEGMENT - STEP;
const COMPENSATE: f32 = 1.019;
const MAX_FLAC_FRAMES: u64 = (1 << 36) - 1;
const RESERVE: u64 = 32 * 1024 * 1024;
const VOCALS: &str = "vocals.flac";
const INSTRUMENTAL: &str = "instrumental.flac";

#[derive(Clone, Copy, Debug)]
pub(crate) enum Fault {
    Model,
    Decode,
    Inference,
    Encoding,
    Storage,
}

#[derive(Debug)]
pub(crate) struct Failure {
    pub(crate) kind: Fault,
    pub(crate) error: anyhow::Error,
}

impl Failure {
    pub(crate) fn new(kind: Fault, error: anyhow::Error) -> Self {
        let disk_full = error.chain().any(|cause| {
            cause
                .downcast_ref::<std::io::Error>()
                .is_some_and(|e| e.kind() == ErrorKind::StorageFull)
        });
        Self {
            kind: if disk_full { Fault::Storage } else { kind },
            error,
        }
    }
}

#[derive(Clone, Copy)]
pub(crate) enum Stage {
    Separating,
    Encoding,
}

pub(crate) struct Output {
    pub(crate) frames: u64,
    pub(crate) vocals_sha: String,
    pub(crate) instrumental_sha: String,
}

fn disk_space(work: &Path, bytes: u64) -> Result<()> {
    ensure!(
        fs2::available_space(work)? >= bytes.saturating_add(RESERVE),
        "Not enough storage for stem files"
    );
    Ok(())
}

type ProcessResult<T> = std::result::Result<T, Failure>;

pub(super) fn separate(
    path: &Path,
    model_path: &Path,
    work: &Path,
    model: &mut Option<Model>,
    cancel: &Cancel,
    mut progress: impl FnMut(Stage, u64, Option<u64>),
) -> ProcessResult<Output> {
    let storage = |e| Failure::new(Fault::Storage, e);
    let decode = |e| Failure::new(Fault::Decode, e);
    let inference = |e| Failure::new(Fault::Inference, e);
    let encoding = |e| Failure::new(Fault::Encoding, e);
    let mut input = Source::open(path, cancel).map_err(decode)?;
    let expected = input.estimated_frames();
    if expected.is_some_and(|n| n > MAX_FLAC_FRAMES) {
        return Err(decode(anyhow::anyhow!(
            "Audio is longer than a FLAC stream"
        )));
    }
    disk_space(work, expected.unwrap_or(SEGMENT as u64).saturating_mul(25)).map_err(storage)?;
    progress(Stage::Separating, 0, expected);
    if model.is_none() {
        *model = Some(Model::load(model_path, cancel).map_err(|e| Failure::new(Fault::Model, e))?);
    }
    let model = model.as_mut().unwrap();
    let mut chunk = Vec::with_capacity(SEGMENT);
    chunk.resize(TRIM, [0.0; 2]); // UVR track-edge guard, separate from the centered STFT padding.
    let mut prediction = vec![[0.0; 2]; SEGMENT];
    let mut carry = vec![[0.0; 2]; OVERLAP];
    let weights: Vec<f32> = (0..OVERLAP).map(blend).collect();
    let spool_path = work.join("paired.f32");
    let file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&spool_path)
        .map_err(|e| storage(e.into()))?;
    let mut spool = BufWriter::with_capacity(256 * 1024, file);
    let mut frames = 0u64;
    let mut peak = 0.0f32;
    loop {
        cancel.check().map_err(inference)?;
        input.fill(&mut chunk, SEGMENT, cancel).map_err(decode)?;
        let start = if frames == 0 { TRIM } else { 0 };
        let present = chunk.len();
        if present <= start {
            break;
        }
        disk_space(work, (SEGMENT as u64) * 16).map_err(storage)?;
        chunk.resize(SEGMENT, [0.0; 2]);
        model
            .process(&chunk, &mut prediction, cancel)
            .map_err(inference)?;
        let end = present.min(STEP);
        for i in start..end {
            if i % 2048 == 0 {
                cancel.check().map_err(inference)?;
            }
            let mut pair = [0.0; 4];
            for ch in 0..2 {
                let primary = if frames != 0 && i < OVERLAP {
                    carry[i][ch] * (1.0 - weights[i]) + prediction[i][ch] * weights[i]
                } else {
                    prediction[i][ch]
                } * COMPENSATE;
                pair[ch] = chunk[i][ch] - primary;
                pair[ch + 2] = primary;
            }
            let mut bytes = [0; 16];
            for (value, dest) in pair.into_iter().zip(bytes.chunks_exact_mut(4)) {
                if !value.is_finite() {
                    return Err(inference(anyhow::anyhow!("Non-finite MDX output")));
                }
                peak = peak.max(value.abs());
                dest.copy_from_slice(&value.to_le_bytes());
            }
            spool.write_all(&bytes).map_err(|e| storage(e.into()))?;
        }
        frames += (end - start) as u64;
        if frames > MAX_FLAC_FRAMES {
            return Err(decode(anyhow::anyhow!(
                "Audio is longer than a FLAC stream"
            )));
        }
        progress(Stage::Separating, frames, expected);
        if present <= STEP {
            break;
        }
        carry.copy_from_slice(&prediction[STEP..]);
        chunk.copy_within(STEP..present, 0);
        chunk.truncate(present - STEP);
    }
    if frames == 0 {
        return Err(decode(anyhow::anyhow!(
            "The source contains no audio frames"
        )));
    }
    spool.flush().map_err(|e| storage(e.into()))?;
    drop(spool);

    let gain = if peak > 32766.0 / 32768.0 {
        (32766.0 / 32768.0) / peak
    } else {
        1.0
    };
    disk_space(work, frames.saturating_mul(9)).map_err(storage)?;
    let vocals = work.join(VOCALS);
    let instrumental = work.join(INSTRUMENTAL);
    let mut reader = BufReader::new(File::open(&spool_path).map_err(|e| storage(e.into()))?);
    let mut vocals_writer = Flac::create(&vocals).map_err(encoding)?;
    let mut inst_writer = Flac::create(&instrumental).map_err(encoding)?;
    let mut bytes = vec![0; flac::BLOCK * 16];
    let mut vl = Vec::with_capacity(flac::BLOCK * 2);
    let mut il = Vec::with_capacity(flac::BLOCK * 2);
    let mut encoded = 0;
    let total = Some(3 * frames);
    progress(Stage::Encoding, 0, total);
    while encoded < frames {
        cancel.check().map_err(encoding)?;
        let count = ((frames - encoded).min(flac::BLOCK as u64)) as usize;
        reader
            .read_exact(&mut bytes[..count * 16])
            .map_err(|e| storage(e.into()))?;
        vl.clear();
        il.clear();
        for (i, sample) in bytes[..count * 16].chunks_exact(4).enumerate() {
            let scaled =
                (f32::from_le_bytes(sample.try_into().unwrap()) * gain * 32768.0).round() as i32;
            if i % 4 < 2 {
                vl.push(scaled);
            } else {
                il.push(scaled);
            }
        }
        vocals_writer.append(&vl).map_err(encoding)?;
        cancel.check().map_err(encoding)?;
        inst_writer.append(&il).map_err(encoding)?;
        encoded += count as u64;
        progress(Stage::Encoding, encoded, total);
    }
    vocals_writer.finish().map_err(encoding)?;
    cancel.check().map_err(encoding)?;
    inst_writer.finish().map_err(encoding)?;
    drop(reader);
    fs::remove_file(spool_path).map_err(|e| storage(e.into()))?;
    flac::verify(&vocals, frames, cancel, |done| {
        progress(Stage::Encoding, frames + done, total)
    })
    .map_err(encoding)?;
    flac::verify(&instrumental, frames, cancel, |done| {
        progress(Stage::Encoding, 2 * frames + done, total)
    })
    .map_err(encoding)?;
    Ok(Output {
        frames,
        vocals_sha: file_hash(&vocals, cancel, |_, _| {}).map_err(encoding)?,
        instrumental_sha: file_hash(&instrumental, cancel, |_, _| {}).map_err(encoding)?,
    })
}

fn blend(i: usize) -> f32 {
    // Suppress both local boundary regions even though the STFT windows there
    // are fully normalized. The two Hann halves sum to one in the overlap.
    let x = i.saturating_sub(TRIM).min(OVERLAP - 2 * TRIM) as f32 / (OVERLAP - 2 * TRIM) as f32;
    0.5 - 0.5 * (PI * x).cos()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn writes_and_verifies_a_partial_flac_block() {
        let work = tempfile::tempdir().unwrap();
        let path = work.path().join(VOCALS);
        let mut writer = Flac::create(&path).unwrap();
        writer.append(&vec![145; flac::BLOCK * 2]).unwrap();
        writer.append(&[141, -23, -100, 700, 0, 323i32]).unwrap();
        writer.finish().unwrap();
        flac::verify(&path, flac::BLOCK as u64 + 3, &Cancel::default(), |_| {}).unwrap();
    }

    #[test]
    fn blend_is_unity_and_protects_hann_edges() {
        assert_eq!(blend(0), 0.0);
        assert_eq!(blend(OVERLAP - 1), 1.0);
        let mut last = 0.0;
        for i in 0..OVERLAP {
            let now = blend(i);
            assert!(now >= last && now <= 1.0);
            last = now;
        }
    }

    fn audio(path: &Path, rate: u32, frames: u32) {
        let mut wav = File::create(path).unwrap();
        let mut w = BufWriter::new(&mut wav);
        w.write_all(b"RIFF").unwrap();
        w.write_all(&(36 + 4 * frames).to_le_bytes()).unwrap();
        w.write_all(b"WAVEfmt \x10\0\0\0\x01\0\x02\0").unwrap();
        w.write_all(&rate.to_le_bytes()).unwrap();
        w.write_all(&(4 * rate).to_le_bytes()).unwrap();
        w.write_all(b"\x04\0\x10\0data").unwrap();
        w.write_all(&(4 * frames).to_le_bytes()).unwrap();
        for t in 0..frames {
            let phase = std::f64::consts::TAU * t as f64 / rate as f64;
            let l = ((301.0 * phase).sin() * 0.17 + (1612.0 * phase).sin() * 0.06) * 32768.0;
            let r = ((283.0 * phase).sin() * 0.18 + (821.0 * phase).sin() * 0.04) * 32768.0;
            w.write_all(&(l as i16).to_le_bytes()).unwrap();
            w.write_all(&(r as i16).to_le_bytes()).unwrap();
        }
        w.flush().unwrap();
    }

    #[test]
    #[ignore = "requires the upstream ONNX Runtime 1.24 library in ORT_DYLIB_PATH"]
    fn real_model_two_segments_preserve_timeline_and_residual() {
        let dir = tempfile::tempdir().unwrap();
        let source = dir.path().join("input.wav");
        let upstream = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../assets/models/mdx/UVR-MDX-NET-Inst_HQ_4.onnx");
        audio(&source, 48000, 240003);
        let cancel = Cancel::default();
        let mut separated = Vec::new();
        let mut cache = None;
        let result = separate(
            &source,
            &upstream,
            dir.path(),
            &mut cache,
            &cancel,
            |stage, done, _| {
                if matches!(stage, Stage::Separating) && done > 0 {
                    separated.push(done);
                }
            },
        )
        .unwrap();
        assert_eq!(separated.len(), 2);
        assert_eq!(result.frames, 220503);
        assert_ne!(result.vocals_sha, result.instrumental_sha);
        let decode = |path: &Path| {
            let mut decoded = Vec::new();
            Source::open(path, &cancel)
                .unwrap()
                .fill(&mut decoded, 300000, &cancel)
                .unwrap();
            decoded
        };
        let original = decode(&source);
        let v = decode(&dir.path().join(VOCALS));
        let i = decode(&dir.path().join(INSTRUMENTAL));
        assert_eq!(v.len(), original.len());
        assert_eq!(i.len(), original.len());
        assert!(i.iter().any(|x| x[0].abs() > 0.02));
        assert!(v.iter().any(|x| x[0].abs() > 0.001));
        for ((x, v), i) in original.into_iter().zip(v).zip(i) {
            for ch in 0..2 {
                assert!((x[ch] - v[ch] - i[ch]).abs() <= 1.1 / 32768.0);
            }
        }
    }
}
