use flutter_rust_bridge::frb;
use lofty::config::ParseOptions;
use lofty::file::AudioFile;
use lofty::picture::PictureType;
use lofty::prelude::{Accessor, TaggedFileExt};
use lofty::probe::Probe;
use lofty::tag::ItemKey;
use sha2::{Digest, Sha256};
use std::fs;
use std::path::Path;

const AUDIO_EXTENSIONS: &[&str] = &[
    "mp3", "flac", "m4a", "ogg", "opus", "wav", "aac", "aiff", "wv", "ape", "mpc", "oga", "spx",
    "wma", "webm",
];

#[frb]
pub fn read_embedded_lyrics(file_path: String) -> Result<Option<String>, String> {
    let tagged_file = Probe::open(&file_path)
        .and_then(|probe| probe.guess_file_type().map_err(Into::into))
        .and_then(|probe| {
            probe
                .options(ParseOptions::new().read_properties(false).read_cover_art(false))
                .read()
        })
        .map_err(|error| format!("Cannot read audio lyrics: {error}"))?;

    let lyrics = tagged_file
        .primary_tag()
        .into_iter()
        .chain(tagged_file.tags())
        .flat_map(|tag| tag.get_strings(&ItemKey::Lyrics))
        .find(|text| !text.trim().is_empty())
        .map(str::to_owned);
    Ok(lyrics)
}

#[frb]
pub struct LocalTrackMeta {
    pub file_path: String,
    pub title: Option<String>,
    pub artists: Vec<String>,
    pub album: Option<String>,
    pub album_artist: Option<String>,
    pub year: Option<u32>,
    pub genre: Option<String>,
    pub duration_ms: Option<u64>,
    pub cover_art_path: Option<String>,
    pub file_size: u64,
}

#[frb]
pub fn read_audio_metadata(
    file_path: String,
    cover_cache_dir: String,
) -> Result<LocalTrackMeta, String> {
    let tagged_file = Probe::open(&file_path)
        .map_err(|e| format!("Cannot open '{}': {}", file_path, e))?
        .options(ParseOptions::new())
        .guess_file_type()
        .map_err(|e| format!("Cannot detect format for '{}': {}", file_path, e))?
        .read()
        .map_err(|e| format!("Cannot read tags for '{}': {}", file_path, e))?;

    let properties = tagged_file.properties();
    let duration_ms = properties.duration().as_millis() as u64;

    let tag = tagged_file.primary_tag().or_else(|| tagged_file.first_tag());

    let (title, artists, album, album_artist, year, genre) = if let Some(t) = tag {
        let artist_list: Vec<String> = t
            .get_strings(&ItemKey::TrackArtist)
            .map(|s| s.to_string())
            .collect();
        let artist_list = if artist_list.is_empty() {
            t.artist()
                .map(|a| vec![a.to_string()])
                .unwrap_or_default()
        } else {
            artist_list
        };

        (
            t.title().map(|s| s.to_string()),
            artist_list,
            t.album().map(|s| s.to_string()),
            t.get_string(&ItemKey::AlbumArtist)
                .map(|s| s.to_string()),
            t.year(),
            t.genre().map(|s| s.to_string()),
        )
    } else {
        (None, vec![], None, None, None, None)
    };

    let cover_art_path = extract_cover_art(tag, &cover_cache_dir, &file_path);

    let file_size = fs::metadata(&file_path).map(|m| m.len()).unwrap_or(0);

    let title = title.or_else(|| {
        Path::new(&file_path)
            .file_stem()
            .map(|s| s.to_string_lossy().to_string())
    });

    Ok(LocalTrackMeta {
        file_path,
        title,
        artists,
        album,
        album_artist,
        year,
        genre,
        duration_ms: if duration_ms > 0 {
            Some(duration_ms)
        } else {
            None
        },
        cover_art_path,
        file_size,
    })
}

#[frb]
pub fn scan_audio_files(
    directories: Vec<String>,
    cover_cache_dir: String,
) -> Vec<LocalTrackMeta> {
    let mut results = Vec::new();

    // Files can be preselected by the caller so excluded folders are never walked.
    for input in &directories {
        let path = Path::new(input);
        if path.is_dir() {
            walk_directory(path, &cover_cache_dir, &mut results);
        } else {
            read_audio_entry(path, &cover_cache_dir, &mut results);
        }
    }

    results
}

