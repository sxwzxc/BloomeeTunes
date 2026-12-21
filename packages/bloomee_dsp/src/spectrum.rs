//! A tap belongs to the output chain, not the optional DSP filter. mpv
//! serializes access in its player core; the audio device never calls us.
use bloomee_spectrum::{Analyzer, FRAME_BYTES};
use std::{mem, ptr, slice};

#[no_mangle]
pub extern "C" fn bloomee_spectrum_create(sample_rate: u32) -> *mut Analyzer {
    Analyzer::new(sample_rate).map_or(ptr::null_mut(), |tap| Box::into_raw(Box::new(tap)))
}

#[no_mangle]
pub unsafe extern "C" fn bloomee_spectrum_destroy(tap: *mut Analyzer) {
    if !tap.is_null() {
        drop(Box::from_raw(tap));
    }
}

#[no_mangle]
pub unsafe extern "C" fn bloomee_spectrum_reset(tap: *mut Analyzer) {
    if let Some(tap) = tap.as_mut() {
        tap.reset();
    }
}

#[no_mangle]
pub unsafe extern "C" fn bloomee_spectrum_push(tap: *mut Analyzer, pcm: *const f32, frames: usize) {
    let Some(tap) = tap.as_mut() else { return };
    if pcm.is_null()
        || !pcm.is_aligned()
        || frames > isize::MAX as usize / mem::size_of::<[f32; 2]>()
    {
        return;
    }
    for &[left, right] in slice::from_raw_parts(pcm.cast::<[f32; 2]>(), frames) {
        tap.push(left, right);
    }
}

#[no_mangle]
pub unsafe extern "C" fn bloomee_spectrum_snapshot(
    tap: *mut Analyzer,
    delay_frames: usize,
    out: *mut u8,
    capacity: usize,
) -> i32 {
    let Some(tap) = tap.as_mut() else { return 0 };
    if out.is_null() || capacity < FRAME_BYTES {
        return 0;
    }
    let Some(bytes) = tap.snapshot(delay_frames) else {
        return 0;
    };
    out.copy_from_nonoverlapping(bytes.as_ptr(), FRAME_BYTES);
    1
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tap_reads_only_complete_stereo_frames_at_the_requested_delay() {
        let tap = bloomee_spectrum_create(48_000);
        assert!(!tap.is_null());
        assert!(bloomee_spectrum_create(0).is_null());
        let mut out = [42; 176];
        let pcm = [0.0, 0.75].repeat(4096);
        unsafe {
            let read =
                |n, out: &mut [u8]| bloomee_spectrum_snapshot(tap, n, out.as_mut_ptr(), out.len());
            bloomee_spectrum_push(tap, ptr::null(), 1);
            bloomee_spectrum_push(tap, pcm.as_ptr(), usize::MAX);
            assert_eq!(read(0, &mut out), 0);
            bloomee_spectrum_push(tap, pcm.as_ptr(), 4096);
            assert_eq!(read(4096, &mut out), 0);
            assert_eq!(read(0, &mut out[..175]), 0);
            assert_eq!(out, [42; 176]);
            bloomee_spectrum_push(tap, [0.0; 1024].as_ptr(), 512);
            assert_eq!(read(512, &mut out), 1);
            assert!(out[48..].iter().all(|&byte| byte > 200));
            bloomee_spectrum_reset(tap);
            assert_eq!(read(0, &mut out), 0);
            bloomee_spectrum_destroy(tap);
        }
    }
}
