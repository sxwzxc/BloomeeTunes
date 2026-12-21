//! An AVAssetReader supplies timestamped, interleaved Float32 buffers. A window
//! and all its borrowed buffers are confined to one reader operation in Swift.
use bloomee_spectrum::{Analyzer, FRAME_BYTES};
use std::ptr;

const FRAMES: usize = 80;
const STEP_MS: i64 = 25;

struct Window {
    analyzer: Analyzer,
    rate: i64,
    start_ms: i64,
    cursor: i64,
    next: i64,
    bytes: Vec<u8>,
}

impl Window {
    fn new(rate: u32, start_ms: u32) -> Option<Self> {
        let mut analyzer = Analyzer::new(rate)?;
        analyzer.push(0., 0.); // A snapshot at t=0 has no preceding audio.
        let rate = i64::from(rate);
        let start_ms = i64::from(start_ms);
        Some(Self {
            analyzer,
            rate,
            start_ms,
            cursor: (start_ms - 100).max(0) * rate / 1000,
            next: start_ms * rate / 1000,
            bytes: Vec::with_capacity(FRAMES * FRAME_BYTES),
        })
    }

    fn push(&mut self, pts: i64, samples: &[f32], channels: usize) -> bool {
        if !(1..=32).contains(&channels)
            || samples.len() % channels != 0
            || pts >= (self.start_ms + FRAMES as i64 * STEP_MS) * self.rate / 1000
        {
            return false;
        }
        // PTS is in absolute PCM frames. Discard overlap/codec priming and pad
        // timeline gaps without moving later samples to an earlier deadline.
        let end = pts + (samples.len() / channels) as i64;
        while self.cursor < end && self.bytes.len() < FRAMES * FRAME_BYTES {
            if self.cursor == self.next {
                let Some(frame) = self.analyzer.snapshot(0) else {
                    return false;
                };
                self.bytes.extend_from_slice(&frame);
                // Recompute rather than accumulate: 25 ms = 1102.5 frames at 44.1 kHz.
                let index = (self.bytes.len() / FRAME_BYTES) as i64;
                self.next = (self.start_ms + index * STEP_MS) * self.rate / 1000;
            }
            if self.cursor < pts {
                self.analyzer.push(0., 0.);
            } else {
                let i = (self.cursor - pts) as usize * channels;
                let frame = &samples[i..i + channels];
                let mut left = frame[0];
                let mut right = frame[usize::from(channels > 1)];
                // The reader requests a stereo mix. If a provider preserves
                // the original channel count, don't discard center or LFE.
                for &value in frame.iter().skip(2) {
                    left += value * 0.5;
                    right += value * 0.5;
                }
                self.analyzer.push(left, right);
            }
            self.cursor += 1;
        }
        true
    }
}

#[no_mangle]
extern "C" fn bv_ios_window_new(rate: u32, start_ms: u32) -> *mut Window {
    Window::new(rate, start_ms)
        .map(|window| Box::into_raw(Box::new(window)))
        .unwrap_or(ptr::null_mut())
}

#[no_mangle]
unsafe extern "C" fn bv_ios_window_push(
    window: *mut Window,
    pts: i64,
    samples: *const f32,
    len: usize,
    channels: u32,
) -> bool {
    let Some(window) = window.as_mut() else {
        return false;
    };
    if samples.is_null() || len == 0 || len > 1024 * 1024 {
        return false;
    }
    window.push(
        pts,
        std::slice::from_raw_parts(samples, len),
        channels as usize,
    )
}

#[no_mangle]
unsafe extern "C" fn bv_ios_window_bytes(window: *const Window, len: *mut usize) -> *const u8 {
    let Some((window, len)) = window.as_ref().zip(len.as_mut()) else {
        return ptr::null();
    };
    *len = window.bytes.len();
    window.bytes.as_ptr()
}

#[no_mangle]
unsafe extern "C" fn bv_ios_window_free(window: *mut Window) {
    if !window.is_null() {
        drop(Box::from_raw(window));
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use bloomee_spectrum::BANDS;

    #[test]
    fn absolute_deadlines_survive_packet_boundaries_and_seeks() {
        let mut full = Window::new(44_100, 0).unwrap();
        let mut reference = Analyzer::new(44_100).unwrap();
        reference.push(0., 0.);
        let mut samples = Vec::new();
        for i in 0..88_200 {
            let x = (i as f32 * 0.1).sin();
            reference.push(x, -x);
            samples.extend([x, -x]);
        }
        for (i, chunk) in samples.chunks(2048).enumerate() {
            assert!(full.push((i * 1024) as i64, chunk, 2));
        }
        assert_eq!(full.bytes.len(), 80 * FRAME_BYTES);
        for (i, frame) in full.bytes.chunks_exact(FRAME_BYTES).enumerate() {
            let delay = 88_200 - i * 44_100 / 40;
            assert_eq!(frame, reference.snapshot(delay).unwrap());
        }
        let mut seek = Window::new(44_100, 1025).unwrap();
        assert!(seek.push(40_000, &samples[80_000..], 2));
        assert_eq!(seek.bytes, full.bytes[41 * FRAME_BYTES..]);
    }

    #[test]
    fn overlapping_buffers_are_trimmed_and_pts_gaps_are_silent() {
        let mut window = Window::new(8000, 200).unwrap();
        assert!(window.push(750, &[0.5; 1000], 1));
        assert!(window.push(1600, &[0.7; 400], 1));
        assert!(window.push(2800, &[1.; 16], 1));
        let mut expected = Window::new(8000, 200).unwrap();
        assert!(expected.push(800, &[0.5; 950], 1));
        assert!(expected.push(1750, &[0.7; 250], 1));
        assert!(expected.push(2000, &[0.; 801], 1));
        assert_eq!(window.bytes, expected.bytes);
        assert_eq!(window.bytes.len(), 7 * FRAME_BYTES);
        let last = &window.bytes[6 * FRAME_BYTES..];
        assert_eq!(&last[..BANDS], &[0; BANDS]);
        assert!(last[BANDS..].iter().all(|&x| x == 128));
    }

    #[test]
    fn six_channel_center_passage_is_not_silence() {
        let mut window = Window::new(48_000, 0).unwrap();
        let samples: Vec<_> = (0..6000)
            .flat_map(|i| [0., 0., (i as f32 * 0.1).sin(), 0., 0., 0.])
            .collect();
        assert!(window.push(0, &samples, 6));
        assert!(window.bytes[4 * FRAME_BYTES..][..BANDS]
            .iter()
            .any(|&v| v > 190));
    }

    #[test]
    fn bridge_rejects_bad_buffers_and_returns_whole_frames() {
        assert!(bv_ios_window_new(0, 0).is_null());
        let window = bv_ios_window_new(8000, 0);
        let samples = [0.25; 201];
        let pcm = samples.as_ptr();
        let mut len = 0;
        unsafe {
            assert!(!bv_ios_window_push(window, 0, ptr::null(), 201, 1));
            assert!(!bv_ios_window_push(window, 0, pcm, 201, 2));
            assert!(!bv_ios_window_push(window, i64::MAX, pcm, 201, 1));
            assert!(bv_ios_window_push(window, 0, pcm, 201, 1));
            assert!(!bv_ios_window_bytes(window, &mut len).is_null());
            assert_eq!(len, 2 * FRAME_BYTES);
            bv_ios_window_free(window);
        }
    }
}
