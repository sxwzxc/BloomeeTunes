//! On-demand fallback for players without the mpv output tap.
use std::{
    fs::File,
    io::{self, Read, Seek, SeekFrom},
    path::Path,
};

mod elementary;
mod probe;

use crate::utils::{audio::stereo_weights, bmff};
use bloomee_spectrum::{Analyzer, FRAME_BYTES};
use symphonia::{
    core::{
        audio::{Channels, SampleBuffer},
        errors::Error,
        formats::{FormatOptions, FormatReader, SeekMode, SeekTo},
        io::{MediaSource, MediaSourceStream, ReadBytes},
    },
    default::get_codecs,
};

type MakeReader = fn(MediaSourceStream, &FormatOptions) -> Result<Box<dyn FormatReader>, Error>;
const MAX_READ: u64 = 64 * 1024 * 1024;

const FRAMES: usize = 80;
const STEP_MS: u64 = 25;
// Warm up the codec (e.g. MP3 bit reservoir) before the FFT's history window.
const PREROLL_MS: u32 = 200;
const MAX_PACKET_FRAMES: u64 = 65_536;

// Bound reads during probing and container decoding without limiting file
// size. Raw MP3/ADTS seeks have a separate per-index-interval read budget.
struct Source {
    reader: io::Take<File>,
    len: u64,
}

impl Read for Source {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        self.reader.read(buf)
    }
}

impl Seek for Source {
    fn seek(&mut self, pos: SeekFrom) -> io::Result<u64> {
        self.reader.get_mut().seek(pos)
    }
}

impl MediaSource for Source {
    fn is_seekable(&self) -> bool {
        true
    }

    fn byte_len(&self) -> Option<u64> {
        Some(self.len)
    }
}

#[cfg(windows)]
fn local_drive(path: &Path) -> bool {
    use std::os::windows::fs::MetadataExt;
    use std::path::{Component, Prefix};

    const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x400;
    #[link(name = "kernel32")]
    extern "system" {
        fn GetDriveTypeW(root: *const u16) -> u32;
    }
    let Some(Component::Prefix(prefix)) = path.components().next() else {
        return false;
    };
    let (Prefix::Disk(letter) | Prefix::VerbatimDisk(letter)) = prefix.kind() else {
        return false; // UNC shares and device namespaces, including named pipes.
    };
    let root = [letter as u16, b':' as u16, b'\\' as u16, 0];
    // SAFETY: root is a live, nul-terminated wide drive path. Allow only
    // removable, fixed, optical and RAM drives (not mapped network drives).
    if !matches!(unsafe { GetDriveTypeW(root.as_ptr()) }, 2 | 3 | 5 | 6) {
        return false;
    }
    // A directory junction/symlink can redirect an apparently local path to
    // a share. Inspect each prefix before resolving the next component.
    let mut dir = std::path::PathBuf::new();
    path.components().all(|part| {
        dir.push(part);
        match part {
            Component::ParentDir => false,
            Component::Normal(_) => dir
                .symlink_metadata()
                .is_ok_and(|m| m.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT == 0),
            _ => true,
        }
    })
}

fn open(name: &str) -> Option<File> {
    let path = Path::new(name);
    if !path.is_absolute() || name.starts_with("//") {
        return None;
    }
    #[cfg(windows)]
    if name.matches(':').count() != 1 || !local_drive(path) {
        return None;
    }
    // Reject links and non-regular files *before* open, which can block on a FIFO.
    let meta = path.symlink_metadata().ok()?;
    if !meta.is_file() || meta.len() == 0 {
        return None;
    }
    let mut options = File::options();
    options.read(true);
    // Don't wait for a writer if a regular file was replaced with a FIFO
    // between the metadata check and open. Regular files ignore O_NONBLOCK.
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        #[cfg(any(target_os = "linux", target_os = "android"))]
        options.custom_flags(0x800);
        #[cfg(target_vendor = "apple")]
        options.custom_flags(0x4);
    }
    let file = options.open(path).ok()?;
    let meta = file.metadata().ok()?;
    if !meta.is_file() || meta.len() == 0 {
        return None;
    }
    Some(file)
}

