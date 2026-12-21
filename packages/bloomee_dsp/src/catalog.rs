use crate::{oversampling::Oversampler, Error, Oversampling};
use std::{
    ffi::{c_char, c_void, CStr, CString},
    ops::Range,
    ptr::NonNull,
};

pub const MAX_CATALOG_STAGES: usize = 8;
// At 4x, one block fits the native host's 256-frame buffer.
const BLOCK_FRAMES: usize = 64;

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
    shaper: bool,
    effect: Effect,
}

struct Run {
    slots: Range<usize>,
    converter: Box<Oversampler>,
}

#[derive(Default)]
pub(super) struct CatalogChain {
    slots: Vec<Slot>,
    oversampling: Oversampling,
    runs: Vec<Run>,
}

impl CatalogChain {
    pub(super) fn configure(&mut self, text: &str, rate: u32) -> Result<(), Error> {
        if text.is_empty() {
            self.slots.clear();
            self.runs.clear();
            return Ok(());
        }
        if text.len() > 8192 {
            return Err(Error::Settings);
        }
        let mut slots: Vec<Slot> = Vec::new();
        for stage in text.split(';') {
            let Some((key, fields)) = stage.split_once('=') else {
                return Err(Error::Settings);
            };
            let id = CString::new(key).map_err(|_| Error::Settings)?;
            if slots.len() >= MAX_CATALOG_STAGES || slots.iter().any(|slot| slot.id == id) {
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
            let shaper = rate_independent_shaper(key, &values);
            let slot_rate = processing_rate(rate, self.oversampling, shaper);
            let effect = Effect::new(&id, slot_rate, &values)?;
            slots.push(Slot {
                id,
                values,
                shaper,
                effect,
            });
        }
        self.slots = slots;
        self.build_runs();
        Ok(())
    }

    pub(super) fn set_oversampling(&mut self, rate: u32, mode: Oversampling) -> Result<(), Error> {
        if self.oversampling == mode {
            return Ok(());
        }
        let updated = self
            .slots
            .iter()
            .filter(|slot| slot.shaper)
            .map(|slot| Effect::new(&slot.id, rate * mode.factor(), &slot.values))
            .collect::<Result<Vec<_>, _>>()?;
        for (slot, effect) in self
            .slots
            .iter_mut()
            .filter(|slot| slot.shaper)
            .zip(updated)
        {
            slot.effect = effect;
        }
        self.oversampling = mode;
        self.build_runs();
        Ok(())
    }

    fn build_runs(&mut self) {
        self.runs.clear();
        if self.oversampling == Oversampling::Off {
            return;
        }
        let mut start = 0;
        for slots in self.slots.chunk_by(|a, b| a.shaper == b.shaper) {
            let end = start + slots.len();
            if slots[0].shaper {
                let converter = Oversampler::for_mode(self.oversampling).unwrap();
                self.runs.push(Run {
                    slots: start..end,
                    converter,
                });
            }
            start = end;
        }
    }

    pub(super) fn active(&self) -> bool {
        !self.slots.is_empty()
    }

    pub(super) fn reset(&mut self, rate: u32) {
        let mode = self.oversampling;
        let previous_count = self.slots.len();
        self.slots.retain_mut(|slot| {
            let slot_rate = processing_rate(rate, mode, slot.shaper);
            if let Ok(effect) = Effect::new(&slot.id, slot_rate, &slot.values) {
                slot.effect = effect;
                true
            } else {
                false
            }
        });
        if self.slots.len() == previous_count {
            for run in &mut self.runs {
                run.converter.reset();
            }
        } else {
            self.build_runs();
        }
    }

    pub(super) fn process(&mut self, pcm: &mut [f32]) {
        if self.runs.is_empty() {
            for slot in &mut self.slots {
                slot.effect.process(pcm);
            }
            return;
        }
        let mut scratch = [[0.0; 2]; BLOCK_FRAMES * 4];
        let mut next = 0;
        for run in &mut self.runs {
            for slot in &mut self.slots[next..run.slots.start] {
                slot.effect.process(pcm);
            }
            let slots = &mut self.slots[run.slots.clone()];
            for chunk in pcm.chunks_mut(BLOCK_FRAMES * 2) {
                run.converter
                    .process_block(chunk, &mut scratch, |expanded| {
                        for slot in &mut *slots {
                            slot.effect.process(expanded);
                        }
                    });
            }
            next = run.slots.end;
        }
        for slot in &mut self.slots[next..] {
            slot.effect.process(pcm);
        }
    }
}

fn processing_rate(rate: u32, mode: Oversampling, shaper: bool) -> u32 {
    if shaper {
        rate * mode.factor()
    } else {
        rate
    }
}

fn rate_independent_shaper(id: &str, values: &[f32]) -> bool {
    // Only verified shapers belong here. Leave rate-dependent state and
    // upstream oversampling alone, and skip known dry/neutral settings.
    let on = |index| values.get(index).is_none_or(|&value| value > 0.0);
    let value = |index| values.get(index).copied().unwrap_or(0.0);
    let unfiltered = || value(1) == 0.0 && on(2) && on(3);
    let harmonics = |knobs: usize| {
        values
            .get(..knobs)
            .is_some_and(|gains| gains.iter().any(|&gain| gain != 0.5))
            && value(knobs) != 0.5
    };
    match id {
        "daisysp.overdrive" | "airwindows.purestsaturation" => on(0) && on(1),
        "daisysp.wavefolder" | "airwindows.inflamer" => on(2),
        "airwindows.fracture" => on(0) && on(2) && on(3),
        "airwindows.density" => values.first().copied().unwrap_or(0.2) != 0.2 && unfiltered(),
        "airwindows.density3" => value(0) != 0.2 && unfiltered(),
        "airwindows.drive" => value(0) > 0.0 && unfiltered(),
        "airwindows.pafnuty" => harmonics(12),
        "airwindows.pafnuty2" => harmonics(9),
        "airwindows.singleendedtriode" => {
            value(3) > 0.0 && (value(0) > 0.0 || value(1) > 0.0 || value(2) > 0.0)
        }
        "airwindows.dyno"
        | "airwindows.mojo"
        | "airwindows.purestconsole3buss"
        | "airwindows.purestconsole3channel"
        | "airwindows.purestconsolebuss"
        | "airwindows.purestconsolechannel"
        | "airwindows.spiral" => true,
        _ => false,
    }
}
