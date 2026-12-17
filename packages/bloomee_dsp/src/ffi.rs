use crate::{RoomPreset, Settings, StereoDsp, Surround};
use std::{mem, ptr, slice};

#[no_mangle]
pub extern "C" fn bloomee_dsp_abi_version() -> u32 {
    2
}

#[no_mangle]
pub extern "C" fn bloomee_dsp_create(sample_rate: u32) -> *mut StereoDsp {
    StereoDsp::new(sample_rate).map_or(ptr::null_mut(), |dsp| Box::into_raw(Box::new(dsp)))
}

#[no_mangle]
pub unsafe extern "C" fn bloomee_dsp_destroy(dsp: *mut StereoDsp) {
    if !dsp.is_null() {
        drop(Box::from_raw(dsp));
    }
}

#[no_mangle]
pub unsafe extern "C" fn bloomee_dsp_configure(
    dsp: *mut StereoDsp,
    mix: f32,
    room: f32,
    surround: u32,
    strength: f32,
) -> i32 {
    bloomee_dsp_configure_v2(
        dsp,
        &NativeSettings {
            preset: RoomPreset::Custom as u32,
            mix,
            room,
            surround,
            strength,
            bass_db: 0.0,
            compression: 0.0,
            response_ms: 220,
        },
    )
}

#[repr(C)]
pub struct NativeSettings {
    preset: u32,
    mix: f32,
    room: f32,
    surround: u32,
    strength: f32,
    bass_db: f32,
    compression: f32,
    response_ms: u32,
}

#[no_mangle]
pub unsafe extern "C" fn bloomee_dsp_configure_v2(
    dsp: *mut StereoDsp,
    options: *const NativeSettings,
) -> i32 {
    let Some(dsp) = dsp.as_mut() else { return -1 };
    if !options.is_aligned() {
        return -1;
    }
    let Some(options) = options.as_ref() else {
        return -1;
    };
    let Some(reverb_preset) = RoomPreset::from_id(options.preset) else {
        return -1;
    };
    let mode = match options.surround {
        0 => Surround::Off,
        1 => Surround::Wide,
        2 => Surround::Headphones,
        _ => return -1,
    };
    dsp.configure(Settings {
        reverb_preset,
        reverb_mix: options.mix,
        room: options.room,
        surround: mode,
        surround_strength: options.strength,
        bass_gain_db: options.bass_db,
        compression: options.compression,
        compression_time_ms: options.response_ms,
    })
    .map_or(-1, |()| 0)
}

#[no_mangle]
pub unsafe extern "C" fn bloomee_dsp_process(
    dsp: *mut StereoDsp,
    pcm: *mut f32,
    frames: usize,
) -> i32 {
    let Some(dsp) = dsp.as_mut() else { return -1 };
    if frames == 0 {
        return 0;
    }
    if pcm.is_null()
        || !pcm.is_aligned()
        || frames > isize::MAX as usize / mem::size_of::<[f32; 2]>()
    {
        return -1;
    }
    dsp.process(slice::from_raw_parts_mut(pcm, frames * 2))
        .map_or(-1, |()| 0)
}

#[no_mangle]
pub unsafe extern "C" fn bloomee_dsp_reset(dsp: *mut StereoDsp) -> i32 {
    let Some(dsp) = dsp.as_mut() else { return -1 };
    dsp.reset();
    0
}