pub(crate) fn window(path: &str, start_ms: u32) -> Option<Vec<u8>> {
    let file = open(path)?;
    let source = Source {
        len: file.metadata().ok()?.len(),
        reader: file.try_clone().ok()?.take(MAX_READ),
    };
    let mut input = MediaSourceStream::new(Box::new(source), Default::default());
    let (make, tag) = probe::identify(&mut input)?;
    let first = input.pos();
    let raw = tag[0] == 0xff;
    let movie = if &tag == b"ftyp" {
        let media = bmff::read(&mut input, || Ok(())).ok()??;
        // IsoMp4Reader expects the atom's four-byte size in its seekback buffer.
        input.seek(SeekFrom::Start(first.checked_sub(4)?)).ok()?;
        input.ignore_bytes(4).ok()?;
        Some(media)
    } else {
        None
    };
    let mut format = if raw {
        drop(input);
        elementary::reader(&file, first, make)?
    } else {
        let options = FormatOptions {
            enable_gapless: true,
            ..Default::default()
        };
        make(input, &options).ok()?
    };
    let track = format.tracks().iter().find(|t| {
        t.codec_params.sample_rate.is_some()
            && get_codecs().get_codec(t.codec_params.codec).is_some()
    })?;
    let track_id = track.id;
    let params = &track.codec_params;
    let origin = params.start_ts;
    let tb = params.time_base.filter(|t| t.numer != 0 && t.denom != 0)?;
    if params
        .max_frames_per_packet
        .is_some_and(|n| n == 0 || n > MAX_PACKET_FRAMES)
        || params.channels.is_some_and(|c| c.is_empty())
    {
        return None;
    }
    let rate = params.sample_rate?;
    let mut analyzer = Analyzer::new(rate)?;
    let mut decoder = get_codecs().make(params, &Default::default()).ok()?;
    let rate = u64::from(rate);
    let edit = if let Some(media) = movie {
        bmff::edit(&media, track_id, rate as u32)
            .ok()?
            .unwrap_or_default()
    } else if raw {
        let trim = u64::from(params.delay.unwrap_or(0));
        let padding = u64::from(params.padding.unwrap_or(0));
        bmff::Edit {
            lead: 0,
            trim,
            length: params.n_frames.map(|n| n.saturating_sub(trim + padding)),
        }
    } else {
        bmff::Edit::default()
    };
    // Derive each deadline independently: 25 ms is 1102.5 samples at 44.1 kHz.
    let target = |i: usize| (u64::from(start_ms) + i as u64 * STEP_MS) * rate / 1000;
    let mut bytes = Vec::with_capacity(FRAMES * FRAME_BYTES);
    analyzer.push(0.0, 0.0);
    while target(bytes.len() / FRAME_BYTES) < edit.lead {
        bytes.extend_from_slice(&analyzer.snapshot(0)?);
        if bytes.len() == FRAMES * FRAME_BYTES {
            return Some(bytes);
        }
    }
    let deadline = |i| target(i).saturating_sub(edit.lead).checked_add(edit.trim);
    let mut next = deadline(bytes.len() / FRAME_BYTES)?;
    let end = edit
        .length
        .map(|n| n.saturating_add(edit.trim))
        .unwrap_or(u64::MAX);
    if next >= end {
        return Some(bytes);
    }
    let seek = next.saturating_sub(u64::from(PREROLL_MS) * rate / 1000);
    let mut base = 0;
    if seek != 0 {
        if raw {
            // The first MPEG frame may contain an Info tag rather than PCM.
            let audio_start = first.checked_add(format.into_inner().pos())?;
            (format, base) = elementary::seek(&file, path, audio_start, make, rate as u32, seek)?;
        } else {
            let ticks = (seek as u128 * tb.denom as u128) / (rate as u128 * tb.numer as u128);
            let ts = origin.checked_add(u64::try_from(ticks).ok()?)?;
            format
                .seek(SeekMode::Accurate, SeekTo::TimeStamp { ts, track_id })
                .ok()?;
        }
    }
    let mut cursor = None;
    let mut buffer: Option<SampleBuffer<f32>> = None;
    let mut mask = Channels::empty();
    let mut weights = Vec::new();

    // Also bound empty packets and unrelated tracks.
    for _ in 0..4096 {
        let packet = match format.next_packet() {
            Ok(packet) => packet,
            Err(Error::IoError(e)) if e.kind() == io::ErrorKind::UnexpectedEof => break,
            Err(_) => return None,
        };
        if packet.track_id() != track_id {
            continue;
        }
        if packet.buf().is_empty() {
            break;
        }
        let audio = decoder.decode(&packet).ok()?;
        if audio.frames() == 0 {
            continue;
        }
        // Anchor on the first actual PCM after seeking, not the desired seek
        // point (packet alignment and decoder warm-up can move it either way).
        if cursor.is_none() {
            let ts = packet.ts().saturating_sub(origin);
            let frame = ts as u128 * tb.numer as u128 * rate as u128 / tb.denom as u128;
            let frame = base.checked_add(u64::try_from(frame).ok()?)?;
            if next.checked_sub(frame)? > rate + MAX_PACKET_FRAMES {
                return None; // Never decode from a distant seek point.
            }
            cursor = Some(frame);
        }
        let pos = cursor.as_mut()?;
        let spec = *audio.spec();
        let channels = spec.channels.count();
        if u64::from(spec.rate) != rate
            || channels == 0
            || audio.capacity() as u64 > MAX_PACKET_FRAMES
        {
            return None;
        }
        if channels > 2 && mask != spec.channels {
            mask = spec.channels;
            weights = stereo_weights(mask, 0.5);
        }
        let required = audio.capacity().checked_mul(channels)?;
        if buffer.as_ref().is_none_or(|b| b.capacity() < required) {
            buffer = Some(SampleBuffer::new(audio.capacity() as u64, spec));
        }
        let samples = buffer.as_mut()?;
        samples.copy_interleaved_ref(audio);
        for pcm in samples.samples().chunks_exact(channels) {
            if *pos == next {
                bytes.extend_from_slice(&analyzer.snapshot(0)?);
                if bytes.len() == FRAMES * FRAME_BYTES {
                    return Some(bytes);
                }
                next = deadline(bytes.len() / FRAME_BYTES)?;
                if next >= end {
                    return Some(bytes);
                }
            }
            if *pos >= edit.trim {
                match pcm {
                    &[mono] => analyzer.push(mono, mono),
                    &[left, right] => analyzer.push(left, right),
                    _ => {
                        let mut left = 0.0;
                        let mut right = 0.0;
                        for (&sample, &[l, r]) in pcm.iter().zip(&weights) {
                            left += sample * l;
                            right += sample * r;
                        }
                        analyzer.push(left, right);
                    }
                }
            }
            *pos += 1;
        }
    }
    Some(bytes)
}

