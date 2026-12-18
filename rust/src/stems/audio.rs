use std::{fs::File, io::ErrorKind, path::Path};

use anyhow::{bail, ensure, Context, Result};
use rubato::{FftFixedIn, Resampler};
use symphonia::{
    core::{
        audio::{Channels, SampleBuffer},
        codecs::{Decoder, DecoderOptions, CODEC_TYPE_NULL},
        errors::Error,
        formats::{FormatOptions, FormatReader},
        io::MediaSourceStream,
        meta::MetadataOptions,
        probe::Hint,
    },
    default::{get_codecs, get_probe},
};

use super::{
    bmff::{self, scale},
    Cancel, Stereo, RATE,
};

const BLOCK: usize = 4096;

pub(super) struct Source {
    reader: Pcm,
    converter: Option<Converter>,
    block: Vec<Stereo>,
    output: Vec<Stereo>,
    offset: usize,
}

impl Source {
    pub(super) fn open(path: &Path, cancel: &Cancel) -> Result<Self> {
        let reader = Pcm::open(path, cancel)?;
        let converter = if reader.rate as usize == RATE {
            None
        } else {
            Some(Converter::new(reader.rate)?)
        };
        Ok(Self {
            reader,
            converter,
            block: Vec::with_capacity(BLOCK),
            output: Vec::new(),
            offset: 0,
        })
    }

    pub(super) fn estimated_frames(&self) -> Option<u64> {
        self.reader
            .frames
            .map(|n| scale(n, RATE as u64, self.reader.rate.into()))
    }

    pub(super) fn description(&self) -> (u32, Option<usize>, Option<&'static str>) {
        let params = self.reader.decoder.codec_params();
        (
            self.reader.rate,
            params.channels.map(|channels| channels.count()),
            get_codecs()
                .get_codec(params.codec)
                .map(|codec| codec.short_name),
        )
    }

    /// Append up to `to` stereo samples, keeping only one converter block
    /// beyond the caller's working window. A short result indicates EOF.
    pub(super) fn fill(
        &mut self,
        target: &mut Vec<Stereo>,
        to: usize,
        cancel: &Cancel,
    ) -> Result<()> {
        while target.len() < to {
            cancel.check()?;
            if self.offset == self.output.len() {
                self.refill(cancel)?;
                if self.output.is_empty() {
                    break;
                }
            }
            let count = (to - target.len()).min(self.output.len() - self.offset);
            target.extend_from_slice(&self.output[self.offset..self.offset + count]);
            self.offset += count;
        }
        Ok(())
    }

    fn refill(&mut self, cancel: &Cancel) -> Result<()> {
        self.output.clear();
        self.offset = 0;
        loop {
            self.block.clear();
            self.reader.read(&mut self.block, cancel)?;
            match &mut self.converter {
                Some(converter) => {
                    let done = converter.convert(&self.block, &mut self.output, cancel)?;
                    if done || !self.output.is_empty() {
                        return Ok(());
                    }
                }
                None => {
                    std::mem::swap(&mut self.output, &mut self.block);
                    return Ok(());
                }
            }
        }
    }
}

struct Pcm {
    format: Box<dyn FormatReader>,
    decoder: Box<dyn Decoder>,
    track: u32,
    rate: u32,
    frames: Option<u64>,
    samples: Option<SampleBuffer<f32>>,
    channel_mask: Channels,
    mix: Vec<Stereo>,
    offset: usize,
    lead: u64,
    trim: u64,
    remaining: Option<u64>,
    eof: bool,
}

impl Pcm {
    fn open(path: &Path, cancel: &Cancel) -> Result<Self> {
        cancel.check()?;
        let source = MediaSourceStream::new(Box::new(File::open(path)?), Default::default());
        let options = FormatOptions {
            enable_gapless: true,
            ..Default::default()
        };
        let mut hint = Hint::new();
        if let Some(extension) = path.extension().and_then(|ext| ext.to_str()) {
            hint.with_extension(extension);
        }
        let format = get_probe()
            .format(&hint, source, &options, &MetadataOptions::default())?
            .format;
        let audio = |track: &&symphonia::core::formats::Track| {
            track.codec_params.codec != CODEC_TYPE_NULL && track.codec_params.sample_rate.is_some()
        };
        let track = format
            .default_track()
            .filter(audio)
            .or_else(|| format.tracks().iter().find(audio))
            .context("No supported audio track")?;
        let id = track.id;
        let params = &track.codec_params;
        let rate = params.sample_rate.context("Unknown source sample rate")?;
        ensure!(
            (4_000..=384_000).contains(&rate),
            "Unsupported source sample rate: {rate}"
        );
        let edit = bmff::edit(path, id, rate, cancel)?;
        let lead = edit.as_ref().map_or(0, |edit| edit.lead);
        let trim = edit.as_ref().map_or(0, |edit| edit.trim);
        let remaining = edit.and_then(|edit| edit.length);
        let frames = remaining
            .map(|frames| frames.saturating_add(lead))
            .or_else(|| {
                params
                    .n_frames
                    .map(|frames| match params.time_base.filter(|tb| tb.denom > 0) {
                        Some(tb) => scale(frames, tb.numer as u64 * rate as u64, tb.denom.into()),
                        None => frames,
                    })
            })
            .filter(|n| *n > 0);
        let decoder = get_codecs().make(params, &DecoderOptions::default())?;
        Ok(Self {
            format,
            decoder,
            track: id,
            rate,
            frames,
            samples: None,
            channel_mask: Channels::empty(),
            mix: Vec::new(),
            offset: 0,
            lead,
            trim,
            remaining,
            eof: false,
        })
    }

