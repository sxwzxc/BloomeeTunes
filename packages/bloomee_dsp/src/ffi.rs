use crate::{CrossfeedPreset, RoomPreset, Settings, StereoDsp, Surround, ViperSettings};
use std::{
    ffi::{c_char, CStr},
    mem, ptr, slice,
};

#[no_mangle]
pub extern "C" fn bloomee_dsp_abi_version() -> u32 {
    4
}

#[no_mangle]
pub extern "C" fn bloomee_dsp_viper_version() -> u32 {
    3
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

impl NativeSettings {
    fn to_settings(&self) -> Option<Settings> {
        let mode = match self.surround {
            0 => Surround::Off,
            1 => Surround::Wide,
            2 => Surround::Headphones,
            _ => return None,
        };
        Some(Settings {
            reverb_preset: RoomPreset::from_id(self.preset)?,
            reverb_mix: self.mix,
            room: self.room,
            surround: mode,
            surround_strength: self.strength,
            bass_gain_db: self.bass_db,
            compression: self.compression,
            compression_time_ms: self.response_ms,
            ..Settings::default()
        })
    }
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
    let Some(settings) = options.to_settings() else {
        return -1;
    };
    dsp.configure(settings).map_or(-1, |()| 0)
}

#[repr(C)]
pub struct NativeSettingsV3 {
    base: NativeSettings,
    width: f32,
    crossfeed: u32,
    _differential: f32, // Retired; preserve the C ABI layout.
}

#[no_mangle]
pub unsafe extern "C" fn bloomee_dsp_configure_v3(
    dsp: *mut StereoDsp,
    options: *const NativeSettingsV3,
) -> i32 {
    bloomee_dsp_configure_v4(dsp, options, ptr::null())
}

#[no_mangle]
pub unsafe extern "C" fn bloomee_dsp_configure_v4(
    dsp: *mut StereoDsp,
    options: *const NativeSettingsV3,
    viper: *const c_char,
) -> i32 {
    let Some(dsp) = dsp.as_mut() else { return -1 };
    if !options.is_aligned() {
        return -1;
    }
    let Some(options) = options.as_ref() else {
        return -1;
    };
    let Some(crossfeed) = CrossfeedPreset::from_id(options.crossfeed) else {
        return -1;
    };
    let Some(mut settings) = options.base.to_settings() else {
        return -1;
    };
    settings.stereo_width = options.width;
    settings.crossfeed = crossfeed;
    if !viper.is_null() {
        let Ok(text) = CStr::from_ptr(viper).to_str() else {
            return -1;
        };
        let Ok(parsed) = ViperSettings::parse(text) else {
            return -1;
        };
        settings.viper = parsed;
    }
    dsp.configure(settings).map_or(-1, |()| 0)
}

#[no_mangle]
pub unsafe extern "C" fn bloomee_dsp_configure_catalog(
    dsp: *mut StereoDsp,
    settings: *const c_char,
) -> i32 {
    let Some(dsp) = dsp.as_mut() else { return -1 };
    let text = if settings.is_null() {
        ""
    } else {
        let Ok(text) = CStr::from_ptr(settings).to_str() else {
            return -1;
        };
        text
    };
    dsp.configure_catalog(text).map_or(-1, |()| 0)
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nonzero_legacy_side_ambience_does_not_process_pcm() {
        let mut dsp = StereoDsp::new(48_000).unwrap();
        let settings = NativeSettingsV3 {
            base: NativeSettings {
                preset: RoomPreset::Custom as u32,
                mix: 0.0,
                room: 0.0,
                surround: 0,
                strength: 0.0,
                bass_db: 0.0,
                compression: 0.0,
                response_ms: 220,
            },
            width: 0.5,
            crossfeed: 0,
            _differential: 1.0,
        };
        let result = unsafe { bloomee_dsp_configure_v3(&mut dsp, &settings) };
        assert_eq!(result, 0);

        let mut dry = [0.0; 2400];
        dry[0] = 0.5;
        let mut pcm = dry;
        dsp.process(&mut pcm).unwrap();
        assert_eq!(pcm, dry);
    }
}
