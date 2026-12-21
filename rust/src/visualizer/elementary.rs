//! Raw MP3 and ADTS have no container seek table. Keep sparse byte offsets, not
//! file handles or decoded audio, for the current pair of decks and handoffs.
use std::{
    collections::VecDeque,
    fs::File,
    io::{Read, Seek, SeekFrom},
    sync::Mutex,
    time::SystemTime,
};

use symphonia::core::{
    formats::{FormatReader, SeekMode, SeekTo},
    io::{MediaSourceStream, ReadBytes, ReadOnlySource},
};

use super::{MakeReader, MAX_READ};

#[derive(Clone, PartialEq)]
struct Key {
    path: String,
    len: u64,
    modified: SystemTime,
}

#[derive(Clone, Copy, Default)]
struct Anchor {
    sample: u64,
    byte: u64,
}

struct Index {
    key: Key,
    points: Vec<Anchor>,
}

static INDEXES: Mutex<VecDeque<Index>> = Mutex::new(VecDeque::new());

pub(super) fn reader(file: &File, offset: u64, make: MakeReader) -> Option<Box<dyn FormatReader>> {
    let mut input = file.try_clone().ok()?;
    input.seek(SeekFrom::Start(offset)).ok()?;
    // Without a byte length Symphonia won't estimate VBR duration from the
    // first packets. Only a real Xing/Info/VBRI tag can declare an endpoint.
    let source = ReadOnlySource::new(input.take(MAX_READ));
    let stream = MediaSourceStream::new(Box::new(source), Default::default());
    make(stream, &Default::default()).ok()
}

pub(super) fn seek(
    file: &File,
    path: &str,
    first: u64,
    make: MakeReader,
    rate: u32,
    target: u64,
) -> Option<(Box<dyn FormatReader>, u64)> {
    let meta = file.metadata().ok()?;
    let key = Key {
        path: path.to_owned(),
        len: meta.len(),
        modified: meta.modified().ok()?,
    };
    let mut anchor = INDEXES
        .lock()
        .ok()?
        .iter()
        .find(|entry| entry.key == key)
        .and_then(|index| index.points.iter().rev().find(|p| p.sample <= target))
        .copied()
        .unwrap_or(Anchor {
            sample: 0,
            byte: first,
        });
    let interval = u64::from(rate) * 60;
    // At most eight hours of cold scanning in a single request. Accurate
    // forward seeks use the demuxer's own frame parser, including VBR and
    // reference frames. Only the last partial minute needs rescanning.
    for _ in 0..=480 {
        let mut format = reader(file, anchor.byte, make)?;
        let remaining = target - anchor.sample;
        let ts = remaining.min(interval);
        if ts == 0 {
            return Some((format, anchor.sample));
        }
        let hit = format
            .seek(SeekMode::Accurate, SeekTo::TimeStamp { ts, track_id: 0 })
            .ok()?;
        if remaining <= interval {
            return Some((format, anchor.sample));
        }
        if hit.actual_ts == 0 || hit.actual_ts > ts {
            return None;
        }
        anchor.sample += hit.actual_ts;
        anchor.byte = anchor.byte.checked_add(format.into_inner().pos())?;
        if anchor.byte >= key.len {
            return None;
        }
        let mut indexes = INDEXES.lock().ok()?;
        let mut entry = indexes
            .iter()
            .position(|entry| entry.key == key)
            .and_then(|i| indexes.remove(i))
            .unwrap_or_else(|| Index {
                key: key.clone(),
                points: Vec::new(),
            });
        if entry.points.len() < 1024 && entry.points.last().is_none_or(|p| p.sample < anchor.sample)
        {
            entry.points.push(anchor);
        }
        indexes.push_front(entry);
        indexes.truncate(4);
    }
    None
}
