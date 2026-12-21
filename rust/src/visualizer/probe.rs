use std::io::{Seek, SeekFrom};

use symphonia::{
    core::{
        io::{MediaSourceStream, ReadBytes, SeekBuffered},
        probe::Instantiate,
    },
    default::get_probe,
};

use super::MakeReader;

/// Validate the *probed* format, including after metadata or leading junk.
/// Symphonia 0.5 constructs a TimeBase before returning the codec parameters;
/// a zero WAV/AIFF rate there would abort the release player.
fn validate_chunks(input: &mut MediaSourceStream, wave: bool) -> Option<()> {
    let start = input.pos();
    input.ignore_bytes(12).ok()?;
    let mut valid = false;
    for _ in 0..4096 {
        let id = input.read_quad_bytes().ok()?;
        let len = if wave {
            input.read_u32()
        } else {
            input.read_be_u32()
        }
        .ok()?;
        let next = input.pos() + u64::from(len) + u64::from(len & 1);
        match (&id, wave) {
            (b"fmt ", true) => {
                if len < 16 || !matches!(input.read_u16().ok()?, 1 | 3 | 6 | 7 | 0xfffe) {
                    return None;
                }
                let channels = input.read_u16().ok()?;
                let rate = input.read_u32().ok()?;
                input.ignore_bytes(4).ok()?;
                let align = input.read_u16().ok()?;
                if !(1..=26).contains(&channels) || !(8000..=384000).contains(&rate) || align == 0 {
                    return None;
                }
                valid = true;
            }
            (b"COMM", false) => {
                if len < 18 || !(1..=26).contains(&input.read_be_u16().ok()?) {
                    return None;
                }
                input.ignore_bytes(6).ok()?;
                let exponent = input.read_be_u16().ok()?;
                let mantissa = input.read_be_u64().ok()?;
                if !(16395..=16401).contains(&exponent) || mantissa >> 63 == 0 {
                    return None;
                }
                valid = true;
            }
            (b"data", true) | (b"SSND", false) => {
                input.seek(SeekFrom::Start(start)).ok()?;
                return valid.then_some(());
            }
            _ => {}
        }
        input.seek(SeekFrom::Start(next)).ok()?;
    }
    None
}

pub(super) fn identify(input: &mut MediaSourceStream) -> Option<(MakeReader, [u8; 4])> {
    for _ in 0..16 {
        match get_probe().next(input).ok()? {
            Instantiate::Metadata(make) => {
                make(&Default::default()).read_all(input).ok()?;
            }
            Instantiate::Format(make) => {
                let tag = input.read_quad_bytes().ok()?;
                input.seek_buffered_rev(4);
                if matches!(&tag, b"RIFF" | b"FORM") {
                    validate_chunks(input, &tag == b"RIFF")?;
                }
                return Some((make, tag));
            }
        }
    }
    None
}