#[cfg(test)]
mod tests {
    use super::*;
    use bloomee_spectrum::BANDS;
    use tempfile::{NamedTempFile, TempPath};

    const RATE: u32 = 44_100;

    fn file(data: &[u8]) -> TempPath {
        let path = NamedTempFile::new().unwrap().into_temp_path();
        std::fs::write(&path, data).unwrap();
        path
    }

    fn tone(i: u32) -> i16 {
        let hz = if i < RATE { 130.0 } else { 3137.0 };
        let phase = std::f64::consts::TAU * hz * f64::from(i) / f64::from(RATE);
        (phase.sin() * 24_000.0) as i16
    }

    fn wave(channels: u16) -> TempPath {
        let block = channels * 2;
        let bytes_per_second = RATE * u32::from(block);
        let len = bytes_per_second * 4;
        let mut wave = b"RIFF".to_vec();
        wave.extend((len + 36).to_le_bytes());
        wave.extend(b"WAVEfmt ");
        wave.extend(16_u32.to_le_bytes());
        wave.extend(1_u16.to_le_bytes());
        wave.extend(channels.to_le_bytes());
        wave.extend(RATE.to_le_bytes());
        wave.extend(bytes_per_second.to_le_bytes());
        wave.extend(block.to_le_bytes());
        wave.extend(16_u16.to_le_bytes());
        wave.extend(b"data");
        wave.extend(len.to_le_bytes());
        for i in 0..4 * RATE {
            let sample = tone(i);
            if channels == 6 {
                for v in [0, 0, sample, 0, 0, 0] {
                    wave.extend(v.to_le_bytes());
                }
            } else {
                wave.extend(sample.to_le_bytes());
                if channels == 2 {
                    wave.extend((-sample).to_le_bytes());
                }
            }
        }
        file(&wave)
    }

    fn read(path: &Path, start_ms: u32) -> Vec<u8> {
        window(path.to_str().unwrap(), start_ms).unwrap_or_default()
    }

    #[test]
    fn antiphase_stereo_survives_and_seek_matches_a_continuous_window() {
        let path = wave(2);
        let first = read(&path, 0);
        assert_eq!(first.len(), 80 * FRAME_BYTES);
        assert_eq!(&first[..BANDS], &[0; BANDS]);
        assert!(first[BANDS..FRAME_BYTES].iter().all(|&v| v == 128));
        let peak = |i: usize| {
            let frame = &first[i * FRAME_BYTES..(i + 1) * FRAME_BYTES];
            let bin = (0..BANDS).max_by_key(|&bin| frame[bin]).unwrap();
            assert!(frame[bin] > 210);
            assert!(frame[BANDS..].iter().any(|&v| v > 160));
            bin
        };
        assert!(peak(8) < peak(60));
        // The first spectrum after a seek includes the transition at 1 s.
        let seek = read(&path, 1025);
        assert_eq!(seek.len(), first.len());
        for (i, expected) in first.chunks_exact(FRAME_BYTES).skip(41).enumerate() {
            assert_eq!(&seek[i * FRAME_BYTES..(i + 1) * FRAME_BYTES], expected);
        }
    }