    fn read(&mut self, block: &mut Vec<Stereo>, cancel: &Cancel) -> Result<()> {
        if self.lead != 0 {
            let take = self.lead.min(BLOCK as u64);
            self.lead -= take;
            block.resize(take as usize, [0.0; 2]);
        }
        while block.len() < BLOCK && self.remaining != Some(0) && !self.eof {
            cancel.check()?;
            let count = self.mix.len();
            if let Some(samples) = self.samples.as_ref().map(SampleBuffer::samples) {
                let avail = (samples.len() - self.offset) / count;
                let skip = self.trim.min(avail as u64) as usize;
                self.trim -= skip as u64;
                self.offset += skip * count;
                let frames = (avail - skip)
                    .min(BLOCK - block.len())
                    .min(self.remaining.unwrap_or(u64::MAX).min(BLOCK as u64) as usize);
                let end = self.offset + frames * count;
                for frame in samples[self.offset..end].chunks_exact(count) {
                    let mut result = [0.0; 2];
                    for (&value, &weights) in frame.iter().zip(&self.mix) {
                        result[0] += value * weights[0];
                        result[1] += value * weights[1];
                    }
                    ensure!(
                        result.iter().all(|v| v.is_finite()),
                        "Non-finite source sample"
                    );
                    block.push(result);
                }
                self.offset = end;
                if let Some(remaining) = &mut self.remaining {
                    *remaining -= frames as u64;
                }
                if block.len() == BLOCK || self.remaining == Some(0) {
                    break;
                }
            }

            let packet = match self.format.next_packet() {
                Ok(packet) => packet,
                Err(Error::IoError(e)) if e.kind() == ErrorKind::UnexpectedEof => {
                    self.eof = true;
                    break;
                }
                Err(e) => return Err(e.into()),
            };
            if packet.track_id() != self.track {
                continue;
            }
            let buffer = self.decoder.decode(&packet)?;
            let spec = *buffer.spec();
            ensure!(
                spec.rate == self.rate && spec.channels.count() != 0,
                "Audio format changes within the track"
            );
            if spec.channels != self.channel_mask {
                self.channel_mask = spec.channels;
                self.mix = stereo_weights(spec.channels);
            }
            if self.samples.as_ref().is_none_or(|samples| {
                samples.capacity() < buffer.capacity() * spec.channels.count()
            }) {
                self.samples = Some(SampleBuffer::new(buffer.capacity() as u64, spec));
            }
            self.samples.as_mut().unwrap().copy_interleaved_ref(buffer);
            self.offset = 0;
        }
        Ok(())
    }
}

fn stereo_weights(channels: Channels) -> Vec<Stereo> {
    use std::f32::consts::FRAC_1_SQRT_2 as S;
    if channels.count() == 1 {
        return vec![[1.0; 2]];
    }
    channels
        .iter()
        .map(|ch| match ch {
            Channels::FRONT_LEFT => [1.0, 0.0],
            Channels::FRONT_RIGHT => [0.0, 1.0],
            Channels::FRONT_CENTRE => [S, S],
            Channels::LFE1 | Channels::LFE2 => [0.0, 0.0],
            Channels::REAR_LEFT
            | Channels::FRONT_LEFT_CENTRE
            | Channels::SIDE_LEFT
            | Channels::TOP_FRONT_LEFT
            | Channels::TOP_REAR_LEFT
            | Channels::REAR_LEFT_CENTRE
            | Channels::FRONT_LEFT_WIDE
            | Channels::FRONT_LEFT_HIGH => [S, 0.0],
            Channels::REAR_RIGHT
            | Channels::FRONT_RIGHT_CENTRE
            | Channels::SIDE_RIGHT
            | Channels::TOP_FRONT_RIGHT
            | Channels::TOP_REAR_RIGHT
            | Channels::REAR_RIGHT_CENTRE
            | Channels::FRONT_RIGHT_WIDE
            | Channels::FRONT_RIGHT_HIGH => [0.0, S],
            _ => [0.5, 0.5],
        })
        .collect()
}