fn walk_directory(dir: &Path, cover_cache_dir: &str, results: &mut Vec<LocalTrackMeta>) {
    let entries = match fs::read_dir(dir) {
        Ok(e) => e,
        Err(_) => return,
    };

    for entry in entries.flatten() {
        let path = entry.path();
        // Avoid following directory links back into already visited trees.
        if entry.file_type().map(|ty| ty.is_dir()).unwrap_or(false) {
            walk_directory(&path, cover_cache_dir, results);
        } else {
            read_audio_entry(&path, cover_cache_dir, results);
        }
    }
}

fn read_audio_entry(path: &Path, cover_cache_dir: &str, results: &mut Vec<LocalTrackMeta>) {
    if is_audio_file(path) && path.is_file() {
        if let Ok(meta) = read_audio_metadata(
            path.to_string_lossy().into_owned(),
            cover_cache_dir.to_owned(),
        ) {
            results.push(meta);
        }
    }
}

fn is_audio_file(path: &Path) -> bool {
    path.extension()
        .and_then(|ext| ext.to_str())
        .map(|ext| AUDIO_EXTENSIONS.contains(&ext.to_ascii_lowercase().as_str()))
        .unwrap_or(false)
}

#[cfg(test)]
mod tests {
    use super::*;
    use lofty::config::WriteOptions;
    use lofty::prelude::TagExt;
    use lofty::tag::{Tag, TagType};

    #[test]
    fn reads_mp3_embedded_lyrics_and_accepts_an_untagged_track() {
        let path = std::env::temp_dir().join(format!("lyrics-{:016x}.mp3", rand::random::<u64>()));
        let mut frame = [0; 417];
        frame[..4].copy_from_slice(&[0xff, 0xfb, 0x90, 0xc4]);
        fs::write(&path, frame.repeat(4)).unwrap();
        let name = path.to_string_lossy().into_owned();
        let untagged = read_embedded_lyrics(name.clone());

        let mut tag = Tag::new(TagType::Id3v2);
        tag.insert_text(ItemKey::Lyrics, "[00:02.30]First line".to_owned());
        let written = tag.save_to_path(&path, WriteOptions::default());
        let embedded = read_embedded_lyrics(name);
        fs::remove_file(&path).unwrap();

        assert_eq!(untagged.unwrap(), None);
        written.unwrap();
        assert_eq!(embedded.unwrap().as_deref(), Some("[00:02.30]First line"));
    }
}

fn extract_cover_art(
    tag: Option<&lofty::tag::Tag>,
    cover_cache_dir: &str,
    _file_path: &str,
) -> Option<String> {
    let tag = tag?;

    let picture = tag
        .pictures()
        .iter()
        .find(|p| p.pic_type() == PictureType::CoverFront)
        .or_else(|| tag.pictures().first())?;

    let data = picture.data();
    if data.is_empty() {
        return None;
    }

    // SHA-256 of the raw bytes → stable cache key regardless of resize.
    let mut hasher = Sha256::new();
    hasher.update(data);
    let hash = format!("{:x}", hasher.finalize());

    // Always save as JPEG after resize so the extension is deterministic.
    let dest = Path::new(cover_cache_dir).join(format!("{}.jpg", hash));
    if dest.exists() {
        return Some(dest.to_string_lossy().to_string());
    }

    if let Err(_) = fs::create_dir_all(cover_cache_dir) {
        return None;
    }

    // Decode → resize to 512 × 512 max (preserves aspect ratio) → encode JPEG.
    match image::load_from_memory(data) {
        Ok(img) => {
            let resized = img.thumbnail(512, 512);
            let mut buf = Vec::new();
            if resized
                .write_to(
                    &mut std::io::Cursor::new(&mut buf),
                    image::ImageFormat::Jpeg,
                )
                .is_ok()
            {
                if fs::write(&dest, &buf).is_ok() {
                    return Some(dest.to_string_lossy().to_string());
                }
            }
            // Fallback: write the raw bytes if resize/encode failed.
            if fs::write(&dest, data).is_ok() {
                return Some(dest.to_string_lossy().to_string());
            }
        }
        Err(_) => {
            // Unsupported image format: store raw bytes as-is.
            if fs::write(&dest, data).is_ok() {
                return Some(dest.to_string_lossy().to_string());
            }
        }
    }

    None
}