    #[test]
    fn mono_partial_window_tracks_exact_fractional_hops_and_stops_at_eof() {
        let path = wave(1);
        let bytes = read(&path, 3907);
        assert_eq!(bytes.len(), 4 * FRAME_BYTES);
        let mut reference = Analyzer::new(RATE).unwrap();
        for (i, frame) in bytes.chunks_exact(FRAME_BYTES).enumerate() {
            let end = (3907 + 25 * i as u32) * RATE / 1000;
            reference.reset();
            for at in end - RATE / 10..end {
                let sample = f32::from(tone(at)) / 32_768.0;
                reference.push(sample, sample);
            }
            assert_eq!(frame, &reference.snapshot(0).unwrap());
        }
        assert!(read(&path, 4000).is_empty());
        assert!(read(&path, u32::MAX).is_empty());
    }

    #[test]
    fn mp3_delay_and_padding_are_trimmed_once_even_after_seeking() {
        // Silent 128 kb/s Layer III packets; the Info tag declares 24 frames,
        // minus 576 samples of encoder delay and 1728 samples of padding.
        let mut packet = [0; 417];
        packet[..4].copy_from_slice(&[0xff, 0xfb, 0x90, 0]);
        let mut info = packet.to_vec();
        info[36..40].copy_from_slice(b"Info");
        info[40..44].copy_from_slice(&1_u32.to_be_bytes());
        info[44..48].copy_from_slice(&24_u32.to_be_bytes());
        info[48..52].copy_from_slice(b"Lavf");
        info[69..72].copy_from_slice(&[0x24, 0x06, 0xc0]);
        info.extend(packet.repeat(24));
        let path = file(&info);
        // 22 * 1152 / 44100 = 574.69 ms of playable audio.
        assert_eq!(read(&path, 0).len(), 23 * FRAME_BYTES);
        assert_eq!(read(&path, 500).len(), 3 * FRAME_BYTES);
    }

    #[test]
    fn center_channel_survives_and_inconsistent_wave_headers_are_rejected() {
        let path = wave(6);
        let bytes = read(&path, 250);
        assert!(bytes[..BANDS].iter().any(|&v| v > 210));
        let original = std::fs::read(&path).unwrap();
        for range in [22..24, 24..28, 32..34] {
            let mut invalid = original.clone();
            invalid[range].fill(0);
            assert!(read(&file(&invalid), 0).is_empty());
            let mut wrapped = b"prefix".to_vec();
            wrapped.extend(invalid);
            assert!(read(&file(&wrapped), 0).is_empty());
        }
    }

    #[test]
    fn mp4_uses_presentation_time_instead_of_decoded_packet_count() {
        let path =
            Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/stem-aac-priming.m4a");
        let all = read(&path, 0);
        assert_eq!(all.len(), 12 * FRAME_BYTES);
        assert_eq!(read(&path, 300).len(), 0);
        let seek = read(&path, 250);
        assert_eq!(seek.len(), 2 * FRAME_BYTES);
        for (a, b) in seek.iter().zip(&all[10 * FRAME_BYTES..]) {
            assert!(a.abs_diff(*b) <= 1);
        }
    }

    #[test]
    fn untagged_variable_rate_mp3_uses_actual_frames_and_sparse_seeks() {
        let mut high = [0; 1044];
        high[..4].copy_from_slice(&[0xff, 0xfb, 0xe0, 0]);
        let mut low = [0; 417];
        low[..4].copy_from_slice(&[0xff, 0xfb, 0x90, 0]);
        let mut data = high.repeat(40);
        data.extend(low.repeat(4960));
        let path = file(&data);
        // 5000 Layer III packets play for 130.61s. The first packets would
        // estimate only 53s; both requests must cross the 120s index point.
        let a = read(&path, 129_500);
        assert_eq!(a.len(), 45 * FRAME_BYTES);
        assert_eq!(read(&path, 130_000), a[20 * FRAME_BYTES..]);
        assert!(read(&path, 130_625).is_empty());
    }

    #[test]
    fn rejects_non_file_sources_and_invalid_audio() {
        for path in [
            "",
            "a.mp3",
            "https://example.invalid/a.mp3",
            "file:///a.mp3",
            r"\\.\pipe\audio",
            "/dev/null",
        ] {
            assert!(open(path).is_none());
        }
        let path = file(b"not an audio file");
        assert!(read(&path, 0).is_empty());
        assert!(open(path.parent().unwrap().to_str().unwrap()).is_none());
    }
}
