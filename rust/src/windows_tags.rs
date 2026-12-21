use std::{
    collections::HashMap,
    ffi::{c_char, CStr},
    fs::File,
    io::{Read, Seek, SeekFrom},
    path::Path,
};

use anyhow::{ensure, Result};
use lofty::{
    config::{ParseOptions, ParsingMode, WriteOptions},
    file::AudioFile,
    flac::FlacFile,
    ogg::VorbisComments,
};
use sha2::{Digest, Sha256};

fn audio_digest(file: &mut File) -> Result<Vec<u8>> {
    file.rewind()?;
    let mut header = [0; 4];
    file.read_exact(&mut header)?;
    ensure!(&header == b"fLaC", "Expected a native FLAC stream");
    for _ in 0..4096 {
        file.read_exact(&mut header)?;
        let length = u32::from_be_bytes([0, header[1], header[2], header[3]]);
        file.seek(SeekFrom::Current(i64::from(length)))?;
        if header[0] & 128 != 0 {
            let position = file.stream_position()?;
            ensure!(position < file.metadata()?.len(), "FLAC has no audio frames");
            let mut hasher = Sha256::new();
            let mut buffer = [0; 65536];
            loop {
                let size = file.read(&mut buffer)?;
                if size == 0 {
                    return Ok(hasher.finalize().to_vec());
                }
                hasher.update(&buffer[..size]);
            }
        }
    }
    anyhow::bail!("Too many FLAC metadata blocks")
}

fn update(path: &Path, patch: &str) -> Result<()> {
    ensure!(patch.len() <= 16 * 1024, "Tag payload is too large");
    let changes: HashMap<String, String> = serde_json::from_str(patch)?;
    ensure!(!changes.is_empty() && changes.len() <= 5, "Invalid tag changes");
    for (key, value) in &changes {
        ensure!(matches!(key.as_str(), "TITLE" | "ARTIST" | "ALBUM" | "GENRE" | "DATE"), "Unsupported tag");
        ensure!(value.len() <= 2048 && !value.contains('\0'), "Invalid tag value");
    }
    let mut file = File::options().read(true).write(true).open(path)?;
    // Lofty's FLAC writer buffers a file. Cap memory before handing it data.
    ensure!(file.metadata()?.len() <= 256 * 1024 * 1024, "FLAC is too large to edit");
    let digest = audio_digest(&mut file)?;
    file.rewind()?;
    let mut flac = FlacFile::read_from(&mut file, ParseOptions::new()
        .read_properties(false).parsing_mode(ParsingMode::Strict))?;
    if flac.vorbis_comments().is_none() {
        flac.set_vorbis_comments(VorbisComments::default());
    }
    let tag = flac.vorbis_comments_mut().ok_or_else(|| anyhow::anyhow!("Missing FLAC tag"))?;
    for (key, value) in changes {
        if value.is_empty() {
            tag.remove(&key).for_each(drop);
        } else {
            tag.insert(key, value);
        }
    }
    file.rewind()?;
    flac.save_to(&mut file, WriteOptions::default())?;
    ensure!(audio_digest(&mut file)? == digest, "Audio frames changed during tag update");
    file.sync_all()?;
    Ok(())
}

/// Edits a private staged copy. The caller publishes it only on success.
#[no_mangle]
pub unsafe extern "C" fn bloomee_edit_staged_flac(path: *const c_char, patch: *const c_char) -> i32 {
    if path.is_null() || patch.is_null() {
        return -1;
    }
    let result = (|| -> Result<()> {
        let path = CStr::from_ptr(path).to_str()?;
        let patch = CStr::from_ptr(patch).to_str()?;
        update(Path::new(path), patch)
    })();
    match result {
        Ok(()) => 0,
        Err(error) => {
            tracing::debug!(%error, "Staged FLAC edit rejected");
            -1
        }
    }
}
