use crate::Error;
use std::{
    ffi::{c_char, c_void, CStr, CString},
    ptr::NonNull,
};

pub const MAX_CATALOG_STAGES: usize = 8;

extern "C" {
    fn bfx_id(index: usize) -> *const c_char;
    fn bfx_create(id: *const c_char, rate: u32, params: *const f32, len: usize) -> *mut c_void;
    fn bfx_destroy(effect: *mut c_void);
    fn bfx_process(effect: *mut c_void, pcm: *mut f32, frames: usize);
    fn bfx_parameters(effect: *mut c_void) -> usize;
    fn bfx_parameter(effect: *mut c_void, index: i32, name: *mut c_char) -> f32;
}

struct Effect(NonNull<c_void>);

// An effect owns all its mutable PCM history. Calls require exclusive access.
unsafe impl Send for Effect {}

impl Effect {
    fn new(id: &CStr, rate: u32, values: &[f32]) -> Result<Self, Error> {
        let instance = unsafe { bfx_create(id.as_ptr(), rate, values.as_ptr(), values.len()) };
        NonNull::new(instance).map(Self).ok_or(Error::Settings)
    }

    fn process(&mut self, pcm: &mut [f32]) {
        unsafe { bfx_process(self.0.as_ptr(), pcm.as_mut_ptr(), pcm.len() / 2) };
    }
}

impl Drop for Effect {
    fn drop(&mut self) {
        unsafe { bfx_destroy(self.0.as_ptr()) };
    }
}

pub fn catalog_ids() -> impl Iterator<Item = &'static str> {
    (0..).map_while(|index| {
        let id = unsafe { bfx_id(index) };
        if id.is_null() {
            return None;
        }
        // Factory names are static ASCII literals.
        unsafe { CStr::from_ptr(id) }.to_str().ok()
    })
}

pub fn catalog_parameters(id: &str) -> Result<Vec<(String, f32)>, Error> {
    let key = CString::new(id).map_err(|_| Error::Settings)?;
    let effect = Effect::new(&key, 48_000, &[])?;
    let count = unsafe { bfx_parameters(effect.0.as_ptr()) };
    Ok((0..count)
        .map(|index| {
            let mut label = [0; 96];
            let value =
                unsafe { bfx_parameter(effect.0.as_ptr(), index as i32, label.as_mut_ptr()) };
            let label = unsafe { CStr::from_ptr(label.as_ptr()) }.to_string_lossy();
            let name = if label.trim().is_empty() {
                format!("Parameter {}", index + 1)
            } else {
                label.trim().to_owned()
            };
            (name, value)
        })
        .collect())
}

struct Slot {
    id: CString,
    values: Vec<f32>,
    effect: Effect,
}

#[derive(Default)]
pub(super) struct CatalogChain(Vec<Slot>);

impl CatalogChain {
    pub(super) fn parse(text: &str, rate: u32) -> Result<Self, Error> {
        if text.is_empty() {
            return Ok(Self::default());
        }
        if text.len() > 8192 {
            return Err(Error::Settings);
        }
        let mut chain: Vec<Slot> = Vec::new();
        for stage in text.split(';') {
            let Some((key, fields)) = stage.split_once('=') else {
                return Err(Error::Settings);
            };
            let id = CString::new(key).map_err(|_| Error::Settings)?;
            if chain.len() >= MAX_CATALOG_STAGES || chain.iter().any(|slot| slot.id == id) {
                return Err(Error::Settings);
            }
            let values = if fields.is_empty() {
                Vec::new()
            } else {
                fields
                    .split('/')
                    .map(|part| {
                        part.parse::<f32>()
                            .ok()
                            .filter(|value| (0.0..=1.0).contains(value))
                            .ok_or(Error::Settings)
                    })
                    .collect::<Result<Vec<_>, _>>()?
            };
            let effect = Effect::new(&id, rate, &values)?;
            chain.push(Slot { id, values, effect });
        }
        Ok(Self(chain))
    }

    pub(super) fn active(&self) -> bool {
        !self.0.is_empty()
    }

    pub(super) fn reset(&mut self, rate: u32) {
        self.0.retain_mut(|slot| {
            if let Ok(effect) = Effect::new(&slot.id, rate, &slot.values) {
                slot.effect = effect;
                true
            } else {
                false
            }
        });
    }

    pub(super) fn process(&mut self, pcm: &mut [f32]) {
        for slot in &mut self.0 {
            slot.effect.process(pcm);
        }
    }
}