struct Converter {
    rate: u32,
    sinc: FftFixedIn<f32>,
    input: Vec<Vec<f32>>,
    output: Vec<Vec<f32>>,
    seen: u64,
    emitted: u64,
    delay: usize,
    ended: bool,
    flushes: usize,
}

impl Converter {
    fn new(rate: u32) -> Result<Self> {
        let sinc = FftFixedIn::new(rate as usize, RATE, BLOCK, 1, 2)?;
        Ok(Self {
            rate,
            input: sinc.input_buffer_allocate(true),
            output: sinc.output_buffer_allocate(true),
            delay: sinc.output_delay(),
            sinc,
            seen: 0,
            emitted: 0,
            ended: false,
            flushes: 0,
        })
    }

    fn convert(
        &mut self,
        block: &[Stereo],
        out: &mut Vec<Stereo>,
        cancel: &Cancel,
    ) -> Result<bool> {
        cancel.check()?;
        self.seen += block.len() as u64;
        self.ended |= block.len() < BLOCK;
        let expected = scale(self.seen, RATE as u64, self.rate.into());
        if self.ended && self.emitted >= expected {
            return Ok(true);
        }
        for ch in 0..2 {
            for (dst, frame) in self.input[ch].iter_mut().zip(block) {
                *dst = frame[ch];
            }
            self.input[ch][block.len()..].fill(0.0);
        }
        let (_, count) = self
            .sinc
            .process_into_buffer(&self.input, &mut self.output, None)?;
        let skipped = self.delay.min(count);
        self.delay -= skipped;
        let n = (count - skipped).min((expected - self.emitted).min(usize::MAX as u64) as usize);
        if block.is_empty() {
            self.flushes += 1;
            if self.flushes > 2 * (self.rate as usize).div_ceil(BLOCK) + 2 {
                bail!("Resampler could not flush to the exact output length");
            }
        }
        for i in skipped..skipped + n {
            out.push([self.output[0][i], self.output[1][i]]);
        }
        self.emitted += n as u64;
        Ok(self.ended && self.emitted == expected)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn aac_mp4_priming_is_removed_before_resampling() {
        // A 0.3-second, 48 kHz 997 Hz sine, encoded with FFmpeg's native AAC
        // encoder. Its edit list skips the 1024 priming samples.
        let path =
            Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/stem-aac-priming.m4a");
        let cancel = Cancel::default();
        let edit = bmff::edit(&path, 0, 48_000, &cancel).unwrap().unwrap();
        assert_eq!(edit.trim, 1024);
        let mut source = Source::open(&path, &cancel).unwrap();
        let mut frames = Vec::new();
        source.fill(&mut frames, RATE, &cancel).unwrap();
        assert_eq!(frames.len(), 13_230);
        let mean_power = frames[..480]
            .iter()
            .map(|frame| frame[0] * frame[0])
            .sum::<f32>()
            / 480.0;
        assert!(
            mean_power > 0.002,
            "the first audible frames were delayed: {mean_power}"
        );
        assert!(frames.iter().all(|frame| frame[0] == frame[1]));
    }

    #[test]
    fn resampler_has_no_accumulating_drift_and_preserves_stereo() {
        let cancel = Cancel::default();
        for rate in [8_000, 32_000, 48_000, 96_000, 192_000] {
            let mut converter = Converter::new(rate).unwrap();
            let total = BLOCK * 13 + 951;
            let at = BLOCK + 231;
            let mut input = vec![[0.0; 2]; total];
            input[at] = [0.75, -0.375];
            let mut output = Vec::new();
            for block in input.chunks(BLOCK) {
                converter.convert(block, &mut output, &cancel).unwrap();
            }
            while !converter.convert(&[], &mut output, &cancel).unwrap() {}
            assert_eq!(
                output.len() as u64,
                scale(total as u64, RATE as u64, rate.into())
            );
            let max = output
                .iter()
                .enumerate()
                .max_by(|(_, x), (_, y)| x[0].abs().total_cmp(&y[0].abs()))
                .unwrap()
                .0;
            assert!(
                max.abs_diff(scale(at as u64, RATE as u64, rate.into()) as usize) <= 1,
                "{rate}: {max}"
            );
            assert!(output
                .iter()
                .all(|frame| (frame[0] * -0.5 - frame[1]).abs() < 1e-7));
        }
    }
}
