use std::{
    fs::{File, OpenOptions},
    io::{BufWriter, ErrorKind, Seek, Write},
    path::Path,
};

use anyhow::{ensure, Context as _, Result};
use flacenc::{
    bitsink::ByteSink,
    component::{BitRepr, Stream},
    config::Encoder,
    encode_fixed_size_frame,
    error::{Verified, Verify},
    source::{Context, Fill, FrameBuf},
};
use symphonia::{
    core::{
        codecs::{DecoderOptions, CODEC_TYPE_FLAC},
        errors::Error,
        formats::FormatOptions,
        io::MediaSourceStream,
        meta::MetadataOptions,
        probe::Hint,
    },
    default::{get_codecs, get_probe},
};

use super::{Cancel, RATE};

pub(super) const BLOCK: usize = 4096;

pub(super) struct Flac {
    file: BufWriter<File>,
    cfg: Verified<Encoder>,
    info: Stream,
    frame: FrameBuf,
    md5: Context,
    bytes: ByteSink,
}

impl Flac {
    pub(super) fn create(path: &Path) -> Result<Self> {
        let file = OpenOptions::new().write(true).create_new(true).open(path)?;
        let mut this = Self {
            file: BufWriter::with_capacity(256 * 1024, file),
            cfg: Encoder::default().into_verified().map_err(|(_, err)| err)?,
            info: Stream::new(RATE, 2, 16)?,
            frame: FrameBuf::with_size(2, BLOCK)?,
            md5: Context::new(16, 2),
            bytes: ByteSink::new(),
        };
        this.info.stream_info_mut().set_block_sizes(BLOCK, BLOCK)?;
        this.header()?;
        Ok(this)
    }

    fn header(&mut self) -> Result<()> {
        self.bytes.clear();
        self.info.write(&mut self.bytes)?;
        self.file.write_all(self.bytes.as_slice())?;
        Ok(())
    }

    pub(super) fn append(&mut self, stereo: &[i32]) -> Result<()> {
        self.frame
            .fill_interleaved(stereo)
            .map_err(|e| anyhow::anyhow!(e.to_string()))?;
        self.md5
            .fill_interleaved(stereo)
            .map_err(|e| anyhow::anyhow!(e.to_string()))?;
        let frame = encode_fixed_size_frame(
            &self.cfg,
            &self.frame,
            self.md5
                .current_frame_number()
                .context("Empty FLAC frame")?,
            self.info.stream_info(),
        )
        .map_err(|e| anyhow::anyhow!(e.to_string()))?;
        self.info.stream_info_mut().update_frame_info(&frame);
        self.bytes.clear();
        frame.write(&mut self.bytes)?;
        self.file.write_all(self.bytes.as_slice())?;
        Ok(())
    }

    pub(super) fn finish(mut self) -> Result<()> {
        let info = self.info.stream_info_mut();
        info.set_block_sizes(BLOCK, BLOCK)?; // A short final frame is legal.
        info.set_md5_digest(&self.md5.md5_digest());
        self.file.rewind()?;
        self.header()?;
        self.file.flush()?;
        self.file.get_ref().sync_all()?;
        Ok(())
    }
}

/// Verify the entire encoded stream via its independent decoder and PCM MD5.
pub(super) fn verify(
    path: &Path,
    frames: u64,
    cancel: &Cancel,
    mut progress: impl FnMut(u64),
) -> Result<()> {
    let source = MediaSourceStream::new(Box::new(File::open(path)?), Default::default());
    let mut format = get_probe()
        .format(
            &Hint::new(),
            source,
            &FormatOptions::default(),
            &MetadataOptions::default(),
        )?
        .format;
    let track = format.default_track().context("FLAC stream missing")?;
    let params = &track.codec_params;
    ensure!(
        params.codec == CODEC_TYPE_FLAC
            && params.sample_rate == Some(RATE as u32)
            && params.channels.is_some_and(|ch| ch.count() == 2)
            && params.n_frames == Some(frames)
            && params.bits_per_sample == Some(16),
        "Invalid FLAC stream metadata"
    );
    let track_id = track.id;
    let mut decoder = get_codecs().make(params, &DecoderOptions { verify: true })?;
    let mut decoded = 0;
    loop {
        cancel.check()?;
        match format.next_packet() {
            Ok(packet) if packet.track_id() == track_id => {
                decoded += decoder.decode(&packet)?.frames() as u64;
                progress(decoded);
            }
            Ok(_) => (),
            Err(Error::IoError(e)) if e.kind() == ErrorKind::UnexpectedEof => break,
            Err(e) => return Err(e.into()),
        }
    }
    ensure!(
        decoded == frames && decoder.finalize().verify_ok == Some(true),
        "FLAC PCM integrity check failed"
    );
    Ok(())
}
