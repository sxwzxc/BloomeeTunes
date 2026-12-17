use std::{
    fs::File,
    io::{Read, Seek, SeekFrom},
    path::Path,
};

use anyhow::{ensure, Context, Result};
use mp4parse::SampleEntry;

use super::Cancel;

pub(super) struct Edit {
    pub(super) lead: u64,
    pub(super) trim: u64,
    pub(super) length: Option<u64>,
}

pub(super) fn scale(frames: u64, factor: u64, divisor: u64) -> u64 {
    // u128 keeps the timeline integral and avoids per-block rounding drift.
    ((frames as u128 * factor as u128 + divisor as u128 / 2) / divisor as u128)
        .min(u64::MAX as u128) as u64
}

/// Symphonia 0.5 reads the MP4 sample table but does not apply the edit list.
/// Find just the moov box by seeking, then let mp4parse read the edit metadata.
pub(super) fn edit(path: &Path, track: u32, rate: u32, cancel: &Cancel) -> Result<Option<Edit>> {
    let mut file = File::open(path)?;
    let size = file.metadata()?.len();
    if size < 8 {
        return Ok(None);
    }
    let mut header = [0; 8];
    file.read_exact(&mut header)?;
    if !matches!(
        &header[4..8],
        b"ftyp" | b"free" | b"skip" | b"wide" | b"moov" | b"mdat" | b"uuid"
    ) {
        return Ok(None);
    }
    let mut offset = 0;
    while size - offset >= 8 {
        cancel.check()?;
        file.seek(SeekFrom::Start(offset))?;
        file.read_exact(&mut header)?;
        let box_size = match u32::from_be_bytes(header[..4].try_into()?) {
            0 => size - offset,
            1 => {
                let mut extended = [0; 8];
                file.read_exact(&mut extended)?;
                let extended = u64::from_be_bytes(extended);
                ensure!(extended >= 16, "Invalid MP4 extended box length");
                extended
            }
            length => length as u64,
        };
        ensure!(
            (8..=size - offset).contains(&box_size),
            "Invalid MP4 box length"
        );
        if &header[4..8] == b"moov" {
            ensure!(box_size <= 64 * 1024 * 1024, "MP4 metadata is too large");
            file.seek(SeekFrom::Start(offset))?;
            let media =
                mp4parse::read_mp4(&mut file.take(box_size)).context("Reading MP4 edits")?;
            let track = media
                .tracks
                .get(track as usize)
                .context("Missing MP4 audio track")?;
            ensure!(
                !track.stsd.as_ref().is_some_and(|stsd| {
                    stsd.descriptions.iter().any(|entry| {
                matches!(entry, SampleEntry::Audio(audio) if !audio.protection_info.is_empty())
            })
                }),
                "Protected audio cannot be separated"
            );
            let Some(track_scale) = track.timescale.filter(|t| t.0 > 0) else {
                return Ok(None);
            };
            let movie_scale = media.timescale.filter(|t| t.0 > 0).map(|t| t.0);
            let lead = track
                .empty_duration
                .zip(movie_scale)
                .map_or(0, |(t, div)| scale(t.0, rate.into(), div));
            let trim = track
                .media_time
                .map_or(0, |t| scale(t.0, rate.into(), track_scale.0));
            let length = track
                .edited_duration
                .zip(movie_scale)
                .map(|(t, div)| scale(t.0, rate.into(), div))
                .or_else(|| {
                    track
                        .duration
                        .map(|t| scale(t.0, rate.into(), track_scale.0).saturating_sub(trim))
                })
                .filter(|length| *length > 0);
            return Ok(Some(Edit { lead, trim, length }));
        }
        offset += box_size;
    }
    Ok(None)
}
